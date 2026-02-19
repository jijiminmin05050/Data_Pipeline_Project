-- ================================== SILVER LAYER: Transform Archived Data ==================================
-- Purpose: Transform and validate bronze data into archived project schema
-- Handles: Historical data preservation, completion metrics, archival metadata
-- Strategy: Preserve history. enrich with completion data

-- ================================ 1. ARCHIVED PROJECTS STAGING ================================ --
CREATE TABLE IF NOT EXISTS silver.archived_projects_staging (
    staging_id BIGSERIAL PRIMARY KEY,
    raw_id BIGINT REFERENCES bronze.raw_file_content(raw_id),

    --project core fields
    project_id UUID,
    project_name VARCHAR(255),
    project_code VARCHAR(100),
    start_date DATE,
    planned_end_date DATE,
    actual_end_date DATE,
    client_name VARCHAR(255),
    archived_date DATE,
    archived_by VARCHAR(255),
    uniclass_co VARCHAR(50),
    source_project_id UUID, -- for linking back to active projects if needed

    -- Metadata
    original_payload JSONB,
    validation_status TEXT DEFAULT 'pending' CHECK (validation_status IN ('pending', 'validated', 'failed')),
    validation_errors JSONB DEFAULT '[]' :: JSONB,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    processed BOOLEAN DEFAULT FALSE,
    target_project_id UUID -- for linking to final archived_projects table
);

-- ================================ 2. TRANSFORM ARCHIVED PROJECTS ================================= --
CREATE OR REPLACE FUNCTION silver.transform_archived_projects()
RETURN TABLE (
    processed_count INTEGER,
    success_count INTEGER,
    failed_count INTEGER,
) AS $$ 
DECLARE
    v_raw_record RECORD;
    v_processed INTEGER := 0;
    v_success INTEGER := 0;
    v_failed INTEGER := 0;
    v_validation_errors JSONB;
BEGIN
    FOR v_raw_record IN
        SELECT * FROM bronze.raw_project_data 
        WHERE project_type = 'archived' AND is_processed = FALSE
        ORDER BY created_at ASC
        LIMIT 100 -- batch size for processing
    LOOP
        v_processed := v_processed + 1;

        BEGIN 
            v_validation_errors := silver.validate_archived_project(v_raw_record.raw_payload);

            INSERT INTO silver.archived_projects_staging(
                raw_id,
                project_id,
                project_name,
                project_code,
                start_date,
                planned_end_date,
                actual_end_date,
                client_name,
                archived_date,
                archived_by,
                uniclass_co,
                source_project_id,
                original_payload,
                validation_status,
                validation_errors
            )
            SELECT 
                v_raw_record.raw_id,
                COALESCE(v_raw_record.raw_payload ->> 'project_id')::UUID, gen_random_uuid(),
                v_raw_record.raw_payload ->> 'project_name',
                v_raw_record.raw_payload ->> 'project_code',
                (v_raw_record.raw_payload ->> 'start_date')::DATE,
                (v_raw_record.raw_payload ->> 'planned_end_date')::DATE,
                (v_raw_record.raw_payload ->> 'actual_end_date')::DATE,
                v_raw_record.raw_payload ->> 'client_name',
                COALESCE (
                    v_raw_record.raw_payload ->> 'archived_by', 'system'
                ),
                v_raw_record.raw_payload ->> 'uniclass_co',
                NULL, -- source_project_id to be filled if linked to active project
                v_raw_record.raw_payload,
                CASE WHEN jsonb_array_length(v_validation_errors) = 0 THEN 'validated' ELSE 'failed' END,
                v_validation_errors;
            UPDATE bronze.raw_project_data
            SET is_processed = TRUE
            WHERE raw_id = v_raw_record.raw_id;

            IF jsonb_array_length(v_validation_errors) = 0 THEN
                v_success := v_success + 1;
            ELSE
                v_failed := v_failed + 1;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_failed := v_failed + 1;

            UPDATE bronze
            SET processing_errors = ARRAY_APPEND(processing_errors, SQLERRM)
            WHERE raw_id = v_raw_record.raw_id;
        END;
    END LOOP;

    RETURN QUERY SELECT v_processed, v_success, v_failed;
END;
$$ LANGUAGE plpgsql;

-- =============================== 3. VALIDATE ARCHIVED PROJECT FUNCTION =============================== --
CREATE OR REPLACE FUNCTION silver.validate_archived_project (p_payload JSONB)
RETURNS JSONB AS $$
DECLARE
    v_errors JSONB := '[]' :: JSONB;
