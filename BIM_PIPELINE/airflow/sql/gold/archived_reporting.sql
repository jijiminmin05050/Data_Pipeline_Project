-- ========================== GOLD LAYER: ARCHIVED PROJECTS REPORTING ================================== --
-- Purpose: Historical analytics and reporting for archived/completed projects
-- Handles: Lessons learned, historical trends, ML training data
-- Strategy: Immutable historical data for analytics and training

-- ============================ 1. ARCHIVED PORTFOLIO SUMMARY ======================================== --
CREATE OR REPLACE VIEW gold.archived_portfolio_summary AS
SELECT 
    COUNT(*) AS total_archived_projects,
    COUNT(*) FILTER (WHERE EXTRACT(YEAR FROM archived_date) = EXTRACT(YEAR FROM CURRENT_DATE)) AS archived_this_year,
    MIN(archived_date) AS first_archived_date,
    MAX(archived_date) AS last_archived_date,

    -- COMPLETION METRICS
    AVG(EXTRACT(DAY FROM (actual_end_date - start_date))) AS avg_project_duration_days,
    MIN(start_date) AS oldest_project_start,
    MAX(actual_end_date) AS most_recent_completion,

    COUNT(DISTINCT client_name) AS unique_clients,
    COUNT(*) FILTER (WHERE actual_end_date > planned_end_date) AS projects_completed_late,
    COUNT(*) FILTER (WHERE actual_end_date <= planned_end_date) AS projects_completed_on_time
FROM projects_archived;

-- ============================== 2. PROJECT COMPLETION ANALYSIS
CREATE OR REPLACE VIEW gold.archived_completion_analysis AS
SELECT
    p.project_id,
    p.project_code,
    p.project_name,
    p.client_name,
    p.start_date,
    p.planned_end_date,
    p.actual_end_date,
    p.archived_date,
    p.archived_by,

    --DURATION METRICS
    EXTRACT(DAY FROM (p.actual_end_date - p.start_date)) AS actual_duration_days,
    EXTRACT(DAY FROM (p.planned_end_date - p.start_date)) AS planned_duration_days,
    EXTRACT( DAY FROM (p.actual_end_date - p.planned_end_date)) AS schedule_variance_days,

    CASE
        WHEN p.actual_end_date <= p.planned_end_date THEN 'ON_TIME'
        WHEN p.actual_end_date <= p.planned_end_date + INTERVAL '30 days' THEN 'MMINOR_DELAY'
        WHEN p.actual_end_date <= p.planned_end_date + INTERVAL '90 days' THEN 'MODERATE_DELAY'
        ELSE 'MAJOR_DELAY'
    END AS completion_category,

    -- SCHEDULE PERFORMANCE INDEX
    CASE
        WHEN EXTRACT( DAY FROM (p.planned_end_date - p.start_date)) > 0 THEN
            ROUND(
                EXTRACT(DAY FROM (p.planned_end_date - p.start_date))::NUMERIC /
                EXTRACT(DAY FROM (p.actual_end_date - p.start_date))::NUMERIC, 3
            )
        ELSE NULL
    END AS schedule_performance_index,

    -- Time since archive
    EXTRACT(DAY FROM (CURRENT_DATE - p.archived_date)) AS days_since_archived,

    -- Activity completion stats
    COALESCE (act.total_activities, 0) AS total_activities,
    COALESCE (act.completed_on_time, 0) AS activities_completed_on_time,
    COALESCE (act.avg_schedule_variance, 0) AS avg_activity_variance_days
FROM projects_archived p
LEFT JOIN (
    SELECT
        wbs.project_id,
        COUNT(a.activity_id) AS total_activities,
        COUNT(a.activity_id) FILTER (
            WHERE a.actual_end_date <= a.planned_end_date
        ) AS completed_on_time,
        AVG(a.schedule_variance_days) AS avg_schedule_variance
    FROM arch_work_breakdown_structure wbs
    LEFT JOIN arch_activity a ON a.wbs_id = wbs.wbs_id
    GROUP BY wbs.project_id
) act ON act.project_id = p.project_id;

