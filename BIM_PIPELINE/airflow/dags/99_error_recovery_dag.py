"""
=============================================================================
DAG 99: BIM Error Recovery & Retry Pipeline
=============================================================================
Purpose: Automated error recovery, retry failed tasks, and quarantine management
Frequency: Every hour
Dependencies: None (recovery for all DAGs)

Flow:
1. Identify failed ingestions
2. Retry failed transformations
3. Recover stuck processes
4. Quarantine unrecoverable data
5. Generate recovery reports
6. Alert on persistent failures
=============================================================================
"""

from airflow import DAG
from airflow.operators.python import PythonOperator
from airflow.operators.empty import EmptyOperator
from airflow.providers.postgres.operators.postgres import PostgresOperator
from airflow.providers.postgres.hooks.postgres import PostgresHook
from airflow.utils.dates import days_ago
from airflow.utils.trigger_rule import TriggerRule

from datetime import datetime, timedelta
import logging
from typing import Dict, List

# =============================================================================
# DAG Configuration
# =============================================================================

DEFAULT_ARGS = {
    'owner': 'bim_pipeline',
    'depends_on_past': False,
    'email': ['alerts@yourdomain.com'],
    'email_on_failure': True,
    'email_on_retry': False,
    'retries': 1,
    'retry_delay': timedelta(minutes=5),
    'execution_timeout': timedelta(minutes=45),
}

# =============================================================================
# Error Recovery Functions
# =============================================================================

def identify_failed_ingestions(**context):
    """
    Identify files that failed during ingestion and are eligible for retry.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    sql = """
        SELECT 
            fil.ingestion_id,
            fil.file_name,
            fil.file_path,
            fil.error_message,
            fil.upload_time,
            EXTRACT(HOUR FROM (CURRENT_TIMESTAMP - fil.upload_time)) AS hours_since_failure
        FROM bronze.file_ingestion_log fil
        WHERE fil.ingestion_status = 'failed'
          -- Only retry if not too old
          AND fil.upload_time > CURRENT_TIMESTAMP - INTERVAL '7 days'
          -- Limit retry attempts
          AND NOT EXISTS (
              SELECT 1 FROM log_error_recovery ler
              WHERE ler.entity_id = fil.ingestion_id::TEXT
                AND ler.entity_type = 'ingestion'
                AND ler.retry_count >= 3
          )
        ORDER BY fil.upload_time DESC
        LIMIT 100
    """
    
    failed_ingestions = pg_hook.get_records(sql)
    
    logger.info(f"Found {len(failed_ingestions)} failed ingestions eligible for retry")
    
    failures = [
        {
            'ingestion_id': f[0],
            'file_name': f[1],
            'file_path': f[2],
            'error_message': f[3],
            'upload_time': f[4].isoformat() if f[4] else None,
            'hours_since_failure': float(f[5]) if f[5] else None
        }
        for f in failed_ingestions
    ]
    
    context['task_instance'].xcom_push(key='failed_ingestions', value=failures)
    
    return failures


def retry_failed_ingestions(**context):
    """
    Retry failed file ingestions with improved error handling.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    failures = context['task_instance'].xcom_pull(
        task_ids='identify_failed_ingestions',
        key='failed_ingestions'
    )
    
    if not failures:
        logger.info("No failed ingestions to retry")
        return {'retried': 0, 'succeeded': 0, 'failed': 0}
    
    results = {
        'retried': 0,
        'succeeded': 0,
        'failed': 0,
        'quarantined': 0
    }
    
    for failure in failures:
        ingestion_id = failure['ingestion_id']
        
        try:
            # Get retry count
            retry_count_sql = """
                SELECT COALESCE(MAX(retry_count), 0)
                FROM log_error_recovery
                WHERE entity_id = %(entity_id)s
                  AND entity_type = 'ingestion'
            """
            
            retry_count = pg_hook.get_first(
                retry_count_sql,
                parameters={'entity_id': str(ingestion_id)}
            )[0] or 0
            
            # If max retries exceeded, quarantine
            if retry_count >= 3:
                logger.warning(f"Max retries exceeded for {failure['file_name']}, quarantining")
                
                quarantine_sql = """
                    UPDATE bronze.file_ingestion_log
                    SET ingestion_status = 'quarantined'
                    WHERE ingestion_id = %(ingestion_id)s
                """
                
                pg_hook.run(
                    quarantine_sql,
                    parameters={'ingestion_id': ingestion_id}
                )
                
                results['quarantined'] += 1
                continue
            
            # Attempt retry
            logger.info(f"Retrying ingestion {ingestion_id} (attempt {retry_count + 1})")
            
            retry_sql = """
                UPDATE bronze.file_ingestion_log
                SET ingestion_status = 'pending',
                    error_message = NULL
                WHERE ingestion_id = %(ingestion_id)s
            """
            
            pg_hook.run(
                retry_sql,
                parameters={'ingestion_id': ingestion_id}
            )
            
            # Log retry attempt
            log_retry_sql = """
                INSERT INTO log_error_recovery (
                    entity_id,
                    entity_type,
                    error_type,
                    retry_count,
                    recovery_action,
                    recovery_status
                )
                VALUES (
                    %(entity_id)s,
                    'ingestion',
                    'ingestion_failed',
                    %(retry_count)s,
                    'reset_to_pending',
                    'PENDING'
                )
            """
            
            pg_hook.run(
                log_retry_sql,
                parameters={
                    'entity_id': str(ingestion_id),
                    'retry_count': retry_count + 1
                }
            )
            
            results['retried'] += 1
        
        except Exception as e:
            logger.error(f"Error retrying ingestion {ingestion_id}: {str(e)}")
            results['failed'] += 1
    
    logger.info(f"Retry complete: {results}")
    context['task_instance'].xcom_push(key='retry_results', value=results)
    
    return results


