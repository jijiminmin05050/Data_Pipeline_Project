CREATE OR REPLACE VIEW vw_project_type_summary AS
SELECT 
    uniclass_co,
    project_sector,
    COUNT(*) AS project_count,
    COUNT(*) FILTER (WHERE status = 'ACTIVE') AS active_count,
    COUNT(*) FILTER (WHERE status = 'COMPLETED') AS completed_count,
    SUM(COALESCE(contract_value, 0)) AS total_contract_value
FROM projects_active
WHERE is_deleted = FALSE
  AND uniclass_co IS NOT NULL
GROUP BY uniclass_co, project_sector
ORDER BY project_count DESC;

COMMENT ON VIEW vw_project_type_summary IS 'Summary of projects by Uniclass Co type and sector';

-- ============================================================
-- Helper View: Building Type Summary
-- ============================================================

CREATE OR REPLACE VIEW vw_building_type_summary AS
SELECT 
    s.uniclass_en,
    s.site_type,
    COUNT(DISTINCT s.site_id) AS site_count,
    SUM(s.gross_floor_area) AS total_gfa,
    AVG(s.gross_floor_area) AS avg_gfa,
    COUNT(DISTINCT s.project_id) AS project_count
FROM site s
WHERE s.uniclass_en IS NOT NULL
GROUP BY s.uniclass_en, s.site_type
ORDER BY site_count DESC;

COMMENT ON VIEW vw_building_type_summary IS 'Summary of buildings by Uniclass En type';
-- Example: Set project types based on keywords in project name
-- This is a starting point - you'll need to customize based on your data

/*
UPDATE projects_active
SET 
    uniclass_co = CASE
        WHEN LOWER(project_name) LIKE '%hospital%' OR LOWER(project_name) LIKE '%medical%' THEN 'Co_80'
        WHEN LOWER(project_name) LIKE '%office%' THEN 'Co_10'
        WHEN LOWER(project_name) LIKE '%warehouse%' OR LOWER(project_name) LIKE '%industrial%' THEN 'Co_30'
        WHEN LOWER(project_name) LIKE '%school%' OR LOWER(project_name) LIKE '%university%' THEN 'Co_90'
        WHEN LOWER(project_name) LIKE '%residential%' OR LOWER(project_name) LIKE '%apartment%' THEN 'Co_50'
        ELSE NULL
    END,
    project_sector = CASE
        WHEN LOWER(project_name) LIKE '%hospital%' OR LOWER(project_name) LIKE '%medical%' THEN 'Healthcare'
        WHEN LOWER(project_name) LIKE '%office%' THEN 'Commercial'
        WHEN LOWER(project_name) LIKE '%warehouse%' OR LOWER(project_name) LIKE '%industrial%' THEN 'Industrial'
        WHEN LOWER(project_name) LIKE '%school%' OR LOWER(project_name) LIKE '%university%' THEN 'Education'
        WHEN LOWER(project_name) LIKE '%residential%' OR LOWER(project_name) LIKE '%apartment%' THEN 'Residential'
        ELSE NULL
    END
WHERE uniclass_co IS NULL;

UPDATE site
SET 
    uniclass_en = CASE
        WHEN LOWER(site_name) LIKE '%hospital%' THEN 'En_80_10'
        WHEN LOWER(site_name) LIKE '%office%' THEN 'En_10_20'
        WHEN LOWER(site_name) LIKE '%warehouse%' THEN 'En_30_20'
        WHEN LOWER(site_name) LIKE '%school%' THEN 'En_90_10'
        ELSE NULL
    END,
    site_type = CASE
        WHEN LOWER(site_name) LIKE '%hospital%' THEN 'Medical Facility'
        WHEN LOWER(site_name) LIKE '%office%' THEN 'Office Building'
        WHEN LOWER(site_name) LIKE '%warehouse%' THEN 'Warehouse'
        WHEN LOWER(site_name) LIKE '%school%' THEN 'School'
        ELSE NULL
    END
WHERE uniclass_en IS NULL;
*/

-- ============================================================
-- Validation Queries
-- ============================================================

-- Check projects with context
SELECT 
    project_code,
    project_name,
    uniclass_co,
    project_sector
FROM projects_active
WHERE uniclass_co IS NOT NULL
LIMIT 10;

-- Check sites with context
SELECT 
    site_name,
    uniclass_en,
    site_type
FROM site
WHERE uniclass_en IS NOT NULL
LIMIT 10;

-- Count coverage
SELECT 
    COUNT(*) AS total_projects,
    COUNT(uniclass_co) AS projects_with_co,
    ROUND(COUNT(uniclass_co)::NUMERIC / COUNT(*) * 100, 1) AS co_coverage_pct
FROM projects_active
WHERE is_deleted = FALSE;

SELECT 
    COUNT(*) AS total_sites,
    COUNT(uniclass_en) AS sites_with_en,
    ROUND(COUNT(uniclass_en)::NUMERIC / COUNT(*) * 100, 1) AS en_coverage_pct
FROM site;
