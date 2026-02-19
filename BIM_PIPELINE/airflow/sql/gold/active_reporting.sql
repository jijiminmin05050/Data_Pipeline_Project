-- ============================= GOLD LAYER: ACTIVE PROJECTS REPORTING
-- Purpose: Business Intelligence and reporting views for active projects
-- Handles: Aggregation, KPIs, dashboards, analytics
-- Strategy: Pre-computed, optimised views for reporting

CREATE SCHEMA IF NOT EXISTS gold;

-- ======================= 1. PROJECT PORTFOLIO OVERVIEW ================================== --
CREATE OR REPLACE VIEW gold.active_portfolio_summary AS
SELECT 
    COUNT(*) AS total_projects,
    COUNT(*) FILTER (WHERE status = 'TENDER') AS tender_count,
    COUNT(*) FILTER (WHERE status = 'DESIGN') AS design_count,
    COUNT(*) FILTER (WHERE status = 'CONSTRUCTION') AS construction_count,
    COUNT(*) FILTER (WHERE status = 'IN_PROGRESS') AS in_progress_count,
    SUM(total_budget::NUMERIC) AS total_budget_all,
    AVG(total_budget::NUMERIC) AS avg_budget_per_project,
    COUNT(*) FILTER (WHERE planned_end_date < CURRENT_DATE AND actual_end_date IS NULL) AS overdue_count,
    COUNT(*) FILTER (WHERE start_date > CURRENT_DATE - INTERVAL '30 days') AS new_projects_last_30_days
FROM projects_active
WHERE is_deleted = FALSE;

-- ========================== 2. PROJECT HEALTH DASHBOARD ================================ --
CREATE OR REPLACE VIEW gold.active_project_health AS
SELECT
    p.project_id,
    p.project_name,
    p.status,
    p.start_date,
    p.planned_end_date,
    p.actual_end_date,
    -- Schedule health
    CASE 
        WHEN p.planned_end_date IS NOT NULL
        THEN CURRENT_DATE - p.planned_end_date
    END AS days_overdue,

    CASE
        WHEN p.actual_end_date IS NOT NULL THEN 'COMPLETED'
        WHEN p.planned_end_date < CURRENT_DATE THEN 'OVERDUE'
        WHEN p.planned_end_date < CURRENT_DATE + INTERVAL '30 days' THEN 'AT_RISK'
        ELSE 'ON_TRACK'
    END AS schedule_status,

    -- Progress metrics
    COALESCE(act.completed_activities, 0) AS completed_activities,
    COALESCE(act.total_activities, 0) AS total_activities
    COALESCE(
        CASE
            WHEN act.total_activities > 0
            THEN ROUND((act.completed_activities::NUMERIC / act.total_activities::NUMERIC) * 100,2)
            ELSE 0
        END,
        0
    ) AS activity_completion_pct,

    -- Cost metrics
    COALESCE(cost.budgeted_total, 0) AS budgeted_cost
    COALESCE(cost.actual_total, 0) AS actual_cost,
    COALESCE(cost.commited_total,0) AS committed_cost,
    COALESCE(
        CASE 
            WHEN cost.budgeted_total > 0
            THEN ROUND(((cost.actual_total + cost.commited_total) / cost.budgeted_total) * 100, 2)
            ELSE 0
        END,
        0
    ) AS cost_consumed_pct,

    -- BIM metrics
    COALESCE(bim.total_models, 0) AS bim_models_count,
    COALESCE(bim.total_elements, 0) AS bim_elements_count,
    COALESCE(bim.pending_models, 0) AS pending_bim_models,

    p.updated_at
