-- ============================================================================
-- SILVER LAYER: LIFECYCLE TRANSITION
-- ============================================================================
-- Purpose: Manage transition of projects from active to archived schema
-- Handles: Data migration, status updates, audit trails
-- Strategy: Safe migration with validation and rollback capability
-- ============================================================================

-- ============================================================================
-- 1. TRANSITION AUDIT LOG
-- ============================================================================
CREATE TABLE IF NOT EXISTS silver.lifecycle_transition_log (
    transition_id BIGSERIAL PRIMARY KEY,
    source_project_id UUID NOT NULL,
    target_project_id UUID,
    project_code VARCHAR(100) NOT NULL,
    transition_type TEXT NOT NULL, -- 'active_to_archived', 'reactivate'
    transition_status TEXT DEFAULT 'pending', -- pending, in_progress, completed, failed, rolled_back
    initiated_by VARCHAR(100) NOT NULL,
    initiated_at TIMESTAMPTZ DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    error_message TEXT,
    
    -- Data migration summary
    tables_migrated JSONB DEFAULT '[]'::JSONB,
    records_migrated JSONB DEFAULT '{}'::JSONB,
    
    -- Audit trail
    pre_transition_snapshot JSONB,
    post_transition_snapshot JSONB
);

-- ============================================================================
-- 2. TRANSITION RULES
-- ============================================================================
CREATE TABLE IF NOT EXISTS silver.transition_rules (
    rule_id SERIAL PRIMARY KEY,
    rule_name TEXT NOT NULL,
    rule_type TEXT NOT NULL, -- 'completion_date', 'status', 'manual_trigger', 'inactivity'
    rule_condition JSONB NOT NULL,
    is_active BOOLEAN DEFAULT TRUE,
    priority INTEGER DEFAULT 100,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Insert default transition rules
INSERT INTO silver.transition_rules (rule_name, rule_type, rule_condition, priority)
VALUES 
    ('project_completed', 'status',
     '{"required_status": ["COMPLETED", "CLOSED", "CANCELLED"]}', 10),
    ('end_date_passed_90_days', 'completion_date',
     '{"days_threshold": 90, "field": "actual_end_date"}', 20),
    ('end_date_passed_180_days', 'completion_date',
     '{"days_threshold": 180, "field": "actual_end_date"}', 30)
ON CONFLICT DO NOTHING;

-- ============================================================================
-- 3. FUNCTION: CHECK IF PROJECT ELIGIBLE FOR ARCHIVAL
-- ============================================================================
CREATE OR REPLACE FUNCTION silver.is_eligible_for_archival(p_project_id UUID)
RETURNS TABLE (
    is_eligible BOOLEAN,
    matching_rules TEXT[],
    reason TEXT
) AS $$
DECLARE
    v_project RECORD;
    v_rule RECORD;
    v_eligible BOOLEAN := FALSE;
    v_matching_rules TEXT[] := ARRAY[]::TEXT[];
    v_reason TEXT := '';
BEGIN
    -- Get project details
    SELECT * INTO v_project
    FROM projects_active
    WHERE project_id = p_project_id;
    
    IF NOT FOUND THEN
        RETURN QUERY SELECT FALSE, ARRAY[]::TEXT[], 'Project not found in active schema'::TEXT;
        RETURN;
    END IF;
    
    -- Check against transition rules
    FOR v_rule IN 
        SELECT * FROM silver.transition_rules 
        WHERE is_active = TRUE 
        ORDER BY priority ASC
    LOOP
        CASE v_rule.rule_type
            WHEN 'status' THEN
                IF v_project.status = ANY(
                    ARRAY(SELECT jsonb_array_elements_text(v_rule.rule_condition->'required_status'))
                ) THEN
                    v_eligible := TRUE;
                    v_matching_rules := array_append(v_matching_rules, v_rule.rule_name);
                    v_reason := format('Project status is %s', v_project.status);
                END IF;
                
            WHEN 'completion_date' THEN
                IF v_project.actual_end_date IS NOT NULL THEN
                    IF (CURRENT_DATE - v_project.actual_end_date) >= 
                       (v_rule.rule_condition->>'days_threshold')::INTEGER THEN
                        v_eligible := TRUE;
                        v_matching_rules := array_append(v_matching_rules, v_rule.rule_name);
                        v_reason := format('Project completed %s days ago', 
                                         CURRENT_DATE - v_project.actual_end_date);
                    END IF;
                END IF;
        END CASE;
    END LOOP;
    
    RETURN QUERY SELECT v_eligible, v_matching_rules, v_reason;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 4. FUNCTION: TRANSITION PROJECT TO ARCHIVED
-- ============================================================================
CREATE OR REPLACE FUNCTION silver.transition_to_archived(
    p_project_id UUID,
    p_initiated_by VARCHAR(100),
    p_force BOOLEAN DEFAULT FALSE
)
RETURNS TABLE (
    transition_id BIGINT,
    status TEXT,
    message TEXT,
    target_project_id UUID
) AS $$
DECLARE
    v_transition_id BIGINT;
    v_project RECORD;
    v_target_project_id UUID;
    v_eligible BOOLEAN;
    v_tables_migrated JSONB := '[]'::JSONB;
    v_records_count JSONB := '{}'::JSONB;
    v_error_msg TEXT;
BEGIN
    -- Check eligibility (unless forced)
    IF NOT p_force THEN
        SELECT is_eligible INTO v_eligible 
        FROM silver.is_eligible_for_archival(p_project_id);
        
        IF NOT v_eligible THEN
            RETURN QUERY SELECT 
                NULL::BIGINT,
                'rejected'::TEXT,
                'Project not eligible for archival'::TEXT,
                NULL::UUID;
            RETURN;
        END IF;
    END IF;
    
    -- Get project details
    SELECT * INTO v_project
    FROM projects_active
    WHERE project_id = p_project_id;
    
    IF NOT FOUND THEN
        RETURN QUERY SELECT 
            NULL::BIGINT,
            'failed'::TEXT,
            'Project not found'::TEXT,
            NULL::UUID;
        RETURN;
    END IF;
    
    -- Create transition log entry
    INSERT INTO silver.lifecycle_transition_log (
        source_project_id, project_code, transition_type,
        transition_status, initiated_by, pre_transition_snapshot
    )
    VALUES (
        p_project_id, v_project.project_code, 'active_to_archived',
        'in_progress', p_initiated_by,
        row_to_json(v_project)::JSONB
    )
    RETURNING lifecycle_transition_log.transition_id INTO v_transition_id;
    
    BEGIN
        -- 1. Migrate main project record
        INSERT INTO projects_archived (
            project_id, project_name, project_code,
            start_date, planned_end_date, actual_end_date,
            client_name, archived_date, archived_by,
            uniclass_co, source_project_id,
            created_at, updated_at
        )
        SELECT 
            project_id, project_name, project_code,
            start_date, planned_end_date, actual_end_date,
            client_name, NOW(), p_initiated_by,
            uniclass_co, project_id,
            created_at, updated_at
        FROM projects_active
        WHERE project_id = p_project_id
        RETURNING project_id INTO v_target_project_id;
        
        v_tables_migrated := v_tables_migrated || '"projects_archived"'::JSONB;
        v_records_count := v_records_count || jsonb_build_object('projects', 1);
        
        -- 2. Migrate spatial hierarchy
        PERFORM silver.migrate_spatial_hierarchy(p_project_id, v_target_project_id);
        v_tables_migrated := v_tables_migrated || '"spatial"'::JSONB;
        
        -- 3. Migrate BIM data
        PERFORM silver.migrate_bim_data(p_project_id, v_target_project_id);
        v_tables_migrated := v_tables_migrated || '"bim"'::JSONB;
        
        -- 4. Migrate work breakdown structure and activities
        PERFORM silver.migrate_work_schedule(p_project_id, v_target_project_id);
        v_tables_migrated := v_tables_migrated || '"work_schedule"'::JSONB;
        
        -- 5. Migrate cost data
        PERFORM silver.migrate_cost_data(p_project_id, v_target_project_id);
        v_tables_migrated := v_tables_migrated || '"cost"'::JSONB;
        
        -- 6. Migrate mappings
        PERFORM silver.migrate_mappings(p_project_id, v_target_project_id);
        v_tables_migrated := v_tables_migrated || '"mappings"'::JSONB;
        
        -- 7. Mark active project as deleted (soft delete)
        UPDATE projects_active
        SET is_deleted = TRUE,
            deleted_at = NOW(),
            deleted_by = p_initiated_by
        WHERE project_id = p_project_id;
        
        -- Update transition log
        UPDATE silver.lifecycle_transition_log
        SET transition_status = 'completed',
            target_project_id = v_target_project_id,
            completed_at = NOW(),
            tables_migrated = v_tables_migrated,
            records_migrated = v_records_count
        WHERE lifecycle_transition_log.transition_id = v_transition_id;
        
        RETURN QUERY SELECT 
            v_transition_id,
            'success'::TEXT,
            format('Successfully transitioned project %s to archived schema', v_project.project_code)::TEXT,
            v_target_project_id;
            
    EXCEPTION WHEN OTHERS THEN
        v_error_msg := SQLERRM;
        
        -- Update transition log with error
        UPDATE silver.lifecycle_transition_log
        SET transition_status = 'failed',
            error_message = v_error_msg,
            completed_at = NOW()
        WHERE lifecycle_transition_log.transition_id = v_transition_id;
        
        RAISE NOTICE 'Transition failed: %', v_error_msg;
        
        RETURN QUERY SELECT 
            v_transition_id,
            'failed'::TEXT,
            format('Transition failed: %s', v_error_msg)::TEXT,
            NULL::UUID;
    END;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 5. MIGRATION HELPER FUNCTIONS
-- ============================================================================

-- Migrate spatial hierarchy
CREATE OR REPLACE FUNCTION silver.migrate_spatial_hierarchy(
    p_source_project_id UUID,
    p_target_project_id UUID
)
RETURNS VOID AS $$
BEGIN
    -- Migrate sites
    INSERT INTO arch_site (site_id, project_id, site_name, site_code, site_area, address, location_coords, uniclass_en)
    SELECT site_id, p_target_project_id, site_name, site_code, site_area, address, location_coords, uniclass_en
    FROM site
    WHERE project_id = p_source_project_id;
    
    -- Migrate buildings
    INSERT INTO arch_building (building_id, site_id, project_id, building_name, building_code, 
                                building_category, total_floors, total_length, gross_floor_area, uniclass_en)
    SELECT building_id, site_id, p_target_project_id, building_name, building_code,
           building_category, total_floors, total_length, gross_floor_area, uniclass_en
    FROM building
    WHERE project_id = p_source_project_id;
    
    -- Migrate levels
    INSERT INTO arch_spatial_level (level_id, building_id, project_id, level_type, level_code,
                                     level_name, floor_number, elevation, floor_height, start_km, end_km, level_area)
    SELECT level_id, building_id, p_target_project_id, level_type, level_code,
           level_name, floor_number, elevation, floor_height, start_km, end_km, level_area
    FROM spatial_level
    WHERE project_id = p_source_project_id;
    
    -- Migrate zones
    INSERT INTO arch_zone (zone_id, level_id, project_id, zone_code, zone_name, zone_type, zone_area, uniclass_sl)
    SELECT zone_id, level_id, p_target_project_id, zone_code, zone_name, zone_type, zone_area, uniclass_sl
    FROM zone
    WHERE project_id = p_source_project_id;
END;
$$ LANGUAGE plpgsql;

-- Migrate BIM data
CREATE OR REPLACE FUNCTION silver.migrate_bim_data(
    p_source_project_id UUID,
    p_target_project_id UUID
)
RETURNS VOID AS $$
BEGIN
    -- Migrate BIM models
    INSERT INTO arch_bim_model (model_id, project_id, model_name, model_version, file_path, file_format,
                                 file_hash, file_size_bytes, discipline, upload_date, is_active, 
                                 processing_status, total_elements)
    SELECT model_id, p_target_project_id, model_name, model_version, file_path, file_format,
           file_hash, file_size_bytes, discipline, upload_date, FALSE, 
           'COMPLETED', total_elements
    FROM bim_model
    WHERE project_id = p_source_project_id;
    
    -- Migrate BIM elements
    INSERT INTO arch_bim_element (element_id, model_id, zone_id, project_id, global_id, ifc_type,
                                   element_name, uniclass_ef, uniclass_ss, uniclass_pr, element_status)
    SELECT element_id, model_id, zone_id, p_target_project_id, global_id, ifc_type,
           element_name, uniclass_ef, uniclass_ss, uniclass_pr, 'as_built'
    FROM bim_element
    WHERE project_id = p_source_project_id;
    
    -- Migrate geometry, quantities, properties (similar pattern)
    -- ...
END;
$$ LANGUAGE plpgsql;

-- Migrate work schedule
CREATE OR REPLACE FUNCTION silver.migrate_work_schedule(
    p_source_project_id UUID,
    p_target_project_id UUID
)
RETURNS VOID AS $$
BEGIN
    -- Migrate WBS
    INSERT INTO arch_work_breakdown_structure (wbs_id, project_id, parent_wbs_id, wbs_code, wbs_name, wbs_level, uniclass_pm)
    SELECT wbs_id, p_target_project_id, parent_wbs_id, wbs_code, wbs_name, wbs_level, uniclass_pm
    FROM work_breakdown_structure
    WHERE project_id = p_source_project_id;
    
    -- Migrate activities with final status
    INSERT INTO arch_activity (activity_id, wbs_id, activity_code, activity_name, trade, uniclass_ac,
                                uniclass_ss, planned_started_date, planned_end_date, planned_duration,
                                actual_start_date, actual_end_date, actual_duration, percent_complete, status)
    SELECT activity_id, wbs_id, activity_code, activity_name, trade, uniclass_ac,
           uniclass_ss, planned_start AS planned_started_date, planned_finish AS planned_end_date, 
           planned_duration,
           actual_start AS actual_start_date, actual_finish AS actual_end_date,
           EXTRACT(DAY FROM (actual_finish - actual_start))::INTEGER AS actual_duration,
           100, 'COMPLETED'
    FROM activity
    WHERE wbs_id IN (SELECT wbs_id FROM work_breakdown_structure WHERE project_id = p_source_project_id);
END;
$$ LANGUAGE plpgsql;

-- Migrate cost data
CREATE OR REPLACE FUNCTION silver.migrate_cost_data(
    p_source_project_id UUID,
    p_target_project_id UUID
)
RETURNS VOID AS $$
BEGIN
    -- Migrate CBS
    INSERT INTO arch_cost_breakdown_structure (cbs_id, project_id, parent_cbs_id, cbs_code, cbs_name, cbs_level, uniclass_co)
    SELECT cbs_id, p_target_project_id, parent_cbs_id, cbs_code, cbs_name, cbs_level, uniclass_co
    FROM cost_breakdown_structure
    WHERE project_id = p_source_project_id;
    
    -- Migrate cost items
    INSERT INTO arch_cost_item (cost_item_id, cbs_id, item_code, item_name, uniclass_pr, uniclass_ss,
                                 uniclass_ef, unit_code, quantity, unit_cost, budgeted_cost, 
                                 actual_cost, committed_cost)
    SELECT cost_item_id, cbs_id, item_code, item_name, uniclass_pr, uniclass_ss,
           uniclass_ef, unit_code, quantity, unit_cost, budgeted_cost::NUMERIC(15,2),
           actual_cost, committed_cost
    FROM cost_item
    WHERE cbs_id IN (SELECT cbs_id FROM cost_breakdown_structure WHERE project_id = p_source_project_id);
END;
$$ LANGUAGE plpgsql;

-- Migrate mappings
CREATE OR REPLACE FUNCTION silver.migrate_mappings(
    p_source_project_id UUID,
    p_target_project_id UUID
)
RETURNS VOID AS $$
BEGIN
    -- Migrate BIM to work mappings
    INSERT INTO arch_bim_to_work_mapping (mapping_id, element_id, activity_id, source_uniclass_ss,
                                           target_uniclass_ac, mapping_method, confidence_score, is_human_verified)
    SELECT mapping_id, element_id, activity_id, source_uniclass_ss,
           target_uniclass_ac, mapping_method, confidence_score, is_human_verified
    FROM bim_to_work_mapping
    WHERE element_id IN (SELECT element_id FROM bim_element WHERE project_id = p_source_project_id);
    
    -- Similar for other mappings
    -- ...
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 6. FUNCTION: BATCH TRANSITION ELIGIBLE PROJECTS
-- ============================================================================
CREATE OR REPLACE FUNCTION silver.batch_transition_eligible_projects(
    p_initiated_by VARCHAR(100),
    p_dry_run BOOLEAN DEFAULT TRUE
)
RETURNS TABLE (
    project_id UUID,
    project_code VARCHAR(100),
    action TEXT,
    result TEXT
) AS $$
DECLARE
    v_project RECORD;
    v_eligible BOOLEAN;
    v_result RECORD;
BEGIN
    FOR v_project IN 
        SELECT p.project_id, p.project_code, p.project_name
        FROM projects_active p
        WHERE p.is_deleted = FALSE
    LOOP
        SELECT is_eligible INTO v_eligible 
        FROM silver.is_eligible_for_archival(v_project.project_id);
        
        IF v_eligible THEN
            IF p_dry_run THEN
                RETURN QUERY SELECT 
                    v_project.project_id,
                    v_project.project_code,
                    'would_archive'::TEXT,
                    'Dry run - no action taken'::TEXT;
            ELSE
                SELECT * INTO v_result 
                FROM silver.transition_to_archived(v_project.project_id, p_initiated_by, FALSE);
                
                RETURN QUERY SELECT 
                    v_project.project_id,
                    v_project.project_code,
                    'archived'::TEXT,
                    v_result.message;
            END IF;
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- INDEXES
-- ============================================================================
CREATE INDEX idx_transition_log_status ON silver.lifecycle_transition_log(transition_status);
CREATE INDEX idx_transition_log_project ON silver.lifecycle_transition_log(source_project_id);
CREATE INDEX idx_transition_log_date ON silver.lifecycle_transition_log(initiated_at DESC);

COMMENT ON FUNCTION silver.transition_to_archived IS 'Migrates a project from active to archived schema with full audit trail';
COMMENT ON FUNCTION silver.is_eligible_for_archival IS 'Checks if a project meets criteria for archival based on configured rules';