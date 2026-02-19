-- ============================================================================
-- LOGGING INFRASTRUCTURE
-- ============================================================================
-- Purpose: Comprehensive logging and monitoring for data pipeline
-- Handles: Pipeline execution, errors, performance metrics, audit trails
-- Strategy: Centralized logging with retention policies
-- ============================================================================

-- ============================================================================
-- LOGGING INFRASTRUCTURE
-- ============================================================================
-- Purpose: Comprehensive logging and monitoring for data pipeline
-- Handles: Pipeline execution, errors, performance metrics, audit trails
-- Strategy: Centralized logging with retention policies
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS logging;

-- ============================================================================
-- 1. PIPELINE EXECUTION LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS logging.pipeline_execution_log (
    execution_id BIGSERIAL PRIMARY KEY,
    pipeline_name TEXT NOT NULL CHECK (pipeline_name IN ('bronze_ingestion', 'silver_active', 'silver_archived', 'lifecycle_transition')), 
    execution_status TEXT NOT NULL DEFAULT 'running' , -- running, completed, failed, partial
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    duration_seconds INTEGER,
    
    -- Execution context
    triggered_by TEXT, -- 'manual', 'scheduled', 'event_driven', 'api'
    trigger_source TEXT, -- User, system, scheduler name
    
    -- Processing metrics
    records_processed INTEGER DEFAULT 0,
    records_succeeded INTEGER DEFAULT 0,
    records_failed INTEGER DEFAULT 0,
    records_skipped INTEGER DEFAULT 0,
    
    -- Performance metrics
    avg_record_processing_ms NUMERIC(10,2),
    peak_memory_mb INTEGER,
    cpu_usage_pct NUMERIC(5,2),
    
    -- Results
    output_summary JSONB,
    error_summary JSONB,
    
    -- Metadata
    pipeline_version TEXT,
    execution_environment TEXT DEFAULT 'production'
);

-- ============================================================================
-- 2. DETAILED STEP LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS logging.pipeline_step_log (
    step_id BIGSERIAL PRIMARY KEY,
    execution_id BIGINT REFERENCES logging.pipeline_execution_log(execution_id),
    step_name TEXT NOT NULL,
    step_order INTEGER NOT NULL,
    step_status TEXT NOT NULL DEFAULT 'running',
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    duration_ms INTEGER,
    
    -- Step metrics
    records_in INTEGER DEFAULT 0,
    records_out INTEGER DEFAULT 0,
    records_filtered INTEGER DEFAULT 0,
    records_transformed INTEGER DEFAULT 0,
    
    -- Step details
    step_type TEXT, -- 'extract', 'transform', 'load', 'validate', 'enrich'
    source_table TEXT,
    target_table TEXT,
    transformation_rules JSONB,
    
    -- Results
    output_data JSONB,
    error_message TEXT,
    warnings TEXT[],
    
    CONSTRAINT fk_execution FOREIGN KEY (execution_id) 
        REFERENCES logging.pipeline_execution_log(execution_id) ON DELETE CASCADE
);

-- ============================================================================
-- 3. ERROR LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS logging.error_log (
    error_id BIGSERIAL PRIMARY KEY,
    execution_id BIGINT REFERENCES logging.pipeline_execution_log(execution_id),
    step_id BIGINT REFERENCES logging.pipeline_step_log(step_id),
    
    error_timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    error_level TEXT NOT NULL CHECK (error_level IN ('DEBUG', 'INFO', 'WARNING', 'ERROR', 'CRITICAL')),
    error_code TEXT,
    error_message TEXT NOT NULL,
    error_details JSONB,
    
    -- Context
    sql_state TEXT,
    sql_error_message TEXT,
    affected_table TEXT,
    affected_record_id TEXT,
    affected_row_data JSONB,
    
    -- Stack trace
    function_name TEXT,
    line_number INTEGER,
    stack_trace TEXT,
    
    -- Resolution
    is_resolved BOOLEAN DEFAULT FALSE,
    resolved_at TIMESTAMPTZ,
    resolved_by TEXT,
    resolution_notes TEXT
);

