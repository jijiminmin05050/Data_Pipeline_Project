-- =============================================================
-- sql/silver/04_reference_tables.sql
-- Reference / lookup tables + seed data
-- Purpose: Shared reference data used across active and archived schemas
-- =============================================================

-- ============================================================
-- UNIT REFERENCE
-- ============================================================
CREATE TABLE IF NOT EXISTS ref_unit (
    unit_code             VARCHAR(20)     NOT NULL,
    dimension             unit_dimension  NOT NULL,
    conversion_factor_to_si NUMERIC(24,12) NOT NULL,
    
    -- Metadata
    unit_name             VARCHAR(100),
    unit_symbol           VARCHAR(10),
    is_metric             BOOLEAN DEFAULT TRUE,
    is_active             BOOLEAN DEFAULT TRUE,
    
    created_at            TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at            TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    PRIMARY KEY (unit_code, dimension)
);

-- Seed data
INSERT INTO ref_unit (unit_code, dimension, conversion_factor_to_si, unit_name, unit_symbol, is_metric) VALUES
-- Length
('mm',    'LENGTH',             0.001,           'Millimeter',        'mm',   TRUE),
('cm',    'LENGTH',             0.01,            'Centimeter',        'cm',   TRUE),
('m',     'LENGTH',             1.0,             'Meter',             'm',    TRUE),
('km',    'LENGTH',             1000.0,          'Kilometer',         'km',   TRUE),
('in',    'LENGTH',             0.0254,          'Inch',              'in',   FALSE),
('ft',    'LENGTH',             0.3048,          'Foot',              'ft',   FALSE),
('yd',    'LENGTH',             0.9144,          'Yard',              'yd',   FALSE),

-- Width/Height (b/h dimensions)
('mm',    'b',                  0.001,           'Millimeter',        'mm',   TRUE),
('m',     'b',                  1.0,             'Meter',             'm',    TRUE),
('mm',    'h',                  0.001,           'Millimeter',        'mm',   TRUE),
('m',     'h',                  1.0,             'Meter',             'm',    TRUE),

-- Area
('m2',    'AREA',               1.0,             'Square Meter',      'm²',   TRUE),
('cm2',   'AREA',               0.0001,          'Square Centimeter', 'cm²',  TRUE),
('mm2',   'AREA',               0.000001,        'Square Millimeter', 'mm²',  TRUE),
('ft2',   'AREA',               0.09290304,      'Square Foot',       'ft²',  FALSE),
('in2',   'AREA',               0.00064516,      'Square Inch',       'in²',  FALSE),
('m2',    'CROSSSECTIONAREA',   1.0,             'Square Meter',      'm²',   TRUE),
('m2',    'OUTERSURFACEAREA',   1.0,             'Square Meter',      'm²',   TRUE),

-- Volume
('m3',    'VOLUME',             1.0,             'Cubic Meter',       'm³',   TRUE),
('m3',    'GROSSVOLUME',        1.0,             'Cubic Meter',       'm³',   TRUE),
('m3',    'NETVOLUME',          1.0,             'Cubic Meter',       'm³',   TRUE),
('cm3',   'VOLUME',             0.000001,        'Cubic Centimeter',  'cm³',  TRUE),
('L',     'VOLUME',             0.001,           'Liter',             'L',    TRUE),
('ft3',   'VOLUME',             0.0283168,       'Cubic Foot',        'ft³',  FALSE),
('gal',   'VOLUME',             0.00378541,      'Gallon (US)',       'gal',  FALSE),

-- Mass
('kg',    'MASS',               1.0,             'Kilogram',          'kg',   TRUE),
('g',     'MASS',               0.001,           'Gram',              'g',    TRUE),
('t',     'MASS',               1000.0,          'Tonne (Metric)',    't',    TRUE),
('lb',    'MASS',               0.453592,        'Pound',             'lb',   FALSE),
('oz',    'MASS',               0.0283495,       'Ounce',             'oz',   FALSE),

