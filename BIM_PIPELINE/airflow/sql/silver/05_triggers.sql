-- =============================================================
-- sql/silver/05_triggers.sql
-- All triggers and trigger functions
-- Purpose: Automated data quality, validation, and maintenance
-- =============================================================

-- ============================================================
-- 1. AUTO UPDATED_AT TIMESTAMP
-- ============================================================

CREATE OR REPLACE FUNCTION fn_set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Apply to all tables with updated_at column

-- Projects & Spatial
DROP TRIGGER IF EXISTS trg_updated_at_projects ON projects_active;
CREATE TRIGGER trg_updated_at_projects
    BEFORE UPDATE ON projects_active
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_site ON site;
CREATE TRIGGER trg_updated_at_site
    BEFORE UPDATE ON site
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_building ON building;
CREATE TRIGGER trg_updated_at_building
    BEFORE UPDATE ON building
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_spatial_level ON spatial_level;
CREATE TRIGGER trg_updated_at_spatial_level
    BEFORE UPDATE ON spatial_level
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_zone ON zone;
CREATE TRIGGER trg_updated_at_zone
    BEFORE UPDATE ON zone
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

-- BIM Domain
DROP TRIGGER IF EXISTS trg_updated_at_bim_model ON bim_model;
CREATE TRIGGER trg_updated_at_bim_model
    BEFORE UPDATE ON bim_model
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_bim_element ON bim_element;
CREATE TRIGGER trg_updated_at_bim_element
    BEFORE UPDATE ON bim_element
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_bim_geometry ON bim_geometry;
CREATE TRIGGER trg_updated_at_bim_geometry
    BEFORE UPDATE ON bim_geometry
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_bim_properties ON bim_properties;
CREATE TRIGGER trg_updated_at_bim_properties
    BEFORE UPDATE ON bim_properties
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

-- Work Domain
DROP TRIGGER IF EXISTS trg_updated_at_wbs ON work_breakdown_structure;
CREATE TRIGGER trg_updated_at_wbs
    BEFORE UPDATE ON work_breakdown_structure
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_activity ON activity;
CREATE TRIGGER trg_updated_at_activity
    BEFORE UPDATE ON activity
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_task ON task;
CREATE TRIGGER trg_updated_at_task
    BEFORE UPDATE ON task
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_resource ON resource_assignment;
CREATE TRIGGER trg_updated_at_resource
    BEFORE UPDATE ON resource_assignment
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

-- Time Domain
DROP TRIGGER IF EXISTS trg_updated_at_milestone ON milestone;
CREATE TRIGGER trg_updated_at_milestone
    BEFORE UPDATE ON milestone
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

-- Reference Tables
DROP TRIGGER IF EXISTS trg_updated_at_ref_unit ON ref_unit;
CREATE TRIGGER trg_updated_at_ref_unit
    BEFORE UPDATE ON ref_unit
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

DROP TRIGGER IF EXISTS trg_updated_at_uniclass ON uniclass_classification;
CREATE TRIGGER trg_updated_at_uniclass
    BEFORE UPDATE ON uniclass_classification
    FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();

-- ============================================================
-- 2. SOFT DELETE — bim_element
-- ============================================================

CREATE OR REPLACE FUNCTION fn_soft_delete_bim_element()
RETURNS TRIGGER AS $$
BEGIN
    -- Convert hard DELETE to soft delete
    UPDATE bim_element
    SET 
        is_deleted = TRUE,
        deleted_at = CURRENT_TIMESTAMP,
        deleted_by = COALESCE(current_setting('app.current_user', TRUE), current_user)
    WHERE element_id = OLD.element_id;
    
    -- Log the deletion
    INSERT INTO log_data_quality (
        target_schema,
        target_table,
        target_column,
        metric_type,
        metric_name,
        affected_records,
        metadata
    ) VALUES (
        'ACTIVE',
        'bim_element',
        'element_id',
        'SOFT_DELETE',
        'Element soft-deleted',
        1,
        jsonb_build_object(
            'element_id', OLD.element_id,
            'global_id', OLD.global_id,
            'ifc_type', OLD.ifc_type
        )
    );
    
    RETURN NULL;  -- Cancel the physical DELETE
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_soft_delete_bim_element ON bim_element;
CREATE TRIGGER trg_soft_delete_bim_element
    BEFORE DELETE ON bim_element
    FOR EACH ROW
