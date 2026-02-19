"""
=============================================================================
DAG 04: BIM Data Validation Pipeline
=============================================================================
Purpose: Comprehensive data quality validation and reporting
Frequency: Every 30 minutes
Dependencies: 03_transformation_dag

Flow:
1. Validate project data completeness
2. Validate BIM element integrity
3. Validate mapping relationships
4. Check for orphaned records
5. Generate data quality reports
6. Create alerts for critical issues
=============================================================================
"""

from airflow import DAG
from airflow.operators.python import PythonOperator
from airflow.operators.empty import EmptyOperator
from airflow.providers.postgres.operators.postgres import PostgresOperator
from airflow.providers.postgres.hooks.postgres import PostgresHook
from airflow.sensors.external_task import ExternalTaskSensor
from airflow.utils.dates import days_ago
from airflow.utils.trigger_rule import TriggerRule

from datetime import datetime, timedelta
import logging
from typing import Dict, List, Tuple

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
    'execution_timeout': timedelta(minutes=30),
}

# =============================================================================
# Validation Functions
# =============================================================================

class DataQualityValidator:
    """
    Comprehensive data quality validation engine.
    """
    
    def __init__(self, pg_hook: PostgresHook):
        self.pg_hook = pg_hook
        self.validation_results = []
    
    def validate_project_completeness(self) -> Dict:
        """
        Validate that projects have all required fields.
        """
        sql = """
            SELECT 
                project_id,
                project_code,
                CASE 
                    WHEN project_name IS NULL THEN 'Missing project_name'
                    WHEN project_code IS NULL THEN 'Missing project_code'
                    WHEN start_date IS NULL THEN 'Missing start_date'
                    WHEN planned_end_date IS NULL THEN 'Missing planned_end_date'
                    WHEN client_name IS NULL THEN 'Missing client_name'
                    ELSE NULL
                END AS issue
            FROM projects_active
            WHERE is_deleted = FALSE
              AND (
                  project_name IS NULL OR
                  project_code IS NULL OR
                  start_date IS NULL OR
                  planned_end_date IS NULL OR
                  client_name IS NULL
              )
        """
        
        results = self.pg_hook.get_records(sql)
        
        return {
            'validation_name': 'project_completeness',
            'total_issues': len(results),
            'severity': 'critical' if len(results) > 0 else 'ok',
            'issues': [
                {'project_id': str(r[0]), 'project_code': r[1], 'issue': r[2]}
                for r in results
            ]
        }
    
    def validate_date_logic(self) -> Dict:
        """
        Validate that dates are logically consistent.
        """
        sql = """
            SELECT 
                project_id,
                project_code,
                start_date,
                planned_end_date,
                actual_end_date
            FROM projects_active
            WHERE is_deleted = FALSE
              AND (
                  (planned_end_date IS NOT NULL AND start_date > planned_end_date) OR
                  (actual_end_date IS NOT NULL AND start_date > actual_end_date) OR
                  (actual_end_date IS NOT NULL AND planned_end_date IS NOT NULL 
                   AND actual_end_date < start_date)
              )
        """
        
        results = self.pg_hook.get_records(sql)
        
        return {
            'validation_name': 'date_logic',
            'total_issues': len(results),
            'severity': 'critical' if len(results) > 0 else 'ok',
            'issues': [
                {
                    'project_id': str(r[0]),
                    'project_code': r[1],
                    'issue': 'Invalid date sequence'
                }
                for r in results
            ]
        }
    
    def validate_bim_element_integrity(self) -> Dict:
        """
        Validate BIM element data integrity.
        """
        sql = """
            SELECT 
                'orphaned_elements' AS issue_type,
                COUNT(*) AS count
            FROM bim_element e
            WHERE NOT EXISTS (
                SELECT 1 FROM bim_model m 
                WHERE m.model_id = e.model_id
            )
            AND e.is_deleted = FALSE
            
            UNION ALL
            
            SELECT 
                'missing_ifc_type',
                COUNT(*)
            FROM bim_element
            WHERE ifc_type IS NULL
              AND is_deleted = FALSE
            
            UNION ALL
            
            SELECT 
                'missing_uniclass',
                COUNT(*)
            FROM bim_element
            WHERE uniclass_ef IS NULL 
              AND uniclass_ss IS NULL
              AND is_deleted = FALSE
        """
        
        results = self.pg_hook.get_records(sql)
        
        total_issues = sum(r[1] for r in results)
        
        return {
            'validation_name': 'bim_element_integrity',
            'total_issues': total_issues,
            'severity': 'warning' if total_issues > 100 else 'ok',
            'breakdown': {r[0]: r[1] for r in results}
        }
    
    def validate_mapping_relationships(self) -> Dict:
        """
        Validate BIM-to-Work and BIM-to-Cost mapping integrity.
        """
        sql = """
            -- Check for mappings with invalid confidence scores
            SELECT 
                'invalid_confidence_score' AS issue_type,
                COUNT(*) AS count
            FROM bim_to_work_mapping
            WHERE confidence_score NOT BETWEEN 0 AND 1
            
            UNION ALL
            
            -- Check for mappings to deleted elements
            SELECT 
                'mapped_to_deleted_element',
                COUNT(*)
            FROM bim_to_work_mapping bw
            WHERE EXISTS (
                SELECT 1 FROM bim_element e
                WHERE e.element_id = bw.element_id
                  AND e.is_deleted = TRUE
            )
            
            UNION ALL
            
            -- Check for duplicate mappings
            SELECT 
                'duplicate_mappings',
                COUNT(*)
            FROM (
                SELECT element_id, activity_id, COUNT(*) as cnt
                FROM bim_to_work_mapping
                GROUP BY element_id, activity_id
                HAVING COUNT(*) > 1
            ) dups
        """
        
        results = self.pg_hook.get_records(sql)
        
        total_issues = sum(r[1] for r in results)
        
        return {
            'validation_name': 'mapping_relationships',
            'total_issues': total_issues,
            'severity': 'warning' if total_issues > 0 else 'ok',
            'breakdown': {r[0]: r[1] for r in results}
        }
    
    def validate_referential_integrity(self) -> Dict:
        """
        Check for referential integrity violations.
        """
        sql = """
            -- BIM models without projects
            SELECT 
                'models_without_project' AS issue_type,
                COUNT(*) AS count
            FROM bim_model m
            WHERE NOT EXISTS (
                SELECT 1 FROM projects_active p
                WHERE p.project_id = m.project_id
                  AND p.is_deleted = FALSE
            )
            
            UNION ALL
            
            -- Activities without WBS
            SELECT 
                'activities_without_wbs',
                COUNT(*)
            FROM activity a
            WHERE NOT EXISTS (
                SELECT 1 FROM work_breakdown_structure wbs
                WHERE wbs.wbs_id = a.wbs_id
            )
            
            UNION ALL
            
            -- Cost items without CBS
            SELECT 
                'cost_items_without_cbs',
                COUNT(*)
            FROM cost_item ci
            WHERE NOT EXISTS (
                SELECT 1 FROM cost_breakdown_structure cbs
                WHERE cbs.cbs_id = ci.cbs_id
            )
        """
        
        results = self.pg_hook.get_records(sql)
        
        total_issues = sum(r[1] for r in results)
        
        return {
            'validation_name': 'referential_integrity',
            'total_issues': total_issues,
            'severity': 'critical' if total_issues > 0 else 'ok',
            'breakdown': {r[0]: r[1] for r in results}
        }
    
    def run_all_validations(self) -> List[Dict]:
        """
        Run all validation checks.
        """
        validations = [
            self.validate_project_completeness(),
            self.validate_date_logic(),
            self.validate_bim_element_integrity(),
            self.validate_mapping_relationships(),
            self.validate_referential_integrity()
        ]
        
        return validations


