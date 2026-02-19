"""
Enhanced Similar Elements Retrieval with Project Context
=========================================================

This enhanced query includes:
1. Project type (Uniclass Co - Complexes)
2. Building type (Uniclass En - Entities) 
3. Site characteristics
4. Project metadata
"""

# =============================================================
# ENHANCED: _get_similar_elements with Full Project Context
# =============================================================

def _get_similar_elements(self, element: Dict) -> List[Dict]:
    """
    Retrieve similar classified elements WITH full project context.
    
    Context includes:
    - IFC type matching
    - Project type (Uniclass Co)
    - Building type (Uniclass En)
    - Site characteristics
    - Project domain (residential, commercial, healthcare, etc.)
    
    This helps Claude understand if a "wall" is in a hospital vs warehouse.
    """
    sql = """
        WITH similar_elements AS (
            -- Get elements from ACTIVE projects (current data)
            SELECT 
                e.element_id,
                e.ifc_type,
                e.element_name,
                e.uniclass_ef,
                e.uniclass_ss,
                e.uniclass_pr,
                cl.confidence_score,
                cl.reasoning,
                cl.classification_method,
                -- Project context
                p.project_code,
                p.project_name,
                p.uniclass_co AS project_complex_type,
                -- Get site context (building type, use)
                s.uniclass_en AS building_entity_type,
                s.site_name,
                s.site_type,
                -- Project metadata
                p.client_name,
                p.project_sector,
                'ACTIVE' AS source_schema
            FROM bim_element e
            LEFT JOIN classification_log cl ON cl.element_id = e.element_id
            LEFT JOIN projects_active p ON e.project_id = p.project_id
            LEFT JOIN spatial_hierarchy sh ON e.element_id = sh.element_id
            LEFT JOIN site s ON sh.site_id = s.site_id
            WHERE e.ifc_type = %(ifc_type)s
              AND e.uniclass_ef IS NOT NULL
              AND e.uniclass_ss IS NOT NULL
              AND e.is_deleted = FALSE
              AND p.is_deleted = FALSE
            
            UNION ALL
            
            -- Get elements from ARCHIVED projects (historical data)
            SELECT 
                ae.element_id,
                ae.ifc_type,
                ae.element_name,
                ae.uniclass_ef,
                ae.uniclass_ss,
                ae.uniclass_pr,
                acl.confidence_score,
                acl.reasoning,
                acl.classification_method,
                -- Project context
                ap.project_code,
                ap.project_name,
                ap.uniclass_co AS project_complex_type,
                -- Get site context
                ars.uniclass_en AS building_entity_type,
                ars.site_name,
                ars.site_type,
                -- Project metadata
                ap.client_name,
                ap.project_sector,
                'ARCHIVED' AS source_schema
            FROM arch_bim_element ae
            LEFT JOIN arch_classification_log acl ON acl.element_id = ae.element_id
            LEFT JOIN projects_archived ap ON ae.project_id = ap.project_id
            LEFT JOIN arch_spatial_hierarchy ash ON ae.element_id = ash.element_id
            LEFT JOIN arch_site ars ON ash.site_id = ars.site_id
            WHERE ae.ifc_type = %(ifc_type)s
              AND ae.uniclass_ef IS NOT NULL
              AND ae.uniclass_ss IS NOT NULL
              -- Prioritize human-verified or high-confidence
              AND (acl.classification_method = 'human_verified' 
                   OR acl.confidence_score > 0.85)
        )
        SELECT 
            element_id,
            ifc_type,
            element_name,
            uniclass_ef,
            uniclass_ss,
            uniclass_pr,
            confidence_score,
            reasoning,
            classification_method,
            project_code,
            project_name,
            project_complex_type,
            building_entity_type,
            site_name,
            site_type,
            client_name,
            project_sector,
            source_schema
        FROM similar_elements
        ORDER BY 
            -- Prioritize by quality
            CASE 
                WHEN classification_method = 'human_verified' THEN 1
                WHEN confidence_score > 0.90 THEN 2
                WHEN confidence_score > 0.85 THEN 3
                ELSE 4
            END,
            -- Then by project type similarity (prefer same Co/En)
            CASE 
                WHEN project_complex_type = %(current_project_co)s THEN 1
                WHEN building_entity_type = %(current_building_en)s THEN 2
                ELSE 3
            END,
            -- Finally by recency
            CASE source_schema
                WHEN 'ACTIVE' THEN 1
                WHEN 'ARCHIVED' THEN 2
            END
        LIMIT 5  -- Increased from 3 to get more context variety
    """
    
    # Get current project's context for similarity matching
    current_project_context = self._get_project_context(element['project_id'])
    
    results = self.pg_hook.get_records(
        sql,
        parameters={
            'ifc_type': element.get('ifc_type'),
            'current_project_co': current_project_context.get('uniclass_co'),
            'current_building_en': current_project_context.get('building_entity_type')
        }
    )
    
    similar = []
    for row in results:
        similar.append({
            'element_id': str(row[0]),
            'ifc_type': row[1],
            'element_name': row[2],
            'uniclass_ef': row[3],
            'uniclass_ss': row[4],
            'uniclass_pr': row[5],
            'confidence': float(row[6]) if row[6] else None,
            'reasoning': row[7],
            'classification_method': row[8],
            # Project context
            'project_code': row[9],
            'project_name': row[10],
            'project_complex_type': row[11],  # Co_XX_XX
            'building_entity_type': row[12],   # En_XX_XX
            'site_name': row[13],
            'site_type': row[14],
            'client_name': row[15],
            'project_sector': row[16],  # Healthcare, Commercial, Residential
            'source_schema': row[17]   # ACTIVE or ARCHIVED
        })
    
    return similar