FROM projects_active p
LEFT JOIN (
    SELECT 
        wbs.project_id,
        COUNT(a.activity_id) AS total_activities,
        COUNT(a.activity_id) FILTER (WHERE a.percent_complete = 100) AS completed_activities
    FROM work_breakdown_structure wbs
    LEFT JOIN activity a ON a.wbs_id = wbs.wbs_id
    GROUP BY wbs.project_id
) act ON act.project_id = p.project_id
LEFT JOIN (
    SELECT
        cbs.project_id,
        SUM(ci.budgeted_cost::NUMERIC) AS budgeted_total,
        SUM(ci.actual_cost) AS actual_total,
        SUM(ci.committed_cost) AS  commited_total
    FROM cost_breakdown_structure cbs
    LEFT JOIN cost_item ci ON ci.cbs_id = cbs.cbs_id
    GROUP BY cbs.project_id
) cost ON cost.project_id = p.project_id
LEFT JOIN (
    SELECT
        project_id,
        COUNT(*) AS total_models,
        SUM (total_elements) AS total_elements,
        COUNT(*) FILTER (WHERE processing_status != 'COMPLETED') AS pending_models
    FROM bim_model
    GROUP BY project_id
) bim ON bim.project_id = p.project_id
WHERE p.is_deleted = FALSE;

-- ========================= 3. SPATIAL HIERARCHY ================================= --
CREATE OR REPLACE VIEW gold.active_spatial_metrics AS
SELECT 
    p.project_id,
    p.project_code,
    p.project_name,
    
    -- sites tracking
    COUNT(DISTINCT s.site_id) AS total_sites,
    SUM(a.site_area) AS total_site_area,

    -- building tracking
    COUNT(DISTINCT b.building_id) AS total_buildings,
    SUM(b.gross_floor_area) AS total_gross_floor_area,
    COUNT(DISTINCT b.building_id) FILTER (WHERE b.building_category = 'RESIDENTIAL') AS residential_buildings,
    COUNT(DISTINCT b.building_id) FILTER (WHERE b.building_category = 'COMMERCIAL') AS commercial_buildings,
    COUNT(DISTINCT b.building_id) FILTER (WHERE b.building_category = 'INDUSTRIAL') AS industrial_buildings,
    COUNT(DISTINCT b.building_id) FILTER (WHERE b.building_category = 'INSTITUITIIONAL') AS instituitional_buildings,
    COUNT(DISTINCT b.building_id) FILTER (WHERE b.building_category = 'MIXED_USE') AS mixed_use_buildings,
    COUNT(DISTINCT b.building_id) FILTER (WHERE b.building_category = 'GENERAL') AS general_buildings,
    b.total_floors,
    b.total_length,

    -- level tracking
    COUNT(DISTINCT l.level_id) AS total_levels,
    COUNT(DISTINCT l.level_id) FILTER (WHERE l.level_type = 'VERTICAL') AS vertical_levels,
    COUNT(DISTINCT l.level_id) FILTER (WHERE l.level_type = 'LINEAR') AS linear_levels,
    COUNT(DISTINCT l.level_id) FILTER (WHERE l.level_type = 'AREA') AS area_levels,

    -- zone tracking
    COUNT( DISTINCT z.zone_id) AS total_zones,
    SUM(z.zone_area) AS total_zone_area
FROM projects_active p
LEFT JOIN site s ON s.project_id = p.project_id AND s.is_deleted = FALSE
LEFT JOIN building b ON b.project_id = p.project_id AND b.is_deleted = FALSE
LEFT JOIN spatial_level l ON l.project_id = p.project_id AND l.is_deleted = FALSE
LEFT JOIN zone z ON z.project_id ON z.project_id = p.project_id AND z.is_deleted = FALSE
WHERE p.is_deleted = FALSE
GROUP BY p.project_id, p.project_code, p.project_name;


-- ======================= 4. BIM DATA QUALITY METRICS ================================
CREATE OR REPLACE VIEW gold.active_bim_quality AS
SELECT 
    -- model tracking
    p.project_id,
    p.project_code,
    p.project_name,
    m.model_id,
    m.model_name,
    m.discipline,
    m.processing_status,

    -- elements tracking
    COUNT(e.element_id) AS total_elements,
    COUNT(e.element_id) FILTER (WHERE e.uniclass_ef IS NOT NULL) AS element_with_uniclass_ef,
    COUNT(e.element_id) FILTER (WHERE e.uniclass_ss IS NOT NULL) AS element_with_uniclass_ss,
    COUNT(DISTINCT uc.element_id) FILTER (WHERE uc.classification_code ~* '^PR(_[0-9]{2}){1,4}$]') AS element_with_pr,

    ROUND(
        (COUNT(e.element_id) FILTER (WHERE e.uniclass_ss IS NOT NULL)::NUMERIC / 
        NULLIF(COUNT(e.element_id), 0)) * 100,
        2
    ) AS uniclass_ss_coverage_pct,

    -- bim info tracking
    COUNT(DISTINCT g.geometry_id) AS elements_with_geometry,
    COUNT(DISTINCT q.quantity_id) AS total_quantities,
    COUNT(DISTINCT prop.property_id) AS total_properties,

    m.upload_date,
    m.file_size_bytes / (1024.0 * 1024.0) AS file_size_mb

