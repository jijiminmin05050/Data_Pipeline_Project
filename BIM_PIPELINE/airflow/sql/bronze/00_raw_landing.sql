-- ============================= BRONZE LAYER: RAW LANDING ============================= --
-- Purpose: initial landing szone for raw BIM data from uploaded folders
-- Handles: File metadata, raw content, ingestion tracking, schema detection
-- Strategy: accept everything, validate nothing

CREATE SCHEMA IF NOT EXISTS bronze;

-- ================================ FILE INGESTION LOG ================================ --
CREATE TABLE IF NOT EXISTS bronze.file_ingestion_log (
    ingestion_id BIGSERIAL PRIMARY KEY,
    file_name TEXT NOT NULL,
    file_path TEXT NOT NULL,
    file_size_bytes BIGINT,
    file_hash TEXT, -- SHA26 for duplication
    file_type TEXT, -- e.g. "IFC", "Revit", "Navisworks" 
    upload_time TIMESTAMPTZ DEFAULT NOW(),
    source_folder TEXT, -- e.g. "active_uploads"
    ingestion_status TEXT DEFAULT 'pending' CHECK (ingestion_status IN ('pending', 'processing', 'completed', 'failed')),
    error_message TEXT,
    metadata JSONB, 
    processed_timestamp TIMESTAMPTZ,
    UNIQUE(file_hash) -- prevent duplicates based on content
);

-- ================================ RAW FILE CONTENT ================================ --
CREATE TABLE IF NOT EXISTS bronze.raw_file_content (
    raw_id BIGSERIAL PRIMARY KEY,
    ingestion_id BIGINT REFERENCES bronze.file_ingestion_log(ingestion_id),
    project_type TEXT, --active or archived 
    raw_payload JSONB NOT NULL,
    detected_schema_version TEXT,
    project_code TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    is_processed BOOLEAN DEFAULT FALSE,
    processing_errors TEXT[],
    data_completeness_score NUMERIC(5,2)
);

