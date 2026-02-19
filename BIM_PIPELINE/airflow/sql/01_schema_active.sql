-- =============================================================
-- sql/01_schema_active.sql
-- Schema for Active BIM Data
-- =============================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS postgis;

-- ============================================================
-- ENUM TYPES (must be created before tables that use them)
-- ============================================================

CREATE TYPE unit_dimension AS ENUM(
    'LENGTH','b','h','AREA','CROSSSECTIONAREA','OUTERSURFACEAREA',
    'GROSSVOLUME','VOLUME','NETVOLUME','MASS','TIME','COUNT','RATIO'
);

-- ============================================================
-- PROJECTS
-- ============================================================

CREATE TABLE IF NOT EXISTS projects_active (
    project_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_name VARCHAR(255) NOT NULL,
    project_code VARCHAR(50) UNIQUE NOT NULL,
    project_type VARCHAR(100),
    client_name VARCHAR(255),
    start_date DATE,
    planned_end_date DATE,
    actual_end_date DATE,
    status VARCHAR(50) DEFAULT 'TENDER' CHECK (status IN ('TENDER', 'DESIGN','CONSTRUCTION','COMPLETED','SUSPENDED','CANCELLED')),
    total_budget MONEY,
    location_lat NUMERIC(10,8),
    location_lng NUMERIC(11,8),
    project_sector VARCHAR(100), -- Project sector: healthcare, commercial, residential, industrial, education, etc
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    created_by VARCHAR(100),
    updated_by VARCHAR(100),
    is_deleted BOOLEAN DEFAULT FALSE,
    deleted_at TIMESTAMP,
    deleted_by VARCHAR(100),
    uniclass_co VARCHAR(20) CHECK (uniclass_co ~ '^[Cc][Oo](_[0-9]{2}){1,4}$'),
    
    CONSTRAINT chk_project_dates CHECK (actual_end_date IS NULL OR actual_end_date >= start_date)
);

-- ============================================================
-- 1. SPATIAL HIERARCHY
-- ============================================================

CREATE TABLE IF NOT EXISTS site (
    site_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL,
    site_type VARCHAR(100),
    site_code VARCHAR(50) NOT NULL,
    site_area NUMERIC(12,2),
    address VARCHAR(100),
    location_coords GEOMETRY(Point, 4326),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_deleted BOOLEAN DEFAULT FALSE,
    deleted_at TIMESTAMP,
    uniclass_en VARCHAR(20) CHECK (uniclass_en ~* '^EN(_[0-9]{2}){1,4}$'),
    
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT,
    UNIQUE(project_id, site_code),
    CONSTRAINT chk_site_area CHECK (site_area IS NULL OR site_area > 0)
);

CREATE TABLE IF NOT EXISTS building (
    building_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    site_id UUID NOT NULL,
    project_id UUID NOT NULL,
    building_name VARCHAR(50) NOT NULL,
    building_code VARCHAR(20) NOT NULL,
    building_category VARCHAR(100) DEFAULT 'GENERAL' CHECK (building_category IN ('RESIDENTIAL','COMMERCIAL','INDUSTRIAL','INSTITUTIONAL','MIXED_USE','GENERAL')),
    
    -- vertical-specific (can be null for linear)
    total_floors INTEGER,
    
    -- linear specific (can be null for vertical)
    total_length NUMERIC(12,2),
    
    gross_floor_area NUMERIC(12,2),
    uniclass_en VARCHAR(20) CHECK (uniclass_en ~* '^EN_[0-9]{2}){1,4}$'),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_deleted BOOLEAN DEFAULT FALSE,
    deleted_at TIMESTAMP,
    
    FOREIGN KEY (site_id) REFERENCES site(site_id) ON DELETE RESTRICT,
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT,
    UNIQUE(site_id, building_code),
    CONSTRAINT chk_building_area CHECK (gross_floor_area IS NULL OR gross_floor_area > 0)
);

