-- =============================================================
-- sql/silver/06_indexes_essential.sql
-- Essential indexes for production performance
-- Purpose: Optimized index strategy for active and archived schemas
-- =============================================================

-- NOTE: This file contains ESSENTIAL indexes only.
-- Additional indexes created inline in schema files:
-- - Primary key indexes (automatic)
-- - Unique constraint indexes (automatic)
-- - Foreign key indexes (created below - PostgreSQL does NOT auto-create these)

-- ============================================================
-- INDEXING STRATEGY
-- ============================================================
-- 1. Foreign keys (CRITICAL - not auto-indexed)
-- 2. Frequently filtered columns (status, dates, types)
-- 3. Join columns (beyond FKs)
-- 4. Partial indexes for common filtered queries
-- 5. Composite indexes for multi-column filters
-- 6. Full-text search (GIN indexes)
-- 7. Spatial indexes (GiST for PostGIS)

-- ============================================================
-- 1. PROJECTS (Active Schema)
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_project_status 
    ON projects_active(status) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_project_dates 
    ON projects_active(start_date, planned_end_date) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_project_client 
    ON projects_active(client_name) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_projects_active 
    ON projects_active(project_id) 
    WHERE is_deleted = FALSE AND status NOT IN ('COMPLETED', 'CANCELLED');

CREATE INDEX IF NOT EXISTS idx_project_code 
    ON projects_active(project_code) 
    WHERE is_deleted = FALSE;

-- ============================================================
-- 2. SPATIAL HIERARCHY (Active Schema)
-- ============================================================