-- ========================= 3. COST PERFORMANCE ANALYSIS =================================== --
CREATE OR REPLACE VIEW gold.archived_cost_analysis AS
SELECT
    p.project_id,
    p.project_code,
    p.project_name,
    p.client_name,

    -- Cost total
    SUM(ci.budgeted_cost) AS total_budgeted_cost,
    SUM(ci.actual_cost) AS total_actual_cost,
    SUM(ci.committed_cost) AS total_committed_cost,

    -- Cost variance
    SUM(ci.actual_cost) - SUM(ci.budgeted_cost) AS total_cost_variance
    CASE    
        WHEN SUM(ci.budgeted_cost) > 0 THEN
            ROUND(((SUM(ci.actual_cost) - SUM(ci.budgeted_cost)) / SUM(ci.budgeted_cost)) * 100, 2)
        ELSE NULL
    END AS cost_variance_pct,

    -- Cost Performance Index
    CASE
        WHEN SUM(ci.actual_cost) > 0 THEN
            ROUND(SUM(ci.budgeted_cost) / SUM(ci.actual_cost), 3)
        ELSE NULL
    END AS cost_performance_index

    -- Cost categories
    CASE 
        WHEN SUM(ci.actual_cost) <= SUM(ci.budgeted_cost) * 0.95 THEN 'UNDER_BUDGET'
        WHEN SUM(ci.actual_cost) <= SUM(ci.budgeted_cost) * 1.05 THEN 'ON_BUDGET'
        WHEN SUM(ci.actual_cost) <= SUM(ci.budgeted_cost) * 1.15 THEN 'OVER_BUDGET_MINOR'
        ELSE 'OVER_BUDGET_MAJOR'
    END AS cost_category,

    COUNT(ci.cost_item_id) AS total_cost_items,
    p.actual_end_date
FROM projects_archived p
JOIN arch_cost_breakdown_structure cbs ON cbs.project_id = p.project_id
LEFT JOIN arch_cost_item ci ON ci.cbs_id = cbs.cbs_id
GROUP BY p.project_id, p.project_code, p.project_name, p.client_name, p.actual_end_date;

-- ======================== 4. BIM DATA STATISTICS ================================ --
CREATE OR REPLACE VIEW gold.archived_bim_statistics AS
SELECT
    p.project_id,
    p.project_code,
    p.project_name,
    
    COUNT(DISTINCT m.model_id) AS total_models,
    SUM(m.total_elements) AS total_elements_all_models,
    SUM(m.file_size_bytes) / (1024.0 * 1024.0 * 1024.0) AS total_storage_gb,
    
    COUNT(DISTINCT e.element_id) AS distinct_elements,
    COUNT(DISTINCT e.ifc_type) AS unique_ifc_types,
    
    -- Uniclass coverage
    COUNT(DISTINCT e.element_id) FILTER (WHERE e.uniclass_ef IS NOT NULL) AS elements_with_ef,
    COUNT(DISTINCT e.element_id) FILTER (WHERE e.uniclass_ss IS NOT NULL) AS elements_with_ss,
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

    p.archived_date
FROM projects_archived p
JOIN arch_bim_model m ON m.project_id = p.project_id
LEFT JOIN arch_bim_element e ON  e.model_id = m.model_id AND e.is_deleted= FALSE
LEFT JOIN arch_uniclass_classification uc ON uc.element_id = e.element_id
LEFT JOIN arch_bim_geometry g ON g.element_id = e.element_id
LEFT JOIN arch_bim_quantity q ON q.element_id = e.element_id
LEFT JOIN arch_bim_properties prop ON prop.element_id = e.element_id
GROUP BY p.project_id, p.project_code, p.project_name,p.archived_date;

-- ==================================== 5. HISTORICAL TREWNDS BY YEAR ======================================= --
CREATE OR REPLACE VIEW gold.archived_trends_by_year AS
SELECT 
    EXTRACT(YEAR FROM p.actual_end_date) AS completion_year,
    
    COUNT(*) AS projects_completed,
    
    -- Duration trends
    AVG(EXTRACT(DAY FROM (p.actual_end_date - p.start_date))) AS avg_duration_days,
    MIN(EXTRACT(DAY FROM (p.actual_end_date - p.start_date))) AS min_duration_days,
    MAX(EXTRACT(DAY FROM (p.actual_end_date - p.start_date))) AS max_duration_days,
    
    -- Schedule performance
    COUNT(*) FILTER (WHERE p.actual_end_date <= p.planned_end_date) AS completed_on_time,
    ROUND(
        (COUNT(*) FILTER (WHERE p.actual_end_date <= p.planned_end_date)::NUMERIC / COUNT(*)) * 100,
        2
    ) AS on_time_completion_rate_pct,
    
    -- Cost aggregates (requires joining cost tables)
    AVG(cost.total_actual) AS avg_project_cost,
    SUM(cost.total_actual) AS total_portfolio_cost,
    
    -- BIM statistics
    AVG(bim.element_count) AS avg_elements_per_project,
    SUM(bim.element_count) AS total_elements_year