-- Time
('s',     'TIME',               1.0,             'Second',            's',    TRUE),
('min',   'TIME',               60.0,            'Minute',            'min',  TRUE),
('hr',    'TIME',               3600.0,          'Hour',              'hr',   TRUE),
('day',   'TIME',               86400.0,         'Day',               'day',  TRUE),

-- Count & Ratio
('nr',    'COUNT',              1.0,             'Number',            'nr',   TRUE),
('pc',    'COUNT',              1.0,             'Piece',             'pc',   TRUE),
('ea',    'COUNT',              1.0,             'Each',              'ea',   TRUE),
('ratio', 'RATIO',              1.0,             'Ratio',             '',     TRUE),
('%',     'RATIO',              0.01,            'Percent',           '%',    TRUE)

ON CONFLICT (unit_code, dimension) DO NOTHING;

-- ============================================================
-- UNIT MAPPING RULES  (IFC / Revit / ArchiCAD → internal codes)
-- ============================================================
CREATE TABLE IF NOT EXISTS unit_mapping_rules (
    mapping_id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    
    source_system       VARCHAR(100) NOT NULL,
    source_unit_string  VARCHAR(100) NOT NULL,
    
    target_unit_code    VARCHAR(20) NOT NULL,
    target_dimension    unit_dimension NOT NULL,
    
    -- Validation & metadata
    is_verified         BOOLEAN DEFAULT FALSE,
    notes               TEXT,
    created_at          TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    UNIQUE(source_system, source_unit_string, target_dimension),
    
    FOREIGN KEY (target_unit_code, target_dimension)
        REFERENCES ref_unit(unit_code, dimension)
);

-- Seed data
INSERT INTO unit_mapping_rules (source_system, source_unit_string, target_unit_code, target_dimension, is_verified) VALUES
-- IFC4 Standard
('IFC4',   'METRE',            'm',  'LENGTH',         TRUE),
('IFC4',   'MILLIMETRE',       'mm', 'LENGTH',         TRUE),
('IFC4',   'CENTIMETRE',       'cm', 'LENGTH',         TRUE),
('IFC4',   'KILOMETRE',        'km', 'LENGTH',         TRUE),
('IFC4',   'SQUARE_METRE',     'm2', 'AREA',           TRUE),
('IFC4',   'CUBIC_METRE',      'm3', 'VOLUME',         TRUE),
('IFC4',   'KILOGRAM',         'kg', 'MASS',           TRUE),
('IFC4',   'GRAM',             'g',  'MASS',           TRUE),
('IFC4',   'SECOND',           's',  'TIME',           TRUE),

-- IFC2x3 (legacy)
('IFC2x3', 'LENGTHUNIT',       'm',  'LENGTH',         TRUE),
('IFC2x3', 'AREAUNIT',         'm2', 'AREA',           TRUE),
('IFC2x3', 'VOLUMEUNIT',       'm3', 'VOLUME',         TRUE),

-- Revit
('Revit',  'Millimeters',      'mm', 'LENGTH',         TRUE),
('Revit',  'Centimeters',      'cm', 'LENGTH',         TRUE),
('Revit',  'Meters',           'm',  'LENGTH',         TRUE),
('Revit',  'Feet',             'ft', 'LENGTH',         TRUE),
('Revit',  'Inches',           'in', 'LENGTH',         TRUE),
('Revit',  'Feet and Inches',  'ft', 'LENGTH',         TRUE),
('Revit',  'Square Feet',      'ft2','AREA',           TRUE),
('Revit',  'Square Meters',    'm2', 'AREA',           TRUE),
('Revit',  'Cubic Feet',       'ft3','VOLUME',         TRUE),
('Revit',  'Cubic Meters',     'm3', 'VOLUME',         TRUE),
('Revit',  'Kilograms',        'kg', 'MASS',           TRUE),
('Revit',  'Pounds',           'lb', 'MASS',           TRUE),

-- ArchiCAD
('ArchiCAD','m',               'm',  'LENGTH',         TRUE),
('ArchiCAD','mm',              'mm', 'LENGTH',         TRUE),
('ArchiCAD','cm',              'cm', 'LENGTH',         TRUE),
('ArchiCAD','m2',              'm2', 'AREA',           TRUE),
('ArchiCAD','m3',              'm3', 'VOLUME',         TRUE),

