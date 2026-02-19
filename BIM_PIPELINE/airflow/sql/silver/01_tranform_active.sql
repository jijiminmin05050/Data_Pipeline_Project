-- ===================== SILVER LAYER: TRANSFORM ACTIVE ===================== --
-- Purpose: Transform and validate bronze data into active project schema
-- Handles: Data cleaning, enrichment, validation, and UUID generation
-- Strategy: Clean, validate, enrich (silver principle)

CREATE SCHEMA IF NOT EXISTS silver;

-- ================================ 1. TRANSFORMATION STAGING FOR ACTIVE PROJECTS ================================ --
CREATE TABLE IF NOT EXISTS silver.active_projects_staging (
    stagging_id BIGSERIAL PRIMARY KEY,
    raw_id BIGINT REFERENCES bronze.raw_file_content(raw_id),

    --project core fields
    project_id UUID ,
    project_name VARCHAR(255),
    project_code VARCHAR(50),
    project_type VARCHAR(100),
    client_name VARCHAR(255),
    start_date DATE,
    planned_end_date DATE,
    actual_end_date DATE,
    status VARCHAR(50) DEFAULT 'TENDER' CHECK (status IN ('TENDER', 'DESIGN','CONSTRUCTION','COMPLETED','SUSPENDED','CANCELLED')),
    total_budget MONEY,
    location_lat NUMERIC(10,8),
    location_lng NUMERIC(11,8),
    uniclass_co VARCHAR(20) CHECK (uniclass_co ~* '^[Cc][Oo](_[0-9]{2}){1,4}$'),

    --metadata
    original_payload JSONB,
    validation_status TEXT DEFAULT 'pending',
    validation_errors JSONB DEFAULT '[]'::JSONB,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    processed BOOLEAN DEFAULT FALSE,
    target_project_id UUID
);

-- ================================ 2. SPATIAL HIERARCHY STAGING ================================ --
CREATE TABLE IF NOT EXISTS silver.active_spatial_staging(
    stagging_id BIGSERIAL PRIMARY KEY,
    raw_id BIGINT REFERENCES bronze.raw_file_content(raw_id),
    project_code VARCHAR(50),
    spatial_type TEXT CHECK (spatial_type IN ('site', 'building', 'level', 'zone')),
    spatial_data JSONB,
    parent_code TEXT,
    validation_status TEXT DEFAULT 'pending',
    processed BOOLEAN DEFAULT FALSE
);

-- ================================ 3. BIM ELEMENTS STAGING ================================ --
CREATE TABLE IF NOT EXISTS silver.active_bim_staging (
    stagging_id BIGSERIAL PRIMARY KEY,
    raw_id BIGINT REFERENCES bronze.raw_file_content(raw_id),
    project_code VARCHAR(50),
    element_type TEXT, -- e.g. "IfcWall", "IfcDoor"
    element_data JSONB,
    validation_status TEXT DEFAULT 'pending',
    processed BOOLEAN DEFAULT FALSE
);

-- ================================ 4. TRANSFORM ACTIVE PROJECTS - MAIN PIPELINE ================================ --
CREATE OR REPLACE FUNCTION silver.transform_active_projects()
RETURNS TABLE (
    processed_count INTEGER,
    success_count INTEGER,
    failed_count INTEGER
) AS $$
DECLARE
    v_raw_record RECORD;
    v_processed INTEGER := 0;
    v_success INTEGER := 0;
    v_failed INTEGER := 0;
    v_staging_id BIGINT;
    v_validation_errors JSONB;
