# BIM Project Data Pipeline for Azure Postgres

## Overview

This is a comprehensive, automated ETL (Extract, Transform, Load) data pipeline designed to ingest BIM (Building Information Modeling) project data from uploaded folders and store them in Azure PostgreSQL. The pipeline automatically handles both **active** and **archived** projects with different schemas, providing robust data quality, transformation, and reporting capabilities.

## Architecture

The pipeline follows the **Medallion Architecture** (Bronze → Silver → Gold):

```
┌─────────────────────────────────────────────────────────────────┐
│                     DATA SOURCES                                 │
│  (Uploaded Folders: IFC files, JSON, Excel, etc.)               │
└────────────────────────┬────────────────────────────────────────┘
                         │
                         ▼
┌─────────────────────────────────────────────────────────────────┐
│  BRONZE LAYER - Raw Landing Zone                                │
│  • Ingests all files without validation                         │
│  • Auto-detects project type (active/archived)                  │
│  • Stores raw JSON payloads                                     │
│  • Tracks data quality issues                                   │
└────────────────────────┬────────────────────────────────────────┘
                         │
                         ▼
┌─────────────────────────────────────────────────────────────────┐
│  SILVER LAYER - Transformation & Validation                     │
│  ┌──────────────────────┬─────────────────────────────────────┐│
│  │  Active Transform    │  Archived Transform                 ││
│  │  • Validates data    │  • Validates data                   ││
│  │  • Maps to active    │  • Maps to archived                 ││
│  │    schema            │    schema                           ││
│  │  • Enriches with     │  • Preserves history                ││
│  │    tracking data     │  • Completion metrics               ││
│  └──────────────────────┴─────────────────────────────────────┘│
│                                                                  │
│  Lifecycle Transition:                                          │
│  • Moves projects from active → archived                       │
│  • Triggered by rules or manual                                │
└────────────────────────┬────────────────────────────────────────┘
                         │
                         ▼
┌─────────────────────────────────────────────────────────────────┐
│  GOLD LAYER - Business Intelligence & Reporting                 │
│  • Pre-computed aggregations                                    │
│  • KPI dashboards                                               │
│  • Historical analytics                                         │
│  • ML training datasets                                         │
└─────────────────────────────────────────────────────────────────┘
```

## Key Features

### 🔄 **Automated Schema Detection**
- Automatically detects whether uploaded data belongs to active or archived projects
- Uses configurable detection rules based on:
  - Field presence (e.g., `archived_date`, `archived_by`)
  - Field values (e.g., `status = 'COMPLETED'`)
  - Folder path patterns (e.g., `/archived/*`, `/completed/*`)
  - Date-based rules (e.g., completion date > 90 days ago)

### ✅ **Data Quality & Validation**
- Comprehensive validation at each layer
- Data completeness scoring (0-100%)
- Automatic error logging and tracking
- Data quality issue resolution tracking

### 🔀 **Lifecycle Management**
- Automatic transition of projects from active to archived
- Rule-based archival triggers
- Complete data migration with audit trails
- Soft-delete with rollback capability

### 📊 **Rich Reporting Layer**
- Active project health dashboards
- Historical performance analytics
- Cost and schedule performance indices
- ML-ready training datasets
- Executive KPI views

### 📝 **Comprehensive Logging**
- Pipeline execution tracking
- Step-by-step logging
- Performance metrics
- Error tracking with resolution
- Audit trails for compliance

## Directory Structure

```
sql/
├── bronze/
│   └── 00_raw_landing.sql              # Raw data ingestion
├── silver/
│   ├── 01_transform_active.sql         # Active project transformation
│   ├── 02_transform_archived.sql       # Archived project transformation
│   └── 03_lifecycle_transition.sql     # Active → Archived migration
├── gold/
│   ├── 01_active_reporting.sql         # Active project analytics
│   └── 02_archived_reporting.sql       # Historical analytics
└── logging/
    └── 00_logging_infrastructure.sql   # Logging & monitoring
```

## Installation & Setup

### Prerequisites
- Azure PostgreSQL (Flexible Server recommended)
- PostgreSQL 14 or higher
- Extensions: `uuid-ossp`, `postgis`

### Step 1: Install Extensions
```sql
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS postgis;
```

### Step 2: Run Scripts in Order
Execute the SQL scripts in the following order:

```bash
# 1. Create your base schemas (active and archived)
psql -f 01_schema_active.sql
psql -f 02_schema_archived.sql

# 2. Set up the data pipeline layers
psql -f bronze/00_raw_landing.sql
psql -f silver/01_transform_active.sql
psql -f silver/02_transform_archived.sql
psql -f silver/03_lifecycle_transition.sql

# 3. Set up reporting
psql -f gold/01_active_reporting.sql
psql -f gold/02_archived_reporting.sql

# 4. Set up logging
psql -f logging/00_logging_infrastructure.sql
```

## Usage

### 1. Ingest Data from Uploaded Files