-- Tekla Structures
('Tekla',  'mm',               'mm', 'LENGTH',         TRUE),
('Tekla',  'cm',               'cm', 'LENGTH',         TRUE),
('Tekla',  'm',                'm',  'LENGTH',         TRUE),
('Tekla',  'kg',               'kg', 'MASS',           TRUE),
('Tekla',  'ton',              't',  'MASS',           TRUE),

-- Navisworks
('Navisworks', 'Meters',       'm',  'LENGTH',         TRUE),
('Navisworks', 'Feet',         'ft', 'LENGTH',         TRUE),
('Navisworks', 'Millimeters',  'mm', 'LENGTH',         TRUE)

ON CONFLICT (source_system, source_unit_string, target_dimension) DO NOTHING;

-- ============================================================
-- PROJECT STATUS REFERENCE
-- ============================================================
CREATE TABLE IF NOT EXISTS ref_project_status (
    status_code     VARCHAR(50) PRIMARY KEY,
    status_name     VARCHAR(100) NOT NULL,
    description     TEXT,
    is_active_state BOOLEAN DEFAULT TRUE,  -- TRUE for ongoing projects
    sort_order      INTEGER,
    color_hex       VARCHAR(7)  -- For UI display
);

INSERT INTO ref_project_status (status_code, status_name, description, is_active_state, sort_order, color_hex) VALUES
    ('TENDER',          'Tender',           'Project in tender/bidding phase',           TRUE,  1, '#FFB300'),
    ('AWARDED',         'Awarded',          'Contract awarded',                          TRUE,  2, '#4CAF50'),
    ('DESIGN',          'Design',           'In design phase',                           TRUE,  3, '#2196F3'),
    ('PROCUREMENT',     'Procurement',      'Procuring materials/contractors',           TRUE,  4, '#9C27B0'),
    ('CONSTRUCTION',    'Construction',     'Active construction',                       TRUE,  5, '#FF5722'),
    ('COMMISSIONING',   'Commissioning',    'Commissioning & testing',                   TRUE,  6, '#00BCD4'),
    ('HANDOVER',        'Handover',         'Handover to client',                        TRUE,  7, '#8BC34A'),
    ('COMPLETED',       'Completed',        'Project completed',                         FALSE, 8, '#607D8B'),
    ('ON_HOLD',         'On Hold',          'Project paused',                            TRUE,  9, '#FF9800'),
    ('CANCELLED',       'Cancelled',        'Project cancelled',                         FALSE, 10, '#F44336')
ON CONFLICT DO NOTHING;

-- ============================================================
-- ACTIVITY STATUS REFERENCE
-- ============================================================
CREATE TABLE IF NOT EXISTS ref_activity_status (
    status_code VARCHAR(50) PRIMARY KEY,
    status_name VARCHAR(100) NOT NULL,
    description TEXT,
    is_complete BOOLEAN DEFAULT FALSE,
    sort_order  INTEGER,
    color_hex   VARCHAR(7)
);

INSERT INTO ref_activity_status (status_code, status_name, description, is_complete, sort_order, color_hex) VALUES
    ('NOT_STARTED', 'Not Started',  'Activity not yet begun',           FALSE, 1, '#9E9E9E'),
    ('PLANNED',     'Planned',      'Activity planned',                 FALSE, 2, '#2196F3'),
    ('IN_PROGRESS', 'In Progress',  'Activity currently underway',      FALSE, 3, '#FF9800'),
    ('COMPLETED',   'Completed',    'Activity finished',                TRUE,  4, '#4CAF50'),
    ('DELAYED',     'Delayed',      'Activity behind schedule',         FALSE, 5, '#F44336')
ON CONFLICT DO NOTHING;

-- ============================================================
-- INDEXES (Reference Tables)
-- ============================================================

-- ref_unit
CREATE INDEX IF NOT EXISTS idx_ref_unit_dim ON ref_unit(dimension);
CREATE INDEX IF NOT EXISTS idx_ref_unit_active ON ref_unit(unit_code, dimension) WHERE is_active = TRUE;