FROM projects_active p
JOIN bim_model m ON m.project_id = p.project_id
LEFT JOIN bim_element e ON  e.model_id = m.model_id AND e.is_deleted= FALSE
LEFT JOIN uniclass_classification uc ON uc.element_id = e.element_id
LEFT JOIN bim_geometry g ON g.element_id = e.element_id
LEFT JOIN bim_quantity q ON q.element_id = e.element_id
LEFT JOIN bim_properties prop ON prop.element_id = e.element_id
WHERE p.is_deleted = FALSE
GROUP BY p.project_id, p.project_code, p.project_name,
        m.model_id, m.model_name, m.discipline, m.processing_status,
        m.upload_date, m.file_size_bytes;

-- ================================= 5. SCHEDULE PERFORMANCE ==================================== --
CREATE OR REPLACE VIEW gold.active_schedule_performance AS
SELECT
    -- schedule health
    p.project_id,
    p.project_code,
    p.project_name,
    wbs.wbs_code,
    wbs.wbs_name,

    COUNT(a.activity_id) AS total_activities,
    COUNT(a.activity_id) FILTER (WHERE a.status = 'COMPLETED') AS completed_activities
    COUNT(a.activity_id) FILTER (WHERE a.status='IN_PROGRESS') AS in_progress_activities,
    COUNT(a.activity_id) FILTER (WHERE a.status = 'NOT_STARTED') AS not_started_activities,

    -- Schedule metrics
    SUM(a.planned_duration) AS total_planned_duration_days,
    AVG(a.percent_complete) AS avg_completion_pct,

    --Delays
    COUNT(a.activity_id) FILTER (
        WHERE a.planned_finish < CURRENT_DATE
        AND a.actual_finish IS NULL
        AND a.status != 'COMPLETED'
    ) AS overdue_activities,

    --Critical path
    COUNT(a.activity_id) FILTER (WHERE a.is_on_critical_path = TRUE) AS critical_path_activities,
    COUNT(a.activity_id) FILTER (
        WHERE a.is_on_critical_path = TRUE
        AND a.status = 'COMPLETED'
        ) AS critical_completed
FROM projects_active p
JOIN work_breakdown_structure wbs ON wbs.project_id = p.project_id
LEFT JOIN activity a ON a.wbs_id = wbs.wbs_id
WHERE a.is_deleted = FALSE
GROUP BY p.project_id, p.project_name, p.project_code, wbs.wbs_code, wbs.wbs_name;

-- ====================================== 6. COST DOMAIN ============================================== --
CREATE OR REPLACE VIEW gold.active_cost_performance AS
SELECT
    p.project_id,
    p.project_code,
    p.project_name,
    cbs.cbs_code,
    cbs.cbs_name,
    cbs.cbs_level,

    COUNT(ci.cost_item_id) AS total_cost_items,
    SUM(ci.budgeted_cost::NUMERIC) AS budgeted_cost,
    SUM(ci.actual_cost) AS actual_cost,
    SUM(ci.committed_cost) AS committed_cost,
    SUM(ci.budgeted_cost::NUMERIC) - SUM(ci.actual_cost) - SUM(ci.committed_cost) AS remaining_budget,

    -- Variance
    SUM(ci.actual_cost) - SUM(ci.budgeted_cost::NUMERIC) AS cost_variance,
    CASE
        WHEN SUM(ci.budgeted_cost::NUMERIC) > 0 THEN
            ROUND(((SUM(ci.actual_cost) - SUM(ci.budgeted_cost::NUMERIC)) / 
            SUM(ci.budgeted_cost::NUMERIC)) * 100, 2)
        ELSE 0
    END AS cost_variance_pct,

    -- AEC (Estimate at Completion)
    SUM(ci.actual_cost) + SUM(ci.committed_cost) AS estimate_at_completion,

    CASE
        WHEN SUM(ci.budgeted_cost::NUMERIC) > 0 THEN
            ROUND((SUM(ci.actual_cost + ci.committed_cost) / SUM(ci.budgeted_cost::NUMERIC)) * 100, 2)
        ELSE 0
    END AS budget_consumed_pct
