# Construction Planning Database - Complete Table Documentation
## Purpose, Methodology, Integration & ML Training Contributions

---

# TABLE OF CONTENTS

1. [Spatial Hierarchy Tables](#spatial-hierarchy)
2. [BIM Domain Tables](#bim-domain)
3. [Work Domain Tables](#work-domain)
4. [Cost Domain Tables](#cost-domain)
5. [Time Domain Tables](#time-domain)
6. [Integration & Automation Tables](#integration-automation)
7. [Rule Engine Tables](#rule-engine)
8. [ML Analytics Tables](#ml-analytics)
9. [Risk & Change Tracking](#risk-change-tracking)
10. [Cross-Domain Integration Examples](#integration-examples)
11. [ML Training Workflows](#ml-workflows)

---

# 1. SPATIAL HIERARCHY TABLES {#spatial-hierarchy}

## 📋 PROJECTS_ARCHIVED

### Purpose
Master table storing completed construction projects. Acts as the root reference for all historical data used in ML training.

### Methodology
- One record per completed project
- Links to all project-specific data through foreign keys
- "Archived" status indicates data is stable for ML training

### Example
```sql
INSERT INTO projects_archived (project_code, project_name, project_type, uniclass_co)
VALUES 
('PRJ_HS2_001', 'High Speed Rail - London to Birmingham', 'Rail Infrastructure', 'Co_70_10'),
('PRJ_HOSP_002', 'Royal Victoria Hospital Extension', 'Healthcare', 'Co_35_10');
```

### How It Works
```
projects_archived
    ├── Links to: site (1:many)
    ├── Links to: bim_model (1:many)
    ├── Links to: work_breakdown_structure (1:many)
    └── Links to: cost_breakdown_structure (1:many)
```

### ML Contribution
**Training Features Generated:**
- `project_type_encoding`: Categorical encoding (Rail=1, Healthcare=2)
- `project_complexity_score`: Based on number of sites, buildings, elements
- `project_duration_days`: Actual vs planned timeline
- `budget_overrun_percentage`: Financial performance metric

**Use Case:** Project similarity matching for cost/schedule estimation
```python
# ML Feature Example
df['similar_projects'] = model.find_similar(
    project_type='Rail',
    budget_range=(100M, 500M),
    location='UK'
)
```

---

## 🏗️ SITE

### Purpose
Represents physical construction sites within a project. Captures geographic and spatial context.

### Methodology
- Geographic location stored as PostGIS Point geometry
- One project can have multiple sites (e.g., multi-campus hospital)
- UniClass Co (Complex) classification for site categorization

### Example
```sql
INSERT INTO site (project_id, site_code, site_name, site_area, location_coords, uniclass_co)
VALUES 
(uuid_1, 'SITE_A', 'Euston Station', 25000.00, 
 ST_GeomFromText('POINT(-0.1338 51.5282)', 4326), 'Co_70_10_20');
```

### How It Works
```
Site Context Hierarchy:
Project → Site → Building → Floor → Zone → Elements

Geographic Analysis:
site.location_coords → Calculate proximity to:
    - Material suppliers
    - Labor markets
    - Transport networks
```

### ML Contribution
**Spatial Features:**
- `distance_to_city_center`: Urban vs rural classification
- `site_density`: site_area / number_of_buildings
- `accessibility_score`: Distance to major roads/rail

**Training Example:**
```python
# Predict labor costs based on location
features = {
    'latitude': site.location_coords.y,
    'longitude': site.location_coords.x,
    'site_area': 25000,
    'urban_zone': True
}
predicted_labor_rate = model.predict(features)
```

---

## 🏢 BUILDING

### Purpose
Individual structures within a site. Enables building-level cost and schedule tracking.

### Methodology
- `building_category`: Differentiates Station, Track, Platform, etc.
- Aggregates metrics from all floors below it
- Links to UniClass En (Entity) classification

### Example
```sql
INSERT INTO building (site_id, building_code, building_name, building_category, total_floors)
VALUES 
(site_uuid, 'BLDG_MAIN', 'Main Terminal Building', 'Station', 5),
(site_uuid, 'BLDG_TRACK', 'Platform Track System', 'Track', 0);
```

### How It Works
```
Building Analysis Chain:
1. Sum all floor areas → gross_floor_area
2. Count zones per floor → space efficiency
3. Link elements → material quantities
4. Aggregate costs → building-level budget
```

### ML Contribution
**Building-Type Patterns:**
- Tracks cost per m² by building category
- Identifies duration patterns by building type
- Learns optimal construction sequences

**Feature Engineering:**
```sql
SELECT 
    b.building_category,
    AVG(c.actual_cost / b.gross_floor_area) as cost_per_sqm,
    AVG(a.actual_end_date - a.baseline_start_date) as avg_duration
FROM building b
JOIN cost_item c ON ...
GROUP BY b.building_category;
```

---

## 🏗️ FLOOR

### Purpose
Vertical divisions within buildings. Critical for phasing and sequencing analysis.

### Methodology
- `floor_number`: Sequential ordering (ground=0, basement=-1)
- `start_km`, `end_km`: For linear infrastructure (rail, roads)
- `elevation`: Absolute height for crane reach calculations

### Example
```sql
-- Vertical Building
INSERT INTO floor (building_id, floor_code, floor_number, floor_name, elevation)
VALUES (bldg_uuid, 'L02', 2, 'Second Floor', 6.5);

-- Linear Infrastructure (Rail)
INSERT INTO floor (building_id, floor_code, floor_number, start_km, end_km)
VALUES (track_uuid, 'CH_100_105', 0, 100.0, 105.0);
```

### How It Works
```
Sequential Dependencies:
Floor 1 → Complete foundation
Floor 2 → Complete Floor 1 structure
Floor 3 → Complete Floor 2 structure

Linear Sequencing:
KM 0-5   → Complete earthworks
KM 5-10  → Start after KM 0-5 ballast
KM 10-15 → Start after KM 5-10 track laying
```

### ML Contribution
**Temporal Patterns:**
- Learns floor-to-floor cycle times
- Identifies productivity curves (floors 1-3 slower, 4+ faster)
- Predicts optimal crew sizes per floor

**Training Data:**
```python
# Extract floor construction patterns
floor_data = """
SELECT 
    f.floor_number,
    a.activity_name,
    a.actual_end_date - a.actual_start_date as duration_days,
    r.actual_quantity as crew_size
FROM floor f
JOIN activity a ON a.target_element_id IN (
    SELECT element_id FROM bim_element WHERE zone_id IN (
        SELECT zone_id FROM zone WHERE floor_id = f.floor_id
    )
)
"""
# ML learns: Higher floors = faster (learning curve effect)
```

---

## 🎯 ZONE

### Purpose
Functional spaces within floors (rooms, areas). Finest spatial granularity for element containment.

### Methodology
- Contains BIM elements (walls, doors, equipment)
- Used for work packaging and phasing
- Enables clash detection and space allocation

### Example
```sql
INSERT INTO zone (floor_id, zone_code, zone_name, zone_area)
VALUES 
(floor_uuid, 'ZONE_A101', 'Ticket Hall', 450.5),
(floor_uuid, 'ZONE_A102', 'Platform Waiting Area', 280.3);
```

### How It Works
```
Zone-Based Work Packaging:

ZONE_A101 (Ticket Hall)
    ├── Elements: 45 walls, 12 doors, 200m² floor
    ├── Activities: Groundwork → Structure → Finishes
    ├── Costs: £125k materials + £80k labor
    └── Duration: 12 weeks

Relationships:
zone → contains → bim_elements
zone → linked_to → activities (via bim_to_work_mapping)
zone → drives → cost_items (via element quantities)
```

### ML Contribution
**Space-Based Intelligence:**
- `zone_complexity_index`: element_count / zone_area
- `finish_level`: Standard vs Premium (affects cost)
- `access_difficulty`: Basement=high, Ground=low

**Predictive Use Case:**
```python
# Predict zone completion time
zone_features = {
    'zone_area': 450.5,
    'element_count': 45,
    'zone_type': 'Public_Space',
    'floor_level': 0,
    'access_from_elevator': True
}
predicted_duration = ml_model.predict(zone_features)
# Output: 84 days (based on historical similar zones)
```

---

# 2. BIM DOMAIN TABLES {#bim-domain}

## 🏗️ BIM_MODEL

### Purpose
Metadata about BIM/IFC files uploaded to the system. Tracks model versions and disciplines.

### Methodology
- One model per discipline per project (Architecture, Structure, MEP)
- Version control for model iterations
- `is_active` flag ensures latest version is used

### Example
```sql
INSERT INTO bim_model (project_id, model_name, model_version, is_active)
VALUES 
(proj_uuid, 'HS2_Euston_Architecture_Rev_C', 'IFC4', TRUE),
(proj_uuid, 'HS2_Euston_Structural_Rev_B', 'IFC4', TRUE);
```

### How It Works
```
Model Lifecycle:
1. Upload IFC file → Create bim_model record
2. Parse IFC → Extract elements to bim_element table
3. Version control:
   - New upload → Set old model is_active=FALSE
   - Set new model is_active=TRUE
4. Link elements to zones via spatial containment
```

### ML Contribution
**Model Quality Metrics:**
- Completeness score: % of elements with full property sets
- Consistency score: Naming convention compliance
- Clash detection: Overlapping elements across disciplines

**Quality Features:**
```sql
SELECT 
    m.model_name,
    COUNT(e.element_id) as total_elements,
    COUNT(CASE WHEN p.property_id IS NOT NULL THEN 1 END) as elements_with_properties,
    COUNT(q.quantity_id) / COUNT(e.element_id) as avg_quantities_per_element
FROM bim_model m
LEFT JOIN bim_element e ON m.model_id = e.model_id
LEFT JOIN bim_properties p ON e.element_id = p.element_id
LEFT JOIN bim_quantity q ON e.element_id = q.element_id
GROUP BY m.model_id;
```

---

## 🧱 BIM_ELEMENT

### Purpose
**CORE TABLE** - Every physical component extracted from BIM models. The foundation for quantity takeoff and activity mapping.

### Methodology
- `global_id`: Unique IFC identifier (persists across model versions)
- `ifc_type`: IFC class (IfcWall, IfcDoor, IfcBeam)
- `uniclass_*`: Classification codes linking to cost/activity libraries
- `zone_id`: Spatial containment for location-based analysis

### Example
```sql
INSERT INTO bim_element (model_id, zone_id, global_id, ifc_type, element_name, uniclass_pr, uniclass_ss)
VALUES 
(model_uuid, zone_uuid, '2O2Fr$t4X7Zf8NOew3FLOH', 'IfcWall', 'Ext Wall - Brick/Block', 
 'Pr_20_85_16_45', 'Ss_25_10_20');
```

### How It Works
```
Element → Data Extraction Pipeline:

1. BIM_ELEMENT (Core Record)
   ↓
2. BIM_PROPERTIES (Psets: FireRating, LoadBearing, etc.)
   ↓
3. BIM_QUANTITY (Volume, Area, Length)
   ↓
4. BIM_GEOMETRY (Bounding box, centroid)
   ↓
5. RELATIONSHIPS (What connects to what)

Integration Flow:
element.uniclass_ss → Find matching activity.uniclass_ss
element.quantities → Calculate cost via cost_item.unit_cost
element.zone_id → Determine work package sequencing
```

### ML Contribution
**THIS IS THE RICHEST ML TRAINING SOURCE**

**Element-Level Features:**
```python
# Extracted from bim_element + related tables
features = {
    # Categorical
    'ifc_type': 'IfcWall',
    'uniclass_pr': 'Pr_20_85_16_45',
    'zone_type': 'Corridor',
    
    # Numeric (from bim_quantity)
    'volume_m3': 12.5,
    'area_m2': 45.2,
    'height_m': 3.5,
    
    # Spatial (from bim_geometry)
    'floor_level': 2,
    'distance_from_core': 15.3,
    
    # Relational (from relationships)
    'adjacent_elements_count': 8,
    'supporting_elements_count': 2,
    
    # Historical (from past projects)
    'avg_install_days_per_m2': 0.15
}

# Target variables from activities
target = {
    'actual_duration': 18,  # days
    'actual_cost': 4250,    # GBP
    'labor_hours': 145
}
```

**ML Models Trained:**
1. **Duration Prediction:** Given element properties → Predict installation time
2. **Cost Estimation:** Element quantities + uniclass → Predict cost
3. **Productivity:** Element type + location → Predict crew efficiency
4. **Risk Classification:** Element complexity → Predict likelihood of delays

**Example Training Query:**
```sql
-- Generate ML training dataset
SELECT 
    -- Element features
    e.ifc_type,
    e.uniclass_pr,
    e.uniclass_ss,
    q_vol.quantity_value as volume,
    q_area.quantity_value as area,
    g.centroid_z as height,
    z.zone_type,
    f.floor_number,
    
    -- Relational features
    (SELECT COUNT(*) FROM bim_physical_adjacency WHERE element_a_id = e.element_id) as adjacent_count,
    
    -- Target: Actual work outcomes
    a.actual_end_date - a.actual_start_date as actual_duration_days,
    ci.actual_cost,
    ra.actual_quantity as labor_hours
    
FROM bim_element e
LEFT JOIN bim_quantity q_vol ON e.element_id = q_vol.element_id AND q_vol.quantity_name = 'NetVolume'
LEFT JOIN bim_quantity q_area ON e.element_id = q_area.element_id AND q_area.quantity_name = 'NetSideArea'
LEFT JOIN bim_geometry g ON e.element_id = g.element_id
LEFT JOIN zone z ON e.zone_id = z.zone_id
LEFT JOIN floor f ON z.floor_id = f.floor_id
LEFT JOIN bim_to_work_mapping bwm ON e.element_id = bwm.element_id
LEFT JOIN activity a ON bwm.activity_id = a.activity_id
LEFT JOIN bim_to_cost_mapping bcm ON e.element_id = bcm.element_id
LEFT JOIN cost_item ci ON bcm.cost_item_id = ci.cost_item_id
LEFT JOIN resource_assignment ra ON a.activity_id = ra.activity_id AND ra.resource_type = 'labor'
WHERE a.status = 'COMPLETED';
```

---

## 📐 BIM_GEOMETRY

### Purpose
Stores geometric representation of elements for spatial analysis and visualization.

### Methodology
- `geometry_data`: Full mesh/BREP (JSON)
- `bounding_box`: Min/Max coordinates for quick intersection tests
- `centroid_*`: Center point for distance calculations
- `geometry_3d`: PostGIS 3D geometry for advanced spatial queries

### Example
```json
// bounding_box example
{
  "min": [1.5, 2.3, 0.0],
  "max": [6.5, 2.5, 3.5],
  "volume_m3": 17.5
}
```

### How It Works
```
Spatial Analysis Use Cases:

1. Clash Detection:
   SELECT e1.element_name, e2.element_name
   FROM bim_geometry g1
   JOIN bim_geometry g2 ON ST_Intersects(g1.geometry_3d, g2.geometry_3d)
   WHERE g1.element_id != g2.element_id;

2. Crane Reach Analysis:
   SELECT e.element_name
   FROM bim_geometry g
   JOIN bim_element e ON g.element_id = e.element_id
   WHERE ST_Distance(
       ST_MakePoint(g.centroid_x, g.centroid_y, g.centroid_z),
       ST_MakePoint(crane_x, crane_y, 0)
   ) < 50.0; -- 50m crane radius

3. Access Path Planning:
   Find elements between entrance and target element
```

### ML Contribution
**Geometric Features:**
```python
# Calculate complexity from geometry
geometric_features = {
    'volume': bbox['max'][0] - bbox['min'][0] * ...,
    'aspect_ratio': length / width,
    'height_above_ground': centroid_z,
    'surface_area_to_volume': calculate_sa_v_ratio(geometry_data),
    'geometric_complexity': count_vertices(geometry_data) / volume
}

# Use in ML:
# Complex geometry (high SA:V ratio) → Longer installation time
# High placement height → Higher crane costs, safety risk
```

**Spatial Relationship Features:**
```sql
-- Elements in congested areas take longer to install
SELECT 
    e.element_id,
    ST_Area(ST_ConvexHull(g.geometry_3d)) as element_footprint,
    (SELECT COUNT(*) 
     FROM bim_geometry g2 
     WHERE ST_DWithin(g.geometry_3d, g2.geometry_3d, 2.0)
    ) as nearby_elements_count
FROM bim_element e
JOIN bim_geometry g ON e.element_id = g.element_id;
```

---

## 📊 BIM_QUANTITY

### Purpose
**CRITICAL FOR ML** - Stores measured quantities from BIM (volumes, areas, lengths). Foundation for cost estimation and resource planning.

### Methodology
- `quantity_set`: Source (e.g., 'BaseQuantities', 'Qto_WallBaseQuantities')
- `quantity_value` + `unit`: Raw value as found in BIM
- `normalized_value` + `normalized_unit`: **ML-Ready standardized value**
- `is_estimated` vs `is_verified`: Data quality flags for ML training

### Example
```sql
-- Wall element with multiple quantities
INSERT INTO bim_quantity (element_id, quantity_set, quantity_name, quantity_value, unit, normalized_value, normalized_unit)
VALUES 
(wall_uuid, 'Qto_WallBaseQuantities', 'NetVolume', 12.450, 'm³', 12.450, 'm3'),
(wall_uuid, 'Qto_WallBaseQuantities', 'NetSideArea', 45.200, 'm²', 45.200, 'm2'),
(wall_uuid, 'Qto_WallBaseQuantities', 'Length', 15.000, 'm', 15.000, 'm'),
(wall_uuid, 'Qto_WallBaseQuantities', 'Width', 0.200, 'm', 0.200, 'm'),
(wall_uuid, 'Qto_WallBaseQuantities', 'Height', 3.500, 'm', 3.500, 'm');
```

### How It Works
```
Quantity Flow → Cost Estimation:

1. BIM Element (Wall) → Extract Quantities
   ├── NetVolume: 12.45 m³ → Concrete quantity
   ├── NetSideArea: 45.2 m² → Formwork quantity
   └── Length: 15.0 m → Rebar quantity

2. Map to Cost Items:
   12.45 m³ × £150/m³ = £1,867.50 (Concrete)
   45.2 m² × £25/m² = £1,130.00 (Formwork)
   15.0 m × £35/m = £525.00 (Rebar)
   TOTAL: £3,522.50

3. Map to Activities:
   Volume → "Concrete Pour Activity" (duration: volume/daily_pour_rate)
   Area → "Formwork Installation" (duration: area/daily_formwork_rate)
```

### ML Contribution
**THIS POWERS ALL QUANTITY-BASED PREDICTIONS**

**Normalized Quantities = Clean ML Features:**
```python
# Problem: Raw BIM data has mixed units
# ❌ BAD for ML:
volumes = [12.45, 438.6, 0.85]  # m³, ft³, yd³ mixed!

# ✅ GOOD: normalized_value column
volumes_m3 = [12.45, 12.42, 12.51]  # All in m³

# ML Training:
X_train = df[['normalized_volume_m3', 'normalized_area_m2', 'normalized_length_m']]
y_train = df['actual_cost']

cost_model = RandomForestRegressor()
cost_model.fit(X_train, y_train)
```

**Data Quality in ML:**
```python
# Use is_verified flag for training data filtering
training_data = df[df['is_verified'] == True]  # High-quality data only

# Use is_estimated flag as feature
features['quantity_is_estimated'] = element['is_estimated']  # Affects confidence
```

**Quantity-Driven Models:**

1. **Cost Prediction:**
```python
# Simple: Unit cost method
cost = quantity * historical_unit_cost

# ML-Enhanced:
features = {
    'volume_m3': 12.45,
    'surface_area_m2': 45.2,
    'shape_complexity': sa_to_volume_ratio,
    'material_type': 'Concrete_C40',
    'location_floor': 3
}
predicted_cost = ml_model.predict(features)
# Accounts for: waste, difficulty, local rates
```

2. **Duration Prediction:**
```python
# Quantity → Productivity → Duration
daily_productivity = ml_model.predict_productivity({
    'element_type': 'Wall',
    'crew_experience': 'High',
    'weather_season': 'Summer',
    'floor_level': 3
})
# Output: 8.5 m² per day

duration_days = element_area / daily_productivity
# 45.2 m² / 8.5 m²/day = 5.3 days
```

**Cross-Element Learning:**
```sql
-- ML learns patterns across similar elements
SELECT 
    e.ifc_type,
    e.uniclass_pr,
    AVG(q_vol.normalized_value) as avg_volume,
    AVG(q_area.normalized_value) as avg_area,
    AVG(ci.actual_cost / q_vol.normalized_value) as cost_per_m3,
    AVG(EXTRACT(DAY FROM (a.actual_end_date - a.actual_start_date))) as avg_days,
    AVG(EXTRACT(DAY FROM (a.actual_end_date - a.actual_start_date)) / q_area.normalized_value) as days_per_m2
FROM bim_element e
JOIN bim_quantity q_vol ON e.element_id = q_vol.element_id AND q_vol.normalized_unit = 'm3'
JOIN bim_quantity q_area ON e.element_id = q_area.element_id AND q_area.normalized_unit = 'm2'
JOIN bim_to_cost_mapping bcm ON e.element_id = bcm.element_id
JOIN cost_item ci ON bcm.cost_item_id = ci.cost_item_id
JOIN bim_to_work_mapping bwm ON e.element_id = bwm.element_id
JOIN activity a ON bwm.activity_id = a.activity_id
WHERE q_vol.is_verified = TRUE
GROUP BY e.ifc_type, e.uniclass_pr;

-- Result: "IfcWall with Pr_20_85_16_45 typically costs £150/m³ and takes 0.15 days/m²"
```

---

## 📋 BIM_PROPERTIES

### Purpose
Stores all property sets (Psets) from BIM elements. Captures non-geometric attributes like fire rating, load bearing, material specs.

### Methodology
- **ML INNOVATION:** Separate columns for different data types
  - `property_value_raw`: Original string value
  - `value_numeric`: Parsed numbers for ML (e.g., "150 mm" → 150)
  - `value_bool`: Boolean properties (LoadBearing, IsExternal)
  - `value_datetime`: Dates (InstallationDate, ManufactureDate)

### Example
```sql
-- Fire Rating (Categorical)
INSERT INTO bim_properties (element_id, property_set, property_name, property_value_raw, property_type)
VALUES (wall_uuid, 'Pset_WallCommon', 'FireRating', 'REI 120', 'String');

-- Load Bearing (Boolean)
INSERT INTO bim_properties (element_id, property_set, property_name, property_value_raw, value_bool, property_type)
VALUES (wall_uuid, 'Pset_WallCommon', 'LoadBearing', 'True', TRUE, 'Boolean');

-- Thickness (Numeric)
INSERT INTO bim_properties (element_id, property_set, property_name, property_value_raw, value_numeric, unit, property_type)
VALUES (wall_uuid, 'Pset_WallCommon', 'Thickness', '200 mm', 200, 'mm', 'Number');
```

### How It Works
```
Property Extraction Pipeline:

IFC File Property:
<IfcPropertySingleValue Name="LoadBearing" NominalValue="TRUE" />

↓ Import Process ↓

1. property_value_raw = "TRUE"
2. Detect type → Boolean
3. value_bool = TRUE
4. property_type = 'Boolean'

↓ ML Feature Engineering ↓

SELECT 
    element_id,
    MAX(CASE WHEN property_name = 'LoadBearing' THEN value_bool END) as is_load_bearing,
    MAX(CASE WHEN property_name = 'FireRating' THEN property_value_raw END) as fire_rating,
    MAX(CASE WHEN property_name = 'Thickness' THEN value_numeric END) as thickness_mm
FROM bim_properties
GROUP BY element_id;
```

### ML Contribution
**Type-Specific Features Enable Better Models:**

```python
# ❌ OLD WAY: Everything as text
df['fire_rating'] = 'REI 120'  # Can't use in ML directly

# ✅ NEW WAY: Typed columns
features = {
    'is_load_bearing': True,  # Boolean → 1 in ML
    'thickness_mm': 200,      # Numeric → direct use
    'fire_rating_encoded': encode_categorical('REI 120')  # 0,1,2,3...
}
```

**Property-Driven Predictions:**

1. **Cost Impact of Properties:**
```sql
-- Load-bearing walls cost 30% more
SELECT 
    AVG(CASE WHEN p_lb.value_bool = TRUE THEN ci.actual_cost ELSE 0 END) as loadbearing_cost,
    AVG(CASE WHEN p_lb.value_bool = FALSE THEN ci.actual_cost ELSE 0 END) as non_loadbearing_cost
FROM bim_element e
LEFT JOIN bim_properties p_lb ON e.element_id = p_lb.element_id 
    AND p_lb.property_name = 'LoadBearing'
JOIN bim_to_cost_mapping bcm ON e.element_id = bcm.element_id
JOIN cost_item ci ON bcm.cost_item_id = ci.cost_item_id;
```

2. **Schedule Impact:**
```sql
-- Fire-rated walls take longer (special installation requirements)
SELECT 
    p_fr.property_value_raw as fire_rating,
    AVG(a.actual_end_date - a.actual_start_date) as avg_duration
FROM bim_element e
JOIN bim_properties p_fr ON e.element_id = p_fr.element_id 
    AND p_fr.property_name = 'FireRating'
JOIN bim_to_work_mapping bwm ON e.element_id = bwm.element_id
JOIN activity a ON bwm.activity_id = a.activity_id
GROUP BY p_fr.property_value_raw;

-- Result: REI 120 = 12 days, REI 60 = 8 days, None = 5 days
```

**Property Completeness as Quality Metric:**
```python
# Data quality affects ML confidence
def calculate_property_completeness(element_id):
    required_props = ['LoadBearing', 'FireRating', 'AcousticRating', 'Material']
    actual_props = get_properties(element_id)
    
    completeness = len(actual_props) / len(required_props)
    
    if completeness < 0.5:
        ml_confidence = 'LOW'
    elif completeness < 0.8:
        ml_confidence = 'MEDIUM'
    else:
        ml_confidence = 'HIGH'
    
    return ml_confidence
```

---

## 🔗 BIM_SPATIAL_CONTAINMENT

### Purpose
Tracks hierarchical "contains" relationships (Floor contains Wall, Wall contains Window).

### Methodology
- `container_element_id`: Parent element
- `contained_element_id`: Child element
- Enforces no self-containment
- Used for work packaging and dependency sequencing

### Example
```sql
-- Wall contains Window
INSERT INTO bim_spatial_containment (container_element_id, contained_element_id)
VALUES (wall_uuid, window_uuid);

-- Slab contains Columns
INSERT INTO bim_spatial_containment (container_element_id, contained_element_id)
VALUES (slab_uuid, column_uuid);
```

### How It Works
```
Containment Hierarchy:

Building Storey
    └── Contains Slab
        └── Contains Columns
            └── Contains Beams
                └── Contains Walls
                    └── Contains Windows
                    └── Contains Doors

Construction Sequencing Logic:
1. Install container BEFORE contained
2. Column must exist before beam
3. Wall must exist before window
```

### ML Contribution
**Dependency-Based Scheduling:**

```python
# Learn installation sequences
def extract_typical_sequence(element_type):
    query = """
    SELECT 
        container.ifc_type as parent_type,
        contained.ifc_type as child_type,
        AVG(a_contained.baseline_start_date - a_container.baseline_end_date) as typical_lag_days
    FROM bim_spatial_containment sc
    JOIN bim_element container ON sc.container_element_id = container.element_id
    JOIN bim_element contained ON sc.contained_element_id = contained.element_id
    JOIN bim_to_work_mapping bwm_container ON container.element_id = bwm_container.element_id
    JOIN bim_to_work_mapping bwm_contained ON contained.element_id = bwm_contained.element_id
    JOIN activity a_container ON bwm_container.activity_id = a_container.activity_id
    JOIN activity a_contained ON bwm_contained.activity_id = a_contained.activity_id
    GROUP BY container.ifc_type, contained.ifc_type
    """
    
    # Result: "Windows typically installed 3 days after wall completion"
    return execute_query(query)
```

**Work Packaging Features:**
```python
# Elements with many contained items = more complex = longer duration
features = {
    'contained_elements_count': count_children(element_id),
    'containment_depth': get_hierarchy_depth(element_id),
    'avg_child_install_time': estimate_children_duration(element_id)
}

predicted_total_time = base_time + (contained_count * avg_child_time)
```

---

## 🔗 BIM_PHYSICAL_ADJACENCY

### Purpose
Tracks which elements touch or are near each other. Critical for clash detection and construction sequence optimization.

### Methodology
- `adjacency_type`: 'TOUCHING', 'ADJACENT', 'NEAR'
- `shared_area`: Contact surface area (for thermal/acoustic calculations)
- `distance`: For "NEAR" relationships

### Example
```sql
-- Wall adjacent to Wall
INSERT INTO bim_physical_adjacency (element_a_id, element_b_id, adjacency_type, shared_area)
VALUES (wall1_uuid, wall2_uuid, 'TOUCHING', 3.5);

-- Beam near Beam (clash potential)
INSERT INTO bim_physical_adjacency (element_a_id, element_b_id, adjacency_type, distance)
VALUES (beam1_uuid, beam2_uuid, 'NEAR', 0.15);  -- 15cm clearance
```

### How It Works
```
Detection Algorithm:
1. Load all geometry bounding boxes
2. For each pair of elements:
   IF bboxes intersect:
       IF actual geometries touch:
           adjacency_type = 'TOUCHING'
           shared_area = calculate_intersection_area()
       ELSE IF distance < threshold:
           adjacency_type = 'NEAR'
           distance = min_distance_between_surfaces()

Usage in Scheduling:
- Adjacent walls must cure before connecting elements
- Nearby MEP systems require coordination
```

### ML Contribution
**Congestion Analysis:**

```python
# Elements in crowded areas take longer to install
def calculate_congestion_score(element_id):
    adjacency_count = """
    SELECT COUNT(*) 
    FROM bim_physical_adjacency 
    WHERE element_a_id = %s OR element_b_id = %s
    """
    
    count = execute(adjacency_count, element_id)
    
    if count > 10:
        congestion_factor = 1.5  # 50% longer installation
    elif count > 5:
        congestion_factor = 1.2
    else:
        congestion_factor = 1.0
    
    return congestion_factor

# Use in duration prediction:
predicted_duration = base_duration * congestion_factor
```

**Clash-Prone Patterns:**
```sql
-- Identify element combinations with frequent clashes
SELECT 
    e1.ifc_type as element_type_1,
    e2.ifc_type as element_type_2,
    COUNT(*) as clash_frequency,
    AVG(pa.distance) as avg_clearance
FROM bim_physical_adjacency pa
JOIN bim_element e1 ON pa.element_a_id = e1.element_id
JOIN bim_element e2 ON pa.element_b_id = e2.element_id
WHERE pa.distance < 0.10  -- Less than 10cm clearance
GROUP BY e1.ifc_type, e2.ifc_type
ORDER BY clash_frequency DESC;

-- ML learns: "IfcDuct + IfcBeam = High clash risk → Add coordination buffer to schedule"
```

---

## 🔗 BIM_STRUCTURAL_DEPENDENCY

### Purpose
Captures load-bearing relationships. Essential for construction sequencing and safety.

### Methodology
- `supporting_element_id`: The element providing support
- `supported_element_id`: The element being supported
- `dependency_type`: Type of structural dependency
- `importance_factor`: Criticality (1.0 = critical path, 0.1 = secondary)

### Example
```sql
-- Column supports Beam
INSERT INTO bim_structural_dependency (supporting_element_id, supported_element_id, dependency_type, importance_factor)
VALUES (column_uuid, beam_uuid, 'Vertical_Load', 1.0);

-- Beam supports Slab
INSERT INTO bim_structural_dependency (supporting_element_id, supported_element_id, dependency_type, importance_factor)
VALUES (beam_uuid, slab_uuid, 'Vertical_Load', 1.0);
```

### How It Works
```
Structural Chain:
Foundation → Columns → Beams → Slab → Walls

Construction MUST follow this order:
1. Foundation complete + cured (28 days)
2. Columns erected
3. Beams installed
4. Slab poured
5. Walls built

Dependency Enforcement:
Activity(Beam Install).start_date >= Activity(Column Install).end_date + lag
```

### ML Contribution
**Critical Path Identification:**

```python
# Structural dependencies define mandatory sequences
def build_dependency_graph(floor_id):
    dependencies = """
    SELECT 
        supporting.element_id as prereq,
        supported.element_id as dependent,
        sd.importance_factor
    FROM bim_structural_dependency sd
    JOIN bim_element supporting ON sd.supporting_element_id = supporting.element_id
    JOIN bim_element supported ON sd.supported_element_id = supported.element_id
    WHERE supporting.zone_id IN (SELECT zone_id FROM zone WHERE floor_id = %s)
    """
    
    # Build directed acyclic graph (DAG)
    # Find critical path: longest path through graph
    # ML uses this to predict project duration
```

**Importance-Weighted Scheduling:**
```python
# High importance_factor = prioritize in schedule
for dependency in structural_dependencies:
    if dependency.importance_factor >= 0.9:
        # Critical path item
        schedule.add_buffer(dependency, buffer_days=3)
        schedule.add_monitoring(dependency, frequency='daily')
    else:
        # Secondary path
        schedule.add_buffer(dependency, buffer_days=1)
```

**Risk Prediction:**
```sql
-- Elements supporting many others = high-risk if delayed
SELECT 
    e.element_name,
    e.ifc_type,
    COUNT(sd.supported_element_id) as dependent_elements,
    SUM(sd.importance_factor) as total_importance,
    -- More dependents = higher risk score
    COUNT(sd.supported_element_id) * AVG(sd.importance_factor) as risk_score
FROM bim_element e
JOIN bim_structural_dependency sd ON e.element_id = sd.supporting_element_id
GROUP BY e.element_id
ORDER BY risk_score DESC;
```

---

# 3. WORK DOMAIN TABLES {#work-domain}

## 📋 WORK_BREAKDOWN_STRUCTURE (WBS)

### Purpose
Hierarchical decomposition of project work into manageable packages. Industry standard for organizing construction activities.

### Methodology
- Tree structure with `parent_wbs_id` creating hierarchy
- `wbs_level`: 1=Project, 2=Phase, 3=Trade, 4=Activity Group
- `wbs_path`: Full hierarchical path for quick filtering

### Example
```sql
-- Level 1: Project
INSERT INTO work_breakdown_structure (project_id, wbs_code, wbs_name, wbs_level, wbs_path)
VALUES (proj_uuid, '1.0', 'HS2 Euston Station', 1, '/HS2_Euston');

-- Level 2: Phase
INSERT INTO work_breakdown_structure (project_id, parent_wbs_id, wbs_code, wbs_name, wbs_level, wbs_path)
VALUES (proj_uuid, level1_uuid, '1.1', 'Substructure Works', 2, '/HS2_Euston/Substructure');

-- Level 3: Trade
INSERT INTO work_breakdown_structure (project_id, parent_wbs_id, wbs_code, wbs_name, wbs_level, wbs_path)
VALUES (proj_uuid, level2_uuid, '1.1.1', 'Earthworks', 3, '/HS2_Euston/Substructure/Earthworks');

-- Level 4: Activity Package
INSERT INTO work_breakdown_structure (project_id, parent_wbs_id, wbs_code, wbs_name, wbs_level, wbs_path)
VALUES (proj_uuid, level3_uuid, '1.1.1.1', 'Excavation - Platform Level', 4, '/HS2_Euston/Substructure/Earthworks/Excavation');
```

### How It Works
```
WBS Hierarchy Visualization:

1.0 HS2 Euston Station
│
├── 1.1 Substructure Works
│   ├── 1.1.1 Earthworks
│   │   ├── 1.1.1.1 Excavation
│   │   └── 1.1.1.2 Backfill
│   ├── 1.1.2 Piling
│   └── 1.1.3 Foundation
│
├── 1.2 Superstructure Works
│   ├── 1.2.1 Structural Frame
│   │   ├── 1.2.1.1 Columns
│   │   ├── 1.2.1.2 Beams
│   │   └── 1.2.1.3 Slabs
│   └── 1.2.2 Envelope
│
└── 1.3 Fit-Out Works
    ├── 1.3.1 Mechanical
    ├── 1.3.2 Electrical
    └── 1.3.3 Finishes

Roll-Up Logic:
- Activity costs roll up to parent WBS
- Durations aggregate at each level
- Progress percentage calculated from leaf nodes
```

### ML Contribution
**Hierarchical Feature Engineering:**

```python
# WBS level affects project characteristics
wbs_features = {
    'wbs_level': 3,
    'parent_wbs_code': '1.1',
    'siblings_count': 5,  # Other trades at same level
    'children_count': 12,  # Sub-activities
    'total_budget_at_level': 2500000,
    'historical_performance': get_wbs_performance('Earthworks')
}

# ML learns:
# - Level 3 (Trade level) typically has most variability
# - Earthworks historically 15% over budget
# - This WBS path took 85 days on similar projects
```

**Pattern Recognition Across Projects:**
```sql
-- Find similar work packages across projects
SELECT 
    w.wbs_name,
    AVG(budget.allocated_cost) as avg_budget,
    AVG(EXTRACT(DAY FROM (a.baseline_end_date - a.baseline_start_date))) as avg_duration,
    STDDEV(budget.allocated_cost) as budget_variance,
    COUNT(DISTINCT w.project_id) as project_count
FROM work_breakdown_structure w
JOIN activity a ON w.wbs_id = a.wbs_id
JOIN (
    SELECT activity_id, SUM(allocated_cost) as allocated_cost
    FROM work_to_cost_mapping
    GROUP BY activity_id
) budget ON a.activity_id = budget.activity_id
WHERE w.wbs_level = 3  -- Trade level
GROUP BY w.wbs_name
HAVING COUNT(DISTINCT w.project_id) > 5  -- Need historical data
ORDER BY budget_variance DESC;

-- Insight: "Earthworks has 35% variance → High uncertainty → Add contingency"
```

**Predictive WBS Costing:**
```python
# Given: New project with WBS structure
# Predict: Expected cost and duration for each WBS node

def predict_wbs_performance(wbs_name, wbs_level, project_characteristics):
    # Find historical similar WBS packages
    similar_wbs = find_similar_wbs(
        name_similarity=0.8,
        level=wbs_level,
        project_type=project_characteristics['type']
    )
    
    # ML model trained on historical WBS outcomes
    features = {
        'wbs_level': wbs_level,
        'historical_avg_cost': similar_wbs.mean_cost,
        'historical_duration': similar_wbs.mean_duration,
        'project_size_factor': project_characteristics['gross_floor_area'],
        'location_cost_index': project_characteristics['location_index']
    }
    
    prediction = wbs_cost_model.predict(features)
    confidence = calculate_confidence(similar_wbs.sample_size)
    
    return {
        'predicted_cost': prediction['cost'],
        'predicted_duration': prediction['duration'],
        'confidence_interval': confidence,
        'risk_level': 'HIGH' if similar_wbs.variance > threshold else 'LOW'
    }
```

---

## 🔨 ACTIVITY

### Purpose
**CORE WORK TABLE** - Individual work tasks that consume time and resources. Links BIM elements to actual construction work.

### Methodology
- Each activity represents a schedulable unit of work
- `target_element_id`: Links to specific BIM element being worked on
- `uniclass_ac`: Activity classification for similarity matching
- Date tracking: baseline (planned) vs actual (what happened)
- Status progression: NOT_STARTED → IN_PROGRESS → COMPLETED

### Example
```sql
-- Wall Construction Activity
INSERT INTO activity (
    wbs_id, target_element_id, activity_code, activity_name,
    baseline_start_date, baseline_end_date,
    trade, uniclass_ac, status
)
VALUES (
    wbs_uuid, wall_element_uuid, 'ACT_001', 
    'Construct Brick/Block Wall - Grid A1-A5',
    '2024-03-15', '2024-03-22',
    'Bricklaying', 'Ac_20_10_20', 'COMPLETED'
);

-- Update with actuals after completion
UPDATE activity 
SET actual_start_date = '2024-03-16',  -- Started 1 day late
    actual_end_date = '2024-03-25',    -- Finished 3 days late
    status = 'COMPLETED'
WHERE activity_id = act_uuid;
```

### How It Works
```
Activity Lifecycle & Data Collection:

1. PLANNING PHASE:
   - Create activity
   - Link to BIM element (target_element_id)
   - Set baseline dates (baseline_start_date, baseline_end_date)
   - Assign resources (resource_assignment table)
   - Map to costs (work_to_cost_mapping)
   
2. EXECUTION PHASE:
   - Update status to 'IN_PROGRESS'
   - Set actual_start_date
   - Track daily progress (schedule_actual table)
   
3. COMPLETION PHASE:
   - Set actual_end_date
   - Update status to 'COMPLETED'
   - Record final costs
   - Calculate variances
   
4. ML TRAINING PHASE:
   - Compare baseline vs actual
   - Extract performance metrics
   - Feed into prediction models
```

**Key Relationships:**
```
activity
    ├── belongs_to → work_breakdown_structure (wbs_id)
    ├── works_on → bim_element (target_element_id)
    ├── has_many → resource_assignment
    ├── has_many → activity_dependency (predecessors/successors)
    ├── mapped_to → bim_to_work_mapping → bim_element
    └── mapped_to → work_to_cost_mapping → cost_item
```

### ML Contribution
**THIS IS THE PRIMARY SOURCE OF TRAINING LABELS (Y VALUES)**

**Duration Prediction Model:**
```python
# Features (X) come from BIM + context
# Labels (Y) come from activity table

X_features = {
    # From BIM element
    'element_volume_m3': 12.45,
    'element_area_m2': 45.2,
    'element_type': 'IfcWall',
    'uniclass_pr': 'Pr_20_85_16_45',
    
    # From activity
    'trade': 'Bricklaying',
    'uniclass_ac': 'Ac_20_10_20',
    
    # From context
    'floor_level': 2,
    'winter_month': True,
    'crew_size': 4
}

# LABEL: Actual duration
y_actual_duration = (actual_end_date - actual_start_date).days
# Result: 9 days (baseline was 7 days)

# Train model
model.fit(X_features, y_actual_duration)

# For new project, predict:
new_element_features = {...}
predicted_duration = model.predict(new_element_features)
# Output: 8.5 days (learned from historical data)
```

**Variance Analysis for Risk Prediction:**
```sql
-- Calculate performance metrics per activity type
SELECT 
    a.trade,
    a.uniclass_ac,
    
    -- Duration performance
    AVG(EXTRACT(DAY FROM (a.actual_end_date - a.actual_start_date))) as avg_actual_duration,
    AVG(EXTRACT(DAY FROM (a.baseline_end_date - a.baseline_start_date))) as avg_planned_duration,
    AVG(EXTRACT(DAY FROM (a.actual_end_date - a.baseline_end_date))) as avg_delay_days,
    
    -- Calculate delay percentage
    AVG(
        100.0 * EXTRACT(DAY FROM (a.actual_end_date - a.baseline_end_date)) / 
        NULLIF(EXTRACT(DAY FROM (a.baseline_end_date - a.baseline_start_date)), 0)
    ) as avg_delay_percentage,
    
    -- Consistency metrics
    STDDEV(EXTRACT(DAY FROM (a.actual_end_date - a.actual_start_date))) as duration_std_dev,
    
    -- Sample size for confidence
    COUNT(*) as activity_count
    
FROM activity a
WHERE a.status = 'COMPLETED'
    AND a.actual_start_date IS NOT NULL
    AND a.actual_end_date IS NOT NULL
GROUP BY a.trade, a.uniclass_ac
HAVING COUNT(*) > 10  -- Need enough samples for ML
ORDER BY avg_delay_percentage DESC;

-- Results like:
-- 'Bricklaying', 'Ac_20_10_20': +22% average delay, StdDev=3.2 days
-- → High variance trade, needs buffer in schedule
```

**Productivity Learning:**
```python
# Calculate productivity rates from completed activities
def extract_productivity_metrics():
    query = """
    SELECT 
        a.trade,
        a.uniclass_ac,
        e.ifc_type,
        
        -- Quantity metrics from BIM
        q.normalized_value as quantity,
        q.normalized_unit as unit,
        
        -- Duration from activity
        EXTRACT(DAY FROM (a.actual_end_date - a.actual_start_date)) as duration_days,
        
        -- Labor hours from resources
        r.actual_quantity as labor_hours,
        
        -- Calculated productivity
        q.normalized_value / NULLIF(EXTRACT(DAY FROM (a.actual_end_date - a.actual_start_date)), 0) 
            as units_per_day,
        q.normalized_value / NULLIF(r.actual_quantity, 0) as units_per_labor_hour,
        
        -- Context factors
        f.floor_number,
        EXTRACT(MONTH FROM a.actual_start_date) as month,
        w.wbs_level
        
    FROM activity a
    JOIN bim_to_work_mapping bwm ON a.activity_id = bwm.activity_id
    JOIN bim_element e ON bwm.element_id = e.element_id
    JOIN bim_quantity q ON e.element_id = q.element_id AND q.normalized_unit IN ('m2', 'm3', 'm')
    LEFT JOIN resource_assignment r ON a.activity_id = r.activity_id AND r.resource_type = 'labor'
    LEFT JOIN zone z ON e.zone_id = z.zone_id
    LEFT JOIN floor f ON z.floor_id = f.floor_id
    JOIN work_breakdown_structure w ON a.wbs_id = w.wbs_id
    WHERE a.status = 'COMPLETED'
    """
    
    productivity_data = execute_query(query)
    
    # ML learns:
    # - Bricklaying: 8.5 m² per day on ground floor, 6.2 m² on floor 5
    # - Winter months (Dec-Feb): 15% slower
    # - Labor hour efficiency: 0.45 m² per hour
    
    return productivity_data

# Use in new project estimation:
def estimate_duration(element, trade, context):
    historical_productivity = get_productivity_rate(
        trade=trade,
        element_type=element.ifc_type,
        floor_level=context.floor,
        season=context.season
    )
    
    element_quantity = element.get_quantity('area_m2')
    estimated_days = element_quantity / historical_productivity
    
    # Add ML-predicted adjustments
    difficulty_factor = ml_model.predict_difficulty(element)
    final_estimate = estimated_days * difficulty_factor
    
    return final_estimate
```

**Target Element Linking for Traceability:**
```sql
-- Full traceability: BIM Element → Activity → Actual Outcome
SELECT 
    e.global_id,
    e.element_name,
    e.ifc_type,
    
    -- What was planned
    a.activity_name,
    a.baseline_start_date,
    a.baseline_end_date,
    
    -- What actually happened
    a.actual_start_date,
    a.actual_end_date,
    EXTRACT(DAY FROM (a.actual_end_date - a.baseline_end_date)) as delay_days,
    
    -- Why (delay reasons from schedule_actual)
    sa.delay_category,
    sa.notes
    
FROM bim_element e
JOIN activity a ON e.element_id = a.target_element_id
LEFT JOIN schedule_actual sa ON a.activity_id = sa.activity_id
WHERE a.status = 'COMPLETED'
ORDER BY delay_days DESC;

-- This enables root cause analysis:
-- "IfcWall elements on Floor 5 consistently delayed due to 'Material_Delivery' issues"
```

---

## 🔗 ACTIVITY_DEPENDENCY

### Purpose
Defines logical relationships between activities (what must finish before what can start). Foundation for Critical Path Method (CPM) scheduling.

### Methodology
- Four dependency types following PMI standard:
  - **FS (Finish-to-Start)**: Activity B starts after Activity A finishes
  - **SS (Start-to-Start)**: Activity B starts when Activity A starts
  - **FF (Finish-to-Finish)**: Activity B finishes when Activity A finishes
  - **SF (Start-to-Finish)**: Activity B finishes when Activity A starts (rare)
- `lag_days`: Additional waiting time between activities
- `is_critical_path`: Calculated field showing critical path activities

### Example
```sql
-- Foundation must finish before columns start (FS + 28 day cure time)
INSERT INTO activity_dependency (predecessor_id, successor_id, dependency_type, lag_days, is_critical_path)
VALUES (foundation_act, columns_act, 'FS', 28, TRUE);

-- Multiple zones can be drywalled simultaneously (SS relationship)
INSERT INTO activity_dependency (predecessor_id, successor_id, dependency_type, lag_days)
VALUES (drywall_zone_a, drywall_zone_b, 'SS', 2);

-- Formwork removal happens 7 days after concrete pour finishes
INSERT INTO activity_dependency (predecessor_id, successor_id, dependency_type, lag_days)
VALUES (concrete_pour, formwork_removal, 'FS', 7);
```

### How It Works
```
Critical Path Calculation:

Activity Network:
A (5d) --FS--> B (3d) --FS--> C (4d)
         |                      ↑
         +--FS--> D (8d) --FS--+
         
Total Paths:
Path 1: A → B → C = 5 + 3 + 4 = 12 days
Path 2: A → D → C = 5 + 8 + 4 = 17 days ← CRITICAL PATH

Critical path activities have zero float:
- Any delay directly impacts project completion
- is_critical_path = TRUE for A, D, C
- B has 5 days of float (can be delayed without impacting project)

Forward Pass (Calculate Early Start/Finish):
ES(A) = 0
EF(A) = ES(A) + Duration(A) = 0 + 5 = 5
ES(B) = EF(A) + lag = 5 + 0 = 5
ES(D) = EF(A) + lag = 5 + 0 = 5
...

Backward Pass (Calculate Late Start/Finish):
Working from project end backwards to calculate float
```

### ML Contribution
**Dependency Pattern Mining:**

```sql
-- Learn typical dependency patterns from past projects
SELECT 
    pred_act.trade as predecessor_trade,
    pred_act.uniclass_ac as predecessor_activity,
    succ_act.trade as successor_trade,
    succ_act.uniclass_ac as successor_activity,
    ad.dependency_type,
    AVG(ad.lag_days) as typical_lag,
    STDDEV(ad.lag_days) as lag_variance,
    COUNT(*) as occurrence_count
FROM activity_dependency ad
JOIN activity pred_act ON ad.predecessor_id = pred_act.activity_id
JOIN activity succ_act ON ad.successor_id = succ_act.activity_id
GROUP BY 
    pred_act.trade, pred_act.uniclass_ac,
    succ_act.trade, succ_act.uniclass_ac,
    ad.dependency_type
HAVING COUNT(*) > 5
ORDER BY occurrence_count DESC;

-- Results:
-- Concrete → Formwork_Removal: FS, 7 days lag (concrete cure time)
-- Excavation → Foundation: FS, 2 days lag (inspection)
-- Drywall → Electrical_Rough: SS, 3 days lag (parallel work)

-- ML uses this to auto-generate schedules for new projects
```

**Critical Path Prediction:**
```python
def predict_critical_path_activities(project_schedule):
    """
    ML model predicts which activities will end up on critical path
    based on historical patterns and activity characteristics.
    """
    
    features_per_activity = []
    for activity in project_schedule:
        features = {
            'activity_type': activity.uniclass_ac,
            'trade': activity.trade,
            'planned_duration': activity.duration,
            'successor_count': count_successors(activity),
            'predecessor_count': count_predecessors(activity),
            'total_path_length': calculate_longest_path(activity),
            'avg_delay_percentage': get_historical_delay(activity.uniclass_ac),
            'resource_availability': check_resource_constraints(activity)
        }
        features_per_activity.append(features)
    
    # Model trained on: past projects where is_critical_path was calculated
    critical_path_probability = model.predict_proba(features_per_activity)
    
    # Use predictions to:
    # 1. Allocate best crews to likely critical path activities
    # 2. Add monitoring and contingency buffers
    # 3. Fast-track parallel paths
    
    return critical_path_probability
```

**Schedule Risk Analysis:**
```python
# Monte Carlo simulation using historical dependency variance
def simulate_schedule_risk(activity_dependencies):
    simulations = []
    
    for i in range(10000):
        # Sample lag days from historical distribution
        simulated_lags = {}
        for dep in activity_dependencies:
            historical_lag = dep.avg_lag
            lag_std = dep.lag_std_dev
            
            # Sample from normal distribution
            simulated_lag = random.normal(historical_lag, lag_std)
            simulated_lags[dep.dependency_id] = max(0, simulated_lag)
        
        # Calculate project duration with simulated lags
        project_duration = calculate_critical_path(
            activities,
            dependencies,
            simulated_lags
        )
        
        simulations.append(project_duration)
    
    # Analysis
    p50_duration = np.percentile(simulations, 50)  # Median
    p80_duration = np.percentile(simulations, 80)  # 80% confidence
    p95_duration = np.percentile(simulations, 95)  # Conservative estimate
    
    return {
        'expected_duration': p50_duration,
        'confident_duration': p80_duration,
        'worst_case_duration': p95_duration,
        'risk_buffer_needed': p95_duration - p50_duration
    }
```

**Dependency Optimization:**
```sql
-- Find activities with unnecessary dependencies (over-constrained)
WITH dependency_counts AS (
    SELECT 
        successor_id,
        COUNT(*) as predecessor_count
    FROM activity_dependency
    GROUP BY successor_id
)
SELECT 
    a.activity_name,
    dc.predecessor_count,
    ARRAY_AGG(pred.activity_name) as predecessors
FROM activity a
JOIN dependency_counts dc ON a.activity_id = dc.successor_id
JOIN activity_dependency ad ON a.activity_id = ad.successor_id
JOIN activity pred ON ad.predecessor_id = pred.activity_id
WHERE dc.predecessor_count > 3  -- Potentially over-constrained
GROUP BY a.activity_id, a.activity_name, dc.predecessor_count
ORDER BY dc.predecessor_count DESC;

-- ML suggests: "This activity has 7 predecessors but historical similar activities only had 3"
-- → Review for unnecessary constraints that delay the schedule
```

---

## 👷 RESOURCE_ASSIGNMENT

### Purpose
Tracks resources (labor, materials, equipment) assigned to activities. Critical for cost control and resource leveling.

### Methodology
- `resource_type`: Labor, Material, Equipment
- Planned vs Actual quantities track performance
- Unit costs enable financial tracking
- Links to activities for schedule integration

### Example
```sql
-- Labor resource
INSERT INTO resource_assignment (
    activity_id, resource_type, resource_name,
    planned_quantity, unit, unit_cost, total_cost_forecast
)
VALUES (
    wall_construction_activity,
    'labor',
    'Bricklayers - Skilled',
    160,  -- hours
    'hours',
    45.00,  -- £/hour
    7200.00  -- 160 × £45
);

-- Material resource
INSERT INTO resource_assignment (
    activity_id, resource_type, resource_name,
    planned_quantity, unit, unit_cost
)
VALUES (
    wall_construction_activity,
    'material',
    'Brick - Engineering Class B',
    5420,  -- units
    'nr',
    0.85  -- £/brick
);

-- Update with actuals
UPDATE resource_assignment
SET actual_quantity = 178  -- 18 hours over estimate
WHERE assignment_id = labor_assignment_uuid;
```

### How It Works
```
Resource Flow:

1. PLANNING:
   Activity created → Estimate resources needed
   - Quantity = Element quantity × productivity rate
   - Example: 45.2 m² wall ÷ 8.5 m²/day = 5.3 days × 8 hrs = 42.4 hours
   
2. COSTING:
   Planned quantity × Unit cost = Forecasted cost
   - 160 hours × £45/hr = £7,200
   
3. EXECUTION:
   Track actual consumption
   - Timesheets capture actual hours
   - Material deliveries track actual quantities
   
4. VARIANCE ANALYSIS:
   Actual vs Planned
   - 178 actual hours vs 160 planned = +11.25% overrun
   - Feed into ML for future estimates
```

### ML Contribution
**Resource Productivity Models:**

```python
# Learn productivity rates from actual resource consumption
def train_productivity_model():
    query = """
    SELECT 
        a.trade,
        a.uniclass_ac,
        e.ifc_type,
        
        -- Element quantity (work done)
        q.normalized_value as work_quantity,
        q.normalized_unit,
        
        -- Labor consumed
        ra.actual_quantity as labor_hours,
        
        -- Productivity calculation
        ra.actual_quantity / NULLIF(q.normalized_value, 0) as hours_per_unit,
        
        -- Context factors
        f.floor_number,
        EXTRACT(MONTH FROM a.actual_start_date) as month,
        z.zone_type,
        
        -- Performance metrics
        CASE 
            WHEN ra.actual_quantity <= ra.planned_quantity THEN 'EFFICIENT'
            WHEN ra.actual_quantity <= ra.planned_quantity * 1.1 THEN 'ACCEPTABLE'
            ELSE 'OVER_BUDGET'
        END as performance_category
        
    FROM resource_assignment ra
    JOIN activity a ON ra.activity_id = a.activity_id
    JOIN bim_to_work_mapping bwm ON a.activity_id = bwm.activity_id
    JOIN bim_element e ON bwm.element_id = e.element_id
    JOIN bim_quantity q ON e.element_id = q.element_id
    LEFT JOIN zone z ON e.zone_id = z.zone_id
    LEFT JOIN floor f ON z.floor_id = f.floor_id
    WHERE ra.resource_type = 'labor'
        AND ra.actual_quantity IS NOT NULL
        AND q.normalized_unit IN ('m2', 'm3', 'm')
    """
    
    productivity_data = pd.read_sql(query, connection)
    
    # Train model: Given activity+context → Predict labor hours needed
    X = productivity_data[[
        'trade', 'ifc_type', 'work_quantity', 'floor_number', 
        'month', 'zone_type'
    ]]
    y = productivity_data['labor_hours']
    
    model = RandomForestRegressor()
    model.fit(X, y)
    
    # Example prediction for new project:
    # Wall, 45.2 m², Floor 3, March, Office zone
    # → Predicts: 165 hours (learned from historical data)
    
    return model
```

**Cost Variance Prediction:**
```sql
-- Analyze resource cost performance patterns
SELECT 
    a.trade,
    ra.resource_type,
    ra.resource_name,
    
    -- Cost performance metrics
    AVG(ra.actual_quantity * ra.unit_cost) as avg_actual_cost,
    AVG(ra.planned_quantity * ra.unit_cost) as avg_planned_cost,
    
    -- Variance calculations
    AVG(
        (ra.actual_quantity - ra.planned_quantity) * ra.unit_cost
    ) as avg_cost_variance,
    
    AVG(
        100.0 * (ra.actual_quantity - ra.planned_quantity) / 
        NULLIF(ra.planned_quantity, 0)
    ) as avg_quantity_variance_pct,
    
    -- Consistency
    STDDEV(ra.actual_quantity - ra.planned_quantity) as variance_std_dev,
    
    COUNT(*) as sample_size
    
FROM resource_assignment ra
JOIN activity a ON ra.activity_id = a.activity_id
WHERE ra.actual_quantity IS NOT NULL
    AND ra.planned_quantity IS NOT NULL
GROUP BY a.trade, ra.resource_type, ra.resource_name
HAVING COUNT(*) > 10
ORDER BY avg_quantity_variance_pct DESC;

-- Results:
-- Bricklayers: +15% average overrun → Increase estimates by 15%
-- Concrete delivery: -5% average (less waste than planned) → Reduce estimate
-- Crane rental: +2% (accurate estimating) → Keep current rates
```

**Resource Leveling with ML:**
```python
# Optimize resource allocation across activities
def optimize_resource_leveling(activities, max_workers_per_day=20):
    """
    Use ML to predict resource conflicts and suggest schedule adjustments.
    """
    
    # Build resource demand profile
    daily_demand = defaultdict(list)
    for activity in activities:
        for day in daterange(activity.start_date, activity.end_date):
            resource_needed = activity.get_daily_resource_need('labor')
            daily_demand[day].append({
                'activity': activity,
                'workers_needed': resource_needed
            })
    
    # Find overloaded days
    conflicts = []
    for day, demands in daily_demand.items():
        total_workers = sum(d['workers_needed'] for d in demands)
        if total_workers > max_workers_per_day:
            conflicts.append({
                'date': day,
                'demand': total_workers,
                'capacity': max_workers_per_day,
                'overload': total_workers - max_workers_per_day,
                'activities': demands
            })
    
    # ML-based resolution
    for conflict in conflicts:
        # Predict which activity is least impacted by delay
        activity_flexibility = []
        for activity_demand in conflict['activities']:
            activity = activity_demand['activity']
            
            impact_score = ml_model.predict_delay_impact({
                'is_critical_path': activity.is_critical_path,
                'total_float': activity.total_float,
                'successor_count': count_successors(activity),
                'trade': activity.trade
            })
            
            activity_flexibility.append({
                'activity': activity,
                'impact_score': impact_score,
                'can_delay': activity.total_float > 0
            })
        
        # Recommend delaying least critical activity
        recommendation = min(activity_flexibility, key=lambda x: x['impact_score'])
        
        print(f"Conflict on {conflict['date']}: "
              f"Delay {recommendation['activity'].name} by 1 day "
              f"(Impact score: {recommendation['impact_score']})")
    
    return conflicts
```

---

*Continuing with remaining tables in next section...*