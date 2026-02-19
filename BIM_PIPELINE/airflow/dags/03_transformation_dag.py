"""
=============================================================================
DAG 03: BIM Transformation Pipeline (Bronze → Silver)
=============================================================================
Purpose: Transform and validate bronze data into active/archived schemas
Frequency: Every 15 minutes
Dependencies: 01_ingestion_dag, 02_classification_dag

Flow:
1. Transform active project data
2. Transform archived project data
3. Apply business rules and enrichment
4. Validate data quality
5. Load to production schemas
=============================================================================
"""

from airflow import DAG
from airflow.operators.python import PythonOperator, BranchPythonOperator
from airflow.operators.empty import EmptyOperator
from airflow.providers.postgres.operators.postgres import PostgresOperator
from airflow.providers.postgres.hooks.postgres import PostgresHook
from airflow.sensors.external_task import ExternalTaskSensor
from airflow.utils.dates import days_ago
from airflow.utils.trigger_rule import TriggerRule

from datetime import datetime, timedelta
import logging
import json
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
    'retries': 2,
    'retry_delay': timedelta(minutes=5),
    'execution_timeout': timedelta(hours=1),
}

# =============================================================================
# Transformation Functions
# =============================================================================

def check_pending_data(**context) -> str:
    """
    Check if there's pending data to transform.
    """
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    sql = """
        SELECT 
            COUNT(*) FILTER (WHERE project_type = 'active') AS active_count,
            COUNT(*) FILTER (WHERE project_type = 'archived') AS archived_count
        FROM bronze.raw_file_content
        WHERE is_processed = FALSE
    """
    
    result = pg_hook.get_first(sql)
    active_count = result[0] or 0
    archived_count = result[1] or 0
    
    context['task_instance'].xcom_push(key='active_count', value=active_count)
    context['task_instance'].xcom_push(key='archived_count', value=archived_count)
    
    if active_count > 0 or archived_count > 0:
        return 'process_data'
    else:
        return 'no_data_to_process'


def transform_active_projects(**context):
    """
    Run silver.transform_active_projects() function.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    logger.info("Starting active projects transformation...")
    
    sql = "SELECT * FROM silver.transform_active_projects()"
    result = pg_hook.get_first(sql)
    
    transform_result = {
        'processed_count': result[0],
        'success_count': result[1],
        'failed_count': result[2]
    }
    
    logger.info(f"Active transformation complete: {transform_result}")
    context['task_instance'].xcom_push(key='active_transform_result', value=transform_result)
    
    return transform_result


def transform_archived_projects(**context):
    """
    Run silver.transform_archived_projects() function.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    logger.info("Starting archived projects transformation...")
    
    sql = "SELECT * FROM silver.transform_archived_projects()"
    result = pg_hook.get_first(sql)
    
    transform_result = {
        'processed_count': result[0],
        'success_count': result[1],
        'failed_count': result[2]
    }
    
    logger.info(f"Archived transformation complete: {transform_result}")
    context['task_instance'].xcom_push(key='archived_transform_result', value=transform_result)
    
    return transform_result


def load_active_to_production(**context):
    """
    Load validated active projects to production schema.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    logger.info("Loading active projects to production...")
    
    sql = "SELECT * FROM silver.load_to_active_schema()"
    result = pg_hook.get_first(sql)
    
    load_result = {
        'loaded_count': result[0],
        'updated_count': result[1],
        'failed_count': result[2]
    }
    
    logger.info(f"Active load complete: {load_result}")
    context['task_instance'].xcom_push(key='active_load_result', value=load_result)
    
    return load_result


def load_archived_to_production(**context):
    """
    Load validated archived projects to production schema.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    logger.info("Loading archived projects to production...")
    
    sql = "SELECT * FROM silver.load_to_archived_schema()"
    result = pg_hook.get_first(sql)
    
    load_result = {
        'loaded_count': result[0],
        'updated_count': result[1],
        'failed_count': result[2]
    }
    
    logger.info(f"Archived load complete: {load_result}")
    context['task_instance'].xcom_push(key='archived_load_result', value=load_result)
    
    return load_result