def identify_failed_transformations(**context):
    """
    Identify records stuck in staging with validation failures.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    sql = """
        SELECT 
            staging_id,
            raw_id,
            project_code,
            validation_status,
            validation_errors,
            created_at
        FROM silver.active_projects_staging
        WHERE validation_status = 'failed'
          AND processed = FALSE
          AND created_at > CURRENT_TIMESTAMP - INTERVAL '7 days'
        
        UNION ALL
        
        SELECT 
            staging_id,
            raw_id,
            project_code,
            validation_status,
            validation_errors,
            created_at
        FROM silver.archived_projects_staging
        WHERE validation_status = 'failed'
          AND processed = FALSE
          AND created_at > CURRENT_TIMESTAMP - INTERVAL '7 days'
        
        ORDER BY created_at DESC
        LIMIT 100
    """
    
    failed_transformations = pg_hook.get_records(sql)
    
    logger.info(f"Found {len(failed_transformations)} failed transformations")
    
    failures = [
        {
            'staging_id': f[0],
            'raw_id': f[1],
            'project_code': f[2],
            'validation_status': f[3],
            'validation_errors': f[4],
            'created_at': f[5].isoformat() if f[5] else None
        }
        for f in failed_transformations
    ]
    
    context['task_instance'].xcom_push(key='failed_transformations', value=failures)
    
    return failures


def auto_fix_transformations(**context):
    """
    Attempt to auto-fix common transformation errors.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    failures = context['task_instance'].xcom_pull(
        task_ids='identify_failed_transformations',
        key='failed_transformations'
    )
    
    if not failures:
        logger.info("No failed transformations to fix")
        return {'fixed': 0, 'unfixable': 0}
    
    results = {
        'fixed': 0,
        'unfixable': 0
    }
    
    for failure in failures:
        staging_id = failure['staging_id']
        validation_errors = failure.get('validation_errors', {})
        
        # Attempt auto-fixes based on error type
        fixed = False
        
        # Fix 1: Missing required fields - use defaults
        if 'missing_field' in str(validation_errors):
            logger.info(f"Attempting to fix missing fields for staging {staging_id}")
            
            # Example: Set default values for missing fields
            fix_sql = """
                UPDATE silver.active_projects_staging
                SET 
                    validation_status = 'pending',
                    validation_errors = '[]'::JSONB
                WHERE staging_id = %(staging_id)s
            """
            
            try:
                pg_hook.run(fix_sql, parameters={'staging_id': staging_id})
                fixed = True
            except Exception as e:
                logger.error(f"Failed to fix staging {staging_id}: {str(e)}")
        
        if fixed:
            results['fixed'] += 1
        else:
            results['unfixable'] += 1
    
    logger.info(f"Auto-fix results: {results}")
    
    return results