-- Site
CREATE INDEX IF NOT EXISTS idx_site_project 
    ON site(project_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_site_project_code 
    ON site(project_id, site_code);

CREATE INDEX IF NOT EXISTS idx_site_geom 
    ON site USING GIST(location_coords) 
    WHERE is_deleted = FALSE;

-- Building
CREATE INDEX IF NOT EXISTS idx_building_site 
    ON building(site_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_building_project 
    ON building(project_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_building_site_code 
    ON building(site_id, building_code);

CREATE INDEX IF NOT EXISTS idx_building_category 
    ON building(building_category) 
    WHERE is_deleted = FALSE;

-- Spatial Level
CREATE INDEX IF NOT EXISTS idx_spatial_level_building 
    ON spatial_level(building_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_spatial_level_project 
    ON spatial_level(project_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_spatial_level_bldg_code 
    ON spatial_level(building_id, level_code);

CREATE INDEX IF NOT EXISTS idx_spatial_level_type 
    ON spatial_level(level_type) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_spatial_level_bldg_number 
    ON spatial_level(building_id, floor_number) 
    WHERE floor_number IS NOT NULL;

-- Zone
CREATE INDEX IF NOT EXISTS idx_zone_level 
    ON zone(level_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_zone_project 
    ON zone(project_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_zone_level_code 
    ON zone(level_id, zone_code);

CREATE INDEX IF NOT EXISTS idx_zone_type 
    ON zone(zone_type) 
    WHERE is_deleted = FALSE;

-- ============================================================
-- 3. BIM DOMAIN (Active Schema)
-- ============================================================

-- BIM Model
CREATE INDEX IF NOT EXISTS idx_model_project 
    ON bim_model(project_id);

CREATE INDEX IF NOT EXISTS idx_model_active 
    ON bim_model(project_id, is_active) 
    WHERE is_active = TRUE;

CREATE INDEX IF NOT EXISTS idx_model_discipline 
    ON bim_model(project_id, discipline) 
    WHERE is_active = TRUE;

CREATE INDEX IF NOT EXISTS idx_model_hash 
    ON bim_model(file_hash);

CREATE INDEX IF NOT EXISTS idx_model_processing 
    ON bim_model(processing_status) 
    WHERE processing_status != 'COMPLETED';

-- BIM Element
CREATE INDEX IF NOT EXISTS idx_elem_model 
    ON bim_element(model_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_elem_zone 
    ON bim_element(zone_id) 
    WHERE zone_id IS NOT NULL AND is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_elem_project 
    ON bim_element(project_id) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_elem_global_id 
    ON bim_element(global_id);

CREATE INDEX IF NOT EXISTS idx_elem_ifc_type 
    ON bim_element(ifc_type) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_elem_model_type 
    ON bim_element(model_id, ifc_type) 
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_elem_zone_type 
    ON bim_element(zone_id, ifc_type) 
    WHERE zone_id IS NOT NULL AND is_deleted = FALSE;

-- Uniclass classification indexes
CREATE INDEX IF NOT EXISTS idx_elem_uniclass_ef 
    ON bim_element(uniclass_ef) 
    WHERE uniclass_ef IS NOT NULL AND is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_elem_uniclass_ss 
    ON bim_element(uniclass_ss) 
    WHERE uniclass_ss IS NOT NULL AND is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_elem_uniclass_pr 
    ON bim_element(uniclass_pr) 
    WHERE uniclass_pr IS NOT NULL AND is_deleted = FALSE;

-- BIM Geometry
CREATE INDEX IF NOT EXISTS idx_geom_element 
    ON bim_geometry(element_id);

CREATE INDEX IF NOT EXISTS idx_geom_project 
    ON bim_geometry(project_id);

CREATE INDEX IF NOT EXISTS idx_geom_spatial 
    ON bim_geometry USING GIST(geometry_3d) 
    WHERE geometry_3d IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_geom_bbox 
    ON bim_geometry USING GIN(bounding_box) 
    WHERE bounding_box IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_geom_clashing 
    ON bim_geometry(element_id) 
    WHERE is_clashing = TRUE;

-- BIM Properties
CREATE INDEX IF NOT EXISTS idx_prop_element 
    ON bim_properties(element_id);

CREATE INDEX IF NOT EXISTS idx_prop_project 
    ON bim_properties(project_id);

CREATE INDEX IF NOT EXISTS idx_prop_set_name 
    ON bim_properties(property_set, property_name);

CREATE INDEX IF NOT EXISTS idx_prop_value_gin 
    ON bim_properties USING GIN(property_value);

-- BIM Quantity (partitioned table - indexes created on partitions)
CREATE INDEX IF NOT EXISTS idx_qty_element 
    ON bim_quantity(element_id);

CREATE INDEX IF NOT EXISTS idx_qty_project 
    ON bim_quantity(project_id);

CREATE INDEX IF NOT EXISTS idx_qty_type 
    ON bim_quantity(quantity_type);

CREATE INDEX IF NOT EXISTS idx_qty_set_name 
    ON bim_quantity(quantity_set, quantity_name);

CREATE INDEX IF NOT EXISTS idx_qty_verified 
    ON bim_quantity(is_verified) 
    WHERE is_verified = TRUE;

CREATE INDEX IF NOT EXISTS idx_qty_elem_type 
    ON bim_quantity(element_id, quantity_type);

-- Unique constraint for deduplication
CREATE UNIQUE INDEX IF NOT EXISTS idx_qty_unique
    ON bim_quantity(project_id, element_id, quantity_set, quantity_name);

-- BIM Element Composition
CREATE INDEX IF NOT EXISTS idx_comp_element 
    ON bim_element_composition(element_id);

CREATE INDEX IF NOT EXISTS idx_comp_elem_seq 
    ON bim_element_composition(element_id, layer_sequence);

CREATE INDEX IF NOT EXISTS idx_comp_uniclass_pr 
    ON bim_element_composition(uniclass_pr) 
    WHERE uniclass_pr IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_comp_material 
    ON bim_element_composition(material_name) 
    WHERE material_name IS NOT NULL;

-- ============================================================
-- 4. WORK DOMAIN (Active Schema)
-- ============================================================

-- WBS
CREATE INDEX IF NOT EXISTS idx_wbs_project 
    ON work_breakdown_structure(project_id);

CREATE INDEX IF NOT EXISTS idx_wbs_parent 
    ON work_breakdown_structure(parent_wbs_id) 
    WHERE parent_wbs_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_wbs_code 
    ON work_breakdown_structure(wbs_code);

CREATE INDEX IF NOT EXISTS idx_wbs_project_level 
    ON work_breakdown_structure(project_id, wbs_level);

-- Activity
CREATE INDEX IF NOT EXISTS idx_act_wbs 
    ON activity(wbs_id);

CREATE INDEX IF NOT EXISTS idx_act_code 
    ON activity(activity_code);

CREATE INDEX IF NOT EXISTS idx_act_status 
    ON activity(status);

CREATE INDEX IF NOT EXISTS idx_act_trade 
    ON activity(trade) 
    WHERE trade IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_act_planned_dates 
    ON activity(planned_started_date, planned_end_date);

CREATE INDEX IF NOT EXISTS idx_act_actual_dates 
    ON activity(actual_start_date, actual_end_date) 
    WHERE actual_start_date IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_act_wbs_status 
    ON activity(wbs_id, status);

CREATE INDEX IF NOT EXISTS idx_act_completed 
    ON activity(status, actual_end_date) 
    WHERE status = 'COMPLETED';

CREATE INDEX IF NOT EXISTS idx_act_in_progress 
    ON activity(wbs_id, percent_complete) 
    WHERE status = 'IN_PROGRESS';

-- Uniclass on activities
CREATE INDEX IF NOT EXISTS idx_act_uniclass_ac 
    ON activity(uniclass_ac) 
    WHERE uniclass_ac IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_act_uniclass_ss 
    ON activity(uniclass_ss) 
    WHERE uniclass_ss IS NOT NULL;

-- Activity Dependency
CREATE INDEX IF NOT EXISTS idx_dep_pred 
    ON activity_dependency(predecessor_activity_id);

CREATE INDEX IF NOT EXISTS idx_dep_succ 
    ON activity_dependency(successor_activity_id);

CREATE INDEX IF NOT EXISTS idx_dep_type 
    ON activity_dependency(dependency_type);

-- Activity Progress Log
CREATE INDEX IF NOT EXISTS idx_proglog_activity 
    ON activity_progress_log(activity_id);

CREATE INDEX IF NOT EXISTS idx_proglog_act_date 
    ON activity_progress_log(activity_id, report_date);

CREATE INDEX IF NOT EXISTS idx_proglog_date 
    ON activity_progress_log(report_date);

-- Task
CREATE INDEX IF NOT EXISTS idx_task_activity 
    ON task(activity_id);

CREATE INDEX IF NOT EXISTS idx_task_code 
    ON task(task_code);

-- Resource Assignment
CREATE INDEX IF NOT EXISTS idx_res_activity 
    ON resource_assignment(activity_id);

CREATE INDEX IF NOT EXISTS idx_res_type 
    ON resource_assignment(resource_type);

CREATE INDEX IF NOT EXISTS idx_res_act_type 
    ON resource_assignment(activity_id, resource_type);

-- ============================================================
-- 5. COST DOMAIN (Active Schema)
-- ============================================================

-- CBS
CREATE INDEX IF NOT EXISTS idx_cbs_project 
    ON cost_breakdown_structure(project_id);

CREATE INDEX IF NOT EXISTS idx_cbs_parent 
    ON cost_breakdown_structure(parent_cbs_id) 
    WHERE parent_cbs_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_cbs_code 
    ON cost_breakdown_structure(cbs_code);

CREATE INDEX IF NOT EXISTS idx_cbs_project_level 
    ON cost_breakdown_structure(project_id, cbs_level);

-- Cost Item
CREATE INDEX IF NOT EXISTS idx_ci_cbs 
    ON cost_item(cbs_id);

CREATE INDEX IF NOT EXISTS idx_ci_code 
    ON cost_item(item_code);

CREATE INDEX IF NOT EXISTS idx_ci_uniclass_pr 
    ON cost_item(uniclass_pr) 
    WHERE uniclass_pr IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_ci_uniclass_ss 
    ON cost_item(uniclass_ss) 
    WHERE uniclass_ss IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_ci_variance 
    ON cost_item(cbs_id) 
    WHERE (actual_cost - budgeted_cost) > 0;

-- Budget Allocation
CREATE INDEX IF NOT EXISTS idx_budget_project 
    ON budget_allocation(project_id);

CREATE INDEX IF NOT EXISTS idx_budget_category 
    ON budget_allocation(cost_category);

CREATE INDEX IF NOT EXISTS idx_budget_proj_period 
    ON budget_allocation(project_id, fiscal_period);

-- ============================================================
-- 6. TIME DOMAIN (Active Schema)
-- ============================================================

-- Schedule Baseline
CREATE INDEX IF NOT EXISTS idx_baseline_project 
    ON schedule_baseline(project_id);

CREATE INDEX IF NOT EXISTS idx_baseline_current 
    ON schedule_baseline(project_id, is_current) 
    WHERE is_current = TRUE;

-- Schedule Actual
CREATE INDEX IF NOT EXISTS idx_sched_activity 
    ON schedule_actual(activity_id);

CREATE INDEX IF NOT EXISTS idx_sched_date 
    ON schedule_actual(status_date);

CREATE INDEX IF NOT EXISTS idx_sched_act_date 
    ON schedule_actual(activity_id, status_date);

CREATE INDEX IF NOT EXISTS idx_sched_delayed 
    ON schedule_actual(activity_id, is_delay_flagged) 
    WHERE is_delay_flagged = TRUE;

-- Milestone
CREATE INDEX IF NOT EXISTS idx_ms_project 
    ON milestone(project_id);

CREATE INDEX IF NOT EXISTS idx_ms_type 
    ON milestone(milestone_type);

CREATE INDEX IF NOT EXISTS idx_ms_status 
    ON milestone(status);

CREATE INDEX IF NOT EXISTS idx_ms_dates 
    ON milestone(planned_date, actual_date);

CREATE INDEX IF NOT EXISTS idx_ms_critical 
    ON milestone(project_id, is_critical) 
    WHERE is_critical = TRUE;

-- ============================================================
-- 7. INTEGRATION / MAPPING (Active Schema)
-- ============================================================

-- Mapping Rules
CREATE INDEX IF NOT EXISTS idx_rule_name 
    ON mapping_rules(rule_name);

CREATE INDEX IF NOT EXISTS idx_rule_active 
    ON mapping_rules(is_active) 
    WHERE is_active = TRUE;

CREATE INDEX IF NOT EXISTS idx_rule_source_ss 
    ON mapping_rules(source_uniclass_ss) 
    WHERE source_uniclass_ss IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_rule_target_ac 
    ON mapping_rules(target_activity_uniclass_ac) 
    WHERE target_activity_uniclass_ac IS NOT NULL;

-- BIM ↔ Work Mapping
CREATE INDEX IF NOT EXISTS idx_bw_element 
    ON bim_to_work_mapping(element_id);

CREATE INDEX IF NOT EXISTS idx_bw_activity 
    ON bim_to_work_mapping(activity_id);

CREATE INDEX IF NOT EXISTS idx_bw_status 
    ON bim_to_work_mapping(mapping_status);

CREATE INDEX IF NOT EXISTS idx_bw_suggested 
    ON bim_to_work_mapping(element_id, confidence_score) 
    WHERE mapping_status = 'SUGGESTED';

CREATE INDEX IF NOT EXISTS idx_bw_low_confidence 
    ON bim_to_work_mapping(element_id, confidence_score) 
    WHERE confidence_score < 0.75;

CREATE INDEX IF NOT EXISTS idx_bw_verified 
    ON bim_to_work_mapping(is_human_verified) 
    WHERE is_human_verified = TRUE;

-- BIM ↔ Cost Mapping
CREATE INDEX IF NOT EXISTS idx_bc_element 
    ON bim_to_cost_mapping(element_id);

CREATE INDEX IF NOT EXISTS idx_bc_item 
    ON bim_to_cost_mapping(cost_item_id);

CREATE INDEX IF NOT EXISTS idx_bc_unverified 
    ON bim_to_cost_mapping(element_id, confidence_score) 
    WHERE is_verified = FALSE;

CREATE INDEX IF NOT EXISTS idx_bc_verified 
    ON bim_to_cost_mapping(element_id) 
    WHERE is_verified = TRUE;

-- Work ↔ Cost Mapping
CREATE INDEX IF NOT EXISTS idx_wc_activity 
    ON work_to_cost_mapping(activity_id);

CREATE INDEX IF NOT EXISTS idx_wc_item 
    ON work_to_cost_mapping(cost_item_id);

-- Element System Trade
CREATE INDEX IF NOT EXISTS idx_est_element 
    ON element_system_trade(element_id);

CREATE INDEX IF NOT EXISTS idx_est_trade 
    ON element_system_trade(trade_name);

CREATE INDEX IF NOT EXISTS idx_est_system 
    ON element_system_trade(system_name);

CREATE INDEX IF NOT EXISTS idx_est_critical 
    ON element_system_trade(is_critical_path_trade) 
    WHERE is_critical_path_trade = TRUE;

-- ============================================================
-- 8. ARCHIVED SCHEMA INDEXES (Examples - mirror active as needed)
-- ============================================================

-- Projects Archived
CREATE INDEX IF NOT EXISTS idx_arch_proj_code 
    ON projects_archived(project_code);

CREATE INDEX IF NOT EXISTS idx_arch_proj_client 
    ON projects_archived(client_name);

CREATE INDEX IF NOT EXISTS idx_arch_proj_dates 
    ON projects_archived(start_date, actual_end_date);

-- Archived BIM Elements (high priority for ML training queries)
CREATE INDEX IF NOT EXISTS idx_arch_elem_model 
    ON arch_bim_element(model_id);

CREATE INDEX IF NOT EXISTS idx_arch_elem_project 
    ON arch_bim_element(project_id);

CREATE INDEX IF NOT EXISTS idx_arch_elem_ifc 
    ON arch_bim_element(ifc_type);

CREATE INDEX IF NOT EXISTS idx_arch_elem_global 
    ON arch_bim_element(global_id);

CREATE INDEX IF NOT EXISTS idx_arch_elem_ss 
    ON arch_bim_element(uniclass_ss) 
    WHERE uniclass_ss IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_arch_elem_pr 
    ON arch_bim_element(uniclass_pr) 
    WHERE uniclass_pr IS NOT NULL;

-- Archived Activities (for performance benchmarking)
CREATE INDEX IF NOT EXISTS idx_arch_act_wbs 
    ON arch_activity(wbs_id);

CREATE INDEX IF NOT EXISTS idx_arch_act_trade 
    ON arch_activity(trade) 
    WHERE trade IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_arch_act_variance 
    ON arch_activity(schedule_variance_days) 
    WHERE schedule_variance_days IS NOT NULL;

-- Archived Mappings (for ML training)
CREATE INDEX IF NOT EXISTS idx_arch_bw_verified 
    ON arch_bim_to_work_mapping(is_human_verified, confidence_score) 
    WHERE is_human_verified = TRUE;

CREATE INDEX IF NOT EXISTS idx_arch_bw_element 
    ON arch_bim_to_work_mapping(element_id);

CREATE INDEX IF NOT EXISTS idx_arch_bc_element 
    ON arch_bim_to_cost_mapping(element_id);

-- ============================================================
-- ANALYZE TABLES (Update statistics for query planner)
-- ============================================================

-- Run after creating indexes
ANALYZE projects_active;
ANALYZE site;
ANALYZE building;
ANALYZE spatial_level;
ANALYZE zone;
ANALYZE bim_model;
ANALYZE bim_element;
ANALYZE bim_geometry;
ANALYZE bim_properties;
ANALYZE bim_quantity;
ANALYZE work_breakdown_structure;
ANALYZE activity;
ANALYZE cost_breakdown_structure;
ANALYZE cost_item;

ANALYZE projects_archived;
ANALYZE arch_bim_element;
ANALYZE arch_activity;

COMMENT ON SCHEMA public IS 'Main schema containing active and archived project data with medallion architecture (Bronze/Silver/Gold)';