EXECUTE FUNCTION fn_soft_delete_bim_element();

-- ============================================================
-- 3. SI NORMALIZATION — bim_quantity
-- ============================================================

CREATE OR REPLACE FUNCTION fn_standardize_bim_quantity()
RETURNS TRIGGER AS $$
DECLARE
    v_conversion_factor NUMERIC;
BEGIN
    -- Look up conversion factor from ref_unit
    SELECT conversion_factor_to_si
    INTO v_conversion_factor
    FROM ref_unit
    WHERE unit_code = NEW.raw_unit_code
      AND dimension = NEW.quantity_type
      AND is_active = TRUE;

    -- Fallback: try without dimension match (less strict)
    IF v_conversion_factor IS NULL THEN
        SELECT conversion_factor_to_si
        INTO v_conversion_factor
        FROM ref_unit
        WHERE unit_code = NEW.raw_unit_code
          AND is_active = TRUE
        LIMIT 1;
    END IF;

    -- If still not found, try unit mapping rules
    IF v_conversion_factor IS NULL THEN
        v_conversion_factor := get_conversion_factor(
            NEW.source_system,
            NEW.raw_unit_code,
            NEW.quantity_type
        );
    END IF;

    IF v_conversion_factor IS NULL THEN
        -- Log missing unit mapping
        INSERT INTO log_validation (
            validation_type,
            validation_target,
            validation_status,
            severity,
            rule_name,
            validation_message,
            actual_value
        ) VALUES (
            'UNIT_CONVERSION',
            'bim_quantity',
            'FAILED',
            'WARNING',
            'Unit conversion lookup',
            format('Unit "%s" with dimension "%s" not found in ref_unit', 
                   NEW.raw_unit_code, NEW.quantity_type),
            jsonb_build_object(
                'raw_unit_code', NEW.raw_unit_code,
                'quantity_type', NEW.quantity_type,
                'source_system', NEW.source_system
            )::TEXT
        );
        
        -- Use 1.0 as fallback to prevent blocking insert
        v_conversion_factor := 1.0;
    END IF;

    NEW.conversion_factor := v_conversion_factor;
    NEW.si_value := NEW.raw_value * NEW.conversion_factor;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_standardize_quantity ON bim_quantity;
CREATE TRIGGER trg_standardize_quantity
    BEFORE INSERT OR UPDATE OF raw_value, raw_unit_code
    ON bim_quantity
    FOR EACH ROW
EXECUTE FUNCTION fn_standardize_bim_quantity();

-- ============================================================
-- 4. ACTIVITY COMPLETION GUARD
-- ============================================================

CREATE OR REPLACE FUNCTION fn_check_activity_completion()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.status = 'COMPLETED' THEN
        -- Must have actual_end_date
        IF NEW.actual_end_date IS NULL THEN
            RAISE EXCEPTION
                'Cannot mark activity "%" as COMPLETED without an actual_end_date.',
                NEW.activity_code;
        END IF;
        
        -- Auto-set percent_complete to 100
        IF NEW.percent_complete < 100 THEN
            NEW.percent_complete := 100;
        END IF;
        
        -- Calculate actual duration if not set
        IF NEW.actual_duration IS NULL AND NEW.actual_start_date IS NOT NULL THEN
            NEW.actual_duration := NEW.actual_end_date - NEW.actual_start_date;
        END IF;
        
        -- Calculate schedule variance
        IF NEW.planned_end_date IS NOT NULL THEN
            NEW.schedule_variance_days := NEW.actual_end_date - NEW.planned_end_date;
        END IF;
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_activity_completion ON activity;
CREATE TRIGGER trg_activity_completion
    BEFORE INSERT OR UPDATE OF status, actual_end_date ON activity
    FOR EACH ROW
