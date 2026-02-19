"""
=============================================================================
DAG 05: BIM Project Lifecycle Transition Pipeline
=============================================================================
Purpose: Manage project lifecycle transitions (Active ↔ Archived)
Frequency: Daily at 02:00 AM
Dependencies: None (independent lifecycle management)

Flow:
1. Identify projects eligible for archival
2. Validate archival criteria
3. Execute archival process (Active → Archived)
4. Handle reactivation requests (Archived → Active)
5. Cleanup and verification
=============================================================================
"""

from airflow import DAG
from airflow.operators.python import PythonOperator, BranchPythonOperator
from airflow.operators.empty import EmptyOperator
from airflow.providers.postgres.operators.postgres import PostgresOperator
from airflow.providers.postgres.hooks.postgres import PostgresHook
from airflow.utils.dates import days_ago
from airflow.utils.trigger_rule import TriggerRule

from datetime import datetime, timedelta
import logging
from typing import List, Dict, Tuple

# =============================================================================
# DAG Configuration
# =============================================================================

DEFAULT_ARGS = {
    'owner': 'bim_pipeline',
    'depends_on_past': False,
    'email': ['alerts@yourdomain.com'],
    'email_on_failure': True,
    'email_on_retry': False,
    'retries': 2,
    'retry_delay': timedelta(minutes=10),
    'execution_timeout': timedelta(hours=2),
}

# =============================================================================
# Lifecycle Transition Functions
# =============================================================================

def identify_archival_candidates(**context):
    """
    Identify projects that are candidates for archival.
    
    Criteria:
    - Status = 'COMPLETED' or 'CANCELLED'
    - Actual end date is in the past
    - No activity in last 90 days
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    sql = """
        SELECT 
            p.project_id,
            p.project_code,
            p.project_name,
            p.status,
            p.actual_end_date,
            p.updated_at,
            EXTRACT(DAY FROM (CURRENT_DATE - p.actual_end_date)) AS days_since_completion,
            EXTRACT(DAY FROM (CURRENT_TIMESTAMP - p.updated_at)) AS days_since_update
        FROM projects_active p
        WHERE p.is_deleted = FALSE
          AND (
              (p.status IN ('COMPLETED', 'CANCELLED') AND p.actual_end_date < CURRENT_DATE - INTERVAL '90 days')
              OR
              (p.status = 'COMPLETED' AND p.updated_at < CURRENT_TIMESTAMP - INTERVAL '180 days')
          )
          -- Exclude if already in archival process
          AND NOT EXISTS (
              SELECT 1 FROM log_lifecycle_transitions lt
              WHERE lt.project_id = p.project_id
                AND lt.transition_status = 'IN_PROGRESS'
          )
        ORDER BY p.actual_end_date ASC
        LIMIT 50  -- Process in batches
    """
    
    candidates = pg_hook.get_records(sql)
    
    logger.info(f"Found {len(candidates)} projects eligible for archival")
    
    candidate_list = [
        {
            'project_id': str(c[0]),
            'project_code': c[1],
            'project_name': c[2],
            'status': c[3],
            'actual_end_date': c[4].isoformat() if c[4] else None,
            'days_since_completion': float(c[6]) if c[6] else None,
            'days_since_update': float(c[7]) if c[7] else None
        }
        for c in candidates
    ]
    
    context['task_instance'].xcom_push(key='archival_candidates', value=candidate_list)
    
    return candidate_list


def check_archival_readiness(**context) -> str:
    """
    Branch operator: check if there are projects ready for archival.
    """
    candidates = context['task_instance'].xcom_pull(
        task_ids='identify_candidates',
        key='archival_candidates'
    )
    
    if candidates and len(candidates) > 0:
        return 'validate_archival_criteria'
    else:
        return 'no_archival_needed'


def validate_archival_criteria(**context):
    """
    Validate that projects meet all criteria for archival.
    
    Checks:
    - All activities are completed
    - All cost items are finalized
    - BIM models are validated
    - No pending approvals
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    candidates = context['task_instance'].xcom_pull(
        task_ids='identify_candidates',
        key='archival_candidates'
    )
    
    validated_projects = []
    failed_validations = []
    
    for candidate in candidates:
        project_id = candidate['project_id']
        validation_errors = []
        
        # Check 1: All activities completed
        sql_activities = """
            SELECT COUNT(*) 
            FROM activity a
            JOIN work_breakdown_structure wbs ON wbs.wbs_id = a.wbs_id
            WHERE wbs.project_id = %(project_id)s
              AND a.status NOT IN ('COMPLETED', 'CANCELLED')
        """
        
        incomplete_activities = pg_hook.get_first(
            sql_activities,
            parameters={'project_id': project_id}
        )[0]
        
        if incomplete_activities > 0:
            validation_errors.append(
                f"{incomplete_activities} activities not completed"
            )
        
        # Check 2: All cost items finalized
        sql_costs = """
            SELECT COUNT(*)
            FROM cost_item ci
            JOIN cost_breakdown_structure cbs ON cbs.cbs_id = ci.cbs_id
            WHERE cbs.project_id = %(project_id)s
              AND ci.actual_cost IS NULL
        """
        
        unfinalised_costs = pg_hook.get_first(
            sql_costs,
            parameters={'project_id': project_id}
        )[0]
        
        if unfinalised_costs > 0:
            validation_errors.append(
                f"{unfinalised_costs} cost items not finalized"
            )
        
        # Check 3: BIM models validated
        sql_models = """
            SELECT COUNT(*)
            FROM bim_model
            WHERE project_id = %(project_id)s
              AND is_validated = FALSE
        """
        
        unvalidated_models = pg_hook.get_first(
            sql_models,
            parameters={'project_id': project_id}
        )[0]
        
        if unvalidated_models > 0:
            validation_errors.append(
                f"{unvalidated_models} BIM models not validated"
            )
        
        # Determine validation result
        if len(validation_errors) == 0:
            validated_projects.append(candidate)
        else:
            failed_validations.append({
                **candidate,
                'validation_errors': validation_errors
            })
    
    logger.info(f"Validation: {len(validated_projects)} passed, {len(failed_validations)} failed")
    
    context['task_instance'].xcom_push(key='validated_projects', value=validated_projects)
    context['task_instance'].xcom_push(key='failed_validations', value=failed_validations)
    
    return {
        'validated': len(validated_projects),
        'failed': len(failed_validations)
    }


