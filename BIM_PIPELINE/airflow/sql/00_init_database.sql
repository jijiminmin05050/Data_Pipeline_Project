-- =============================================================
-- sql/00_init_database.sql
-- Master Initialization Script
-- Purpose: Initialize complete BIM pipeline database in correct order
-- =============================================================

-- This script should be run on a fresh Azure PostgreSQL database
-- Run as: psql -h <host> -U <user> -d <database> -f 00_init_database.sql

\set ON_ERROR_STOP on
\timing on

-- ============================================================
-- SETUP: Extensions and Configuration
-- ============================================================

\echo ''
\echo '=========================================='
\echo 'BIM PIPELINE DATABASE INITIALIZATION'
\echo '=========================================='
\echo ''

\echo 'Step 1: Installing PostgreSQL extensions...'

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pg_trgm;  -- For fuzzy text matching
CREATE EXTENSION IF NOT EXISTS btree_gin; -- For advanced indexing

\echo '✓ Extensions installed'

-- Set timezone
SET timezone = 'UTC';

-- ============================================================
-- STEP 1: Create Schemas (Organization)
-- ============================================================

\echo ''
\echo 'Step 2: Creating database schemas...'

CREATE SCHEMA IF NOT EXISTS bronze;    -- Raw landing zone
CREATE SCHEMA IF NOT EXISTS silver;    -- Transformed/curated data
CREATE SCHEMA IF NOT EXISTS gold;      -- Business intelligence views
CREATE SCHEMA IF NOT EXISTS logging;   -- Audit and monitoring

\echo '✓ Schemas created'

-- ============================================================
-- STEP 2: Create Base Types and Enums
-- ============================================================

\echo ''
\echo 'Step 3: Creating custom types and enums...'

-- Unit dimension enum (used in both active and archived schemas)
DO $$ BEGIN
    CREATE TYPE unit_dimension AS ENUM(
        'LENGTH','b','h','AREA','CROSSSECTIONAREA','OUTERSURFACEAREA',
        'GROSSVOLUME','VOLUME','NETVOLUME','MASS','TIME','COUNT','RATIO'
    );
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

\echo '✓ Custom types created'

-- ============================================================
-- STEP 3: Create Active Project Schema
-- ============================================================

\echo ''
\echo 'Step 4: Creating ACTIVE project schema...'
\echo 'This may take a few minutes...'

\i 01_schema_active.sql

\echo '✓ Active schema created'

-- ============================================================
-- STEP 4: Create Archived Project Schema
-- ============================================================

\echo ''
\echo 'Step 5: Creating ARCHIVED project schema...'
\echo 'This may take a few minutes...'

\i 02_schema_archived.sql

\echo '✓ Archived schema created'

-- ============================================================
-- STEP 5: Create Bronze Layer (Landing Zone)
-- ============================================================

\echo ''
\echo 'Step 6: Creating BRONZE layer (landing zone)...'

\i bronze/00_raw_landing.sql

\echo '✓ Bronze layer created'

-- ============================================================
-- STEP 6: Create Silver Layer (Transformation Logic)
-- ============================================================

\echo ''
\echo 'Step 7: Creating SILVER layer (transformation functions)...'

\i silver/01_transform_active.sql
\i silver/02_transform_archived.sql
\i silver/03_lifecycle_transition.sql

\echo '✓ Silver layer created'

-- ============================================================
-- STEP 7: Create Gold Layer (Reporting Views)
-- ============================================================

\echo ''
\echo 'Step 8: Creating GOLD layer (reporting views)...'

\i gold/01_active_reporting.sql
\i gold/02_archived_reporting.sql

\echo '✓ Gold layer created'

-- ============================================================
-- STEP 8: Create Logging Infrastructure
-- ============================================================

\echo ''
\echo 'Step 9: Creating LOGGING infrastructure...'

\i logging/00_logging_infrastructure.sql