EXECUTE FUNCTION fn_check_activity_completion();

-- ============================================================
-- 5. PARTITION AUTO-CREATE — bim_quantity
-- ============================================================

CREATE OR REPLACE FUNCTION fn_auto_create_quantity_partition()
RETURNS TRIGGER AS $$
DECLARE
    partition_name TEXT;
    partition_exists BOOLEAN;
BEGIN
    partition_name := 'bim_quantity_' || replace(NEW.project_id::text, '-', '_');

    -- Check if partition exists
    SELECT EXISTS (
        SELECT 1
        FROM pg_inherits i
        JOIN pg_class c ON i.inhrelid = c.oid
        WHERE c.relname = partition_name
    ) INTO partition_exists;

    IF NOT partition_exists THEN
        -- Create partition
        EXECUTE format(
            'CREATE TABLE IF NOT EXISTS %I
             PARTITION OF bim_quantity
             FOR VALUES IN (%L)',
            partition_name,
            NEW.project_id::text
        );
        
        -- Log partition creation
        INSERT INTO log_transformation (
            transformation_name,
            source_schema,
            source_table,
            target_schema,
            target_table,
            execution_status,
            target_records_inserted,
            metadata
        ) VALUES (
            'Auto-create quantity partition',
            'ACTIVE',
            'bim_quantity',
            'ACTIVE',
            partition_name,
            'COMPLETED',
            0,
            jsonb_build_object('project_id', NEW.project_id)
        );
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_auto_partition_quantity ON bim_quantity;
CREATE TRIGGER trg_auto_partition_quantity
    BEFORE INSERT ON bim_quantity
    FOR EACH ROW
EXECUTE FUNCTION fn_auto_create_quantity_partition();

-- ============================================================
-- 6. MODEL SUPERSEDE — bim_model
-- ============================================================

CREATE OR REPLACE FUNCTION fn_supersede_old_model()
RETURNS TRIGGER AS $$
DECLARE
    v_old_models_count INTEGER;
BEGIN
    IF NEW.discipline IS NOT NULL AND NEW.is_active = TRUE THEN
        -- Mark old models of same discipline as inactive
        WITH updated AS (
            UPDATE bim_model
            SET 
                is_active = FALSE,
                updated_at = CURRENT_TIMESTAMP
            WHERE project_id = NEW.project_id
              AND discipline = NEW.discipline
              AND is_active = TRUE
              AND model_id != NEW.model_id
            RETURNING model_id
        )
        SELECT COUNT(*) INTO v_old_models_count FROM updated;
        
        -- Log supersession if models were updated
        IF v_old_models_count > 0 THEN
            INSERT INTO log_file_processing (
                file_path,
                file_name,
                file_type,
                stage,
                stage_status,
                records_processed,
                metadata
            ) VALUES (
                NEW.file_path,
                NEW.model_name,
                'BIM_MODEL',
                'SUPERSESSION',
                'COMPLETED',
                v_old_models_count,
                jsonb_build_object(
                    'new_model_id', NEW.model_id,
                    'discipline', NEW.discipline,
                    'superseded_count', v_old_models_count
                )
            );
        END IF;
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_supersede_model ON bim_model;
CREATE TRIGGER trg_supersede_model
    AFTER INSERT OR UPDATE OF is_active, discipline ON bim_model
    FOR EACH ROW
    WHEN (NEW.discipline IS NOT NULL AND NEW.is_active = TRUE)
EXECUTE FUNCTION fn_supersede_old_model();

-- ============================================================
-- 7. DATA QUALITY VALIDATION — bim_element
-- ============================================================

