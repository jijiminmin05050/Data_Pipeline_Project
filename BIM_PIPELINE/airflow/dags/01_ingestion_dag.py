"""
=============================================================================
DAG 01: BIM Data Ingestion Pipeline
=============================================================================
Purpose: Ingest raw BIM files into bronze layer with schema detection
Frequency: Every 5 minutes (file watcher pattern)
Dependencies: None (entry point)

Flow:
1. Scan upload directories for new files
2. Calculate file hash and check for duplicates
3. Insert into bronze.file_ingestion_log
4. Extract raw content and detect schema
5. Insert into bronze.raw_file_content
6. Log data quality issues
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
import os
import json
import hashlib
from pathlib import Path
from typing import List, Dict, Any
import logging

# =============================================================================
# DAG Configuration
# =============================================================================

DEFAULT_ARGS = {
    'owner': 'bim_pipeline',
    'depends_on_past': False,
    'email': ['alerts@yourdomain.com'],
    'email_on_failure': True,
    'email_on_retry': False,
    'retries': 3,
    'retry_delay': timedelta(minutes=2),
    'execution_timeout': timedelta(minutes=30),
}

# =============================================================================
# Helper Functions
# =============================================================================

def scan_upload_directories(**context) -> List[Dict[str, Any]]:
    """
    Scan configured upload directories for new BIM files.
    Returns list of file metadata for processing.
    """
    logger = logging.getLogger(__name__)
    
    # Get upload paths from Airflow Variables or environment
    upload_paths = [
        '/data/uploads/active',
        '/data/uploads/archived',
        '/data/uploads/raw'
    ]
    
    files_found = []
    supported_extensions = {'.ifc', '.rvt', '.nwd', '.nwc', '.json', '.xml'}
    
    for upload_path in upload_paths:
        if not os.path.exists(upload_path):
            logger.warning(f"Upload path does not exist: {upload_path}")
            continue
            
        for root, dirs, files in os.walk(upload_path):
            for file in files:
                file_path = os.path.join(root, file)
                file_ext = Path(file).suffix.lower()
                
                if file_ext not in supported_extensions:
                    continue
                
                # Get file metadata
                try:
                    stat_info = os.stat(file_path)
                    
                    files_found.append({
                        'file_path': file_path,
                        'file_name': file,
                        'file_size': stat_info.st_size,
                        'source_folder': os.path.basename(upload_path),
                        'file_ext': file_ext,
                        'modified_time': datetime.fromtimestamp(stat_info.st_mtime).isoformat()
                    })
                except Exception as e:
                    logger.error(f"Error scanning file {file_path}: {str(e)}")
    
    logger.info(f"Found {len(files_found)} files to process")
    
    # Push to XCom for downstream tasks
    context['task_instance'].xcom_push(key='files_to_process', value=files_found)
    
    return files_found


def check_for_new_files(**context) -> str:
    """
    Branch operator: check if there are files to process.
    """
    files = context['task_instance'].xcom_pull(
        task_ids='scan_directories', 
        key='files_to_process'
    )
    
    if files and len(files) > 0:
        return 'process_files'
    else:
        return 'no_files_found'


def calculate_file_hash(file_path: str) -> str:
    """
    Calculate SHA-256 hash of file content for duplicate detection.
    """
    sha256_hash = hashlib.sha256()
    
    with open(file_path, "rb") as f:
        # Read in chunks for large files
        for byte_block in iter(lambda: f.read(4096), b""):
            sha256_hash.update(byte_block)
    
    return sha256_hash.hexdigest()


def read_file_content(file_path: str, file_ext: str) -> Dict[str, Any]:
    """
    Read and parse file content based on file type.
    Returns JSONB-compatible dictionary.
    """
    logger = logging.getLogger(__name__)
    
    try:
        if file_ext == '.json':
            with open(file_path, 'r') as f:
                return json.load(f)
        
        elif file_ext == '.ifc':
            # For IFC files, extract metadata only
            # Full parsing would use ifcopenshell
            return {
                'file_type': 'IFC',
                'file_path': file_path,
                'parsed': False,
                'note': 'IFC parsing requires ifcopenshell - implement in next phase'
            }
        
        elif file_ext in ['.rvt', '.nwd', '.nwc']:
            # Revit/Navisworks files need specialized parsers
            return {
                'file_type': file_ext.upper().replace('.', ''),
                'file_path': file_path,
                'parsed': False,
                'note': 'Binary format - requires specialized parser'
            }
        
        elif file_ext == '.xml':
            import xml.etree.ElementTree as ET
            tree = ET.parse(file_path)
            root = tree.getroot()
            
            # Convert XML to dict (simplified)
            return {
                'file_type': 'XML',
                'root_tag': root.tag,
                'data': {child.tag: child.text for child in root}
            }
        
        else:
            return {
                'file_type': 'UNKNOWN',
                'file_path': file_path,
                'error': f'Unsupported file type: {file_ext}'
            }
    
    except Exception as e:
        logger.error(f"Error reading file {file_path}: {str(e)}")
        return {
            'file_type': 'ERROR',
            'file_path': file_path,
            'error': str(e)
        }


def ingest_files_to_bronze(**context):
    """
    Main ingestion function: process files and insert into bronze layer.
    """
    logger = logging.getLogger(__name__)
    pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
    
    files = context['task_instance'].xcom_pull(
        task_ids='scan_directories', 
        key='files_to_process'
    )
    
    if not files:
        logger.info("No files to process")
        return
    
    results = {
        'total': len(files),
        'success': 0,
        'failed': 0,
        'duplicates': 0,
        'errors': []
    }
    
    for file_meta in files:
        try:
            file_path = file_meta['file_path']
            
            # Calculate hash
            file_hash = calculate_file_hash(file_path)
            
            # Read file content
            file_content = read_file_content(file_path, file_meta['file_ext'])
            
            # Call PostgreSQL ingestion function
            sql = """
                SELECT * FROM bronze.ingest_file_data(
                    p_file_path := %(file_path)s,
                    p_file_name := %(file_name)s,
                    p_file_content := %(file_content)s::JSONB,
                    p_source_folder := %(source_folder)s,
                    p_file_size := %(file_size)s
                )
            """
            
            params = {
                'file_path': file_path,
                'file_name': file_meta['file_name'],
                'file_content': json.dumps(file_content),
                'source_folder': file_meta['source_folder'],
                'file_size': file_meta['file_size']
            }
            
            result = pg_hook.get_first(sql, parameters=params)
            
            if result and result[3] == 'success':
                results['success'] += 1
                logger.info(f"Successfully ingested: {file_meta['file_name']}")
            else:
                results['failed'] += 1
                logger.warning(f"Failed to ingest: {file_meta['file_name']}")
        
        except Exception as e:
            results['failed'] += 1
            error_msg = f"Error processing {file_meta['file_name']}: {str(e)}"
            results['errors'].append(error_msg)
            logger.error(error_msg)
    
    # Push results to XCom
    context['task_instance'].xcom_push(key='ingestion_results', value=results)
    
    logger.info(f"Ingestion complete: {results['success']} success, {results['failed']} failed")
    
    return results


def log_ingestion_metrics(**context):
    """
    Log ingestion metrics to monitoring/alerting system.
    """
    logger = logging.getLogger(__name__)
    results = context['task_instance'].xcom_pull(
        task_ids='ingest_to_bronze', 
        key='ingestion_results'
    )
    
    if results:
        logger.info(f"=== INGESTION METRICS ===")
        logger.info(f"Total files: {results['total']}")
        logger.info(f"Successful: {results['success']}")
        logger.info(f"Failed: {results['failed']}")
        logger.info(f"Duplicates: {results['duplicates']}")
        
        if results['errors']:
            logger.error(f"Errors encountered:")
            for error in results['errors']:
                logger.error(f"  - {error}")


# =============================================================================
# DAG Definition
# =============================================================================

with DAG(
    dag_id='01_bim_ingestion',
    default_args=DEFAULT_ARGS,
    description='Ingest BIM files into bronze layer with schema detection',
    schedule_interval='*/5 * * * *',  # Every 5 minutes
    start_date=days_ago(1),
    catchup=False,
    max_active_runs=1,
    tags=['bim', 'ingestion', 'bronze'],
) as dag:
    
    # =========================================================================
    # Task 1: Start
    # =========================================================================
    start = EmptyOperator(
        task_id='start',
        dag=dag
    )
    
    # =========================================================================
    # Task 2: Scan Upload Directories
    # =========================================================================
    scan_directories = PythonOperator(
        task_id='scan_directories',
        python_callable=scan_upload_directories,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 3: Branch - Check for New Files
    # =========================================================================
    check_files = BranchPythonOperator(
        task_id='check_files',
        python_callable=check_for_new_files,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 4: No Files Found (skip branch)
    # =========================================================================
    no_files_found = EmptyOperator(
        task_id='no_files_found',
        dag=dag
    )
    
    # =========================================================================
    # Task 5: Process Files - Ingest to Bronze
    # =========================================================================
    process_files = EmptyOperator(
        task_id='process_files',
        dag=dag
    )
    
    ingest_to_bronze = PythonOperator(
        task_id='ingest_to_bronze',
        python_callable=ingest_files_to_bronze,
        provide_context=True,
        dag=dag
    )
    
    # =========================================================================
    # Task 6: Detect Data Quality Issues
    # =========================================================================
    detect_quality_issues = PostgresOperator(
        task_id='detect_quality_issues',
        postgres_conn_id='bim_postgres',
        sql="""
            -- Detect missing required fields
            INSERT INTO bronze.data_quality_issues (
                raw_id,
                ingestion_id,
                issue_type,
                severity,
                issue_description,
                affected_fields
            )
            SELECT 
                r.raw_id,
                r.ingestion_id,
                'missing_required_field',
                'critical',
                'Missing required field: ' || field_name,
                ARRAY[field_name]
            FROM bronze.raw_file_content r
            CROSS JOIN LATERAL (
                SELECT unnest(ARRAY['project_code', 'project_name']) AS field_name
            ) required_fields
            WHERE NOT (r.raw_payload ? field_name)
              AND r.is_processed = FALSE
            ON CONFLICT DO NOTHING;
            
            -- Detect invalid date ranges
            INSERT INTO bronze.data_quality_issues (
                raw_id,
                ingestion_id,
                issue_type,
                severity,
                issue_description,
                affected_fields
            )
            SELECT 
                r.raw_id,
                r.ingestion_id,
                'invalid_date_range',
                'warning',
                'End date before start date',
                ARRAY['start_date', 'end_date']
            FROM bronze.raw_file_content r
            WHERE (r.raw_payload->>'end_date')::DATE < (r.raw_payload->>'start_date')::DATE
              AND r.is_processed = FALSE
            ON CONFLICT DO NOTHING;
        """,
        dag=dag
    )
    
    # =========================================================================
    # Task 7: Log Metrics
    # =========================================================================
    log_metrics = PythonOperator(
        task_id='log_metrics',
        python_callable=log_ingestion_metrics,
        provide_context=True,
        trigger_rule=TriggerRule.ALL_DONE,
        dag=dag
    )
    
    # =========================================================================
    # Task 8: Complete
    # =========================================================================
    complete = EmptyOperator(
        task_id='complete',
        trigger_rule=TriggerRule.NONE_FAILED_MIN_ONE_SUCCESS,
        dag=dag
    )
    
    # =========================================================================
    # Task Dependencies
    # =========================================================================
    start >> scan_directories >> check_files
    
    check_files >> no_files_found >> complete
    check_files >> process_files >> ingest_to_bronze >> detect_quality_issues >> log_metrics >> complete