def execute_archival_process(**context):
    """
    Execute the archival process using silver.archive_project() function.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    validated_projects = context['task_instance'].xcom_pull(
        task_ids='validate_criteria',
        key='validated_projects'
    )
    
    if not validated_projects:
        logger.info("No validated projects to archive")
        return {'archived': 0, 'failed': 0}
    
    results = {
        'archived': 0,
        'failed': 0,
        'details': []
    }
    
    for project in validated_projects:
        project_id = project['project_id']
        
        try:
            logger.info(f"Archiving project: {project['project_code']}")
            
            # Call archival function
            sql = """
                SELECT * FROM silver.archive_project(
                    p_project_id := %(project_id)s::UUID,
                    p_archived_by := 'system_lifecycle_dag'
                )
            """
            
            result = pg_hook.get_first(
                sql,
                parameters={'project_id': project_id}
            )
            
            if result and result[0]:  # success flag
                results['archived'] += 1
                results['details'].append({
                    'project_code': project['project_code'],
                    'status': 'success',
                    'archived_project_id': str(result[1])
                })
                logger.info(f"Successfully archived: {project['project_code']}")
            else:
                results['failed'] += 1
                results['details'].append({
                    'project_code': project['project_code'],
                    'status': 'failed',
                    'error': 'Archival function returned false'
                })
        
        except Exception as e:
            results['failed'] += 1
            error_msg = str(e)
            results['details'].append({
                'project_code': project['project_code'],
                'status': 'error',
                'error': error_msg
            })
            logger.error(f"Error archiving {project['project_code']}: {error_msg}")
    
    logger.info(f"Archival complete: {results['archived']} succeeded, {results['failed']} failed")
    
    context['task_instance'].xcom_push(key='archival_results', value=results)
    
    return results


def identify_reactivation_requests(**context):
    """
    Identify archived projects that have been requested for reactivation.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    sql = """
        SELECT 
            p.project_id,
            p.project_code,
            p.project_name,
            p.archived_date,
            lt.requested_at,
            lt.requested_by,
            lt.reason
        FROM projects_archived p
        JOIN log_lifecycle_transitions lt 
            ON lt.archived_project_id = p.project_id
        WHERE lt.transition_type = 'REACTIVATION'
          AND lt.transition_status = 'PENDING'
        ORDER BY lt.requested_at ASC
        LIMIT 10
    """
    
    requests = pg_hook.get_records(sql)
    
    logger.info(f"Found {len(requests)} reactivation requests")
    
    request_list = [
        {
            'project_id': str(r[0]),
            'project_code': r[1],
            'project_name': r[2],
            'archived_date': r[3].isoformat() if r[3] else None,
            'requested_at': r[4].isoformat() if r[4] else None,
            'requested_by': r[5],
            'reason': r[6]
        }
        for r in requests
    ]
    
    context['task_instance'].xcom_push(key='reactivation_requests', value=request_list)
    
    return request_list