CREATE OR REPLACE FUNCTION fn_validate_bim_element()
RETURNS TRIGGER AS $$
DECLARE
    v_warnings JSONB := '[]'::JSONB;
BEGIN
    -- Check for missing Uniclass classifications
    IF NEW.uniclass_ef IS NULL AND NEW.uniclass_ss IS NULL AND NEW.uniclass_pr IS NULL THEN
        v_warnings := v_warnings || jsonb_build_object(
            'code', 'MISSING_CLASSIFICATION',
            'message', 'Element has no Uniclass classification',
            'severity', 'WARNING'
        );
    END IF;
    
    -- Check for invalid Uniclass format
    IF NEW.uniclass_ef IS NOT NULL AND NEW.uniclass_ef !~* '^EF(_[0-9]{2}){1,4}$' THEN
        v_warnings := v_warnings || jsonb_build_object(
            'code', 'INVALID_UNICLASS_EF',
            'message', format('Invalid Uniclass EF format: %s', NEW.uniclass_ef),
            'severity', 'ERROR'
        );
    END IF;
    
    -- Check for missing element name
    IF NEW.element_name IS NULL OR trim(NEW.element_name) = '' THEN
        -- Try to generate from IFC type
        NEW.element_name := COALESCE(NEW.element_name, NEW.ifc_type || '_' || substring(NEW.global_id, 1, 8));
    END IF;
    
    -- Log warnings if any
    IF jsonb_array_length(v_warnings) > 0 THEN
        INSERT INTO log_validation (
            validation_type,
            validation_target,
            target_record_id,
            validation_status,
            severity,
            rule_name,
            validation_message,
            failure_examples
        ) VALUES (
            'DATA_QUALITY',
            'bim_element',
            NEW.element_id,
            'WARNING',
            'WARNING',
            'BIM Element Quality Check',
            'Element has data quality warnings',
            v_warnings
        );
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_validate_bim_element ON bim_element;
CREATE TRIGGER trg_validate_bim_element
    BEFORE INSERT OR UPDATE ON bim_element
    FOR EACH ROW
EXECUTE FUNCTION fn_validate_bim_element();

-- ============================================================
-- 8. AUDIT LOG — High-Value Tables
-- ============================================================

CREATE OR REPLACE FUNCTION fn_audit_change()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO log_transformation (
        transformation_name,
        source_schema,
        source_table,
        target_schema,
        target_table,
        execution_status,
        target_records_updated,
        metadata
    ) VALUES (
        TG_OP,  -- 'INSERT', 'UPDATE', 'DELETE'
        'ACTIVE',
        TG_TABLE_NAME,
        'ACTIVE',
        TG_TABLE_NAME,
        'COMPLETED',
        1,
        CASE 
            WHEN TG_OP = 'UPDATE' THEN
                jsonb_build_object(
                    'old_values', row_to_json(OLD),
                    'new_values', row_to_json(NEW),
                    'changed_by', current_user
                )
            WHEN TG_OP = 'INSERT' THEN
                jsonb_build_object(
                    'new_values', row_to_json(NEW),
                    'created_by', current_user
                )
            ELSE
                jsonb_build_object(
                    'deleted_values', row_to_json(OLD),
                    'deleted_by', current_user
                )
        END
    );
    
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

-- Apply to critical tables (add/remove as needed)
DROP TRIGGER IF EXISTS trg_audit_project ON projects_active;
CREATE TRIGGER trg_audit_project
    AFTER UPDATE OR DELETE ON projects_active
    FOR EACH ROW
EXECUTE FUNCTION fn_audit_change();

DROP TRIGGER IF EXISTS trg_audit_cost_item ON cost_item;
CREATE TRIGGER trg_audit_cost_item
    AFTER UPDATE OR DELETE ON cost_item
    FOR EACH ROW
EXECUTE FUNCTION fn_audit_change();

-- ============================================================
-- 9. MILESTONE STATUS AUTO-UPDATE
-- ============================================================