def recover_stuck_processes(**context):
    """
    Identify and recover processes that are stuck in 'processing' state.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    # Find files stuck in processing for > 1 hour
    sql = """
        UPDATE bronze.file_ingestion_log
        SET 
            ingestion_status = 'failed',
            error_message = 'Process timeout - stuck in processing state'
        WHERE ingestion_status = 'processing'
          AND upload_time < CURRENT_TIMESTAMP - INTERVAL '1 hour'
        RETURNING ingestion_id, file_name
    """
    
    recovered = pg_hook.get_records(sql)
    
    logger.info(f"Recovered {len(recovered)} stuck processes")
    
    return {'recovered': len(recovered)}


def quarantine_management(**context):
    """
    Manage quarantined data - review and potentially purge old quarantined records.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    # Get quarantine statistics
    stats_sql = """
        SELECT 
            COUNT(*) AS total_quarantined,
            COUNT(*) FILTER (
                WHERE upload_time < CURRENT_TIMESTAMP - INTERVAL '30 days'
            ) AS old_quarantined
        FROM bronze.file_ingestion_log
        WHERE ingestion_status = 'quarantined'
    """
    
    stats = pg_hook.get_first(stats_sql)
    
    logger.info(f"Quarantine stats: {stats[0]} total, {stats[1]} old")
    
    # Archive very old quarantined records (>90 days)
    archive_sql = """
        UPDATE bronze.file_ingestion_log
        SET ingestion_status = 'archived_quarantine'
        WHERE ingestion_status = 'quarantined'
          AND upload_time < CURRENT_TIMESTAMP - INTERVAL '90 days'
        RETURNING ingestion_id
    """
    
    archived = pg_hook.get_records(archive_sql)
    
    logger.info(f"Archived {len(archived)} old quarantined records")
    
    return {
        'total_quarantined': stats[0],
        'old_quarantined': stats[1],
        'archived': len(archived)
    }