BEGIN
    FOR v_raw_record IN
        SELECT * FROM bronze.raw_project_dataWHERE project_type = 'active'
        AND is_processed = FALSE
        ORDER BY created_at ASC
        LIMIT 100
    LOOP
    v_processed := v_processed + 1;
        BEGIN
        -- Validate project data
            v_validation_errors := silver.validate_active_project(v_raw_record.raw_payload);

            -- Insert in staging with validation results
            INSERT INTO silver.active_projects_staging (
                raw_id, 
                project_id,
                project_name,
                project_code,
                project_type,
                client_name,
                start_date,
                planned_end_date,
                actual_end_date,
                status,
                total_budget,
                location_lat,
                location_lng,
                uniclass_co,
                original_payload,
                validation_status,
                validation_errors
            )
            SELECT
                v_raw_record.raw_id,
                COALESCE((v_raw_record.raw_payload ->> 'project_id')::UUID, gen_random_uuid()),
                v_raw_record.raw_payload ->> 'project_name',
                v_raw_record.raw_payload ->> 'project_code',
                v_raw_record.raw_payload ->> 'project_type',

                v_raw_record.raw_payload ->> 'client_name',
                (v_raw_record.raw_payload ->> 'start_date')::DATE,
                (v_raw_record.raw_payload ->> 'planned_end_date')::DATE,
                (v_raw_record.raw_payload ->> 'actual_end_date')::DATE,
                COALESCE(v_raw_record.raw_payload ->> 'status', 'TENDER'),
                (v_raw_record.raw_payload ->> 'total_budget')::MONEY,
                (v_raw_record.raw_payload ->> 'location_lat')::NUMERIC(10,8),
                (v_raw_record.raw_payload ->> 'location_lng')::NUMERIC(11,8),
                v_raw_record.raw_payload ->> 'uniclass_co',
                v_raw_record.raw_payload,
                CASE WHEN jsonb_array_length(v_validation_errors) = 0 THEN 'validated' ELSE 'failed' END,
                v_validation_errors
            RETURNING stagging_id INTO v_staging_id;

            -- Extract spatial hierechy if present
            IF v_raw_record.raw_payload ? 'bim_models' THEN
                PERFORM silver.extract_spatial_hierarchy (
                    v_raw_record.raw_id,
                    v_raw_record.raw_payload->> 'project_code',
                    v_raw_record.raw_payload
                );
            END IF;

            --Mark raw record as processed
            UPDATE bronze.raw_project_data
            SET is_processed = TRUE
            WHERE raw_id = v_raw_record.raw_id;

            IF jsonb_array_length(v_validation_errors) = 0 THEN
                v_success := v_success + 1;
            ELSE
                v_failed := v_failed + 1;
                -- LOG validation errors for monitoring
                INSERT INTO bronze.data_quality_issues (
                    raw_id, issue_type,severity, issue_description
                ) 
                SELECT 
                    v_raw_record.raw_id,
                    'validation_failed',
                    'critical',
                    error->>'message'
                FROM jsonb_array_elements(v_validation_errors) AS error;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_failed := v_failed + 1;
            UPDATE bronze.raw_project_data
            SET processing_errors = ARRAY_APPEND(processing_errors, SQLERRM)
            WHERE raw_id = v_raw_record.raw_id;
        END;
    END LOOP;

    RETURN QUERY SELECT v_processed, v_success, v_failed;

END;
$$ LANGUAGE plpgsql;

--=============================== 5. VALIDATION FUNCTION FOR ACTIVE PROJECTS =============================== --
CREATE OR REPLACE FUNCTION silver.validate_active_project(p_payload JSONB)
RETURN JSONB AS $$
DECLARE
    v_errors JSONB := '[]'::JSONB;
BEGIN
    --REUIRED FIELDS CHECK
    IF NOT (p_payload ? 'project_name') OR (p_payload ->> 'project_name') IS NULL OR (p_payload ->> 'project_name') = '' THEN
        v_errors := v_errors || jsonb_build_object('field', 'project_name', 'message', 'REQUIRED FIELD MISSING');
    END IF;

    IF NOT (p_payload ? 'project_code') OR (p_payload ->> 'project_code') IS NULL OR (p_payload ->> 'project_code') = '' THEN
        v_errors := v_errors || jsonb_build_object('field', 'project_code', 'message', 'REQUIRED FIELD MISSING');
    END IF;

    --DATE VALIDATION
    IF (p_payload ? 'start_date') AND (p_payload ? 'planned_end_date') THEN
        IF (p_payload ->> 'start_date')::DATE > (p_payload ->> 'planned_end_date')::DATE THEN
            v_errors := v_errors || jsonb_build_object('field','dates', 'message', 'PLANNED END DATE CANNOT BE BEFORE START DATE');
        END IF;
    END IF;

    --Uniclass format validation
    IF (p_payload ? 'uniclass_co') THEN
        IF NOT (p_payload ->> 'uniclass_co' ~* '^Co(_[0-9]{2}){1,4}$') THEN
            v_errors := v_errors || jsonb_build_object('field','uniclass_co', 'message', 'UNICLASS CO CODE FORMAT INVALID');
        END IF;
    END IF;

    RETURN v_errors;