CREATE TABLE IF NOT EXISTS spatial_level (
    level_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    building_id UUID NOT NULL,
    project_id UUID NOT NULL,
    
    -- Discriminator: tell Postgres which columns to look at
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
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_deleted BOOLEAN DEFAULT FALSE,
    deleted_at TIMESTAMP,
    
    FOREIGN KEY (building_id) REFERENCES building(building_id) ON DELETE RESTRICT,
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT,
    UNIQUE(building_id, level_code),
    CONSTRAINT chk_level_area CHECK (level_area IS NULL OR level_area > 0),
    CONSTRAINT chk_level_height CHECK (floor_height IS NULL OR floor_height > 0)
);

CREATE TABLE IF NOT EXISTS zone (
    zone_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    level_id UUID NOT NULL,
    project_id UUID NOT NULL,
    zone_code VARCHAR(50),
    zone_name VARCHAR(100),
    zone_type VARCHAR(100),
    zone_area NUMERIC(12,2),
    uniclass_sl VARCHAR(20) CHECK (uniclass_sl ~* '^SL(_[0-9]{2}){1,4}$'),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_deleted BOOLEAN DEFAULT FALSE,
    deleted_at TIMESTAMP,
    
    FOREIGN KEY (level_id) REFERENCES spatial_level(level_id) ON DELETE RESTRICT,
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT,
    UNIQUE(level_id, zone_code),
    CONSTRAINT chk_zone_area CHECK (zone_area IS NULL OR zone_area > 0)
);

-- ============================================================
-- 2. BIM DOMAIN
-- ============================================================