```sql
-- Ingest a single JSON file
SELECT * FROM bronze.ingest_file_data(
    p_file_path := '/uploads/2024/project_data.json',
    p_file_name := 'project_data.json',
    p_file_content := '{"project_code": "P001", "project_name": "Tower Building", ...}'::JSONB,
    p_source_folder := '/uploads/active_projects/',
    p_file_size := 45678
);
-- Returns: ingestion_id, raw_id, detected_type (active/archived), status
```

### 2. Run the Complete Pipeline

```sql
-- Run the automated pipeline
SELECT * FROM logging.run_complete_pipeline();

-- Returns comprehensive status:
{
  "execution_id": 1,
  "status": "completed",
  "total_records": 50,
  "total_success": 48,
  "total_failed": 2,
  "active_pipeline": {
    "processed": 30,
    "success": 29,
    "failed": 1
  },
  "archived_pipeline": {
    "processed": 20,
    "success": 19,
    "failed": 1
  }
}
```

### 3. Run Individual Pipeline Components

```sql
-- Transform only active projects
SELECT * FROM silver.transform_active_projects();

-- Load validated data to active schema
SELECT * FROM silver.load_to_active_schema();

-- Transform only archived projects
SELECT * FROM silver.transform_archived_projects();

-- Load to archived schema
SELECT * FROM silver.load_to_archived_schema();
```

### 4. Transition Projects to Archived

```sql
-- Check if a project is eligible for archival
SELECT * FROM silver.is_eligible_for_archival('550e8400-e29b-41d4-a716-446655440000');

-- Manually transition a specific project
SELECT * FROM silver.transition_to_archived(
    p_project_id := '550e8400-e29b-41d4-a716-446655440000',
    p_initiated_by := 'john.doe@company.com',
    p_force := FALSE
);

-- Batch transition all eligible projects (dry run)
SELECT * FROM silver.batch_transition_eligible_projects(
    p_initiated_by := 'system',
    p_dry_run := TRUE
);
```

### 5. Query Reporting Views

```sql
-- Active project portfolio overview
SELECT * FROM gold.active_portfolio_summary;

-- Project health dashboard
SELECT * FROM gold.active_project_health
WHERE schedule_status = 'AT_RISK'
ORDER BY days_overdue DESC;

-- Executive KPI dashboard
SELECT * FROM gold.active_executive_kpis
WHERE budget_risk = 'RED' OR schedule_risk = 'RED';

-- Historical trends
SELECT * FROM gold.archived_trends_by_year
ORDER BY completion_year DESC;


-- Activity duration benchmarks for ML
SELECT * FROM gold.archived_activity_benchmarks
WHERE trade = 'Concrete Works'
ORDER BY activity_count DESC;
```

### 6. Monitor Pipeline Health

```sql
-- Check pipeline execution status
SELECT * FROM logging.pipeline_health_summary;

-- View recent errors
SELECT * FROM logging.recent_errors
ORDER BY error_timestamp DESC
LIMIT 10;

-- View specific execution details
SELECT * FROM logging.pipeline_execution_log
WHERE execution_id = 1;

-- View step-by-step execution
SELECT * FROM logging.pipeline_step_log
WHERE execution_id = 1
ORDER BY step_order;
```

## Automatic Schema Detection Rules

The system automatically detects project types using these rules (in priority order):

| Rule | Type | Criteria | Target Schema |
|------|------|----------|---------------|
| archived_date_field | field_presence | Has `archived_date` AND `archived_by` | archived |
| completion_indicators | field_presence | Has `actual_end_date` AND `final_status` | archived |
| archived_status_value | field_value | `status` IN ('COMPLETED', 'ARCHIVED', 'CLOSED') | archived |
| archived_folder_pattern | pattern_match | Path contains `/archived/`, `/completed/`, `/closed/` | archived |
| active_status_value | field_value | `status` IN ('TENDER', 'DESIGN', 'CONSTRUCTION') | active |

You can add custom detection rules:

```sql
INSERT INTO bronze.schema_detection_rules (rule_name, rule_type, detection_pattern, target_schema, priority)
VALUES (
    'custom_archive_rule',
    'field_value',
    '{"field": "project_phase", "values": ["HANDOVER", "WARRANTY"]}'::JSONB,
    'archived',
    18
);
```

## Data Quality Monitoring

### View Data Quality Issues

```sql
-- Recent data quality issues
SELECT * FROM bronze.data_quality_issues
WHERE detected_at >= NOW() - INTERVAL '7 days'
AND resolved = FALSE
ORDER BY severity DESC, detected_at DESC;

-- Data quality summary
SELECT 
    issue_type,
    severity,
    COUNT(*) AS issue_count,
    COUNT(*) FILTER (WHERE resolved = TRUE) AS resolved_count
FROM bronze.data_quality_issues
WHERE detected_at >= NOW() - INTERVAL '30 days'
GROUP BY issue_type, severity
ORDER BY issue_count DESC;
```

### Monitor Ingestion Statistics

```sql
-- Recent ingestion statistics
SELECT * FROM bronze.ingestion_stats
ORDER BY hour DESC
LIMIT 24;

-- Project type distribution
SELECT * FROM bronze.project_type_distribution;
```

## Performance Optimization