END;
$$ LANGUAGE plpgsql;

-- =============================== 6. SPATIAL HIERARCHY EXTRACTION FUNCTION =============================== --
CREATE OR REPLACE FUNCTION silver.extract_spatial_hierarchy(
    p_raw_id BIGINT,
    p_project_code VARCHAR(50),
    p_payload JSONB
)
RETURNS VOID AS $$
DECLARE
    v_site JSONB;
    v_building JSONB;
    v_level JSONB;
    v_zone JSONB;
BEGIN
--Extract sites
    IF p_payload ? 'sites' THEN
        FOR v_site IN SELECT * FROM jsonb_array_elements(p_payload -> 'sites')
        LOOP
            INSERT INTO silver.active_spatial_staging (
                raw_id, project_code, spatial_type, spatial_data
            ) VALUES (
                p_raw_id, p_project_code, 'site', v_site
            );
        END LOOP;
    END IF;

--Extract buildings
    IF p_payload ? 'buildings' THEN
        FOR v_building IN SELECT * FROM jsonb_array_elements(p_payload -> 'buildings')
        LOOP
            INSERT INTO silver.active_spatial_staging (
                raw_id, project_code, spatial_type, spatial_data, parent_code
            )
            VALUES (p_raw_id, p_project_code, 'building', v_building, v_building->>'site_code');
        END LOOP;
    END IF;

--Extract levels
    IF p_payload ? 'levels' THEN
        FOR v_level IN SELECT * FROM jsonb_array_elements(p_payload -> 'levels')
        LOOP
            INSERT INTO silver.active_spatial_staging (
                raw_id, project_code, spatial_type, spatial_data, parent_code
            )
            VALUES (p_raw_id, p_project_code, 'level', v_level, v_level->>'building_code');
        END LOOP;
    END IF;
--Extract zones
    IF p_payload ? 'zones' THEN
        FOR v_zone IN SELECT * FROM jsonb_array_elements(p_payload -> 'zones')
        LOOP
            INSERT INTO silver.active_spatial_staging (
                raw_id, project_code, spatial_type, spatial_data, parent_code
            )
            VALUES (p_raw_id, p_project_code, 'zone', v_zone, v_zone->>'level_code');
        END LOOP;
    END IF;

END;
$$ LANGUAGE plpgsql;

-- =============================== 7. BIM ELEMENTS EXTRACTION FUNCTION =============================== --
CREATE OR REPLACE FUNCTION silver.extract_bim_data (
    p_raw_id BIGINT,
    p_project_code VARCHAR(50),
    p_payload JSONB
)
RETURNS VOID AS $$
DECLARE
    v_model JSONB;
    v_element JSONB;
BEGIN
    IF p_payload ? 'bim_models' THEN
        FOR v_model IN SELECT * FROM jsonb_array_elements(p_payload -> 'bim_models')
        LOOP
            INSERT INTO silver.active_bim_staging (
                raw_id, project_code, element_type, element_data
            )
            VALUES (p_raw_id, p_project_code, 'model', v_model);
        END LOOP;
    END IF;

    -- Extract BIM elements
    IF p_payload ? 'bim_elements' THEN
        FOR v_element IN SELECT * FROM jsonb_array_elements(p_payload -> 'bim_elements')
        LOOP
            INSERT INTO silver.active_bim_staging (
                raw_id, project_code, element_type, element_data
            )
            VALUES (p_raw_id, p_project_code, 'element', v_element);
        END LOOP;
    END IF;
END;
$$ LANGUAGE plpgsql;