CREATE TABLE IF NOT EXISTS bim_model (
    model_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL,
    model_name VARCHAR(100),
    model_version VARCHAR(50),
    file_path TEXT,
    file_format VARCHAR(50),
    file_hash VARCHAR(64),
    file_size_bytes BIGINT,
    discipline VARCHAR(100),
    upload_date TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_active BOOLEAN DEFAULT TRUE,
    processing_status VARCHAR(50) DEFAULT 'PENDING' CHECK (processing_status IN ('PENDING','PROCESSING','COMPLETED','FAILED')),
    total_elements INTEGER,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS bim_element (
    element_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    model_id UUID NOT NULL,
    zone_id UUID,
    project_id UUID NOT NULL,
    global_id VARCHAR(100),
    ifc_type VARCHAR(100),
    element_name VARCHAR(255),
    uniclass_ef VARCHAR(20) CHECK (uniclass_ef ~* '^EF(_[0-9]{2}){1,4}$'),
    uniclass_ss VARCHAR(20) CHECK (uniclass_ss ~* '^SS(_[0-9]{2}){1,4}$'),

    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_deleted BOOLEAN DEFAULT FALSE,
    deleted_at TIMESTAMP,
    
    UNIQUE(project_id, global_id),
    FOREIGN KEY (model_id) REFERENCES bim_model(model_id) ON DELETE CASCADE,
    FOREIGN KEY (zone_id) REFERENCES zone(zone_id),
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS bim_geometry (
    geometry_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL,
    project_id UUID NOT NULL,
    geometry_type VARCHAR(50),
    geometry_data JSONB,
    bounding_box JSONB,
    centroid_x NUMERIC(12,4),
    centroid_y NUMERIC(12,4),
    centroid_z NUMERIC(12,4),
    geometry_3d GEOMETRY(GeometryZ, 3857),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_clashing BOOLEAN DEFAULT FALSE,
    
    FOREIGN KEY (element_id) REFERENCES bim_element(element_id) ON DELETE CASCADE,
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS bim_quantity (
    quantity_id UUID DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL,
    project_id UUID NOT NULL,
    
    -- categorization
    quantity_set VARCHAR(100),
    quantity_name VARCHAR(100),
    quantity_type unit_dimension,
    
    -- values & unit
    raw_value NUMERIC(24,8) NOT NULL,
    raw_unit_code VARCHAR(20) NOT NULL,
    
    -- automated normalization fields
    conversion_factor NUMERIC(24,12), -- populated by trigger
    si_value NUMERIC(24,8), -- populated by trigger (raw_value * conversion)
    
    -- metadata
    is_estimated BOOLEAN DEFAULT FALSE,
    is_verified BOOLEAN DEFAULT FALSE,
    source_system VARCHAR(100),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    -- constraints
    PRIMARY KEY (project_id, quantity_id),
    CONSTRAINT chk_quantity_value CHECK (raw_value >= 0),
    FOREIGN KEY (element_id) REFERENCES bim_element(element_id) ON DELETE CASCADE
) PARTITION BY LIST(project_id);

CREATE TABLE IF NOT EXISTS bim_properties (
    property_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL,
    project_id UUID NOT NULL,
    property_set VARCHAR(255),
    property_name VARCHAR(255),
    property_value JSONB NOT NULL,
    source_system VARCHAR(100),
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    FOREIGN KEY (element_id) REFERENCES bim_element(element_id) ON DELETE CASCADE,
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id)
);
CREATE TABLE IF NOT EXISTS uniclass_classification (
    classification_id UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL,
    project_id UUID NOT NULL,

    -- classification
    classification_type VARCHAR(10),
    classification_code VARCHAR(20) CHECK (classification_code ~ '^[Pp][Rr]/[Ss][Ss]/[Ee][Ff](_[0-9]{2}){1,4}$]'),
    parent_code VARCHAR(20) CHECK (parent_code ~ '^[Ss][Ss]/[Ee][Ff](_[0-9]{2}){1,4}$]'),
    is_primary BOOLEAN DEFAULT TRUE
);
CREATE TABLE IF NOT EXISTS bim_element_composition (
    composition_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL,
    
    layer_sequence INTEGER, -- Order (1, 2, 3...)
    
    -- Classification
    uniclass_pr VARCHAR(20) CHECK (uniclass_pr ~* '^PR(_[0-9]{2}){1,4}$'),
    material_name VARCHAR(255),
    
    -- STANDARD QUANTITIES
    thickness NUMERIC(10,4), -- mm
    length NUMERIC(18,4),    -- m
    volume NUMERIC(18,4),    -- m3
    area NUMERIC(18,4),      -- m2
    weight NUMERIC(18,4),    -- kg
    
    -- FLEXIBLE DIMENSIONS
    dimensions JSONB,
    
    -- Unit of the primary quantity being measured
    unit VARCHAR(20),
    
    -- Cost reference
    unit_cost_rate NUMERIC(15,2),
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    FOREIGN KEY (element_id) REFERENCES bim_element(element_id) ON DELETE CASCADE
);

-- ============================================================
-- 3. WORK DOMAIN
-- ============================================================

CREATE TABLE IF NOT EXISTS work_breakdown_structure (
    wbs_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL,
    parent_wbs_id UUID,
    wbs_code VARCHAR(50) NOT NULL,
    wbs_name VARCHAR(255) NOT NULL,
    wbs_level INTEGER NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    UNIQUE(project_id, wbs_code),
    FOREIGN KEY (project_id) REFERENCES projects_active(project_id) ON DELETE RESTRICT,
    FOREIGN KEY (parent_wbs_id) REFERENCES work_breakdown_structure(wbs_id),
    CONSTRAINT chk_wbs_level CHECK(wbs_level > 0)
);

CREATE TABLE IF NOT EXISTS activity (
    activity_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    wbs_id UUID NOT NULL,
    activity_code VARCHAR(50) UNIQUE NOT NULL,
    activity_name VARCHAR(255) NOT NULL,
    activity_type VARCHAR(100),
    trade VARCHAR(100),
    is_on_critical_path BOOLEAN,
    
    uniclass_ac VARCHAR(20) CHECK (uniclass_ac ~* '^AC(_[0-9]{2}){1,4}$'),
    uniclass_ss VARCHAR(20) CHECK (uniclass_ss ~* '^SS(_[0-9]{2}){1,4}$'),
    
    planned_started_date DATE,
    planned_end_date DATE,
    planned_duration INTEGER,
    actual_start_date DATE,
    actual_end_date DATE,
    actual_duration INTEGER,
    percent_complete NUMERIC(5,2) DEFAULT 0,
    status VARCHAR(50) DEFAULT 'NOT_STARTED' CHECK(status IN ('NOT_STARTED','PLANNED', 'IN_PROGRESS', 'COMPLETED', 'DELAYED')),
    
    schedule_variance_days NUMERIC(10,2),
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    FOREIGN KEY (wbs_id) REFERENCES work_breakdown_structure(wbs_id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS activity_dependency (
    dependency_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    predecessor_activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE CASCADE,
    successor_activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE CASCADE,
    
    dependency_type VARCHAR(2) DEFAULT 'FS',
    lag_days INTEGER DEFAULT 0,
    is_standard_logic BOOLEAN DEFAULT TRUE,
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(predecessor_activity_id, successor_activity_id),
    CONSTRAINT chk_no_self_dependency CHECK (predecessor_activity_id != successor_activity_id),
    CONSTRAINT chk_dependency_type CHECK (dependency_type IN ('FS', 'SS', 'FF', 'SF'))
);

CREATE TABLE IF NOT EXISTS activity_progress_log (
    log_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE RESTRICT,
    report_date DATE NOT NULL,
    percent_complete NUMERIC(5,2) CHECK (percent_complete BETWEEN 0 AND 100),
    notes TEXT
);

CREATE TABLE IF NOT EXISTS task (
    task_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE CASCADE,
    task_code VARCHAR(50) NOT NULL,
    task_name VARCHAR(255) NOT NULL,
    task_description TEXT,
    
    uniclass_ac VARCHAR(20) CHECK (uniclass_ac ~ '^[Aa][Cc](_[0-9]{2}){1,4}$'),
    uniclass_sl VARCHAR(20) CHECK (uniclass_sl ~ '^[Ss][Ll](_[0-9]{2}){1,4}$'),
    
    planned_hours NUMERIC(10,2),
    actual_hours NUMERIC(10,2),
    skill_required VARCHAR(100),
    crew_size INTEGER,
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(activity_id, task_code),
    CONSTRAINT chk_planned_hours CHECK (planned_hours >= 0),
    CONSTRAINT chk_actual_hours CHECK (actual_hours >= 0),
    CONSTRAINT chk_crew_size CHECK (crew_size > 0)
);

CREATE TABLE IF NOT EXISTS resource_assignment (
    assignment_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE CASCADE,
    
    uniclass_pr VARCHAR(20) CHECK (uniclass_pr ~ '^[Pp][Rr](_[0-9]{2}){1,4}$'),
    uniclass_te VARCHAR(20) CHECK (uniclass_te ~ '^[Tt][Ee](_[0-9]{2}){1,4}$'),
    uniclass_pm VARCHAR(20) CHECK (uniclass_pm ~ '^[Pp][Mm](_[0-9]{2}){1,4}$'),
    
    resource_type VARCHAR(100) NOT NULL,
    resource_name VARCHAR(255),
    
    quantity NUMERIC(12,4),
    unit_code VARCHAR(20),
    cost_per_unit NUMERIC(15,2),
    total_cost NUMERIC(15,2) GENERATED ALWAYS AS (quantity * cost_per_unit) STORED,
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_quantity CHECK (quantity >= 0),
    CONSTRAINT chk_cost_per_unit CHECK (cost_per_unit >= 0)
);

-- ============================================================
-- 4. COST DOMAIN
-- ============================================================

CREATE TABLE IF NOT EXISTS cost_breakdown_structure (
    cbs_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_active(project_id) ON DELETE CASCADE,
    parent_cbs_id UUID REFERENCES cost_breakdown_structure(cbs_id),
    cbs_code VARCHAR(50) NOT NULL,
    cbs_name VARCHAR(255) NOT NULL,
    cbs_level INTEGER NOT NULL,
    
    uniclass_co VARCHAR(20) CHECK (uniclass_co ~* '^[Cc][Oo](_[0-9]{2}){1,4}$'),
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(project_id, cbs_code),
    CONSTRAINT chk_cbs_level CHECK (cbs_level > 0)
);

CREATE TABLE IF NOT EXISTS cost_item (
    cost_item_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cbs_id UUID NOT NULL REFERENCES cost_breakdown_structure(cbs_id) ON DELETE RESTRICT,
    item_code VARCHAR(50) NOT NULL,
    item_name VARCHAR(255) NOT NULL,
    
    uniclass_pr VARCHAR(20) CHECK (uniclass_pr ~ '^[Pp][Rr](_[0-9]{2}){1,4}$'),
    uniclass_ss VARCHAR(20) CHECK (uniclass_ss ~ '^[Ss][Ss](_[0-9]{2}){1,4}$'),
    uniclass_ef VARCHAR(20) CHECK (uniclass_ef ~ '^[Ee][Ff](_[0-9]{2}){1,4}$'),
    
    unit_code VARCHAR(20),
    
    quantity NUMERIC(18,4),
    unit_cost NUMERIC(15,2),
    budgeted_cost NUMERIC(15,2) GENERATED ALWAYS AS (quantity * unit_cost) STORED,
    
    actual_cost NUMERIC(15,2) DEFAULT 0,
    committed_cost NUMERIC(15,2) DEFAULT 0,
    
    UNIQUE(cbs_id, item_code),
    CONSTRAINT chk_positive_values CHECK (quantity >= 0 AND unit_cost >= 0)
);

CREATE TABLE IF NOT EXISTS budget_allocation (
    allocation_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_active(project_id) ON DELETE CASCADE,
    
    cost_category VARCHAR(100),
    fiscal_period VARCHAR(50),
    
    allocated_amount NUMERIC(15,2) NOT NULL,
    spent_amount NUMERIC(15,2) DEFAULT 0,
    remaining_amount NUMERIC(15,2) GENERATED ALWAYS AS (allocated_amount - spent_amount) STORED,
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_amounts CHECK (allocated_amount >= 0 AND spent_amount >= 0)
);

-- ============================================================
-- 5. TIME DOMAIN
-- ============================================================

CREATE TABLE IF NOT EXISTS schedule_baseline (
    baseline_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_active(project_id) ON DELETE CASCADE,
    baseline_name VARCHAR(255) NOT NULL,
    baseline_date DATE NOT NULL,
    is_current BOOLEAN DEFAULT FALSE,
    
    project_phase VARCHAR(100),
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS schedule_actual (
    actual_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE CASCADE,
    
    status_date DATE NOT NULL,
    percent_complete NUMERIC(5,2) NOT NULL,
    
    actual_start DATE,
    actual_finish DATE,
    remaining_duration_days INTEGER,
    
    units_completed_to_date NUMERIC(18,4),
    is_delay_flagged BOOLEAN DEFAULT FALSE,
    delay_reason_code VARCHAR(50),
    
    notes TEXT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_percent_complete_actual CHECK (percent_complete BETWEEN 0 AND 100),
    CONSTRAINT chk_remaining_duration CHECK (remaining_duration_days >= 0)
);

CREATE TABLE IF NOT EXISTS milestone (
    milestone_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects_active(project_id) ON DELETE CASCADE,
    milestone_name VARCHAR(255) NOT NULL,
    
    uniclass_pm VARCHAR(20) CHECK (uniclass_pm ~ '^[Pp][Mm](_[0-9]{2}){1,4}$'),
    
    milestone_type VARCHAR(100),
    planned_date DATE NOT NULL,
    forecast_date DATE,
    actual_date DATE, 
    
    is_critical BOOLEAN DEFAULT FALSE,
    status VARCHAR(50) DEFAULT 'UPCOMING',
    
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================================
-- 6. INTEGRATION / MAPPING
-- ============================================================

CREATE TABLE IF NOT EXISTS mapping_rules (
    rule_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    rule_name VARCHAR(255) NOT NULL,
    source_uniclass_ss VARCHAR(20) CHECK (source_uniclass_ss ~ '^[Ss][Ss](_[0-9]{2}){1,4}$'),
    source_uniclass_pr VARCHAR(20) CHECK (source_uniclass_pr ~ '^[Pp][Rr](_[0-9]{2}){1,4}$'),
    target_activity_uniclass_ac VARCHAR(20) CHECK (target_activity_uniclass_ac ~ '^[Aa][Cc](_[0-9]{2}){1,4}$'),
    target_cost_group_code VARCHAR(20),
    priority INTEGER DEFAULT 1,
    is_active BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS bim_to_work_mapping (
    mapping_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES bim_element(element_id) ON DELETE RESTRICT,
    activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE RESTRICT,
    source_uniclass_ss VARCHAR(20) CHECK (source_uniclass_ss ~ '^[Ss][Ss](_[0-9]{2}){1,4}$'),
    target_uniclass_ac VARCHAR(20) CHECK (target_uniclass_ac ~ '^[Aa][Cc](_[0-9]{2}){1,4}$'),
    mapping_method VARCHAR(50) DEFAULT 'RULE_BASED',
    rule_id UUID REFERENCES mapping_rules(rule_id),
    confidence_score NUMERIC(5,4) CHECK (confidence_score BETWEEN 0 AND 1),
    mapping_status VARCHAR(20) DEFAULT 'SUGGESTED',
    is_human_verified BOOLEAN DEFAULT FALSE,
    verified_by VARCHAR(100),
    UNIQUE(element_id, activity_id)
);

CREATE TABLE IF NOT EXISTS bim_to_cost_mapping (
    mapping_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES bim_element(element_id) ON DELETE RESTRICT,
    cost_item_id UUID NOT NULL REFERENCES cost_item(cost_item_id) ON DELETE RESTRICT,
    source_uniclass_ss VARCHAR(20) CHECK (source_uniclass_ss ~ '^[Ss][Ss](_[0-9]{2}){1,4}$'),
    target_uniclass_ac VARCHAR(20) CHECK (target_uniclass_ac ~ '^[Aa][Cc](_[0-9]{2}){1,4}$'),
    applied_quantity_name VARCHAR(100),
    quantity_mapped NUMERIC(18,4),
    unit_cost_at_mapping NUMERIC(15,2),
    total_cost NUMERIC(15,2) GENERATED ALWAYS AS (quantity_mapped * unit_cost_at_mapping) STORED,
    mapping_method VARCHAR(50) DEFAULT 'CLASSIFICATION_MATCH',
    confidence_score NUMERIC(5,4),
    is_verified BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(element_id, cost_item_id)
);

CREATE TABLE IF NOT EXISTS work_to_cost_mapping (
    mapping_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    activity_id UUID NOT NULL REFERENCES activity(activity_id) ON DELETE RESTRICT,
    cost_item_id UUID NOT NULL REFERENCES cost_item(cost_item_id) ON DELETE RESTRICT,
    source_uniclass_ss VARCHAR(20) CHECK (source_uniclass_ss ~ '^[Ss][Ss](_[0-9]{2}){1,4}$'),
    target_uniclass_ac VARCHAR(20) CHECK (target_uniclass_ac ~ '^[Aa][Cc](_[0-9]{2}){1,4}$'),
    allocation_percentage NUMERIC(5,2),
    allocated_cost NUMERIC(15,2),
    mapping_method VARCHAR(50) DEFAULT 'TAXONOMY_MATCH',
    UNIQUE(activity_id, cost_item_id),
    CONSTRAINT chk_alloc CHECK (allocation_percentage IS NULL OR (allocation_percentage BETWEEN 0 AND 100))
);

CREATE TABLE IF NOT EXISTS element_system_trade (
    est_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES bim_element(element_id) ON DELETE RESTRICT,
    system_name VARCHAR(255) NOT NULL,
    uniclass_ss VARCHAR(20) CHECK (uniclass_ss ~ '^[Ss][Ss](_[0-9]{2}){1,4}$'),
    trade_name VARCHAR(100) NOT NULL,
    uniclass_te VARCHAR(20) CHECK (uniclass_te ~ '^[Tt][Ee](_[0-9]{2}){1,4}$'),
    work_package_code VARCHAR(50),
    installation_sequence INTEGER,
    construction_zone VARCHAR(100),
    is_critical_path_trade BOOLEAN DEFAULT FALSE,
    estimated_man_hours_per_unit NUMERIC(10,2),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(element_id, trade_name)
);