CREATE OR REPLACE FUNCTION fn_update_milestone_status()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.actual_date IS NOT NULL THEN
        NEW.status := 'ACHIEVED';
    ELSIF NEW.planned_date < CURRENT_DATE AND NEW.actual_date IS NULL THEN
        NEW.status := 'MISSED';
    ELSIF NEW.planned_date BETWEEN CURRENT_DATE AND CURRENT_DATE + INTERVAL '14 days' THEN
        NEW.status := 'UPCOMING';
    ELSE
        NEW.status := COALESCE(NEW.status, 'FUTURE');
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_milestone_status ON milestone;
CREATE TRIGGER trg_milestone_status
    BEFORE INSERT OR UPDATE OF actual_date, planned_date ON milestone
    FOR EACH ROW
EXECUTE FUNCTION fn_update_milestone_status();

-- ============================================================
-- 10. PREVENT ARCHIVED PROJECT MODIFICATION
-- ============================================================

CREATE OR REPLACE FUNCTION fn_prevent_archived_modification()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 
        'Cannot modify archived project data. Project: %', 
        NEW.project_id;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- Apply to archived tables (examples - add all arch_* tables as needed)
DROP TRIGGER IF EXISTS trg_no_modify_archived_project ON projects_archived;
CREATE TRIGGER trg_no_modify_archived_project
    BEFORE UPDATE ON projects_archived
    FOR EACH ROW
EXECUTE FUNCTION fn_prevent_archived_modification();

DROP TRIGGER IF EXISTS trg_no_modify_arch_element ON arch_bim_element;
CREATE TRIGGER trg_no_modify_arch_element
    BEFORE UPDATE ON arch_bim_element
    FOR EACH ROW
EXECUTE FUNCTION fn_prevent_archived_modification();

-- ============================================================
-- 11. BRONZE PROCESSING STATUS UPDATE
-- ============================================================

CREATE OR REPLACE FUNCTION fn_update_bronze_status()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.processing_status = 'TRANSFORMED' THEN
        NEW.processing_completed_at := CURRENT_TIMESTAMP;
    ELSIF NEW.processing_status = 'FAILED' THEN
        NEW.processing_completed_at := CURRENT_TIMESTAMP;
        
        -- Create alert for failed processing
        INSERT INTO log_alerts (
            alert_type,
            alert_severity,
            alert_title,
            alert_message,
            source_type,
            source_id,
            affected_ingest_id
        ) VALUES (
            'ERROR',
            'HIGH',
            'Bronze processing failed',
            format('File %s failed processing', NEW.file_name),
            'FILE_PROCESSING',
            NEW.ingest_id,
            NEW.ingest_id
        );
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_bronze_status ON bronze_raw_project;
CREATE TRIGGER trg_bronze_status
    BEFORE UPDATE OF processing_status ON bronze_raw_project
    FOR EACH ROW
EXECUTE FUNCTION fn_update_bronze_status();

COMMENT ON FUNCTION fn_set_updated_at IS 'Automatically updates updated_at timestamp on row modification';
COMMENT ON FUNCTION fn_soft_delete_bim_element IS 'Converts hard DELETE to soft delete for bim_element';
COMMENT ON FUNCTION fn_standardize_bim_quantity IS 'Automatically converts quantities to SI units using ref_unit table';
COMMENT ON FUNCTION fn_check_activity_completion IS 'Validates and auto-calculates fields when activity is completed';
COMMENT ON FUNCTION fn_auto_create_quantity_partition IS 'Automatically creates project-specific partition for bim_quantity';
COMMENT ON FUNCTION fn_supersede_old_model IS 'Marks old BIM models as inactive when new version uploaded';
COMMENT ON FUNCTION fn_validate_bim_element IS 'Data quality validation for BIM elements';
COMMENT ON FUNCTION fn_update_milestone_status IS 'Auto-updates milestone status based on dates';
COMMENT ON FUNCTION fn_prevent_archived_modification IS 'Prevents modification of archived project data';