def run_data_quality_checks(**context):
    """
    Execute all data quality validation checks.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    validator = DataQualityValidator(pg_hook)
    
    logger.info("Starting data quality validation...")
    
    validation_results = validator.run_all_validations()
    
    # Calculate summary metrics
    summary = {
        'timestamp': datetime.now().isoformat(),
        'total_validations': len(validation_results),
        'critical_issues': sum(
            1 for v in validation_results if v['severity'] == 'critical'
        ),
        'warnings': sum(
            1 for v in validation_results if v['severity'] == 'warning'
        ),
        'passed': sum(
            1 for v in validation_results if v['severity'] == 'ok'
        ),
        'total_issues': sum(v['total_issues'] for v in validation_results),
        'validations': validation_results
    }
    
    logger.info(f"Validation complete: {summary}")
    
    # Store results
    context['task_instance'].xcom_push(key='validation_summary', value=summary)
    
    return summary


def create_quality_alerts(**context):
    """
    Create alerts for critical data quality issues.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    summary = context['task_instance'].xcom_pull(
        task_ids='run_validations',
        key='validation_summary'
    )
    
    if not summary:
        logger.warning("No validation summary found")
        return
    
    alerts_created = 0
    
    for validation in summary.get('validations', []):
        if validation['severity'] in ['critical', 'warning']:
            # Create alert in database
            sql = """
                INSERT INTO log_alerts (
                    alert_type,
                    alert_severity,
                    alert_message,
                    alert_details,
                    alert_source,
                    alert_status
                )
                VALUES (
                    'DATA_QUALITY',
                    %(severity)s,
                    %(message)s,
                    %(details)s,
                    'validation_dag',
                    'ACTIVE'
                )
                ON CONFLICT DO NOTHING
            """
            
            pg_hook.run(
                sql,
                parameters={
                    'severity': validation['severity'].upper(),
                    'message': f"{validation['validation_name']}: {validation['total_issues']} issues found",
                    'details': str(validation)
                }
            )
            
            alerts_created += 1
    
    logger.info(f"Created {alerts_created} quality alerts")
    
    return alerts_created