-- ============================================================================
-- 4. PERFORMANCE METRICS LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS logging.performance_metrics (
    metric_id BIGSERIAL PRIMARY KEY,
    execution_id BIGINT REFERENCES logging.pipeline_execution_log(execution_id),
    step_id BIGINT REFERENCES logging.pipeline_step_log(step_id),
    
    metric_timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    metric_name TEXT NOT NULL,
    metric_value NUMERIC,
    metric_unit TEXT,
    
    -- Context
    table_name TEXT,
    index_name TEXT,
    query_text TEXT,
    
    -- Thresholds
    threshold_value NUMERIC,
    exceeds_threshold BOOLEAN,
    
    CONSTRAINT chk_metric_value CHECK (metric_value >= 0)
);

-- ============================================================================
-- 5. DATA QUALITY METRICS LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS logging.data_quality_metrics (
    dq_metric_id BIGSERIAL PRIMARY KEY,
    execution_id BIGINT REFERENCES logging.pipeline_execution_log(execution_id),
    
    metric_timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    table_name TEXT NOT NULL,
    metric_type TEXT NOT NULL, -- 'completeness', 'accuracy', 'consistency', 'timeliness', 'validity'
    
    -- Metrics
    total_records INTEGER,
    valid_records INTEGER,
    invalid_records INTEGER,
    null_records INTEGER,
    duplicate_records INTEGER,
    
    quality_score NUMERIC(5,2), -- 0-100
    
    -- Details
    failed_validations JSONB,
    quality_rules_applied JSONB,
    
    CONSTRAINT chk_quality_score CHECK (quality_score BETWEEN 0 AND 100)
);

-- ============================================================================
-- 6. AUDIT TRAIL
-- ============================================================================
CREATE TABLE IF NOT EXISTS logging.audit_trail (
    audit_id BIGSERIAL PRIMARY KEY,
    audit_timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    
    -- Who
    user_id TEXT,
    user_name TEXT,
    user_role TEXT,
    session_id TEXT,
    
    -- What
    action_type TEXT NOT NULL, -- 'INSERT', 'UPDATE', 'DELETE', 'ARCHIVE', 'TRANSITION'
    table_name TEXT NOT NULL,
    record_id TEXT,
    
    -- Details
    old_values JSONB,
    new_values JSONB,
    changed_fields TEXT[],
    
    -- Context
    source_system TEXT,
    source_ip TEXT,
    execution_id BIGINT REFERENCES logging.pipeline_execution_log(execution_id),
    
    -- Business context
    business_reason TEXT,
    approval_reference TEXT
);