-- unit_mapping_rules
CREATE INDEX IF NOT EXISTS idx_umap_source ON unit_mapping_rules(source_system, source_unit_string);
CREATE INDEX IF NOT EXISTS idx_umap_target ON unit_mapping_rules(target_unit_code, target_dimension);
CREATE INDEX IF NOT EXISTS idx_umap_system ON unit_mapping_rules(source_system);
CREATE INDEX IF NOT EXISTS idx_umap_verified ON unit_mapping_rules(source_system) WHERE is_verified = TRUE;

-- uniclass_classification
CREATE INDEX IF NOT EXISTS idx_uniclass_code ON uniclass_classification(uniclass_code);
CREATE INDEX IF NOT EXISTS idx_uniclass_table ON uniclass_classification(uniclass_table);
CREATE INDEX IF NOT EXISTS idx_uniclass_parent ON uniclass_classification(parent_code);
CREATE INDEX IF NOT EXISTS idx_uniclass_level ON uniclass_classification(uniclass_table, level);
CREATE INDEX IF NOT EXISTS idx_uniclass_active ON uniclass_classification(is_active) WHERE is_active = TRUE;
CREATE INDEX IF NOT EXISTS idx_uniclass_title ON uniclass_classification USING gin(to_tsvector('english', title));

-- ============================================================
-- HELPER FUNCTIONS
-- ============================================================

-- Get conversion factor for unit mapping
CREATE OR REPLACE FUNCTION get_conversion_factor(
    p_source_system VARCHAR,
    p_source_unit VARCHAR,
    p_dimension unit_dimension
)
RETURNS NUMERIC AS $$
DECLARE
    v_target_unit VARCHAR;
    v_conversion_factor NUMERIC;
BEGIN
    -- First, map source unit to target unit
    SELECT target_unit_code INTO v_target_unit
    FROM unit_mapping_rules
    WHERE source_system = p_source_system
      AND source_unit_string = p_source_unit
      AND target_dimension = p_dimension
      AND is_verified = TRUE
    LIMIT 1;
    
    IF v_target_unit IS NULL THEN
        RETURN NULL;
    END IF;
    
    -- Then get conversion factor
    SELECT conversion_factor_to_si INTO v_conversion_factor
    FROM ref_unit
    WHERE unit_code = v_target_unit
      AND dimension = p_dimension;
    
    RETURN v_conversion_factor;
END;
$$ LANGUAGE plpgsql STABLE;

-- Get Uniclass hierarchy path
CREATE OR REPLACE FUNCTION get_uniclass_path(p_uniclass_code VARCHAR)
RETURNS TEXT AS $$
WITH RECURSIVE hierarchy AS (
    SELECT 
        uniclass_code,
        title,
        parent_code,
        1 AS depth,
        title::TEXT AS path
    FROM uniclass_classification
    WHERE uniclass_code = p_uniclass_code
    
    UNION ALL
    
    SELECT 
        u.uniclass_code,
        u.title,
        u.parent_code,
        h.depth + 1,
        u.title || ' > ' || h.path
    FROM uniclass_classification u
    INNER JOIN hierarchy h ON u.uniclass_code = h.parent_code
)
SELECT path
FROM hierarchy
ORDER BY depth DESC
LIMIT 1;
$$ LANGUAGE sql STABLE;

COMMENT ON TABLE ref_unit IS 'Reference table for unit conversions to SI standard';
COMMENT ON TABLE unit_mapping_rules IS 'Mapping rules from BIM software units to internal unit codes';
COMMENT ON TABLE uniclass_classification IS 'Uniclass 2015 classification hierarchy';
COMMENT ON TABLE ref_project_status IS 'Reference table for valid project statuses';
COMMENT ON TABLE ref_activity_status IS 'Reference table for valid activity statuses';

COMMENT ON FUNCTION get_conversion_factor IS 'Get SI conversion factor for a source system unit';
COMMENT ON FUNCTION get_uniclass_path IS 'Get full hierarchical path for a Uniclass code';