def generate_quality_report(**context):
    """
    Generate comprehensive data quality report.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    summary = context['task_instance'].xcom_pull(
        task_ids='run_validations',
        key='validation_summary'
    )
    
    if not summary:
        logger.warning("No validation summary found")
        return
    
    # Get additional metrics
    sql = """
        SELECT 
            'Active Projects' AS metric,
            COUNT(*) AS value
        FROM projects_active
        WHERE is_deleted = FALSE
        
        UNION ALL
        
        SELECT 
            'BIM Elements',
            COUNT(*)
        FROM bim_element
        WHERE is_deleted = FALSE
        
        UNION ALL
        
        SELECT 
            'Quality Issues (Last 24h)',
            COUNT(*)
        FROM bronze.data_quality_issues
        WHERE detected_at > CURRENT_TIMESTAMP - INTERVAL '24 hours'
        
        UNION ALL
        
        SELECT 
            'Active Alerts',
            COUNT(*)
        FROM log_alerts
        WHERE alert_status = 'ACTIVE'
    """
    
    metrics = pg_hook.get_records(sql)
    
    report = {
        'report_date': datetime.now().isoformat(),
        'validation_summary': summary,
        'system_metrics': {m[0]: m[1] for m in metrics},
        'health_status': 'HEALTHY' if summary['critical_issues'] == 0 else 'DEGRADED'
    }
    
    logger.info("=== DATA QUALITY REPORT ===")
    logger.info(f"Health Status: {report['health_status']}")
    logger.info(f"Critical Issues: {summary['critical_issues']}")
    logger.info(f"Warnings: {summary['warnings']}")
    logger.info(f"Total Issues: {summary['total_issues']}")
    
    return report


# =============================================================================
# DAG Definition
# =============================================================================

with DAG(
    dag_id='04_bim_validation',
    default_args=DEFAULT_ARGS,
    description='Comprehensive data quality validation and reporting',
    schedule_interval='*/30 * * * *',  # Every 30 minutes
    start_date=days_ago(1),
    catchup=False,
    max_active_runs=1,
    tags=['bim', 'validation', 'quality'],
) as dag:
    
    # =========================================================================
    # Task 1: Wait for Transformation
    # =========================================================================
    wait_for_transformation = ExternalTaskSensor(
        task_id='wait_for_transformation',
        external_dag_id='03_bim_transformation',
        external_task_id='complete',
        timeout=600,
        mode='reschedule',
        dag=dag
    )
    
    # =========================================================================
    # Task 2: Start
    # =========================================================================
    start = EmptyOperator(
        task_id='start',
        dag=dag
    )
    
    # =========================================================================
    # Task 3: Run Data Quality Validations
    # =========================================================================
    run_validations = PythonOperator(
        task_id='run_validations',
        python_callable=run_data_quality_checks,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 4: Check for Orphaned Records
    # =========================================================================
    check_orphans = PostgresOperator(
        task_id='check_orphans',
        postgres_conn_id='bim_postgres',
        sql="""
            -- Log orphaned records for cleanup
            INSERT INTO bronze.data_quality_issues (
                raw_id,
                issue_type,
                severity,
                issue_description,
                affected_fields
            )
            SELECT 
                NULL,
                'orphaned_bim_element',
                'warning',
                'Element references non-existent model: ' || model_id::TEXT,
                ARRAY['model_id']
            FROM bim_element e
            WHERE NOT EXISTS (
                SELECT 1 FROM bim_model m
                WHERE m.model_id = e.model_id
            )
            AND e.is_deleted = FALSE
            LIMIT 100
            ON CONFLICT DO NOTHING;
        """,
        dag=dag
    )
    
    # =========================================================================
    # Task 5: Create Quality Alerts
    # =========================================================================
    create_alerts = PythonOperator(
        task_id='create_alerts',
        python_callable=create_quality_alerts,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 6: Update Quality Metrics
    # =========================================================================
    update_metrics = PostgresOperator(
        task_id='update_metrics',
        postgres_conn_id='bim_postgres',
        sql="""
            -- Update data quality metrics table (create if needed)
            CREATE TABLE IF NOT EXISTS log_quality_metrics (
                metric_id BIGSERIAL PRIMARY KEY,
                metric_date TIMESTAMPTZ DEFAULT NOW(),
                total_projects INTEGER,
                total_elements INTEGER,
                classification_coverage_pct NUMERIC(5,2),
                mapping_coverage_pct NUMERIC(5,2),
                data_quality_score NUMERIC(5,2)
            );
            
            INSERT INTO log_quality_metrics (
                total_projects,
                total_elements,
                classification_coverage_pct,
                mapping_coverage_pct,
                data_quality_score
            )
            SELECT 
                (SELECT COUNT(*) FROM projects_active WHERE is_deleted = FALSE),
                (SELECT COUNT(*) FROM bim_element WHERE is_deleted = FALSE),
                (SELECT AVG(
                    CASE WHEN uniclass_ss IS NOT NULL THEN 100.0 ELSE 0.0 END
                ) FROM bim_element WHERE is_deleted = FALSE),
                (SELECT 
                    COUNT(*) FILTER (WHERE EXISTS (
                        SELECT 1 FROM bim_to_work_mapping bw
                        WHERE bw.element_id = e.element_id
                    ))::NUMERIC / NULLIF(COUNT(*), 0) * 100
                 FROM bim_element e WHERE is_deleted = FALSE),
                85.0  -- Placeholder quality score
            ;
        """,
        dag=dag
    )
    
    # =========================================================================
    # Task 7: Generate Quality Report
    # =========================================================================
    generate_report = PythonOperator(
        task_id='generate_report',
        python_callable=generate_quality_report,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 8: Complete
    # =========================================================================
    complete = EmptyOperator(
        task_id='complete',
        trigger_rule=TriggerRule.ALL_SUCCESS,
        dag=dag
    )
    
    # =========================================================================
    # Task Dependencies
    # =========================================================================
    wait_for_transformation >> start >> run_validations
    run_validations >> [check_orphans, create_alerts, update_metrics]
    [check_orphans, create_alerts, update_metrics] >> generate_report >> complete