# =============================================================
# ENHANCED: _get_project_context with Site Information
# =============================================================

def _get_project_context(self, project_id: str) -> Dict:
    """
    Get comprehensive project context including site/building type.
    """
    sql = """
        SELECT 
            -- Project info
            p.project_code,
            p.project_name,
            p.uniclass_co,        -- Complex type (hospital, office, etc.)
            p.client_name,
            p.project_sector,     -- Healthcare, Commercial, etc.
            p.contract_value,
            -- Primary site info (if multiple sites, get largest)
            s.site_id,
            s.site_name,
            s.uniclass_en,        -- Entity type (building use)
            s.site_type,          -- Medical, Educational, Retail, etc.
            s.gross_floor_area,
            s.site_area
        FROM projects_active p
        LEFT JOIN site s ON s.project_id = p.project_id
        WHERE p.project_id = %(project_id)s
          AND p.is_deleted = FALSE
        ORDER BY s.gross_floor_area DESC NULLS LAST
        LIMIT 1
    """
    
    result = self.pg_hook.get_first(
        sql,
        parameters={'project_id': project_id}
    )
    
    if result:
        return {
            'project_code': result[0],
            'project_name': result[1],
            'uniclass_co': result[2],           # e.g., "Co_80" = Health & welfare
            'client_name': result[3],
            'project_sector': result[4],        # e.g., "Healthcare"
            'contract_value': float(result[5]) if result[5] else None,
            'site_id': str(result[6]) if result[6] else None,
            'site_name': result[7],
            'building_entity_type': result[8],  # e.g., "En_80_10" = Hospital
            'site_type': result[9],             # e.g., "Medical Facility"
            'gross_floor_area': float(result[10]) if result[10] else None,
            'site_area': float(result[11]) if result[11] else None
        }
    
    return {}


# =============================================================
# ENHANCED: Classification Prompt with Project Context
# =============================================================