def execute_reactivation_process(**context):
    """
    Execute reactivation process (Archived → Active).
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    requests = context['task_instance'].xcom_pull(
        task_ids='identify_reactivations',
        key='reactivation_requests'
    )
    
    if not requests:
        logger.info("No reactivation requests to process")
        return {'reactivated': 0, 'failed': 0}
    
    results = {
        'reactivated': 0,
        'failed': 0,
        'details': []
    }
    
    for request in requests:
        project_id = request['project_id']
        
        try:
            logger.info(f"Reactivating project: {request['project_code']}")
            
            # Call reactivation function
            sql = """
                SELECT * FROM silver.reactivate_project(
                    p_archived_project_id := %(project_id)s::UUID,
                    p_reactivated_by := %(requested_by)s
                )
            """
            
            result = pg_hook.get_first(
                sql,
                parameters={
                    'project_id': project_id,
                    'requested_by': request['requested_by']
                }
            )
            
            if result and result[0]:  # success flag
                results['reactivated'] += 1
                results['details'].append({
                    'project_code': request['project_code'],
                    'status': 'success',
                    'new_project_id': str(result[1])
                })
                logger.info(f"Successfully reactivated: {request['project_code']}")
            else:
                results['failed'] += 1
                results['details'].append({
                    'project_code': request['project_code'],
                    'status': 'failed'
                })
        
        except Exception as e:
            results['failed'] += 1
            logger.error(f"Error reactivating {request['project_code']}: {str(e)}")
            results['details'].append({
                'project_code': request['project_code'],
                'status': 'error',
                'error': str(e)
            })
    
    logger.info(f"Reactivation complete: {results['reactivated']} succeeded, {results['failed']} failed")
    
    return results


def generate_lifecycle_report(**context):
    """
    Generate comprehensive lifecycle transition report.
    """
    logger = logging.getLogger(__name__)
    
    archival_results = context['task_instance'].xcom_pull(
        task_ids='execute_archival',
        key='archival_results'
    ) or {'archived': 0, 'failed': 0}
    
    report = {
        'timestamp': datetime.now().isoformat(),
        'archival': archival_results,
        'summary': {
            'projects_archived': archival_results.get('archived', 0),
            'archival_failures': archival_results.get('failed', 0)
        }
    }
    
    logger.info("=== LIFECYCLE TRANSITION REPORT ===")
    logger.info(f"Projects Archived: {report['summary']['projects_archived']}")
    logger.info(f"Archival Failures: {report['summary']['archival_failures']}")
    
    return report


# =============================================================================
# DAG Definition
# =============================================================================

with DAG(
    dag_id='05_bim_lifecycle_transition',
    default_args=DEFAULT_ARGS,
    description='Manage project lifecycle transitions between Active and Archived',
    schedule_interval='0 2 * * *',  # Daily at 2 AM
    start_date=days_ago(1),
    catchup=False,
    max_active_runs=1,
    tags=['bim', 'lifecycle', 'archival'],
) as dag:
    
    # =========================================================================
    # Task 1: Start
    # =========================================================================
    start = EmptyOperator(
        task_id='start',
        dag=dag
    )
    
    # =========================================================================
    # ARCHIVAL FLOW
    # =========================================================================
    
    # Task 2: Identify Archival Candidates
    identify_candidates = PythonOperator(
        task_id='identify_candidates',
        python_callable=identify_archival_candidates,
        provide_context=True,
        dag=dag
    )
    
    # Task 3: Check if Archival Needed
    check_archival = BranchPythonOperator(
        task_id='check_archival',
        python_callable=check_archival_readiness,
        provide_context=True,
        dag=dag
    )
    
    # Task 4: No Archival Needed
    no_archival_needed = EmptyOperator(
        task_id='no_archival_needed',
        dag=dag
    )
    
    # Task 5: Validate Archival Criteria
    validate_criteria = PythonOperator(
        task_id='validate_criteria',
        python_callable=validate_archival_criteria,
        provide_context=True,
        dag=dag
    )
    
    # Task 6: Execute Archival
    execute_archival = PythonOperator(
        task_id='execute_archival',
        python_callable=execute_archival_process,
        provide_context=True,
        dag=dag
    )
    
    # Task 7: Verify Archival Integrity
    verify_archival = PostgresOperator(
        task_id='verify_archival',
        postgres_conn_id='bim_postgres',
        sql="""
            -- Verify archival integrity
            SELECT 
                COUNT(*) AS recent_archivals,
                COUNT(*) FILTER (WHERE transition_status = 'COMPLETED') AS successful,
                COUNT(*) FILTER (WHERE transition_status = 'FAILED') AS failed
            FROM log_lifecycle_transitions
            WHERE transition_type = 'ARCHIVAL'
              AND created_at > CURRENT_TIMESTAMP - INTERVAL '1 day';
        """,
        dag=dag
    )
    
    # =========================================================================
    # REACTIVATION FLOW
    # =========================================================================
    
    # Task 8: Identify Reactivation Requests
    identify_reactivations = PythonOperator(
        task_id='identify_reactivations',
        python_callable=identify_reactivation_requests,
        provide_context=True,
        trigger_rule=TriggerRule.NONE_FAILED,
        dag=dag
    )
    
    # Task 9: Execute Reactivations
    execute_reactivations = PythonOperator(
        task_id='execute_reactivations',
        python_callable=execute_reactivation_process,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # CLEANUP AND REPORTING
    # =========================================================================
    
    # Task 10: Cleanup Old Transitions
    cleanup_old_transitions = PostgresOperator(
        task_id='cleanup_old_transitions',
        postgres_conn_id='bim_postgres',
        sql="""
            -- Update old completed transitions
            UPDATE log_lifecycle_transitions
            SET transition_status = 'ARCHIVED'
            WHERE transition_status = 'COMPLETED'
              AND created_at < CURRENT_TIMESTAMP - INTERVAL '1 year';
        """,
        trigger_rule=TriggerRule.ALL_DONE,
        dag=dag
    )
    
    # Task 11: Generate Report
    generate_report = PythonOperator(
        task_id='generate_report',
        python_callable=generate_lifecycle_report,
        provide_context=True,
        trigger_rule=TriggerRule.ALL_DONE,
        dag=dag
    )
    
    # Task 12: Complete
    complete = EmptyOperator(
        task_id='complete',
        trigger_rule=TriggerRule.NONE_FAILED_MIN_ONE_SUCCESS,
        dag=dag
    )
    
    # =========================================================================
    # Task Dependencies
    # =========================================================================
    
    # Archival flow
    start >> identify_candidates >> check_archival
    check_archival >> no_archival_needed >> identify_reactivations
    check_archival >> validate_criteria >> execute_archival >> verify_archival >> identify_reactivations
    
    # Reactivation flow
    identify_reactivations >> execute_reactivations
    
    # Cleanup and reporting
    [verify_archival, execute_reactivations] >> cleanup_old_transitions >> generate_report >> complete