-- ================================ SCHEMA DETECTION RULES ================================ --
CREATE TABLE IF NOT EXISTS bronze.schema_detection_rules (
    rule_id SERIAL PRIMARY KEY,
    rule_name TEXT NOT NULL,
    rule_type TEXT NOT NULL, 
    detection_patttern JSONB NOT NULL,
    target_schema TEXT NOT NULL,
    priority INTEGER DEFAULT 100,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Insertt default detection rules
INSERT INTO bronze.schema_detection_rules (rule_name, rule_type, detection_patttern, target_schema, priority) VALUES
('archived_date_field', 'field_presence',
'{"required_fields": ["archived_date", "archived by"]}', 'archived', 5),
('completion_indicators','field_presence',
'{"required_fields": ["actual_end_date", "final_status"]}', 'archived', 10),
('archived_status_value','field_value',
'{"field": "status", "values": ["archived", "completed","suspended", "cancelled"]}', 'archived', 15),
('archived_folder_pattern','pattern_match',
'{"path_pattern": ["*/archived/*", "*/completed/*","*/closed/*"]}', 'archived', 25),
('active_status_value','field_value',
'{"field": "status", "values": ["ACTIVE", "TENDER", "DESIGN", "CONSTRUCTION", "IN_PROGRESS"]}', 'active', 45)
ON CONFLICT DO NOTHING;

-- ================================ DATA QUALITY ISSUES LOG ================================ --
CREATE TABLE IF NOT EXISTS bronze.data_quality_issues (
    issue_id BIGSERIAL PRIMARY KEY,
    raw_id BIGINT REFERENCES bronze.raw_file_content(raw_id),
    ingestion_id BIGINT REFERENCES bronze.file_ingestion_log(ingestion_id),
    issue_type TEXT NOT NULL, -- e.g. "missing_field", "invalid_value",
    severity TEXT NOT NULL CHECK (severity IN ('critical', 'warning', 'info')),
    issue_description TEXT,
    affected_fields TEXT[],
    detected_at TIMESTAMPTZ DEFAULT NOW(),
    revealed BOOLEAN DEFAULT FALSE
);

-- =============================== MAIN INGESTION FUNCTION =============================== --
CREATE OR REPLACE FUNCTION bronze.ingest_file_data(
    p_file_path TEXT,
    p_file_name TEXT,
    p_file_size_content JSONB,
    p_source_folder TEXT DEFAULT NULL,
    p_file_size BIGINT DEFAULT NULL
)
RETURN TABLE (
    ingestion_id BIGINT,
    raw_id BIGINT,
    detected_type TEXT,
    status TEXT
) AS $$
DECLARE
    v_ingestion_id BIGINT;
    v_raw_id BIGINT;
    v_file_hash TEXT;
    v_detected_type TEXT;
    v_schema_version TEXT;
    v_project_code TEXT;
BEGIN
v_file_hash := encode(digest(p_file_content::TEXT, 'sha256'), 'hex');
-- Insert into ingestion log
    INSERT INTO bronze.file_ingestion_log (
        file_path, file_name, file_size_bytes, file_hash,
        source_folder, ingestion_status
    )
    VALUES (
        p_file_path, p_file_name, p_file_size, v_file_hash,
        p_source_folder, 'processing'
    )
    ON CONFLICT (file_hash) DO UPDATESET upload_timestamp = NOW ()
    RETURNING bronze.file_ingestion_log.ingestion_id INTO v_ingestion_id;

    v_detected_type := bronze.detect_project_type(p_file_content, p_source_folder);
    v_schema_version := 'v1.0';
    v_project_code := p_file_content  ->> 'project_code';

    INSERT INTO bronze.raw_project_data (
        ingestion_id, project_type, raw_payload,
        detected_schema_version, project_code
    )
    VALUES ( 
        v_ingestion_id, v_detected_type, p_file_content,
        v_schema_version, v_project_code
    )
    RETURNING bronze.raw_project_data.raw_id INTO v_raw_id;

    UPDATE bronze.file_ingestion_log 
    SET ingestion_status = 'completed', processed_timestamp = NOW()
    WHERE bronze.file_ingestion_log.ingestion_id = v_ingestion_id;

    RETURN QUERY SELECT v_ingestion_id, v_raw_id, v_detected_type, 'success' :: TEXT;

EXCEPTION WHEN OTHERS THEN
    UPDATE bronze.file_ingestion_log
    SET ingestion_status = 'failed', error_message = SQLERRM
    WHERE bronze.file_ingestion_log.ingestion_id = v_ingestion_id;

    RETURN QUERY SELECT v_ingestion_id, NULL::BIGINT, NULL::TEXT, 'failure'::TEXT;
END;
$$ LANGUAGE plpgsql;

-- =============================== PROJECT TYPE DETECTION FUNCTION =============================== --
CREATE OR REPLACE FUNCTION bronze.detect_project_type (
    p_payload JSONB,
    p_source_folder TEXT DEFAULT NULL
)
RETURNS TEXT AS $$ 
DECLARE
    v_rule RECORD;
    v_pattern JSONB;
    v_has_all_fields BOOLEAN;
    v_field_name TEXT;

BEGIN
    FOR v_rule IN
        SELECT * FROM bronze.schema_detection_rules 
        WHERE is_active = TRUE
        ORDER BY priority ASC
    LOOP
        v_pattern := v_rule_detection_pattern;

        CASE v_rule.rule_type
            WHEN 'failed_presence' THEN
                v_has_all_fields := TRUE;
                FOR v_field_name IN SELECT jsonb_array_elements_text(v_pattern -> 'required_fields')
                LOOP
                    IF NOT (p_payload ? v_field_name) THEN
                        v_has_all_fields := FALSE;
                        EXIT;
                    END IF;
                END LOOP;
                IF v_has_all_fields THEN
                    RETURN v_rule.target_schema;
                END IF;
            WHEN 'field_value' THEN
                IF p_payload ? (v_pattern->>'field') THEN
                    IF (p_payload->>(v_pattern->>'field')) = ANY (
                        ARRAY(SELECT jsonb_array_elements_text(v_pattern->'values'))
                    ) THEN
                        RETURN v_rule.target_schema;
                    END IF;
                END IF;
    
            WHEN 'pattern_match' THEN
                IF p_source_folder IS NOT NULL THEN
                    IF p_source_folder ~* ANY (
                        ARRAY (SELECT jsonb_array_elements_text(v_pattern->'path_patterns'))
                    ) THEN
                        RETURN v_rule.target_schema;
                    END IF;
                END IF;
        END CASE;
    END LOOP;

    RETURN 'active'; -- default
END;
$$ LANGUAGE plpgsql;

-- ============================== INDEXES FOR PERFORMANCE ============================== --
CREATE INDEX idx_file_ingestion_status ON bronze.file_ingestion_log (ingestion_status);
CREATE INDEX idx_raw_data_processed ON bronze.raw_file_content (is_processed) WHERE is_processed = FALSE;
CREATE INDEX raw_data_type ON bronze.raw_project_data (project_type);
CREATE INDEX idx_raw_payload_gin ON bronze.raw_project_data USING GIN(raw_payload);