### Indexes
All critical tables have optimized indexes:
- Bronze: Ingestion status, project type, JSONB payload (GIN)
- Silver: Validation status, processing status
- Gold: Materialized views can be added for large datasets
- Logging: Execution status, timestamps, error levels

### Batch Processing
The pipeline processes data in batches:
- Bronze → Silver: 100 records per batch
- Configurable batch sizes in transformation functions

### Cleanup & Maintenance

```sql
-- Clean up old logs (keeps last 90 days by default)
SELECT * FROM logging.cleanup_old_logs(90);

-- Vacuum and analyze after large ingestions
VACUUM ANALYZE bronze.raw_project_data;
VACUUM ANALYZE silver.active_projects_staging;
VACUUM ANALYZE logging.pipeline_execution_log;
```

## Customization

### Adding Custom Validation Rules

```sql
-- Add to silver.active_transform_rules
INSERT INTO silver.active_transform_rules (
    source_schema_version, source_field_path, target_field,
    target_table, validation_rule, is_required
)
VALUES (
    'v1.0', '$.custom_field', 'custom_field',
    'active.projects', 'LENGTH(value) > 0', TRUE
);
```

### Adding Custom Lifecycle Rules

```sql
-- Add custom transition rule
INSERT INTO silver.transition_rules (rule_name, rule_type, rule_condition, priority)
VALUES (
    'inactivity_180_days',
    'inactivity',
    '{"days_threshold": 180, "field": "updated_at"}'::JSONB,
    40
);
```

## Troubleshooting

### Common Issues

1. **Files not being ingested**
   - Check `bronze.file_ingestion_log` for status and errors
   - Verify file hash isn't duplicate
   - Check JSONB format validity

2. **Validation failures**
   - Review `bronze.data_quality_issues` table
   - Check `silver.active_projects_staging` validation_errors column
   - Ensure required fields are present in source data

3. **Transformation errors**
   - Check `logging.error_log` for detailed error messages
   - Review `bronze.raw_project_data` processing_errors column
   - Verify schema compatibility

4. **Performance issues**
   - Review `logging.performance_metrics` table
   - Check for missing indexes
   - Consider increasing batch sizes
   - Run VACUUM ANALYZE on large tables

### Debug Queries

```sql
-- Find failed ingestions
SELECT * FROM bronze.file_ingestion_log
WHERE ingestion_status = 'failed'
ORDER BY upload_timestamp DESC;

-- Find validation failures
SELECT 
    staging_id,
    project_code,
    validation_errors
FROM silver.active_projects_staging
WHERE validation_status = 'failed';

-- View pipeline errors
SELECT 
    p.pipeline_name,
    s.step_name,
    e.error_message
FROM logging.error_log e
JOIN logging.pipeline_step_log s ON s.step_id = e.step_id
JOIN logging.pipeline_execution_log p ON p.execution_id = e.execution_id
WHERE e.error_timestamp >= NOW() - INTERVAL '24 hours'
ORDER BY e.error_timestamp DESC;
```

## Best Practices

1. **Regular Monitoring**
   - Check `logging.pipeline_health_summary` daily
   - Review `logging.recent_errors` before each pipeline run
   - Monitor data quality metrics weekly

2. **Data Quality**
   - Set up alerts for critical data quality issues
   - Regularly review and resolve data quality issues
   - Update validation rules based on common errors

3. **Performance**
   - Run cleanup functions monthly
   - Monitor execution times and set up alerts for slow pipelines
   - Archive old logs to keep performance optimal

4. **Security**
   - Use dedicated service accounts for automated pipeline runs
   - Log all manual transitions with user attribution
   - Regularly review audit trails

## Support & Maintenance

### Scheduled Maintenance Tasks

```sql
-- Weekly: Check pipeline health
SELECT * FROM logging.pipeline_health_summary;

-- Monthly: Clean old logs
SELECT * FROM logging.cleanup_old_logs(90);

-- Monthly: Vacuum analyze
VACUUM ANALYZE;

-- Quarterly: Review and update detection rules
SELECT * FROM bronze.schema_detection_rules
WHERE is_active = TRUE
ORDER BY priority;
```

## License

This data pipeline is designed specifically for BIM project management in Azure PostgreSQL environments.

## Version

**Version:** 1.0  
**Last Updated:** 2026-02-09  
**Compatible with:** PostgreSQL 14+, Azure PostgreSQL Flexible Server

---

## Quick Start Checklist

- [ ] Install PostgreSQL extensions (`uuid-ossp`, `postgis`)
- [ ] Run base schema scripts (`01_schema_active.sql`, `02_schema_archived.sql`)
- [ ] Run Bronze layer script (`bronze/00_raw_landing.sql`)
- [ ] Run Silver layer scripts (3 files in `silver/`)
- [ ] Run Gold layer scripts (2 files in `gold/`)
- [ ] Run Logging infrastructure (`logging/00_logging_infrastructure.sql`)
- [ ] Test with sample data ingestion
- [ ] Run complete pipeline test
- [ ] Set up monitoring dashboards
- [ ] Schedule automated pipeline runs

For questions or issues, refer to the troubleshooting section or review the comprehensive inline SQL comments in each script.