FROM projects_active p
JOIN cost_breakdown_structure cbs ON cbs.project_id = p.project_id
LEFT JOIN cost_item ci ON ci.cbs_id = cbs.cbs_id
WHERE p.is_deleted = FALSE
GROUP BY p.project_id, p.project_code, p.project_name,
        cbs.cbs_code, cbs.cbs_name, cbs.cbs_level;

-- =================================== 7. INGESTION MAPPING STATUS ================================= --
CREATE OR REPLACE VIEW gold.active_mapping_coverage AS
SELECT
    p.project_id,
    p.project_code,
    p.project_name,

    -- BIM to Work Mapping
    COUNT(DISTINCT e.element_id) AS total_bim_elements,
    COUNT(DISTINCT bw.element_id) AS elements_mapped_to_work,
    ROUND(
        (COUNT(DISTINCT bw.element_id)::NUMERIC / NULLIF(COUNT(DISTINCT e.element_id), 0)) * 100, 2
    ) AS bim_work_mapping_pct,
    COUNT(DISTINCT bw.mapping_id) FILTER (WHERE bw.is_human_verified = TRUE) AS verified_bim_work_mappings,
    AVG(bw.confidence_score) AS avg_bim_work_confidence,

    -- BIM to Cost Mapping
    COUNT(DISTINCT bc.element_id) AS elements_mapped_to_cost,
    ROUND(
        (COUNT(DISTINCT bc.element_id)::NUMERIC / NULLIF(COUNT(DISTINCT e.element_id), 0)) * 100, 2
    ) AS bim_cost_mapping_pct,
    SUM(bc.total_cost) AS total_mapped_cost,

    -- WORK TO COST MAPPING
    COUNT(DISTINCT a.activity_id) AS total_activities,
    COUNT(DISTINCT wc.activity_id) AS activities_mapped_to_cost,
    ROUND(
        (COUNT(DISTINCT wc.activity_id)::NUMERIC / NULLIF(COUNT(DISTINCT e.element_id), 0)) * 100, 2
    ) AS work_cost_mapping_pct

FROM projects_active p
LEFT JOIN bim_element e ON e.project_id = p.project_id AND e.is_deleted = FALSE
LEFT JOIN bim_to_work_mapping bw ON bw.element_id = e.element_id
LEFT JOIN bim_to_cost_mapping bc ON bc.element_id = e.element_id
LEFT JOIN work_breakdown_structure wbs ON wbs.project_id = p.project_id
LEFT JOIN activity a ON a.wbs_id = wbs.wbs_id
LEFT JOIN work_to_cost_mapping wc ON wc.activity_id = a.activity_id
WHERE p.is_deleted = FALSE
GROUP BY p.project_id, p.project_code, p.project_name;

-- ================================== 8. MILESTONE TRACKING ======================================= --
CREATE OR REPLACE VIEW gold.active_milestone_status AS
SELECT
    p.project_id,
    p.project_code,
    p.project_name,
    m.milestone_id,
    m.milestone_name,
    m.milestone_type,
    m.planned_date,
    m.forecast_date,
    m.actual_date,
    m.is_critical,
    m.status,

    CASE 
        WHEN m.actual_date IS NOT NULL THEN 'ARCHIVED'
        WHEN m.planned_date < CURRENT_DATE AND m.actual_date IS NULL THEN 'OVERDUE'
        WHEN m.planned_date < CURRENT_DATE + INTERVAL '30 days' THEN 'UPCOMING'
        ELSE 'FUTURE'
    END AS milestone_status,

    CASE
        WHEN m.actual_date IS NOT NULL AND m.planned_date IS NOT NULL 
        THEN m.actual_date - m.planned_date
        WHEN m.forecast_date IS NOT NULL AND m.planned_date IS NOT NULL 
        THEN m.forecast_date - m.planned_date
    END AS variance_days