\echo '✓ Logging infrastructure created'

-- ============================================================
-- STEP 9: Create Utility Functions
-- ============================================================

\echo ''
\echo 'Step 10: Creating utility functions...'

-- Function to get database statistics
CREATE OR REPLACE FUNCTION get_database_stats()
RETURNS TABLE (
    stat_name VARCHAR,
    stat_value TEXT
) AS $$
BEGIN
    RETURN QUERY
    SELECT 'Total Projects (Active)'::VARCHAR, COUNT(*)::TEXT 
    FROM projects_active WHERE is_deleted = FALSE
    
    UNION ALL
    SELECT 'Total Projects (Archived)'::VARCHAR, COUNT(*)::TEXT 
    FROM projects_archived
    
    UNION ALL
    SELECT 'Total BIM Elements (Active)'::VARCHAR, COUNT(*)::TEXT 
    FROM bim_element WHERE is_deleted = FALSE
    
    UNION ALL
    SELECT 'Total BIM Elements (Archived)'::VARCHAR, COUNT(*)::TEXT 
    FROM arch_bim_element
    
    UNION ALL
    SELECT 'Bronze Files Pending'::VARCHAR, COUNT(*)::TEXT 
    FROM bronze_raw_project WHERE processing_status = 'PENDING'
    
    UNION ALL
    SELECT 'Bronze Files Failed'::VARCHAR, COUNT(*)::TEXT 
    FROM bronze_raw_project WHERE processing_status IN ('FAILED', 'QUARANTINED')
    
    UNION ALL
    SELECT 'Database Size'::VARCHAR, pg_size_pretty(pg_database_size(current_database()))::TEXT;
END;
$$ LANGUAGE plpgsql;

-- Function to health check
CREATE OR REPLACE FUNCTION health_check()
RETURNS TABLE (
    component VARCHAR,
    status VARCHAR,
    details TEXT
) AS $$
BEGIN
    -- Check active projects
    RETURN QUERY
    SELECT 
        'Active Projects'::VARCHAR,
        CASE WHEN COUNT(*) > 0 THEN 'OK' ELSE 'EMPTY' END::VARCHAR,
        COUNT(*)::TEXT || ' projects'
    FROM projects_active WHERE is_deleted = FALSE;
    
    -- Check bronze queue
    RETURN QUERY
    SELECT 
        'Bronze Queue'::VARCHAR,
        CASE 
            WHEN COUNT(*) FILTER (WHERE processing_status = 'PENDING') = 0 THEN 'OK'
            WHEN COUNT(*) FILTER (WHERE processing_status = 'PENDING') < 10 THEN 'NORMAL'
            ELSE 'BACKLOG'
        END::VARCHAR,
        COUNT(*) FILTER (WHERE processing_status = 'PENDING')::TEXT || ' pending files'
    FROM bronze_raw_project;
    
    -- Check recent errors
    RETURN QUERY
    SELECT 
        'Recent Errors'::VARCHAR,
        CASE 
            WHEN COUNT(*) = 0 THEN 'OK'
            WHEN COUNT(*) < 5 THEN 'WARNING'
            ELSE 'CRITICAL'
        END::VARCHAR,
        COUNT(*)::TEXT || ' errors in last 24h'
    FROM log_file_processing
    WHERE stage_status = 'FAILED'
      AND started_at > CURRENT_TIMESTAMP - INTERVAL '24 hours';
    
    -- Check active alerts
    RETURN QUERY
    SELECT 
        'Active Alerts'::VARCHAR,
        CASE 
            WHEN COUNT(*) = 0 THEN 'OK'
            WHEN COUNT(*) FILTER (WHERE alert_severity = 'CRITICAL') > 0 THEN 'CRITICAL'
            WHEN COUNT(*) < 5 THEN 'WARNING'
            ELSE 'ATTENTION_REQUIRED'
        END::VARCHAR,
        COUNT(*)::TEXT || ' active alerts'
    FROM log_alerts
    WHERE alert_status = 'ACTIVE';