BEGIN
    --DATE VALIDATION
    IF (p_payload ? 'actual_end_date') AND (p_payload ? 'start_date') THEN
        IF (p_payload->>'actual_end_date'):: DATE < (p_payload->> 'start_date')::DATE THEN
            v_errors := v_errors ||jsonb_build_object ('field','dates',
            'error','END DATE BEFORE START DATE')
        END IF;
    END IF;

    RETURN v_errors;
END;
$$ LANGUAGE plpgsql

-- ================================ 4. LOAD TO ARCHIVED SCHEMA ============================================ --
CREATE OR REPLACE FUNCTION silver.load_to_archived_schema()
RETURN TABLE(
    loaded_count INTEGER,
    updated_count INTEGER,
    failed_count INTEGER
) AS $$
DECLARE
    v_loaded INTEGER := 0;
    v_updated INTEGER := 0;
    v_failed INTEGER := 0;
    v_staging RECORD;
    v_exists BOOLEAN;
BEGIN
    FOR v_staging IN 
        SELECT * FROM silver.archived_projects_staging
        WHERE validation_status = 'validated'
        AND processed = FALSE
        ORDER BY created_at ASC
    LOOP
        BEGIN
            SELECT EXISTS(
                SELECT 1 FROM projects_archived
                WHERE project_code = v_staging.project_code
            ) INTO v_exists;
            INSERT INTO projects_archived (
                project_id, project_name, project_code, start_date,
                planned_end_date, actual_end_date, client_name, archived_date, archived_by, 
                uniclass_co, source_project_id, created_at, updated_at
            )
            VALUES (
                COALESCE(v_staging.project_id, gen_random_uuid()),
                v_staging.project_name,
                v_staging.project_code,
                v.staging.start_date,
                 v_staging.planned_end_date,
                v_staging.actual_end_date,
                v_staging.client_name,
                v_staging.archived_date,
                v_staging.archived_by,
                v_staging.uniclass_co,
                v_staging.source_project_id,
                NOW(),
                NOW()
            )
            ON CONFLICT (project_code)DO UPDATE SET
                project_name= EXCLUDED.project_name,
                start_date = EXCLUDED.start_date,
                planned_end_date = EXCLUDED.planned_end_date,
                actual_end_date = EXCLUDED.actual_end_date,
                client_name = EXCLUDED.client_name
                updated_at = NOW()
            RETURNING project_id INTO v_staging.target_project_id;

            UPDATE silver.archived_projects_staging
            SET processed = TRUE,
                target_project_id = v.staging.target_project_id
            WHERE staging_id = v_staging.stagging_id;

            IF v_exists THEN
                v_updated := v_updated +1;
            ELSE
                v_loaded := v_loaded +1;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_failed := v_failed +1;

            UPDATE silver.archived_projects_staging
            SET validation_errors = validation_errors || jsonb_build_object('field','load_error','message', SQLERRM)
            WHERE staging_id = v_staging.staging_id;
        END;
    END LOOP;

    RETURN QUERY SELECT v_loaded, v_updated, v_failed;
END;
$$ LANGUAGE plpgsql;

-- =================================== 5. MASTER PIPELINE ======================================== --
CREATE OR REPLACE FUNCTION silver.run_archived_pipeline()
RETURN JSONB AS $$
DECLARE
    v_transform_result RECORD;
    v_load_result RECORD;

BEGIN
    SELECT * FROM v_transform_result FROM silver.transform_archived_projects();
    SELECT * FROM v_load_result FROM silver.load_to_archived_schema();

    RETURN jsonb_build_object (
        'pipeline', 'archived_projects',
        'timestamp', NOW(),
        'transform', jsonb_build_object(
            'processed', v_transform_result.processed_count,
            'success', v_transform_result.success_count,
            'failed', v_transform_result.failed_count
        ),
        'load', jsonb_build_object (
            'loaded', v_load_result.loaded_count,
            'updated', v_load_result.updated_count,
            'failed', v_load_result.failed_count
        )
    );
END;
$$ LANGUAGE plpgsql;

-- ========================== INDEXES ============================
CREATE INDEX idx_archived_staging_validation ON silver.archived_projects_staging(validation_status)
    WHERE processed = FALSE;
CREATE INDEX idx_archived_staging_raw ON silver.archived_projects_staging(raw_id);