def apply_business_rules(**context):
    """
    Apply business rules and enrichment logic.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    rules_applied = 0
    
    # Rule 1: Auto-calculate project durations
    sql_duration = """
        UPDATE projects_active
        SET 
            planned_duration_days = EXTRACT(DAY FROM (planned_end_date - start_date)),
            updated_at = NOW()
        WHERE planned_duration_days IS NULL
          AND start_date IS NOT NULL
          AND planned_end_date IS NOT NULL
          AND is_deleted = FALSE
    """
    pg_hook.run(sql_duration)
    
    # Rule 2: Set default project status if missing
    sql_status = """
        UPDATE projects_active
        SET 
            status = 'ACTIVE',
            updated_at = NOW()
        WHERE status IS NULL
          AND is_deleted = FALSE
    """
    pg_hook.run(sql_status)
    
    # Rule 3: Calculate BIM model statistics
    sql_model_stats = """
        UPDATE bim_model m
        SET 
            total_elements = (
                SELECT COUNT(*) 
                FROM bim_element e 
                WHERE e.model_id = m.model_id AND e.is_deleted = FALSE
            ),
            updated_at = NOW()
        WHERE EXISTS (
            SELECT 1 FROM bim_element e 
            WHERE e.model_id = m.model_id AND e.is_deleted = FALSE
        )
    """
    pg_hook.run(sql_model_stats)
    
    # Rule 4: Auto-link BIM elements to cost items based on Uniclass
    sql_cost_link = """
        INSERT INTO bim_to_cost_mapping (
            element_id,
            cost_item_id,
            quantity,
            unit_code,
            total_cost,
            mapping_method,
            is_verified
        )
        SELECT 
            e.element_id,
            ci.cost_item_id,
            COALESCE(q.value, 1.0) AS quantity,
            COALESCE(q.unit_code, 'nr') AS unit_code,
            COALESCE(q.value, 1.0) * ci.unit_cost AS total_cost,
            'auto_uniclass_match',
            FALSE
        FROM bim_element e
        INNER JOIN cost_item ci 
            ON e.uniclass_ss = ci.uniclass_ss
            AND e.project_id IN (
                SELECT project_id FROM cost_breakdown_structure cbs
                WHERE cbs.cbs_id = ci.cbs_id
            )
        LEFT JOIN bim_quantity q 
            ON q.element_id = e.element_id 
            AND q.quantity_type = 'NetVolume'
        WHERE NOT EXISTS (
            SELECT 1 FROM bim_to_cost_mapping bcm
            WHERE bcm.element_id = e.element_id
              AND bcm.cost_item_id = ci.cost_item_id
        )
        LIMIT 10000
        ON CONFLICT DO NOTHING
    """
    pg_hook.run(sql_cost_link)
    
    logger.info("Business rules applied successfully")
    
    return {'rules_applied': 4}


def generate_transformation_report(**context):
    """
    Generate comprehensive transformation report.
    """
    logger = logging.getLogger(__name__)
    
    # Collect results from previous tasks
    active_transform = context['task_instance'].xcom_pull(
        task_ids='transform_active', 
        key='active_transform_result'
    ) or {'processed_count': 0, 'success_count': 0, 'failed_count': 0}
    
    archived_transform = context['task_instance'].xcom_pull(
        task_ids='transform_archived',
        key='archived_transform_result'
    ) or {'processed_count': 0, 'success_count': 0, 'failed_count': 0}
    
    active_load = context['task_instance'].xcom_pull(
        task_ids='load_active',
        key='active_load_result'
    ) or {'loaded_count': 0, 'updated_count': 0, 'failed_count': 0}
    
    archived_load = context['task_instance'].xcom_pull(
        task_ids='load_archived',
        key='archived_load_result'
    ) or {'loaded_count': 0, 'updated_count': 0, 'failed_count': 0}
    
    report = {
        'timestamp': datetime.now().isoformat(),
        'active_pipeline': {
            'transform': active_transform,
            'load': active_load
        },
        'archived_pipeline': {
            'transform': archived_transform,
            'load': archived_load
        },
        'totals': {
            'records_processed': (
                active_transform['processed_count'] + 
                archived_transform['processed_count']
            ),
            'records_loaded': (
                active_load['loaded_count'] + 
                archived_load['loaded_count']
            ),
            'records_updated': (
                active_load['updated_count'] + 
                archived_load['updated_count']
            ),
            'total_failures': (
                active_transform['failed_count'] + 
                archived_transform['failed_count'] +
                active_load['failed_count'] + 
                archived_load['failed_count']
            )
        }
    }
    
    logger.info("=== TRANSFORMATION REPORT ===")
    logger.info(json.dumps(report, indent=2))
    
    # Store report for monitoring
    context['task_instance'].xcom_push(key='transformation_report', value=report)
    
    return report


# =============================================================================
# DAG Definition
# =============================================================================

with DAG(
    dag_id='03_bim_transformation',
    default_args=DEFAULT_ARGS,
    description='Transform bronze data to silver layer (active/archived schemas)',
    schedule_interval='*/15 * * * *',  # Every 15 minutes
    start_date=days_ago(1),
    catchup=False,
    max_active_runs=1,
    tags=['bim', 'transformation', 'silver'],
) as dag:
    
    # =========================================================================
    # Task 1: Wait for Dependencies
    # =========================================================================
    wait_for_ingestion = ExternalTaskSensor(
        task_id='wait_for_ingestion',
        external_dag_id='01_bim_ingestion',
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
    # Task 3: Check for Pending Data
    # =========================================================================
    check_data = BranchPythonOperator(
        task_id='check_data',
        python_callable=check_pending_data,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 4: No Data Branch
    # =========================================================================
    no_data_to_process = EmptyOperator(
        task_id='no_data_to_process',
        dag=dag
    )
    
    # =========================================================================
    # Task 5: Process Data Branch
    # =========================================================================
    process_data = EmptyOperator(
        task_id='process_data',
        dag=dag
    )
    
    # =========================================================================
    # Task 6: Transform Active Projects
    # =========================================================================
    transform_active = PythonOperator(
        task_id='transform_active',
        python_callable=transform_active_projects,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 7: Transform Archived Projects
    # =========================================================================
    transform_archived = PythonOperator(
        task_id='transform_archived',
        python_callable=transform_archived_projects,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 8: Load Active to Production
    # =========================================================================
    load_active = PythonOperator(
        task_id='load_active',
        python_callable=load_active_to_production,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 9: Load Archived to Production
    # =========================================================================
    load_archived = PythonOperator(
        task_id='load_archived',
        python_callable=load_archived_to_production,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 10: Apply Business Rules
    # =========================================================================
    apply_rules = PythonOperator(
        task_id='apply_rules',
        python_callable=apply_business_rules,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 11: Update Materialized Views
    # =========================================================================
    refresh_views = PostgresOperator(
        task_id='refresh_views',
        postgres_conn_id='bim_postgres',
        sql="""
            -- Refresh any materialized views if they exist
            -- (Add your materialized views here)
            
            -- Analyze tables for query optimization
            ANALYZE projects_active;
            ANALYZE projects_archived;
            ANALYZE bim_element;
            ANALYZE arch_bim_element;
        """,
        dag=dag
    )
    
    # =========================================================================
    # Task 12: Generate Report
    # =========================================================================
    generate_report = PythonOperator(
        task_id='generate_report',
        python_callable=generate_transformation_report,
        provide_context=True,
        trigger_rule=TriggerRule.ALL_DONE,
        dag=dag
    )
    
    # =========================================================================
    # Task 13: Complete
    # =========================================================================
    complete = EmptyOperator(
        task_id='complete',
        trigger_rule=TriggerRule.NONE_FAILED_MIN_ONE_SUCCESS,
        dag=dag
    )
    
    # =========================================================================
    # Task Dependencies
    # =========================================================================
    wait_for_ingestion >> start >> check_data
    
    # No data branch
    check_data >> no_data_to_process >> complete
    
    # Process data branch
    check_data >> process_data
    process_data >> [transform_active, transform_archived]
    
    transform_active >> load_active
    transform_archived >> load_archived
    
    [load_active, load_archived] >> apply_rules >> refresh_views >> generate_report >> complete