FROM projects_archived p
LEFT JOIN (
    SELECT 
        cbs.project_id,
        SUM(ci.actual_cost) AS total_actual
    FROM arch_cost_breakdown_structure cbs
    LEFT JOIN arch_cost_item ci ON ci.cbs_id = cbs.cbs_id
    GROUP BY cbs.project_id
) cost ON cost.project_id = p.project_id
LEFT JOIN (
    SELECT 
        project_id,
        COUNT(*) AS element_count
    FROM arch_bim_element
    GROUP BY project_id
) bim ON bim.project_id = p.project_id
GROUP BY EXTRACT(YEAR FROM p.actual_end_date)
ORDER BY completion_year DESC;

-- =================================== 6. MAPPING EFFECTIVENESS ( FOR ML TRAINING ) ========================--
CREATE OR REPLACE VIEW gold.archived_mapping_effectiveness AS
SELECT 
    p.project_id,
    p.project_code,
    p.project_name,
    
    -- BIM to Work mapping stats
    COUNT(DISTINCT e.element_id) AS total_elements,
    COUNT(DISTINCT bw.element_id) AS elements_mapped_to_work,
    COUNT(DISTINCT bw.mapping_id) FILTER (WHERE bw.is_human_verified = TRUE) AS verified_mappings,
    AVG(bw.confidence_score) AS avg_mapping_confidence,
    
    ROUND(
        (COUNT(DISTINCT bw.mapping_id) FILTER (WHERE bw.is_human_verified = TRUE)::NUMERIC / 
         NULLIF(COUNT(DISTINCT bw.mapping_id), 0)) * 100,
        2
    ) AS verification_rate_pct,
    
    -- Most common mapping methods
    MODE() WITHIN GROUP (ORDER BY bw.mapping_method) AS most_common_mapping_method,
    
    -- BIM to Cost mapping
    COUNT(DISTINCT bc.element_id) AS elements_mapped_to_cost,
    SUM(bc.total_cost) AS total_cost_through_mappings,
    COUNT(DISTINCT bc.mapping_id) FILTER (WHERE bc.is_verified = TRUE) AS verified_cost_mappings,
    
    p.archived_date
FROM projects_archived p
LEFT JOIN arch_bim_element e ON e.project_id = p.project_id
LEFT JOIN arch_bim_to_work_mapping bw ON bw.element_id = e.element_id
LEFT JOIN arch_bim_to_cost_mapping bc ON bc.element_id = e.element_id
GROUP BY p.project_id, p.project_code, p.project_name, p.archived_date;

-- ================================== 7. ACTIVITY DURATION BENCHMARKS ====================================== --
CREATE OR REPLACE VIEW gold.archived_activity_benchmarks AS
SELECT 
    a.trade,
    a.uniclass_ac,
    a.uniclass_ss,
    
    COUNT(*) AS activity_count,
    COUNT(DISTINCT wbs.project_id) AS project_count,
    
    -- Duration statistics
    AVG(a.actual_duration) AS avg_actual_duration_days,
    STDDEV(a.actual_duration) AS stddev_actual_duration,
    PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY a.actual_duration) AS median_actual_duration,
    PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY a.actual_duration) AS p25_duration,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY a.actual_duration) AS p75_duration,
    
    -- Planned vs Actual
    AVG(a.planned_duration) AS avg_planned_duration,
    AVG(a.schedule_variance_days) AS avg_variance_days,
    
    -- Completion rate
    COUNT(*) FILTER (WHERE a.actual_end_date <= a.planned_end_date) AS completed_on_time,
    ROUND(
        (COUNT(*) FILTER (WHERE a.actual_end_date <= a.planned_end_date)::NUMERIC / COUNT(*)) * 100,
        2
    ) AS on_time_rate_pct
FROM arch_work_breakdown_structure wbs
JOIN arch_activity a ON a.wbs_id = wbs.wbs_id
WHERE a.actual_duration IS NOT NULL
GROUP BY a.trade, a.uniclass_ac, a.uniclass_ss
HAVING COUNT(*) >= 5 -- Only include combinations with sufficient data
ORDER BY activity_count DESC;