FROM projects_active p
JOIN milestone m ON m.project_id = p.project_id
WHERE p.is_deleted = FALSE
ORDER BY p.project_code, m.planned_date;

-- =================================== 9. EXECUTIVE KPI DASHBOARD ==================================== --
CREATE OR REPLACE VIEW gold.active_executive_kpis AS
SELECT
    p.project_id,
    p.project_code,
    p.project_name,
    p.client_name,
    p.status,
    p.start_date,
    p.planned_end_date,

    -- financial kpis
    p.total_budget::NUMERIC AS total_budget,
    COALESCE(cost.actual_cost, 0) AS actual_cost,
    COALESCE(cost.commited_cost, 0) AS committed_cost,
    p.total_budget::NUMERIC - COALESCE(cost.actual_cost, 0) - COALESCE(cost.committed_cost, 0) AS remaining_budget,
    ROUND(
        COALESCE((cost.actual_cost + cost.commited_cost) / NULLIF(p.total_budget::NUMERIC, 0) * 100, 0),
        2
    ) AS budget_consumed_pct,

    -- Schedule KPIS
    CASE
        WHEN p.planned_end_date IS NOT NULL
        THEN ROUND(
            (EXTRACT(EPOCH FROM (CURRENT_DATE - p.start_date)) / 
            NULLIF(EXTRACT(EPOCH FROM (p.planned_end_date - p.start_date)), 0)) * 100, 2
        )
    END AS schedule_elapsed_pct,

    COALESCE(ROUND(act.avg_completion, 2), 0) AS avg_activity_completion,

    -- Performance index
    CASE 
        WHEN cost.budgeted_cost > 0 AND act.avg_completion > 0 THEN 
            ROUND((act.avg_completion / (cost.actual_cost / NULLIF(cost.budgeted_cost, 0))) * 100, 2)
        ELSE NULL
    END AS cost_performance_index, 

    -- Risk indicators
    CASE 
        WHEN p.planned_end_date < CURRENT_DATE THEN 'RED'
        WHEN p.planned_end_date  < CURRENT_DATE + INTERVAL '30 days' THEN 'YELLOW'
        ELSE 'GREEN'
    END AS schedule_risk,

    CASE 
        WHEN (cost.actual_cost + cost.committed_cost) > p.total_budget::NUMERIC * 0.95 THEN 'RED'
        WHEN (cost.actual_cost + cost.commited_cost) > p.total_budget::NUMERIC * 0.85 THEN 'YELLOW'
        ELSE 'GREEN'
    END AS budget_risk,

    p.updated_at
FROM projects_active p
LEFT JOIN (
    SELECT
        cbs.project_id,
        SUM(ci.budgeted_cost::NUMERIC) AS budgeted_cost,
        SUM(ci.actual_cost) AS actual_cost,
        SUM(ci.committed_cost) AS commited_cost
    FROM cost_breakdown_structure cbs
    LEFT JOIN cost_item ci ON ci.cbs_id = cbs.cbs_id
    GROUP BY cbs.project_id
) cost ON cost.project_id = p.project_id
LEFT JOIN (
    SELECT 
        wbs.project_id,
        AVG(a.percent_complete) AS avg_completion
    FROM work_breakdown_structure wbs
    LEFT JOIN activity a ON a.wbs_id = wbs.wbs_id
    GROUP BY wbs.project_id
) act ON act.project_id = p.project_id
WHERE p.is_deleted = FALSE;

-- ================================ COMMENTS ================================= --
COMMENT ON SCHEMA gold IS 'Business intelligence and reporting layer for active BIM projects';
COMMENT ON VIEW gold.active_portfolio_summary IS 'High-level portfolio overview with project counts and budget summaries';
COMMENT ON VIEW gold.active_project_health IS 'Comprehensive project health dashboard with schedule, cost, and progress metrics';
COMMENT ON VIEW gold.active_executive_kpis IS 'Executive-level KPI dashboard with performance indices and risk indicators';