-- ============================================================================
-- 7. PIPELINE SCHEDULE LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS logging.pipeline_schedule_log (
    schedule_id BIGSERIAL PRIMARY KEY,
    pipeline_name TEXT NOT NULL,
    schedule_expression TEXT NOT NULL, -- Cron expression or interval
    last_run_time TIMESTAMPTZ,
    next_run_time TIMESTAMPTZ,
    last_execution_id BIGINT REFERENCES logging.pipeline_execution_log(execution_id),
    last_run_status TEXT,
    is_enabled BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- ============================================================================
-- 8. FUNCTION: START PIPELINE EXECUTION
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.start_pipeline_execution(
    p_pipeline_name TEXT,
    p_triggered_by TEXT DEFAULT 'manual',
    p_trigger_source TEXT DEFAULT NULL,
    p_pipeline_version TEXT DEFAULT NULL
)
RETURNS BIGINT AS $$
DECLARE
    v_execution_id BIGINT;
BEGIN
    INSERT INTO logging.pipeline_execution_log (
        pipeline_name, execution_status, triggered_by, 
        trigger_source, pipeline_version, started_at
    )
    VALUES (
        p_pipeline_name, 'running', p_triggered_by,
        p_trigger_source, p_pipeline_version, NOW()
    )
    RETURNING execution_id INTO v_execution_id;
    
    RETURN v_execution_id;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 9. FUNCTION: COMPLETE PIPELINE EXECUTION
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.complete_pipeline_execution(
    p_execution_id BIGINT,
    p_status TEXT,
    p_records_processed INTEGER DEFAULT 0,
    p_records_succeeded INTEGER DEFAULT 0,
    p_records_failed INTEGER DEFAULT 0,
    p_output_summary JSONB DEFAULT NULL
)
RETURNS VOID AS $$
DECLARE
    v_started_at TIMESTAMPTZ;
    v_duration INTEGER;
BEGIN
    SELECT started_at INTO v_started_at
    FROM logging.pipeline_execution_log
    WHERE execution_id = p_execution_id;
    
    v_duration := EXTRACT(EPOCH FROM (NOW() - v_started_at))::INTEGER;
    
    UPDATE logging.pipeline_execution_log
    SET execution_status = p_status,
        completed_at = NOW(),
        duration_seconds = v_duration,
        records_processed = p_records_processed,
        records_succeeded = p_records_succeeded,
        records_failed = p_records_failed,
        output_summary = p_output_summary
    WHERE execution_id = p_execution_id;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 10. FUNCTION: LOG PIPELINE STEP
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.log_pipeline_step(
    p_execution_id BIGINT,
    p_step_name TEXT,
    p_step_order INTEGER,
    p_step_type TEXT DEFAULT NULL
)
RETURNS BIGINT AS $$
DECLARE
    v_step_id BIGINT;
BEGIN
    INSERT INTO logging.pipeline_step_log (
        execution_id, step_name, step_order, step_type,
        step_status, started_at
    )
    VALUES (
        p_execution_id, p_step_name, p_step_order, p_step_type,
        'running', NOW()
    )
    RETURNING step_id INTO v_step_id;
    
    RETURN v_step_id;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 11. FUNCTION: COMPLETE PIPELINE STEP
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.complete_pipeline_step(
    p_step_id BIGINT,
    p_status TEXT,
    p_records_in INTEGER DEFAULT 0,
    p_records_out INTEGER DEFAULT 0,
    p_error_message TEXT DEFAULT NULL
)
RETURNS VOID AS $$
DECLARE
    v_started_at TIMESTAMPTZ;
    v_duration INTEGER;
BEGIN
    SELECT started_at INTO v_started_at
    FROM logging.pipeline_step_log
    WHERE step_id = p_step_id;
    
    v_duration := EXTRACT(MILLISECONDS FROM (NOW() - v_started_at))::INTEGER;
    
    UPDATE logging.pipeline_step_log
    SET step_status = p_status,
        completed_at = NOW(),
        duration_ms = v_duration,
        records_in = p_records_in,
        records_out = p_records_out,
        error_message = p_error_message
    WHERE step_id = p_step_id;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 12. FUNCTION: LOG ERROR
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.log_error(
    p_execution_id BIGINT DEFAULT NULL,
    p_step_id BIGINT DEFAULT NULL,
    p_error_level TEXT DEFAULT 'ERROR',
    p_error_message TEXT DEFAULT NULL,
    p_error_details JSONB DEFAULT NULL
)
RETURNS BIGINT AS $$
DECLARE
    v_error_id BIGINT;
BEGIN
    INSERT INTO logging.error_log (
        execution_id, step_id, error_level,
        error_message, error_details, error_timestamp
    )
    VALUES (
        p_execution_id, p_step_id, p_error_level,
        p_error_message, p_error_details, NOW()
    )
    RETURNING error_id INTO v_error_id;
    
    RETURN v_error_id;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 13. FUNCTION: LOG AUDIT EVENT
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.log_audit_event(
    p_action_type TEXT,
    p_table_name TEXT,
    p_record_id TEXT DEFAULT NULL,
    p_user_name TEXT DEFAULT NULL,
    p_old_values JSONB DEFAULT NULL,
    p_new_values JSONB DEFAULT NULL
)
RETURNS BIGINT AS $$
DECLARE
    v_audit_id BIGINT;
BEGIN
    INSERT INTO logging.audit_trail (
        action_type, table_name, record_id,
        user_name, old_values, new_values,
        audit_timestamp
    )
    VALUES (
        p_action_type, p_table_name, p_record_id,
        COALESCE(p_user_name, current_user),
        p_old_values, p_new_values,
        NOW()
    )
    RETURNING audit_id INTO v_audit_id;
    
    RETURN v_audit_id;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 14. AUTOMATED PIPELINE RUNNER WITH LOGGING
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.run_complete_pipeline()
RETURNS JSONB AS $$
DECLARE
    v_execution_id BIGINT;
    v_step_id BIGINT;
    v_result JSONB;
    v_bronze_result RECORD;
    v_active_result RECORD;
    v_archived_result RECORD;
    v_total_records INTEGER := 0;
    v_total_success INTEGER := 0;
    v_total_failed INTEGER := 0;
BEGIN
    -- Start pipeline execution
    v_execution_id := logging.start_pipeline_execution(
        'complete_etl_pipeline',
        'scheduled',
        'automated_runner',
        '1.0'
    );
    
    BEGIN
        -- Step 1: Bronze ingestion (already done via file uploads)
        v_step_id := logging.log_pipeline_step(v_execution_id, 'check_bronze_layer', 1, 'validate');
        SELECT COUNT(*) INTO v_total_records FROM bronze.raw_project_data WHERE is_processed = FALSE;
        PERFORM logging.complete_pipeline_step(v_step_id, 'completed', v_total_records, v_total_records);
        
        -- Step 2: Silver - Active transformation
        v_step_id := logging.log_pipeline_step(v_execution_id, 'transform_active', 2, 'transform');
        SELECT * INTO v_active_result FROM silver.transform_active_projects();
        PERFORM logging.complete_pipeline_step(
            v_step_id, 'completed',
            v_active_result.processed_count,
            v_active_result.success_count
        );
        v_total_success := v_total_success + v_active_result.success_count;
        v_total_failed := v_total_failed + v_active_result.failed_count;
        
        -- Step 3: Silver - Active loading
        v_step_id := logging.log_pipeline_step(v_execution_id, 'load_active', 3, 'load');
        SELECT * INTO v_active_result FROM silver.load_to_active_schema();
        PERFORM logging.complete_pipeline_step(
            v_step_id, 'completed',
            v_active_result.loaded_count + v_active_result.updated_count,
            v_active_result.loaded_count
        );
        
        -- Step 4: Silver - Archived transformation
        v_step_id := logging.log_pipeline_step(v_execution_id, 'transform_archived', 4, 'transform');
        SELECT * INTO v_archived_result FROM silver.transform_archived_projects();
        PERFORM logging.complete_pipeline_step(
            v_step_id, 'completed',
            v_archived_result.processed_count,
            v_archived_result.success_count
        );
        v_total_success := v_total_success + v_archived_result.success_count;
        v_total_failed := v_total_failed + v_archived_result.failed_count;
        
        -- Step 5: Silver - Archived loading
        v_step_id := logging.log_pipeline_step(v_execution_id, 'load_archived', 5, 'load');
        SELECT * INTO v_archived_result FROM silver.load_to_archived_schema();
        PERFORM logging.complete_pipeline_step(
            v_step_id, 'completed',
            v_archived_result.loaded_count + v_archived_result.updated_count,
            v_archived_result.loaded_count
        );
        
        -- Build result summary
        v_result := jsonb_build_object(
            'execution_id', v_execution_id,
            'status', 'completed',
            'total_records', v_total_records,
            'total_success', v_total_success,
            'total_failed', v_total_failed,
            'active_pipeline', jsonb_build_object(
                'processed', v_active_result.processed_count,
                'success', v_active_result.success_count,
                'failed', v_active_result.failed_count
            ),
            'archived_pipeline', jsonb_build_object(
                'processed', v_archived_result.processed_count,
                'success', v_archived_result.success_count,
                'failed', v_archived_result.failed_count
            )
        );
        
        -- Complete execution
        PERFORM logging.complete_pipeline_execution(
            v_execution_id,
            'completed',
            v_total_records,
            v_total_success,
            v_total_failed,
            v_result
        );
        
        RETURN v_result;
        
    EXCEPTION WHEN OTHERS THEN
        -- Log error
        PERFORM logging.log_error(
            v_execution_id,
            v_step_id,
            'CRITICAL',
            SQLERRM,
            jsonb_build_object('sql_state', SQLSTATE)
        );
        
        -- Complete with failure
        PERFORM logging.complete_pipeline_execution(
            v_execution_id,
            'failed',
            v_total_records,
            v_total_success,
            v_total_failed,
            jsonb_build_object('error', SQLERRM)
        );
        
        RETURN jsonb_build_object(
            'execution_id', v_execution_id,
            'status', 'failed',
            'error', SQLERRM
        );
    END;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 15. INDEXES FOR PERFORMANCE
-- ============================================================================
CREATE INDEX idx_pipeline_exec_status ON logging.pipeline_execution_log(execution_status);
CREATE INDEX idx_pipeline_exec_started ON logging.pipeline_execution_log(started_at DESC);
CREATE INDEX idx_pipeline_exec_name ON logging.pipeline_execution_log(pipeline_name);

CREATE INDEX idx_step_log_execution ON logging.pipeline_step_log(execution_id);
CREATE INDEX idx_step_log_status ON logging.pipeline_step_log(step_status);

CREATE INDEX idx_error_log_execution ON logging.error_log(execution_id);
CREATE INDEX idx_error_log_level ON logging.error_log(error_level);
CREATE INDEX idx_error_log_resolved ON logging.error_log(is_resolved) WHERE is_resolved = FALSE;

CREATE INDEX idx_audit_timestamp ON logging.audit_trail(audit_timestamp DESC);
CREATE INDEX idx_audit_table_action ON logging.audit_trail(table_name, action_type);
CREATE INDEX idx_audit_user ON logging.audit_trail(user_name);

-- ============================================================================
-- 16. MONITORING VIEWS
-- ============================================================================
CREATE OR REPLACE VIEW logging.pipeline_health_summary AS
SELECT 
    pipeline_name,
    COUNT(*) AS total_executions,
    COUNT(*) FILTER (WHERE execution_status = 'completed') AS successful_executions,
    COUNT(*) FILTER (WHERE execution_status = 'failed') AS failed_executions,
    ROUND(
        (COUNT(*) FILTER (WHERE execution_status = 'completed')::NUMERIC / COUNT(*)) * 100,
        2
    ) AS success_rate_pct,
    AVG(duration_seconds) AS avg_duration_seconds,
    MAX(completed_at) AS last_run_time,
    AVG(records_processed) AS avg_records_processed
FROM logging.pipeline_execution_log
WHERE started_at >= NOW() - INTERVAL '30 days'
GROUP BY pipeline_name;

CREATE OR REPLACE VIEW logging.recent_errors AS
SELECT 
    e.error_id,
    e.error_timestamp,
    p.pipeline_name,
    s.step_name,
    e.error_level,
    e.error_message,
    e.is_resolved
FROM logging.error_log e
LEFT JOIN logging.pipeline_step_log s ON s.step_id = e.step_id
LEFT JOIN logging.pipeline_execution_log p ON p.execution_id = e.execution_id
WHERE e.error_timestamp >= NOW() - INTERVAL '7 days'
AND e.is_resolved = FALSE
ORDER BY e.error_timestamp DESC;

-- ============================================================================
-- 17. RETENTION POLICY FUNCTION
-- ============================================================================
CREATE OR REPLACE FUNCTION logging.cleanup_old_logs(p_retention_days INTEGER DEFAULT 90)
RETURNS TABLE (
    table_name TEXT,
    deleted_count BIGINT
) AS $$
DECLARE
    v_cutoff_date TIMESTAMPTZ;
    v_deleted BIGINT;
BEGIN
    v_cutoff_date := NOW() - (p_retention_days || ' days')::INTERVAL;
    
    -- Clean execution logs
    DELETE FROM logging.pipeline_execution_log
    WHERE started_at < v_cutoff_date
    AND execution_status IN ('completed', 'failed');
    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN QUERY SELECT 'pipeline_execution_log'::TEXT, v_deleted;
    
    -- Clean error logs (keep unresolved)
    DELETE FROM logging.error_log
    WHERE error_timestamp < v_cutoff_date
    AND is_resolved = TRUE;
    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN QUERY SELECT 'error_log'::TEXT, v_deleted;
    
    -- Clean performance metrics
    DELETE FROM logging.performance_metrics
    WHERE metric_timestamp < v_cutoff_date;
    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN QUERY SELECT 'performance_metrics'::TEXT, v_deleted;
END;
$$ LANGUAGE plpgsql;

COMMENT ON SCHEMA logging IS 'Centralized logging and monitoring infrastructure for data pipeline';
COMMENT ON FUNCTION logging.run_complete_pipeline IS 'Automated pipeline runner with comprehensive logging';
COMMENT ON FUNCTION logging.cleanup_old_logs IS 'Retention policy - removes logs older than specified days';