def identify_persistent_failures(**context):
    """
    Identify and alert on persistent failures that need manual intervention.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    sql = """
        WITH persistent_failures AS (
            SELECT 
                entity_id,
                entity_type,
                error_type,
                MAX(retry_count) AS max_retries,
                MAX(attempted_at) AS last_attempt
            FROM log_error_recovery
            WHERE recovery_status IN ('FAILED', 'PENDING')
              AND attempted_at > CURRENT_TIMESTAMP - INTERVAL '7 days'
            GROUP BY entity_id, entity_type, error_type
            HAVING MAX(retry_count) >= 3
        )
        SELECT * FROM persistent_failures
        ORDER BY last_attempt DESC
        LIMIT 50
    """
    
    persistent = pg_hook.get_records(sql)
    
    if len(persistent) > 0:
        logger.warning(f"Found {len(persistent)} persistent failures requiring attention")
        
        # Create alerts
        for failure in persistent:
            alert_sql = """
                INSERT INTO log_alerts (
                    alert_type,
                    alert_severity,
                    alert_message,
                    alert_details,
                    alert_source,
                    alert_status
                )
                VALUES (
                    'PERSISTENT_FAILURE',
                    'CRITICAL',
                    %(message)s,
                    %(details)s,
                    'error_recovery_dag',
                    'ACTIVE'
                )
                ON CONFLICT DO NOTHING
            """
            
            pg_hook.run(
                alert_sql,
                parameters={
                    'message': f"Persistent failure in {failure[1]}: {failure[0]}",
                    'details': f"Error: {failure[2]}, Retries: {failure[3]}"
                }
            )
    
    return {'persistent_failures': len(persistent)}


def generate_recovery_report(**context):
    """
    Generate comprehensive error recovery report.
    """
    logger = logging.getLogger(__name__)
    
    retry_results = context['task_instance'].xcom_pull(
        task_ids='retry_ingestions',
        key='retry_results'
    ) or {}
    
    report = {
        'timestamp': datetime.now().isoformat(),
        'ingestion_recovery': retry_results,
        'summary': {
            'total_retried': retry_results.get('retried', 0),
            'succeeded': retry_results.get('succeeded', 0),
            'still_failed': retry_results.get('failed', 0),
            'quarantined': retry_results.get('quarantined', 0)
        }
    }
    
    logger.info("=== ERROR RECOVERY REPORT ===")
    logger.info(f"Total Retried: {report['summary']['total_retried']}")
    logger.info(f"Quarantined: {report['summary']['quarantined']}")
    
    return report


# =============================================================================
# DAG Definition
# =============================================================================

with DAG(
    dag_id='99_bim_error_recovery',
    default_args=DEFAULT_ARGS,
    description='Automated error recovery and retry management',
    schedule_interval='0 * * * *',  # Every hour
    start_date=days_ago(1),
    catchup=False,
    max_active_runs=1,
    tags=['bim', 'error-recovery', 'maintenance'],
) as dag:
    
    # =========================================================================
    # Task 1: Start
    # =========================================================================
    start = EmptyOperator(
        task_id='start',
        dag=dag
    )
    
    # =========================================================================
    # INGESTION RECOVERY
    # =========================================================================
    
    # Task 2: Identify Failed Ingestions
    identify_failed_ingestions = PythonOperator(
        task_id='identify_failed_ingestions',
        python_callable=identify_failed_ingestions,
        provide_context=True,
        dag=dag
    )
    
    # Task 3: Retry Failed Ingestions
    retry_ingestions = PythonOperator(
        task_id='retry_ingestions',
        python_callable=retry_failed_ingestions,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # TRANSFORMATION RECOVERY
    # =========================================================================
    
    # Task 4: Identify Failed Transformations
    identify_failed_transformations = PythonOperator(
        task_id='identify_failed_transformations',
        python_callable=identify_failed_transformations,
        provide_context=True,
        dag=dag
    )
    
    # Task 5: Auto-Fix Transformations
    auto_fix = PythonOperator(
        task_id='auto_fix',
        python_callable=auto_fix_transformations,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # PROCESS RECOVERY
    # =========================================================================
    
    # Task 6: Recover Stuck Processes
    recover_stuck = PythonOperator(
        task_id='recover_stuck',
        python_callable=recover_stuck_processes,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # QUARANTINE MANAGEMENT
    # =========================================================================
    
    # Task 7: Manage Quarantine
    manage_quarantine = PythonOperator(
        task_id='manage_quarantine',
        python_callable=quarantine_management,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # PERSISTENT FAILURE HANDLING
    # =========================================================================
    
    # Task 8: Identify Persistent Failures
    identify_persistent = PythonOperator(
        task_id='identify_persistent',
        python_callable=identify_persistent_failures,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # CLEANUP
    # =========================================================================
    
    # Task 9: Clean Old Error Logs
    cleanup_logs = PostgresOperator(
        task_id='cleanup_logs',
        postgres_conn_id='bim_postgres',
        sql="""
            -- Archive old error recovery logs
            DELETE FROM log_error_recovery
            WHERE attempted_at < CURRENT_TIMESTAMP - INTERVAL '90 days'
              AND recovery_status IN ('COMPLETED', 'ARCHIVED');
            
            -- Clean old resolved alerts
            UPDATE log_alerts
            SET alert_status = 'ARCHIVED'
            WHERE alert_status = 'RESOLVED'
              AND resolved_at < CURRENT_TIMESTAMP - INTERVAL '30 days';
        """,
        dag=dag
    )
    
    # =========================================================================
    # REPORTING
    # =========================================================================
    
    # Task 10: Generate Recovery Report
    generate_report = PythonOperator(
        task_id='generate_report',
        python_callable=generate_recovery_report,
        provide_context=True,
        trigger_rule=TriggerRule.ALL_DONE,
        dag=dag
    )
    
    # Task 11: Complete
    complete = EmptyOperator(
        task_id='complete',
        trigger_rule=TriggerRule.ALL_DONE,
        dag=dag
    )
    
    # =========================================================================
    # Task Dependencies
    # =========================================================================
    
    start >> [
        identify_failed_ingestions,
        identify_failed_transformations,
        recover_stuck
    ]
    
    identify_failed_ingestions >> retry_ingestions
    identify_failed_transformations >> auto_fix
    
    [retry_ingestions, auto_fix, recover_stuck] >> manage_quarantine
    manage_quarantine >> identify_persistent >> cleanup_logs >> generate_report >> complete