-- =============================== 8. LOAD TO ACTIVE SCHEMA FUNCTION =============================== --
CREATE OR REPLACE FUNCTION silver.load_to_active_schema()
RETURNS TABLE (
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
        SELECT * FROM silver.active_projects_staging
        WHERE validation_status = 'validated'
        AND processed = FALSE
        ORDER BY created_at ASC
    LOOP
        BEGIN
            -- Check if project already exists in active schema
            SELECT EXISTS (
                SELECT 1 FROM projects_active 
                where project_code = v_staging.project_code
            ) INTO v_exists;

            -- Upsert into projects_active
            INSERT INTO projects_active (
                project_id, project_name, project_code, project_type,
                client_name, start_date, planned_end_date, actual_end_date,
                status, total_budget, location_lat, location_lng, uniclass_co,
                created_at, updated_at
            )
            VALUES (
                COALESCE (v_staging.project_id, gen_random_uuid()),
                v_staging.project_name,
                v_staging.project_code,
                v_staging.project_type,
                v_staging.client_name,
                v_staging.start_date,
                v_staging.planned_end_date,
                v_staging.actual_end_date,
                v_staging.status,
                v_staging.total_budget,
                v_staging.location_lat,
                v_staging.location_lng,
                v_staging.uniclass_co,
                NOW(),
                NOW()
            )
            ON CONFLICT (project_code) DO UPDATE SET
                project_name = EXCLUDED.project_name,
                project_type = EXCLUDED.project_type,
                client_name = EXCLUDED.client_name,
                start_date = EXCLUDED.start_date,
                planned_end_date = EXCLUDED.planned_end_date,
                actual_end_date = EXCLUDED.actual_end_date,
                status = EXCLUDED.status,
                total_budget = EXCLUDED.total_budget,
                location_lat = EXCLUDED.location_lat,
                location_lng = EXCLUDED.location_lng,
                uniclass_co = EXCLUDED.uniclass_co,
                updated_at = NOW()
            RETURNING project_id INTO v_staging.target_project_id;

            -- UPDATE STAGING WITH TARGET PROJECT ID AND PROCESSED FLAG
            UPDATE silver.active_projects_staging
            SET processed = TRUE,
                target_project_id = v_stagng.target_project_id
            WHERE stagging_id = v_staging.stagging_id;

            -- Load spatial hierarchy
            PERFORM silver.load_spatial_hierarchy(v_staging.raw_id, v_staging.target_project_id);

            -- Load BIM data
            PERFORM silver.load_bim_data(v_staging.raw_id, v_staging.target_project_id);

            IF v_exists THEN
                v_updated := v_updated + 1;
            ELSE
                v_loaded := v_loaded + 1;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_failed := v_failed + 1;
            UPDATE silver.active_projects_staging
            SET validation_errors = validation_errors || jsonb_build_object('field', 'load_error', 'message', SQLERRM)
            WHERE staging_id = v_staging.staging_id;
        END;
    END LOOP;

    RETURN QUERY SELECT v_loaded, v_updated, v_failed;
END;
$$ LANGUAGE plpgsql;

-- =============================== 9. LOAD SPATIAL HIERARCHY FUNCTION =============================== --
CREATE OR REPLACE FUNCTION silver.load_spatial_hierarchy(p_raw_id BIGINT, p_project_id UUID)
RETURNS VOID AS $$
DECLARE
    v_spatial RECORD;
    v_site_id UUID;
    v_building_id UUID;
    v_level_id UUID;
BEGIN
    FOR v_spatial IN
        SELECT * FROM silver.active_spatial_staging
        WHERE raw_id = p_raw_id AND processed = FALSE
        ORDER BY 
            CASE spatial_type
                WHEN 'site' THEN 1
                WHEN 'building' THEN 2
                WHEN 'level' THEN 3
                WHEN 'zone' THEN 4
            END 
    LOOP
        CASE v_spatial.spatial_type
            WHEN 'site' THEN
                INSERT INTO site (
                    project_id, site_name, site_code, site_area, address, uniclass_co
                )
                VALUES (
                    p_project_id,
                    v_spatial.spatial_data->>'site_name',
                    v_spatial.spatial_data->>'site_code',
                    (v_spatial.spatial_data->>'site_area')::NUMERIC(12,2),
                    v_spatial.spatial_data->>'address',
                    v_spatial.spatial_data->>'uniclass_co'
                )
                ON CONFLICT (project_id, site_code) DO UPDATE 
                SET site_name = EXCLUDED.site_name,
                    site_area = EXCLUDED.site_area,
                    updated_at = NOW();
                    
            WHEN 'building' THEN
                INSERT INTO building (
                    project_id, site_id, building_name, building_code , gross_floor_area, total_length, 
                    total_floors, uniclass_en
                )
                VALUES (
                    p_project_id,
                    v_site_id,
                    v_spatial.spatial_data->>'building_name',
                    v_spatial.spatial_data->>'building_code',
                    (v_spatial.spatial_data->>'gross_floor_area')::NUMERIC(12,2),
                    v_spatial.spatial_data->>'total_length',
                    (v_spatial.spatial_data->>'total_floors')::INT,
                    v_spatial.spatial_data->>'uniclass_en'
                )
                ON CONFLICT (project_id, building_code) DO UPDATE
                SET building_name = EXCLUDED.building_name,
                    gross_floor_area = EXCLUDED.gross_floor_area,
                    total_length = EXCLUDED.total_length,
                    total_floors = EXCLUDED.total_floors,
                    updated_at = NOW();
            WHEN 'level' THEN
                INSERT INTO level (
                    project_id, building_id, level_name, level_code, floor_height, level_area, 
                    floor_number, elevation, start_km, end_km
                )
                VALUES (
                    p.project_id,
                    v_building_id,
                    v_spatial.spatial_data->>'level_name',
                    v_spatial.spatial_data->>'level_code',
                    (v_spatial.spatial_data->>'floor_height')::NUMERIC(6,2),
                    (v_spatial.spatial_data->>'level_area')::NUMERIC(12,2),
                    (v_spatial.spatial_data->>'floor_number')::INT,
                    (v_spatial.spatial_data->>'elevation')::NUMERIC(10,2),
                    (v_spatial.spatial_data->>'start_km')::NUMERIC(10,3),
                    (v_spatial.spatial_data->>'end_km')::NUMERIC(10,3)
                )
                ON CONFLICT (project_id, building_id, level_code) DO UPDATE
                SET level_name = EXCLUDED.level_name,
                    floor_height = EXCLUDED.floor_height,
                    level_area = EXCLUDED.level_area,
                    floor_number = EXCLUDED.floor_number,
                    elevation = EXCLUDED.elevation,
                    start_km = EXCLUDED.start_km,
                    end_km = EXCLUDED.end_km,
                    updated_at = NOW();
            WHEN 'zone' THEN
                INSERT INTO zone (
                    project_id, level_id, zone_name, zone_code, zone_area, uniclass_sl
                )
                VALUES (
                    p_project_id,
                    v_level_id,
                    v_spatial.spatial_data->>'zone_name',
                    v_spatial.spatial_data->>'zone_code',
                    (v_spatial.spatial_data->>'zone_area')::NUMERIC(12,2),
                    v_spatial.spatial_data->>'uniclass_sl'
                )
                ON CONFLICT (project_id, level_id, zone_code) DO UPDATE
                SET zone_name = EXCLUDED.zone_name,
                    zone_area = EXCLUDED.zone_area,
                    uniclass_sl = EXCLUDED.uniclass_sl,
                    updated_at = NOW();
        END CASE;

        -- Mark spatial record as processed
        UPDATE silver.active_spatial_staging
        SET processed = TRUE
        WHERE staging_id = v_spatial.staging_id;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

-- =============================== 10. LOAD BIM DATA FUNCTION =============================== --
CREATE OR REPLACE FUNCTION silver.load_bim_data(
    p_raw_id BIGINT,
    p_project_id UUID
)
RETURNS VOID AS $$
BEGIN
    NULL; -- Placeholder for BIM data loading logic, which would depend on the specific schema of the BIM data and target tables
END;
$$ LANGUAGE plpgsql;

-- ================================ 11. Main ============================================= --
CREATE OR REPLACE FUNCTION silver.run_active_pipeline()
RETURNS VOID AS $$
DECLARE
    v_transform_result RECORD;
    v_load_result RECORD;
BEGIN
    SELECT * INTO v_transform_result FROM silver.transform_active_projects();
    SELECT * INTO v_load_result RECORD;

    RETURN jsonb_build_object(
        'pipeline', 'active_projects',
        'timestamp', NOW(),
        'transform', jsonb_build_object(
            'processed', v_transform_result.processed_count,
            'success', v_transform_result.success_count,
            'failed', v_transform_result.failed_count    
        ),
        'load',jsonb_build_object(
            'loaded', v_load_result.loaded_count,
            'updated', v_load_result.updated_count,
            'failed', v_load_result.failed_count
        )
    );
END;
$$ LANGUAGE plpgsql;

-- =============================== INDEXES ================================ --
CREATE INDEX idx_active_staging_validation ON silver.active_projects_staging(validation_status)
    WHERE processed = FALSE;
CREATE INDEX idx_active_staging_raw ON silver.active_projects_staging(raw_id);
CREATE INDEX idx_spatial_staging_type ON silver.active_spatial_staging(spatial_type);
CREATE INDEX idx_bim_staging_type ON silver.active_bim_staging(element_type);