def _build_classification_prompt(
    self,
    element: Dict,
    uniclass_context: str,
    similar_elements: List[Dict]
) -> str:
    """Build prompt with FULL project context."""
    
    # Get current project context
    project_ctx = self._get_project_context(element['project_id'])
    
    prompt = f"""You are an expert BIM classification specialist with deep knowledge of Uniclass 2015.

# ELEMENT TO CLASSIFY

**IFC Type:** {element.get('ifc_type', 'Unknown')}
**Element Name:** {element.get('element_name', 'Unnamed')}
**Description:** {element.get('description', 'No description')}

**Properties:**
{json.dumps(element.get('properties', {}), indent=2)}

**Geometry:**
- Volume: {element.get('volume', 'N/A')} m³
- Surface Area: {element.get('surface_area', 'N/A')} m²

# CURRENT PROJECT CONTEXT

**Project Type (Uniclass Co):** {project_ctx.get('uniclass_co', 'Unknown')}
**Building Type (Uniclass En):** {project_ctx.get('building_entity_type', 'Unknown')}
**Project Name:** {project_ctx.get('project_name', 'Unknown')}
**Sector:** {project_ctx.get('project_sector', 'Unknown')}
**Site Type:** {project_ctx.get('site_type', 'Unknown')}
**Client:** {project_ctx.get('client_name', 'Unknown')}

⚠️ **IMPORTANT**: The project type and building use should influence your classification choices.
For example, walls in a hospital (Co_80, En_80_10) may need different specifications than 
walls in a warehouse (Co_30, En_30_20).

{uniclass_context}

# SIMILAR ELEMENTS FROM HISTORY (with Project Context)
"""
    
    if similar_elements:
        prompt += "\n**Previously classified similar elements:**\n\n"
        for idx, sim in enumerate(similar_elements, 1):
            # Show project context for each similar element
            prompt += f"""
{idx}. **{sim['element_name']}** ({sim['ifc_type']})
   - Project: {sim.get('project_code', 'Unknown')} - {sim.get('project_name', 'Unknown')}
   - Project Type (Co): {sim.get('project_complex_type', 'N/A')}
   - Building Type (En): {sim.get('building_entity_type', 'N/A')}
   - Sector: {sim.get('project_sector', 'N/A')}
   - Site Type: {sim.get('site_type', 'N/A')}
   
   **Classification:**
   - Uniclass EF: {sim['uniclass_ef']}
   - Uniclass SS: {sim['uniclass_ss']}
   - Uniclass PR: {sim.get('uniclass_pr', 'N/A')}
   - Confidence: {sim.get('confidence', 'N/A'):.2f}
   - Method: {sim.get('classification_method', 'Unknown')}
   - Source: {sim.get('source_schema', 'Unknown')} project data
"""
            if sim.get('reasoning'):
                prompt += f"   - Reasoning: {sim['reasoning'][:300]}...\n"
            
            prompt += "\n"
    else:
        prompt += "\n❌ No similar elements found in history for this IFC type.\n"
    
    prompt += """

# CLASSIFICATION TASK

Classify this element considering:
1. **Element's inherent properties** (geometry, materials, properties)
2. **Project context** (building type, sector, use case)
3. **Similar elements** (from matching or similar project types)

Choose the most appropriate Uniclass codes:
- **Uniclass EF** (Elements/Functions) - Primary function
- **Uniclass SS** (Systems/Subsystems) - System classification
- **Uniclass PR** (Products) - Specific product (if applicable)

# CLASSIFICATION RULES

✅ **Consider project context**: A "wall" in a hospital may need different classification than in an office
✅ **Match similar project types**: Prioritize examples from similar Co/En codes
✅ **Use most specific code**: That accurately describes both element AND its context
✅ **Flag if uncertain**: Recommend human review if project context creates ambiguity

# OUTPUT FORMAT

Respond with ONLY valid JSON:

```json
{
    "uniclass_ef": "EF_XX_XX_XX",
    "uniclass_ef_title": "Title from codes above",
    "uniclass_ss": "Ss_XX_XX_XX",
    "uniclass_ss_title": "Title from codes above",
    "uniclass_pr": "Pr_XX_XX_XX or null",
    "uniclass_pr_title": "Title from codes above or null",
    "confidence": 0.85,
    "reasoning": "Step-by-step explanation:\\n1. Element analysis\\n2. Project context consideration (Co/En impact)\\n3. Why this EF code\\n4. Why this SS code\\n5. Why this PR code or null\\n6. Comparison to similar elements (especially same project types)\\n7. Confidence factors",
    "uncertainties": ["List any uncertainties"],
    "alternative_codes": [
        {"table": "SS", "code": "Ss_XX_XX", "reason": "Alternative considered"}
    ],
    "human_review_recommended": false,
    "review_reason": "Explain if review needed",
    "project_context_impact": "Explain how Co/En influenced your decision"
}
```

CRITICAL: Only use codes from the lists provided above. Explain how the project type (Co/En) influenced your classification choice.
"""
    
    return prompt


# =============================================================
# Example Output Showing Context-Aware Classification
# =============================================================

"""
EXAMPLE 1: External Wall in Hospital vs Office

Hospital (Co_80, En_80_10):
{
    "uniclass_ss": "Ss_25_10_45",  # Fire-rated external wall system
    "reasoning": "Hospital requires 2-hour fire rating per Co_80 standards...",
    "project_context_impact": "Healthcare (Co_80) mandates higher fire ratings"
}

Office (Co_10, En_10_20):
{
    "uniclass_ss": "Ss_25_10_30",  # Standard external wall system
    "reasoning": "Commercial office uses standard construction...",
    "project_context_impact": "Standard commercial (Co_10) allows typical specifications"
}

EXAMPLE 2: Floor Finish in Cleanroom vs Warehouse

Cleanroom (En_80_20 - Laboratory):
{
    "uniclass_ss": "Ss_30_20_85",  # Specialist flooring systems
    "uniclass_pr": "Pr_30_59_72_10",  # Epoxy resin flooring
    "reasoning": "Laboratory cleanroom (En_80_20) requires seamless, chemical-resistant...",
    "project_context_impact": "Laboratory use dictates specialist flooring"
}

Warehouse (En_30_20 - Industrial):
{
    "uniclass_ss": "Ss_30_20_10",  # In-situ concrete floors
    "uniclass_pr": "Pr_30_13_93_20",  # Industrial concrete topping
    "reasoning": "Industrial warehouse (En_30_20) uses heavy-duty concrete...",
    "project_context_impact": "Industrial use requires load-bearing concrete"
}
"""