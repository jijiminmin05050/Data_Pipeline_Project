-- =============================================================
-- sql/02_schema_archived.sql
-- Archived projects schema
-- =============================================================

-- ============================================================
-- ARCHIVED PROJECT ROOT
-- ============================================================

CREATE TABLE IF NOT EXISTS projects_archived (
    project_id UUID PRIMARY KEY,
    project_name VARCHAR(255) NOT NULL,
    project_code VARCHAR(100) UNIQUE NOT NULL,
    start_date DATE,
    planned_end_date DATE,
    actual_end_date DATE,
    client_name VARCHAR(255),
    archived_date TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    archived_by VARCHAR(100) NOT NULL,
    uniclass_co VARCHAR(20) CHECK (uniclass_co ~* '^Co(_[0-9]{2}){1,4}$'),
    project_sector VARCHAR(100), -- Project sector: healthcare, commercial, residential, industrial, education, etc
    
    source_project_id UUID,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================================
-- SPATIAL HIERARCHY (archived)
-- ============================================================

CREATE TABLE IF NOT EXISTS arch_site (
    site_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    site_type VARCHAR(100),
    site_code VARCHAR(50) NOT NULL,
    site_area NUMERIC(12,2),
    address VARCHAR(255),
    location_coords GEOMETRY(Point, 4326),
    uniclass_en VARCHAR(20) CHECK (uniclass_en ~* '^EN(_[0-9]{2}){1,4}$'),
    
    UNIQUE(project_id, site_code),
    CONSTRAINT chk_arch_site_area CHECK (site_area IS NULL OR site_area > 0)
);

CREATE TABLE IF NOT EXISTS arch_building (
    building_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    site_id UUID NOT NULL REFERENCES arch_site(site_id) ON DELETE RESTRICT,
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    building_name VARCHAR(100),
    building_code VARCHAR(50) NOT NULL,
    building_category VARCHAR(100) DEFAULT 'GENERAL' CHECK (building_category IN ('RESIDENTIAL','COMMERCIAL','INDUSTRIAL','INSTITUTIONAL','MIXED_USE','GENERAL')),
    
    -- vertical-specific
    total_floors INTEGER,
    
    -- linear specific
    total_length NUMERIC(12,2),
    
    gross_floor_area NUMERIC(12,2),
    uniclass_en VARCHAR(20) CHECK (uniclass_en ~* '^EN(_[0-9]{2}){1,4}$'),
    
    UNIQUE(site_id, building_code),
    CONSTRAINT chk_arch_bldg_area CHECK (gross_floor_area IS NULL OR gross_floor_area > 0)
);

CREATE TABLE IF NOT EXISTS arch_spatial_level (
    level_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building_id UUID NOT NULL REFERENCES arch_building(building_id) ON DELETE RESTRICT,
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    
    -- Discriminator
    level_type VARCHAR(50) NOT NULL CHECK (level_type IN ('VERTICAL','LINEAR','AREA')),
    level_code VARCHAR(50) NOT NULL,
    level_name VARCHAR(100),
    
    -- Vertical columns
    floor_number INTEGER,
    elevation NUMERIC(10,3),
    floor_height NUMERIC(8,3),
    
    -- Linear columns
    start_km NUMERIC(12,3),
    end_km NUMERIC(12,3),
    
    -- Common BIM data
    level_area NUMERIC(12,2),
    
    UNIQUE(building_id, level_code),
    CONSTRAINT chk_arch_level_area CHECK (level_area IS NULL OR level_area > 0),
    CONSTRAINT chk_arch_level_height CHECK (floor_height IS NULL OR floor_height > 0)
);

CREATE TABLE IF NOT EXISTS arch_zone (
    zone_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    level_id UUID NOT NULL REFERENCES arch_spatial_level(level_id) ON DELETE RESTRICT,
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    zone_code VARCHAR(50),
    zone_name VARCHAR(100),
    zone_type VARCHAR(100),
    zone_area NUMERIC(12,2),
    uniclass_sl VARCHAR(20) CHECK (uniclass_sl ~* '^SL(_[0-9]{2}){1,4}$'),
    
    UNIQUE(level_id, zone_code),
    CONSTRAINT chk_arch_zone_area CHECK (zone_area IS NULL OR zone_area > 0)
);

-- ============================================================
-- BIM DOMAIN (archived)
-- ============================================================

CREATE TABLE IF NOT EXISTS arch_bim_model (
    model_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    model_name VARCHAR(100),
    model_version VARCHAR(50),
    file_path TEXT,
    file_format VARCHAR(50),
    file_hash VARCHAR(64),
    file_size_bytes BIGINT,
    discipline VARCHAR(100),
    upload_date TIMESTAMP,
    is_active BOOLEAN DEFAULT FALSE,
    processing_status VARCHAR(50) DEFAULT 'COMPLETED' CHECK (processing_status IN ('PENDING','PROCESSING','COMPLETED','FAILED')),
    total_elements INTEGER
);

CREATE TABLE IF NOT EXISTS arch_bim_element (
    element_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    model_id UUID NOT NULL REFERENCES arch_bim_model(model_id) ON DELETE RESTRICT,
    zone_id UUID REFERENCES arch_zone(zone_id),
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    global_id VARCHAR(100),
    ifc_type VARCHAR(100),
    element_name VARCHAR(255),
    uniclass_ef VARCHAR(20) CHECK (uniclass_ef ~* '^EF(_[0-9]{2}){1,4}$'),
    uniclass_ss VARCHAR(20) CHECK (uniclass_ss ~* '^SS(_[0-9]{2}){1,4}$'),
    uniclass_pr VARCHAR(20) CHECK (uniclass_pr ~* '^PR(_[0-9]{2}){1,4}$'),
    element_status VARCHAR(50) DEFAULT 'as_built' CHECK (element_status IN ('as_built', 'as_designed')),
    
    UNIQUE(project_id, global_id)
);

CREATE TABLE IF NOT EXISTS arch_bim_geometry (
    geometry_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES arch_bim_element(element_id) ON DELETE RESTRICT,
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    geometry_type VARCHAR(50),
    bounding_box JSONB,
    centroid_x NUMERIC(12,4),
    centroid_y NUMERIC(12,4),
    centroid_z NUMERIC(12,4),
    geometry_3d GEOMETRY(GeometryZ, 3857)
);

CREATE TABLE IF NOT EXISTS arch_bim_quantity (
    quantity_id UUID DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES arch_bim_element(element_id) ON DELETE RESTRICT,
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    
    -- categorization
    quantity_set VARCHAR(100),
    quantity_name VARCHAR(100),
    quantity_type unit_dimension,
    
    -- values & unit
    raw_value NUMERIC(24,8) NOT NULL,
    raw_unit_code VARCHAR(20) NOT NULL,
    
    -- automated normalization fields
    conversion_factor NUMERIC(24,12),
    si_value NUMERIC(24,8),
    
    -- metadata
    is_estimated BOOLEAN DEFAULT FALSE,
    is_verified BOOLEAN DEFAULT FALSE,
    source_system VARCHAR(100),
    
    -- constraints
    PRIMARY KEY (project_id, quantity_id),
    CONSTRAINT chk_arch_qty CHECK (raw_value >= 0)
) PARTITION BY LIST(project_id);

CREATE TABLE IF NOT EXISTS arch_bim_properties (
    property_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES arch_bim_element(element_id) ON DELETE RESTRICT,
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    property_set VARCHAR(255),
    property_name VARCHAR(255),
    property_value JSONB NOT NULL,
    source_system VARCHAR(100)
);
CREATE TABLE IF NOT EXISTS arch_uniclass_classification (
    classification_id UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL,
    project_id UUID NOT NULL,

    -- classification
    classification_type VARCHAR(10),
    classification_code VARCHAR(20) CHECK (classification_code ~ '^[Pp][Rr]/[Ss][Ss]/[Ee][Ff](_[0-9]{2}){1,4}$]'),
    parent_code VARCHAR(20) CHECK (parent_code ~ '^[Ss][Ss]/[Ee][Ff](_[0-9]{2}){1,4}$]'),
    is_primary BOOLEAN DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS arch_bim_element_composition (
    composition_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES arch_bim_element(element_id) ON DELETE RESTRICT,
    
    layer_sequence INTEGER,
    
    uniclass_pr VARCHAR(20) CHECK (uniclass_pr ~* '^PR(_[0-9]{2}){1,4}$'),
    material_name VARCHAR(255),
    
    thickness NUMERIC(10,4),
    length NUMERIC(18,4),
    volume NUMERIC(18,4),
    area NUMERIC(18,4),
    weight NUMERIC(18,4),
    
    dimensions JSONB,
    unit VARCHAR(20),
    unit_cost_rate NUMERIC(15,2)
);

-- ============================================================
-- WORK DOMAIN (archived)
-- ============================================================

CREATE TABLE IF NOT EXISTS arch_work_breakdown_structure (
    wbs_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    parent_wbs_id UUID REFERENCES arch_work_breakdown_structure(wbs_id),
    wbs_code VARCHAR(50) NOT NULL,
    wbs_name VARCHAR(255) NOT NULL,
    wbs_level INTEGER NOT NULL,
    
    UNIQUE(project_id, wbs_code),
    CONSTRAINT chk_arch_wbs_level CHECK(wbs_level > 0)
);

CREATE TABLE IF NOT EXISTS arch_activity (
    activity_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    wbs_id UUID NOT NULL REFERENCES arch_work_breakdown_structure(wbs_id) ON DELETE RESTRICT,
    activity_code VARCHAR(50) NOT NULL,
    activity_name VARCHAR(255) NOT NULL,
    activity_type VARCHAR(100),
    trade VARCHAR(100),
    
    uniclass_ac VARCHAR(20) CHECK (uniclass_ac ~* '^AC(_[0-9]{2}){1,4}$'),
    uniclass_ss VARCHAR(20) CHECK (uniclass_ss ~* '^SS(_[0-9]{2}){1,4}$'),
    
    planned_started_date DATE,
    planned_end_date DATE,
    planned_duration INTEGER,
    actual_start_date DATE,
    actual_end_date DATE,
    actual_duration INTEGER,
    percent_complete NUMERIC(5,2) DEFAULT 100,
    status VARCHAR(50) DEFAULT 'COMPLETED' CHECK(status IN ('NOT_STARTED','PLANNED', 'IN_PROGRESS', 'COMPLETED', 'DELAYED')),
    
    schedule_variance_days NUMERIC(10,2),
    
    UNIQUE(wbs_id, activity_code)
);

CREATE TABLE IF NOT EXISTS arch_activity_dependency (
    dependency_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    predecessor_activity_id UUID NOT NULL REFERENCES arch_activity(activity_id) ON DELETE RESTRICT,
    successor_activity_id UUID NOT NULL REFERENCES arch_activity(activity_id) ON DELETE RESTRICT,
    
    dependency_type VARCHAR(2) DEFAULT 'FS',
    lag_days INTEGER DEFAULT 0,
    is_standard_logic BOOLEAN DEFAULT TRUE,
    
    UNIQUE(predecessor_activity_id, successor_activity_id),
    CONSTRAINT chk_arch_no_self CHECK (predecessor_activity_id != successor_activity_id)
);

CREATE TABLE IF NOT EXISTS arch_resource_assignment (
    assignment_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    activity_id UUID NOT NULL REFERENCES arch_activity(activity_id) ON DELETE RESTRICT,
    
    uniclass_pr VARCHAR(20) CHECK (uniclass_pr ~* '^PR(_[0-9]{2}){1,4}$'),
    uniclass_te VARCHAR(20) CHECK (uniclass_te ~* '^TE(_[0-9]{2}){1,4}$'),
    uniclass_pm VARCHAR(20) CHECK (uniclass_pm ~* '^PM(_[0-9]{2}){1,4}$'),
    
    resource_type VARCHAR(100) NOT NULL,
    resource_name VARCHAR(255),
    
    quantity NUMERIC(12,4),
    unit_code VARCHAR(20),
    cost_per_unit NUMERIC(15,2),
    total_cost NUMERIC(15,2)
);

-- ============================================================
-- COST DOMAIN (archived)
-- ============================================================

CREATE TABLE IF NOT EXISTS arch_cost_breakdown_structure (
    cbs_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_archived(project_id) ON DELETE RESTRICT,
    parent_cbs_id UUID REFERENCES arch_cost_breakdown_structure(cbs_id),
    cbs_code VARCHAR(50) NOT NULL,
    cbs_name VARCHAR(255) NOT NULL,
    cbs_level INTEGER NOT NULL,
    uniclass_co VARCHAR(20) CHECK (uniclass_co ~* '^CO(_[0-9]{2}){1,4}$'),
    
    UNIQUE(project_id, cbs_code)
);

CREATE TABLE IF NOT EXISTS arch_cost_item (
    cost_item_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cbs_id UUID NOT NULL REFERENCES arch_cost_breakdown_structure(cbs_id) ON DELETE RESTRICT,
    item_code VARCHAR(50) NOT NULL,
    item_name VARCHAR(255) NOT NULL,
    
    uniclass_pr VARCHAR(20) CHECK (uniclass_pr ~* '^PR(_[0-9]{2}){1,4}$'),
    uniclass_ss VARCHAR(20) CHECK (uniclass_ss ~* '^SS(_[0-9]{2}){1,4}$'),
    uniclass_ef VARCHAR(20) CHECK (uniclass_ef ~* '^EF(_[0-9]{2}){1,4}$'),
    
    unit_code VARCHAR(20),
    
    quantity NUMERIC(18,4),
    unit_cost NUMERIC(15,2),
    budgeted_cost NUMERIC(15,2),
    actual_cost NUMERIC(15,2) DEFAULT 0,
    committed_cost NUMERIC(15,2) DEFAULT 0,
    
    UNIQUE(cbs_id, item_code)
);

-- ============================================================
-- INTEGRATION MAPPINGS (archived)
-- ============================================================

CREATE TABLE IF NOT EXISTS arch_bim_to_work_mapping (
    mapping_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES arch_bim_element(element_id) ON DELETE RESTRICT,
    activity_id UUID NOT NULL REFERENCES arch_activity(activity_id) ON DELETE RESTRICT,
    source_uniclass_ss VARCHAR(20) CHECK (source_uniclass_ss ~* '^SS(_[0-9]{2}){1,4}$'),
    target_uniclass_ac VARCHAR(20) CHECK (target_uniclass_ac ~* '^AC(_[0-9]{2}){1,4}$'),
    mapping_method VARCHAR(50),
    confidence_score NUMERIC(5,4),
    is_human_verified BOOLEAN DEFAULT FALSE,
    
    UNIQUE(element_id, activity_id)
);

CREATE TABLE IF NOT EXISTS arch_bim_to_cost_mapping (
    mapping_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES arch_bim_element(element_id) ON DELETE RESTRICT,
    cost_item_id UUID NOT NULL REFERENCES arch_cost_item(cost_item_id) ON DELETE RESTRICT,
    source_uniclass_ss VARCHAR(20) CHECK (source_uniclass_ss ~* '^SS(_[0-9]{2}){1,4}$'),
    target_uniclass_ac VARCHAR(20) CHECK (target_uniclass_ac ~* '^AC(_[0-9]{2}){1,4}$'),
    applied_quantity_name VARCHAR(100),
    quantity_mapped NUMERIC(18,4),
    unit_cost_at_mapping NUMERIC(15,2),
    total_cost NUMERIC(15,2),
    mapping_method VARCHAR(50),
    confidence_score NUMERIC(5,4),
    is_verified BOOLEAN DEFAULT FALSE,
    
    UNIQUE(element_id, cost_item_id)
);

-- ============================================================
-- INDEXES (archived tables)
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_arch_site_proj ON arch_site(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_site_geom ON arch_site USING GIST(location_coords);

CREATE INDEX IF NOT EXISTS idx_arch_bldg_site ON arch_building(site_id);
CREATE INDEX IF NOT EXISTS idx_arch_bldg_proj ON arch_building(project_id);

CREATE INDEX IF NOT EXISTS idx_arch_level_bldg ON arch_spatial_level(building_id);
CREATE INDEX IF NOT EXISTS idx_arch_level_proj ON arch_spatial_level(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_level_type ON arch_spatial_level(level_type);

CREATE INDEX IF NOT EXISTS idx_arch_zone_level ON arch_zone(level_id);
CREATE INDEX IF NOT EXISTS idx_arch_zone_proj ON arch_zone(project_id);

CREATE INDEX IF NOT EXISTS idx_arch_model_proj ON arch_bim_model(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_model_hash ON arch_bim_model(file_hash);

CREATE INDEX IF NOT EXISTS idx_arch_elem_model ON arch_bim_element(model_id);
CREATE INDEX IF NOT EXISTS idx_arch_elem_proj ON arch_bim_element(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_elem_global ON arch_bim_element(global_id);
CREATE INDEX IF NOT EXISTS idx_arch_elem_ifc ON arch_bim_element(ifc_type);
CREATE INDEX IF NOT EXISTS idx_arch_elem_ss ON arch_bim_element(uniclass_ss);
CREATE INDEX IF NOT EXISTS idx_arch_elem_pr ON arch_bim_element(uniclass_pr);

CREATE INDEX IF NOT EXISTS idx_arch_qty_elem ON arch_bim_quantity(element_id);
CREATE INDEX IF NOT EXISTS idx_arch_qty_proj ON arch_bim_quantity(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_qty_type ON arch_bim_quantity(quantity_type);
CREATE INDEX IF NOT EXISTS idx_arch_qty_verified ON arch_bim_quantity(is_verified) WHERE is_verified = TRUE;

CREATE INDEX IF NOT EXISTS idx_arch_prop_elem ON arch_bim_properties(element_id);
CREATE INDEX IF NOT EXISTS idx_arch_prop_set_name ON arch_bim_properties(property_set, property_name);
CREATE INDEX IF NOT EXISTS idx_arch_prop_value_gin ON arch_bim_properties USING GIN(property_value);

CREATE INDEX IF NOT EXISTS idx_arch_geom_elem ON arch_bim_geometry(element_id);
CREATE INDEX IF NOT EXISTS idx_arch_geom_proj ON arch_bim_geometry(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_geom_bbox ON arch_bim_geometry USING GIN(bounding_box);

CREATE INDEX IF NOT EXISTS idx_arch_comp_elem ON arch_bim_element_composition(element_id);
CREATE INDEX IF NOT EXISTS idx_arch_comp_material ON arch_bim_element_composition(material_name);

CREATE INDEX IF NOT EXISTS idx_arch_wbs_proj ON arch_work_breakdown_structure(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_wbs_parent ON arch_work_breakdown_structure(parent_wbs_id);

CREATE INDEX IF NOT EXISTS idx_arch_act_wbs ON arch_activity(wbs_id);
CREATE INDEX IF NOT EXISTS idx_arch_act_trade ON arch_activity(trade);
CREATE INDEX IF NOT EXISTS idx_arch_act_status ON arch_activity(status);
CREATE INDEX IF NOT EXISTS idx_arch_act_dates ON arch_activity(actual_start_date, actual_end_date);

CREATE INDEX IF NOT EXISTS idx_arch_dep_pred ON arch_activity_dependency(predecessor_activity_id);
CREATE INDEX IF NOT EXISTS idx_arch_dep_succ ON arch_activity_dependency(successor_activity_id);

CREATE INDEX IF NOT EXISTS idx_arch_res_act ON arch_resource_assignment(activity_id);
CREATE INDEX IF NOT EXISTS idx_arch_res_type ON arch_resource_assignment(resource_type);

CREATE INDEX IF NOT EXISTS idx_arch_cbs_proj ON arch_cost_breakdown_structure(project_id);
CREATE INDEX IF NOT EXISTS idx_arch_ci_cbs ON arch_cost_item(cbs_id);
CREATE INDEX IF NOT EXISTS idx_arch_ci_pr ON arch_cost_item(uniclass_pr);
CREATE INDEX IF NOT EXISTS idx_arch_ci_ss ON arch_cost_item(uniclass_ss);

-- ML training indexes
CREATE INDEX IF NOT EXISTS idx_arch_elem_ml_features ON arch_bim_element(ifc_type, uniclass_ef, uniclass_ss, uniclass_pr);
CREATE INDEX IF NOT EXISTS idx_arch_act_ml_features ON arch_activity(trade, uniclass_ac, uniclass_ss, status, planned_duration, actual_duration);
CREATE INDEX IF NOT EXISTS idx_arch_ci_ml_features ON arch_cost_item(uniclass_pr, uniclass_ss, unit_code, budgeted_cost, actual_cost);
CREATE INDEX IF NOT EXISTS idx_arch_bw_ml_training ON arch_bim_to_work_mapping(is_human_verified, confidence_score) WHERE is_human_verified = TRUE;