END;
$$ LANGUAGE plpgsql;

\echo '✓ Utility functions created'

-- ============================================================
-- STEP 10: Set Permissions (adjust as needed)
-- ============================================================

\echo ''
\echo 'Step 11: Setting up permissions...'

-- Create roles (modify for your environment)
DO $$ 
BEGIN
    -- Pipeline service account (read/write to all)
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'bim_pipeline_service') THEN
        CREATE ROLE bim_pipeline_service WITH LOGIN PASSWORD 'CHANGE_ME_IN_PRODUCTION';
    END IF;
    
    -- Read-only analyst account
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'bim_analyst') THEN
        CREATE ROLE bim_analyst WITH LOGIN PASSWORD 'CHANGE_ME_IN_PRODUCTION';
    END IF;
    
    RAISE NOTICE 'Default roles created. CHANGE PASSWORDS IN PRODUCTION!';
END $$;

-- Grant permissions
GRANT USAGE ON SCHEMA public, bronze, silver, gold, logging TO bim_pipeline_service;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO bim_pipeline_service;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA bronze TO bim_pipeline_service;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO bim_pipeline_service;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO bim_pipeline_service;

-- Analyst read-only access
GRANT USAGE ON SCHEMA public, gold, logging TO bim_analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO bim_analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA gold TO bim_analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA logging TO bim_analyst;

\echo '✓ Permissions configured'

-- ============================================================
-- STEP 11: Create Initial Configuration Data
-- ============================================================

\echo ''
\echo 'Step 12: Inserting initial configuration data...'

-- Insert sample mapping rules
INSERT INTO mapping_rules (
    rule_name,
    source_uniclass_ss,
    target_activity_uniclass_ac,
    priority,
    is_active
) VALUES
    ('Structural Steel Installation', 'SS_25_10', 'AC_20_10', 1, TRUE),
    ('Concrete Formwork', 'SS_20_20', 'AC_15_20', 1, TRUE),
    ('MEP Ductwork Installation', 'SS_65_10', 'AC_55_10', 1, TRUE)
ON CONFLICT DO NOTHING;

\echo '✓ Initial configuration loaded'

-- ============================================================
-- STEP 12: Vacuum and Analyze
-- ============================================================

\echo ''
\echo 'Step 13: Optimizing database...'

VACUUM ANALYZE;

\echo '✓ Database optimized'

-- ============================================================
-- FINALIZATION
-- ============================================================

\echo ''
\echo '=========================================='
\echo 'DATABASE INITIALIZATION COMPLETE!'
\echo '=========================================='
\echo ''

-- Display summary
SELECT 
    'Database Version' AS info_type,
    version() AS info_value

UNION ALL

SELECT 
    'Database Size',
    pg_size_pretty(pg_database_size(current_database()))

UNION ALL

SELECT 
    'Total Tables',
    COUNT(*)::TEXT
FROM information_schema.tables
WHERE table_schema NOT IN ('pg_catalog', 'information_schema')

UNION ALL

SELECT 
    'Total Functions',
    COUNT(*)::TEXT
FROM pg_proc
WHERE pronamespace IN (SELECT oid FROM pg_namespace WHERE nspname NOT IN ('pg_catalog', 'information_schema'));

\echo ''
\echo 'Next steps:'
\echo '1. Update role passwords (bim_pipeline_service, bim_analyst)'
\echo '2. Configure connection in your .env file'
\echo '3. Run health_check() to verify setup: SELECT * FROM health_check();'
\echo '4. View statistics: SELECT * FROM get_database_stats();'
\echo ''
\echo 'For troubleshooting, check:'
\echo '- vw_bronze_failed_ingestions for failed uploads'
\echo '- vw_active_errors for recent errors'
\echo '- log_alerts for active alerts'
\echo ''