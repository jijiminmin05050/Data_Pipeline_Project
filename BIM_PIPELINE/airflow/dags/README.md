# BIM Data Pipeline - Airflow DAGs

## Overview

This directory contains the complete Airflow DAG pipeline for the BIM (Building Information Modeling) data processing system. The pipeline processes BIM data through Bronze → Silver → Gold layers with comprehensive error handling, validation, and lifecycle management.

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                     AIRFLOW DAG PIPELINE                     │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│  01_ingestion_dag          ──────┐                          │
│  (Every 5 min)                    │                          │
│  • Scan upload directories        ├──> 02_classification_dag│
│  • Calculate hashes                │    (Every 10 min)       │
│  • Detect schema                   │    • Apply Uniclass     │
│  • Insert to bronze                │    • Map to activities  │
│                                    │    • Validate coverage  │
│                                    │                         │
│                                    ├──> 03_transformation_dag│
│                                    │    (Every 15 min)       │
│                                    │    • Bronze → Silver    │
│                                    │    • Validate & enrich  │
│                                    │    • Load to production │
│                                    │                         │
│                                    ├──> 04_validation_dag    │
│                                    │    (Every 30 min)       │
│                                    │    • Data quality checks│
│                                    │    • Integrity validation│
│                                    │    • Generate reports   │
│                                    │                         │
│  05_lifecycle_transition_dag       │                         │
│  (Daily 2 AM)                      │                         │
│  • Archive completed projects      │                         │
│  • Reactivate projects             │                         │
│  • Lifecycle management            │                         │
│                                    │                         │
│  99_error_recovery_dag             │                         │
│  (Every hour)                      │                         │
│  • Retry failed ingestions         │                         │
│  • Auto-fix transformations        │                         │
│  • Quarantine management          │◄────────────────────────┘
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

## DAG Descriptions

### 01_ingestion_dag.py
**Purpose**: Ingest raw BIM files into bronze layer
**Schedule**: Every 5 minutes
**Key Features**:
- Scans upload directories for new files
- Calculates SHA-256 hashes for deduplication
- Detects project type (active/archived)
- Handles IFC, Revit, Navisworks, JSON, XML formats
- Logs data quality issues

**Dependencies**: None (entry point)

### 02_classification_dag.py
**Purpose**: Apply Uniclass classifications to BIM elements
**Schedule**: Every 10 minutes
**Key Features**:
- IFC type to Uniclass mapping
- Property-based classification
- Name-based classification with confidence scores
- BIM-to-Activity mapping using rules
- Classification coverage validation

**Dependencies**: 01_ingestion_dag

### 03_transformation_dag.py
**Purpose**: Transform bronze data to silver layer
**Schedule**: Every 15 minutes
**Key Features**:
- Parallel processing of active/archived projects
- Business rule application
- Auto-linking BIM to cost items
- Materialized view refresh
- Comprehensive reporting

**Dependencies**: 01_ingestion_dag, 02_classification_dag

### 04_validation_dag.py
**Purpose**: Comprehensive data quality validation
**Schedule**: Every 30 minutes
**Key Features**:
- Project completeness validation
- Date logic validation
- BIM element integrity checks
- Mapping relationship validation
- Referential integrity checks
- Alert generation for critical issues

**Dependencies**: 03_transformation_dag

### 05_lifecycle_transition_dag.py
**Purpose**: Manage project lifecycle (Active ↔ Archived)
**Schedule**: Daily at 2 AM
**Key Features**:
- Auto-archive completed projects
- Validation before archival
- Reactivation workflow
- Integrity verification
- Cleanup old transitions

**Dependencies**: None (independent)

### 99_error_recovery_dag.py
**Purpose**: Automated error recovery and retry
**Schedule**: Every hour
**Key Features**:
- Retry failed ingestions (max 3 attempts)
- Auto-fix common transformation errors
- Recover stuck processes
- Quarantine management
- Persistent failure alerts

**Dependencies**: None (recovery for all DAGs)

## Setup Instructions

### 1. Prerequisites

```bash
# Install Airflow with PostgreSQL support
pip install apache-airflow[postgres]==2.7.0
pip install apache-airflow-providers-postgres==5.7.1

# Install additional dependencies
pip install psycopg2-binary
```

### 2. Database Configuration

Create Airflow connection to your BIM PostgreSQL database:

```bash
# Using Airflow CLI
airflow connections add 'bim_postgres' \
    --conn-type 'postgres' \
    --conn-host 'your-db-host.postgres.database.azure.com' \
    --conn-schema 'bim_database' \
    --conn-login 'bim_pipeline_service' \
    --conn-password 'YOUR_PASSWORD' \
    --conn-port '5432'
```

Or via Airflow UI:
1. Navigate to Admin → Connections
2. Click "+" to add new connection
3. Set Connection Id: `bim_postgres`
4. Set Connection Type: `Postgres`
5. Fill in host, database, user, password

### 3. Deploy DAGs

```bash
# Copy DAG files to Airflow DAGs folder
cp *.py $AIRFLOW_HOME/dags/

# Verify DAGs are loaded
airflow dags list
```

### 4. Configure File Upload Paths

Update upload paths in `01_ingestion_dag.py`:

```python
upload_paths = [
    '/data/uploads/active',      # Active project uploads
    '/data/uploads/archived',    # Archived project uploads
    '/data/uploads/raw'          # Raw file uploads
]
```

Create these directories and ensure Airflow has read permissions:

```bash
mkdir -p /data/uploads/{active,archived,raw}
chmod 755 /data/uploads/{active,archived,raw}
```