-- ======================================== 8. COST PERFORMANCE BY UNICLASS ================================== --
CREATE OR REPLACE VIEW gold.archived_cost_benchmarks AS
SELECT 
    ci.uniclass_pr,
    ci.uniclass_ss,
    ci.uniclass_ef,
    ci.unit_code,
    
    COUNT(*) AS item_count,
    COUNT(DISTINCT cbs.project_id) AS project_count,
    
    -- Unit cost statistics
    AVG(ci.unit_cost) AS avg_unit_cost,
    STDDEV(ci.unit_cost) AS stddev_unit_cost,
    PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY ci.unit_cost) AS median_unit_cost,
    PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY ci.unit_cost) AS p25_unit_cost,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY ci.unit_cost) AS p75_unit_cost,
    MIN(ci.unit_cost) AS min_unit_cost,
    MAX(ci.unit_cost) AS max_unit_cost,
    
    -- Quantity statistics
    AVG(ci.quantity) AS avg_quantity,
    SUM(ci.quantity) AS total_quantity,
    
    -- Cost variance
    AVG(ci.actual_cost - ci.budgeted_cost) AS avg_cost_variance,
    STDDEV(ci.actual_cost - ci.budgeted_cost) AS stddev_cost_variance
FROM arch_cost_breakdown_structure cbs
JOIN arch_cost_item ci ON ci.cbs_id = cbs.cbs_id
WHERE ci.actual_cost > 0
GROUP BY ci.uniclass_pr, ci.uniclass_ss, ci.uniclass_ef, ci.unit_code
HAVING COUNT(*) >= 5
ORDER BY item_count DESC;

-- =========================== 9. LESSONS LEARNED AGGREGATION ====================================== --
CREATE OR REPLACE VIEW gold.archived_lessons_learned AS
SELECT 
    p.project_id,
    p.project_code,
    p.project_name,
    p.client_name,
    
    -- Project outcomes
    CASE 
        WHEN p.actual_end_date <= p.planned_end_date THEN 'ON_TIME'
        ELSE 'DELAYED'
    END AS schedule_outcome,
    
    CASE 
        WHEN cost.actual_cost <= cost.budgeted_cost THEN 'UNDER_OR_ON_BUDGET'
        ELSE 'OVER_BUDGET'
    END AS cost_outcome,
    
    -- Key metrics
    EXTRACT(DAY FROM (p.actual_end_date - p.start_date)) AS duration_days,
    EXTRACT(DAY FROM (p.actual_end_date - p.planned_end_date)) AS schedule_variance_days,
    cost.budgeted_cost,
    cost.actual_cost,
    cost.actual_cost - cost.budgeted_cost AS cost_variance,
    
    -- BIM maturity
    CASE 
        WHEN bim.uniclass_coverage >= 90 THEN 'HIGH'
        WHEN bim.uniclass_coverage >= 70 THEN 'MEDIUM'
        ELSE 'LOW'
    END AS bim_maturity_level,
    
    bim.total_elements,
    bim.uniclass_coverage,
    
    p.archived_date
FROM projects_archived p
LEFT JOIN (
    SELECT 
        cbs.project_id,
        SUM(ci.budgeted_cost) AS budgeted_cost,
        SUM(ci.actual_cost) AS actual_cost
    FROM arch_cost_breakdown_structure cbs
    LEFT JOIN arch_cost_item ci ON ci.cbs_id = cbs.cbs_id
    GROUP BY cbs.project_id
) cost ON cost.project_id = p.project_id
LEFT JOIN (
    SELECT 
        e.project_id,
        COUNT(*) AS total_elements,
        ROUND(
            (COUNT(*) FILTER (WHERE e.uniclass_ef IS NOT NULL)::NUMERIC / COUNT(*)) * 100,
            2
        ) AS uniclass_coverage
    FROM arch_bim_element e
    GROUP BY e.project_id
) bim ON bim.project_id = p.project_id;

-- =============================== 10. ML TRAINING DATASET : (TBC) ================================== --

-- ============================================================================
-- COMMENTS
-- ============================================================================
COMMENT ON SCHEMA gold IS 'Historical analytics and reporting layer for archived BIM projects';
COMMENT ON VIEW gold.archived_completion_analysis IS 'Detailed completion analysis with schedule performance metrics';
COMMENT ON VIEW gold.archived_cost_analysis IS 'Cost performance analysis with variance and CPI calculations';
COMMENT ON VIEW gold.archived_activity_benchmarks IS 'Historical activity duration benchmarks by trade and Uniclass';
COMMENT ON VIEW gold.archived_cost_benchmarks IS 'Historical cost benchmarks by Uniclass classification and unit';