### 5. Email Alerts Configuration

Update email settings in each DAG's `DEFAULT_ARGS`:

```python
DEFAULT_ARGS = {
    'email': ['your-team@company.com'],
    'email_on_failure': True,
    'email_on_retry': False,
}
```

Configure SMTP in `airflow.cfg`:

```ini
[smtp]
smtp_host = smtp.gmail.com
smtp_starttls = True
smtp_ssl = False
smtp_user = your-email@gmail.com
smtp_password = your-app-password
smtp_port = 587
smtp_mail_from = airflow@yourcompany.com
```

## Usage

### Starting DAGs

```bash
# Enable all DAGs
airflow dags unpause 01_bim_ingestion
airflow dags unpause 02_bim_classification
airflow dags unpause 03_bim_transformation
airflow dags unpause 04_bim_validation
airflow dags unpause 05_bim_lifecycle_transition
airflow dags unpause 99_bim_error_recovery

# Trigger manual run
airflow dags trigger 01_bim_ingestion
```

### Monitoring

```bash
# View DAG status
airflow dags list

# View task instances
airflow tasks list 01_bim_ingestion

# Check logs
airflow tasks logs 01_bim_ingestion scan_directories 2024-01-01
```

### Testing

```bash
# Test individual tasks
airflow tasks test 01_bim_ingestion scan_directories 2024-01-01

# Test entire DAG
airflow dags test 01_bim_ingestion 2024-01-01
```

## File Upload Process

1. **Place files** in upload directories:
   ```bash
   cp project_data.json /data/uploads/active/
   ```

2. **Ingestion DAG** picks up file within 5 minutes

3. **Monitor progress** in Airflow UI or via SQL:
   ```sql
   SELECT * FROM bronze.file_ingestion_log 
   ORDER BY upload_time DESC LIMIT 10;
   ```

## Data Flow

```
Upload Directory
    ↓
Bronze Layer (file_ingestion_log, raw_file_content)
    ↓
Classification (Uniclass mapping)
    ↓
Silver Layer (staging tables)
    ↓
Validation
    ↓
Production Schema (projects_active, projects_archived)
    ↓
Gold Layer (reporting views)
```

## Error Handling

### Automatic Recovery
- Failed ingestions: Retried up to 3 times
- Stuck processes: Auto-recovered after 1 hour
- Transformation errors: Auto-fix attempted
- Persistent failures: Quarantined + alert

### Manual Intervention Required
Check `log_alerts` table for critical issues:

```sql
SELECT * FROM log_alerts 
WHERE alert_status = 'ACTIVE' 
ORDER BY created_at DESC;
```

### Quarantine Management
View quarantined files:

```sql
SELECT * FROM bronze.file_ingestion_log 
WHERE ingestion_status = 'quarantined';
```

## Performance Tuning

### Batch Sizes
Adjust in each DAG's processing functions:

```python
# 01_ingestion_dag.py
LIMIT 100  # Files per run

# 02_classification_dag.py
LIMIT 1000  # Elements per run

# 03_transformation_dag.py
LIMIT 100  # Records per batch
```

### Parallelism
Configure in `airflow.cfg`:

```ini
[core]
parallelism = 32
dag_concurrency = 16
max_active_runs_per_dag = 1
```

## Monitoring Metrics

### Key Metrics to Monitor

1. **Ingestion Rate**
   ```sql
   SELECT COUNT(*) FROM bronze.file_ingestion_log 
   WHERE upload_time > CURRENT_TIMESTAMP - INTERVAL '1 hour';
   ```

2. **Classification Coverage**
   ```sql
   SELECT 
       COUNT(*) FILTER (WHERE uniclass_ss IS NOT NULL)::FLOAT / COUNT(*) * 100 
   FROM bim_element;
   ```

3. **Error Rate**
   ```sql
   SELECT COUNT(*) FROM log_error_recovery 
   WHERE attempted_at > CURRENT_TIMESTAMP - INTERVAL '24 hours';
   ```

4. **Active Alerts**
   ```sql
   SELECT alert_severity, COUNT(*) 
   FROM log_alerts 
   WHERE alert_status = 'ACTIVE' 
   GROUP BY alert_severity;
   ```

## Troubleshooting

### DAG Not Running
```bash
# Check scheduler status
airflow scheduler --help

# Verify DAG is unpaused
airflow dags list | grep bim

# Check for syntax errors
python $AIRFLOW_HOME/dags/01_ingestion_dag.py
```

### Database Connection Issues
```bash
# Test connection
airflow connections test bim_postgres

# Check PostgreSQL accessibility
psql -h your-host -U bim_pipeline_service -d bim_database
```

### High Memory Usage
- Reduce batch sizes in DAGs
- Increase Airflow worker resources
- Enable connection pooling in PostgreSQL

## Maintenance

### Daily
- Monitor active alerts
- Review error recovery logs
- Check disk space for file uploads

### Weekly
- Review quarantined files
- Analyze performance metrics
- Update classification rules if needed

### Monthly
- Archive old logs
- Review and optimize slow queries
- Update documentation

## Support

For issues or questions:
1. Check Airflow logs: `$AIRFLOW_HOME/logs/`
2. Review database alerts: `SELECT * FROM log_alerts WHERE alert_status = 'ACTIVE'`
3. Contact BIM pipeline team

## Version History

- v1.0.0 (2024-01-01): Initial release with 6 DAGs
  - Ingestion, Classification, Transformation
  - Validation, Lifecycle, Error Recovery