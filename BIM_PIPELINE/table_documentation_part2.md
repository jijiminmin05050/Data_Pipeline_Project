# Construction Planning Database Documentation - Part 2
## Cost Domain, Integration, ML Analytics & Practical Examples

---

# 4. COST DOMAIN TABLES {#cost-domain}

## 💰 COST_BREAKDOWN_STRUCTURE (CBS)

### Purpose
Hierarchical organization of project costs, mirroring WBS structure but focused on financial control rather than work packages.

### Methodology
- Parallel to WBS but organized by cost categories
- Typical levels: Project → Category → Sub-category → Cost Item
- Enables roll-up reporting for financial stakeholders

### Example
```sql
-- Level 1: Project Total
INSERT INTO cost_breakdown_structure (project_id, cbs_code, cbs_name, cbs_level)
VALUES (proj_uuid, 'C1.0', 'Total Project Cost', 1);

-- Level 2: Major Categories
INSERT INTO cost_breakdown_structure (project_id, parent_cbs_id, cbs_code, cbs_name, cbs_level)
VALUES (proj_uuid, c1_uuid, 'C1.1', 'Construction Costs', 2),
       (proj_uuid, c1_uuid, 'C1.2', 'Professional Fees', 2),
       (proj_uuid, c1_uuid, 'C1.3', 'Contingency', 2);

-- Level 3: Sub-categories
INSERT INTO cost_breakdown_structure (project_id, parent_cbs_id, cbs_code, cbs_name, cbs_level)
VALUES (proj_uuid, c11_uuid, 'C1.1.1', 'Substructure', 3),
       (proj_uuid, c11_uuid, 'C1.1.2', 'Superstructure', 3),
       (proj_uuid, c11_uuid, 'C1.1.3', 'MEP Systems', 3);
```

### How It Works
```
CBS Hierarchy for Financial Reporting:

C1.0 Total Project Cost (£50M)
│
├── C1.1 Construction Costs (£40M)
│   ├── C1.1.1 Substructure (£8M)
│   │   ├── C1.1.1.1 Earthworks (£2M)
│   │   ├── C1.1.1.2 Foundations (£4M)
│   │   └── C1.1.1.3 Basement (£2M)
│   │
│   ├── C1.1.2 Superstructure (£22M)
│   └── C1.1.3 MEP Systems (£10M)
│
├── C1.2 Professional Fees (£7M)
└── C1.3 Contingency (£3M)

Cost Roll-Up:
Leaf nodes aggregate up to parents
Executive sees: C1.1.2 Superstructure is £22M
Team sees: Detail of all walls, slabs, beams within
```

### ML Contribution
**Cost Pattern Learning:**

```python
# Learn typical cost distributions by project type
def analyze_cost_patterns():
    query = """
    SELECT 
        p.project_type,
        c.cbs_name,
        c.cbs_level,
        SUM(ci.actual_cost) as total_cost,
        COUNT(ci.cost_item_id) as item_count,
        
        -- Percentage of total project cost
        100.0 * SUM(ci.actual_cost) / (
            SELECT SUM(actual_cost) 
            FROM cost_item ci2 
            JOIN cost_breakdown_structure cbs2 ON ci2.cbs_id = cbs2.cbs_id
            WHERE cbs2.project_id = p.project_id
        ) as pct_of_total
        
    FROM projects_archived p
    JOIN cost_breakdown_structure c ON p.project_id = c.project_id
    JOIN cost_item ci ON c.cbs_id = ci.cbs_id
    WHERE c.cbs_level = 3  -- Sub-category level
    GROUP BY p.project_id, p.project_type, c.cbs_code, c.cbs_name, c.cbs_level
    """
    
    patterns = execute_query(query)
    
    # ML learns typical distributions:
    # Rail projects: Substructure = 35%, Superstructure = 40%, MEP = 25%
    # Hospitals: Substructure = 20%, Superstructure = 30%, MEP = 50%
    
    # For new project, predict costs at each CBS level:
    # "Rail project, £100M budget → Expect £35M for substructure"
    
    return patterns
```

---

## 💵 COST_ITEM

### Purpose
**CORE COST TABLE** - Individual cost line items. The atomic unit of financial tracking. Links directly to BIM elements via uniclass codes.

### Methodology
- Each row = One billable/trackable cost
- Three cost states: `unit_cost_planned`, `unit_cost_actual`, `budgeted_cost`
- Status tracking: ESTIMATED → QUOTED → ACTUAL
- UniClass codes enable automatic mapping to BIM elements

### Example
```sql
-- Concrete cost item linked to foundation elements
INSERT INTO cost_item (
    cbs_id, item_code, item_name, cost_status,
    unit, quantity, unit_cost, budgeted_cost,
    uniclass_pr, uniclass_ss
)
VALUES (
    substructure_cbs_uuid,
    'COST_001',
    'Concrete C40/50 - Foundation Slab',
    'ACTUAL',
    'm3',
    450.00,  -- cubic meters
    185.00,  -- £/m³
    83250.00,  -- 450 × £185
    'Pr_20_85_68_52',  -- Structural concrete product
    'Ss_20_20_40'      -- Foundation system
);

-- Update with actuals
UPDATE cost_item
SET actual_cost = 87420.00,  -- 4.5% over budget
    unit_cost_actual = 194.27  -- Actual unit cost
WHERE cost_item_id = concrete_cost_uuid;
```

### How It Works
```
Cost Item Lifecycle:

1. ESTIMATION PHASE:
   - Quantity from BIM (via quantity takeoff)
   - Unit cost from historical database
   - budgeted_cost = quantity × unit_cost_planned
   - Status = 'ESTIMATED'

2. PROCUREMENT PHASE:
   - Obtain quotes from suppliers
   - Update with quoted unit costs
   - Status = 'QUOTED'

3. EXECUTION PHASE:
   - Track actual quantities used
   - Record actual costs from invoices
   - Update actual_cost field
   - Status = 'ACTUAL'

4. ML TRAINING PHASE:
   - Compare estimated vs actual
   - Extract cost drivers
   - Update prediction models
```

**Integration with BIM:**
```
BIM Element → Cost Item Mapping:

1. Automatic (UniClass match):
   bim_element.uniclass_pr = cost_item.uniclass_pr
   Example: All Pr_20_85_68_52 walls → Concrete cost item

2. Explicit (bim_to_cost_mapping):
   Direct link: element_id → cost_item_id
   Quantity mapping: element.volume → cost_item.quantity

3. Aggregation:
   Multiple elements → Single cost item
   Example: 50 concrete columns → One "Column Concrete" cost item
```

### ML Contribution
**CRITICAL FOR COST PREDICTION MODELS**

**1. Unit Cost Prediction:**
```python
# Predict unit costs for new projects
def predict_unit_cost(item_type, context):
    features = {
        # Item characteristics
        'uniclass_pr': item_type.uniclass_pr,
        'material_type': 'Concrete_C40',
        
        # Project context
        'project_location': context.location,
        'location_cost_index': get_location_index(context.location),
        'project_size_m3': context.total_volume,
        'contract_type': 'Design_Build',
        
        # Temporal factors
        'quote_month': context.month,
        'oil_price_index': get_commodity_index('oil'),
        'steel_price_index': get_commodity_index('steel'),
        
        # Supply chain
        'distance_to_supplier': 25.0,  # km
        'bulk_discount_eligible': True
    }
    
    predicted_unit_cost = cost_model.predict(features)
    confidence_interval = cost_model.predict_interval(features, confidence=0.8)
    
    return {
        'predicted_cost': predicted_unit_cost,
        'low_estimate': confidence_interval[0],
        'high_estimate': confidence_interval[1]
    }
```

**2. Cost Variance Analysis:**
```sql
-- Learn which cost items consistently overrun
SELECT 
    ci.uniclass_pr,
    ci.item_name,
    ci.unit,
    
    -- Cost performance
    AVG(ci.budgeted_cost) as avg_budgeted,
    AVG(ci.actual_cost) as avg_actual,
    AVG(ci.actual_cost - ci.budgeted_cost) as avg_overrun,
    
    -- Percentage variance
    AVG(
        100.0 * (ci.actual_cost - ci.budgeted_cost) / 
        NULLIF(ci.budgeted_cost, 0)
    ) as avg_overrun_pct,
    
    -- Volatility (predictability)
    STDDEV(ci.actual_cost - ci.budgeted_cost) as cost_volatility,
    
    COUNT(*) as sample_size
    
FROM cost_item ci
WHERE ci.actual_cost > 0
    AND ci.budgeted_cost > 0
GROUP BY ci.uniclass_pr, ci.item_name, ci.unit
HAVING COUNT(*) > 10
ORDER BY avg_overrun_pct DESC;

-- Results:
-- Steel reinforcement: +18% overrun (volatile commodity)
-- Concrete: +5% overrun (waste factor)
-- Electrical fixtures: -3% underrun (overestimated)

-- ML uses this to adjust estimates:
-- Steel budget × 1.18 safety factor
```

**3. Quantity Verification:**
```python
# Check if BIM quantities match cost quantities
def verify_cost_quantities():
    query = """
    SELECT 
        e.element_name,
        e.ifc_type,
        q.quantity_name,
        q.normalized_value as bim_quantity,
        bcm.quantity_mapped as cost_quantity,
        
        -- Variance
        bcm.quantity_mapped - q.normalized_value as variance,
        100.0 * (bcm.quantity_mapped - q.normalized_value) / 
            NULLIF(q.normalized_value, 0) as variance_pct
        
    FROM bim_element e
    JOIN bim_quantity q ON e.element_id = q.element_id
    JOIN bim_to_cost_mapping bcm ON e.element_id = bcm.element_id
    JOIN cost_item ci ON bcm.cost_item_id = ci.cost_item_id
    WHERE ABS(bcm.quantity_mapped - q.normalized_value) > 0.01
    """
    
    discrepancies = execute_query(query)
    
    # ML flags:
    # - BIM shows 450 m³ concrete, Cost shows 495 m³ → 10% waste factor
    # - Large variance suggests data quality issue
    
    for item in discrepancies:
        if abs(item.variance_pct) > 20:
            log_quality_issue(item, severity='HIGH')
```

---

## 📊 BUDGET_ALLOCATION

### Purpose
Time-phased budget tracking. Enables cash flow forecasting and period-based financial reporting.

### Methodology
- Breaks down total budget into time periods (monthly/quarterly)
- Tracks spend rate against allocation
- Identifies cash flow issues early

### Example
```sql
-- Monthly budget allocation
INSERT INTO budget_allocation (
    project_id, cost_category, fiscal_period,
    allocated_amount, spent_amount, remaining_amount
)
VALUES 
(proj_uuid, 'Substructure', '2024-Q1', 2000000, 1850000, 150000),
(proj_uuid, 'Substructure', '2024-Q2', 1500000, 0, 1500000),
(proj_uuid, 'Superstructure', '2024-Q2', 3000000, 0, 3000000);

-- Update as costs are incurred
UPDATE budget_allocation
SET spent_amount = 1985000,
    remaining_amount = 15000  -- Nearly depleted
WHERE allocation_id = q1_substructure_uuid;
```

### How It Works
```
Cash Flow S-Curve Analysis:

Month | Allocated | Spent  | Cumulative
------|-----------|--------|------------
Jan   | £500k     | £450k  | £450k
Feb   | £800k     | £920k  | £1,370k ← Overrun!
Mar   | £700k     | £480k  | £1,850k
Apr   | £500k     | TBD    | TBD

Burn Rate:
Q1 planned: £2,000k
Q1 actual: £1,850k
Burn rate: 92.5% (under budget)

Forecast:
Remaining work: £8M
Remaining time: 6 months
Required burn: £1.33M/month
Can we meet target? Check cash flow constraints
```

### ML Contribution
**Cash Flow Forecasting:**

```python
def forecast_monthly_spend(project):
    """
    Predict monthly spend based on schedule and historical patterns.
    """
    
    # Get planned activities per month
    monthly_activities = group_activities_by_month(project.schedule)
    
    predictions = []
    for month, activities in monthly_activities.items():
        # Historical spend pattern for similar activities
        historical_spend = get_historical_spend_pattern(
            activity_types=[a.uniclass_ac for a in activities],
            project_type=project.type
        )
        
        # Adjust for project-specific factors
        features = {
            'activity_count': len(activities),
            'total_planned_cost': sum(a.budgeted_cost for a in activities),
            'project_phase': get_phase(month),  # Mobilization, Main, Close-out
            'season': month.month,  # Winter = slower = lower spend
            'historical_avg': historical_spend.mean(),
            'project_burn_rate': calculate_current_burn_rate(project)
        }
        
        predicted_spend = ml_spend_model.predict(features)
        
        predictions.append({
            'month': month,
            'predicted_spend': predicted_spend,
            'confidence_low': predicted_spend * 0.85,
            'confidence_high': predicted_spend * 1.15
        })
    
    return predictions

# Use for:
# - Cash flow planning
# - Identify funding gaps
# - Optimize payment schedules with clients
```

---

# 6. INTEGRATION & AUTOMATION TABLES {#integration-automation}

## 🔗 BIM_TO_WORK_MAPPING

### Purpose
**CRITICAL INTEGRATION TABLE** - Links BIM elements to work activities. This is where design meets execution.

### Methodology
- Many-to-many: One element can require multiple activities (excavate, pour, finish)
- One activity can affect multiple elements (pour 50 columns in one day)
- `confidence_score`: ML prediction confidence (0-1)
- `is_human_verified`: Training label for supervised learning

### Example
```sql
-- Wall element mapped to construction activity
INSERT INTO bim_to_work_mapping (
    element_id, activity_id,
    confidence_score, mapping_source, is_human_verified
)
VALUES (
    wall_uuid, wall_construction_activity,
    0.95,  -- High confidence (uniclass match)
    'ML_ENGINE_V2',
    TRUE  -- QS verified this mapping
);

-- One pour activity for multiple columns
INSERT INTO bim_to_work_mapping (element_id, activity_id, confidence_score)
VALUES 
(column_01_uuid, concrete_pour_activity, 0.92),
(column_02_uuid, concrete_pour_activity, 0.92),
(column_03_uuid, concrete_pour_activity, 0.92);
```

### How It Works
```
Automated Mapping Flow:

1. NEW ELEMENT DETECTED:
   Element: IfcWall, uniclass_ss='Ss_25_10_20'
   
2. ML PREDICTION:
   Model finds: Similar elements historically linked to:
   - Activity: "Brickwork Installation" (85% probability)
   - Activity: "Formwork Installation" (12% probability)
   - Activity: "Concrete Pour" (3% probability)
   
3. CREATE MAPPING:
   Insert with confidence_score=0.85
   mapping_source='ML_ENGINE_V2'
   is_human_verified=FALSE
   
4. HUMAN REVIEW:
   Quantity Surveyor reviews high-value/low-confidence mappings
   Updates is_human_verified=TRUE if correct
   
5. RETRAINING:
   Verified mappings become training data
   Model improves over time

Feedback Loop:
ML Prediction → Human Review → Verified Data → Better ML → Repeat
```

### ML Contribution
**THIS IS A SUPERVISED LEARNING TRAINING SET**

**Training Example:**
```python
# Build training dataset from verified mappings
def build_mapping_training_data():
    query = """
    SELECT 
        -- Element features (X)
        e.ifc_type,
        e.uniclass_pr,
        e.uniclass_ss,
        e.uniclass_ef,
        q_vol.normalized_value as volume,
        q_area.normalized_value as area,
        z.zone_type,
        f.floor_number,
        
        -- Activity features (X)
        a.trade,
        a.uniclass_ac,
        
        -- Label (y): Is this a valid mapping?
        bwm.is_human_verified as is_correct_mapping
        
    FROM bim_to_work_mapping bwm
    JOIN bim_element e ON bwm.element_id = e.element_id
    JOIN activity a ON bwm.activity_id = a.activity_id
    LEFT JOIN bim_quantity q_vol ON e.element_id = q_vol.element_id 
        AND q_vol.quantity_name = 'NetVolume'
    LEFT JOIN bim_quantity q_area ON e.element_id = q_area.element_id 
        AND q_area.quantity_name = 'NetSideArea'
    LEFT JOIN zone z ON e.zone_id = z.zone_id
    LEFT JOIN floor f ON z.floor_id = f.floor_id
    WHERE bwm.is_human_verified IS NOT NULL  -- Only verified data
    """
    
    training_data = pd.read_sql(query, connection)
    
    # Features
    X = training_data[[
        'ifc_type', 'uniclass_pr', 'uniclass_ss', 'uniclass_ef',
        'volume', 'area', 'zone_type', 'floor_number',
        'trade', 'uniclass_ac'
    ]]
    
    # Label: 1 = correct mapping, 0 = incorrect mapping
    y = training_data['is_correct_mapping']
    
    # Train classification model
    model = RandomForestClassifier()
    model.fit(X, y)
    
    return model

# Usage: Predict mappings for new elements
def suggest_activity_mapping(element):
    # Get all potential activities
    candidate_activities = get_activities_by_uniclass(element.uniclass_ss)
    
    predictions = []
    for activity in candidate_activities:
        features = extract_features(element, activity)
        confidence = model.predict_proba(features)[1]  # Probability of correct mapping
        
        predictions.append({
            'activity': activity,
            'confidence': confidence
        })
    
    # Return top 3 suggestions
    predictions.sort(key=lambda x: x['confidence'], reverse=True)
    return predictions[:3]
```

**Active Learning Loop:**
```python
# Present low-confidence mappings for human review
def get_mappings_for_review(min_confidence=0.5, max_confidence=0.75):
    """
    Get mappings that ML is uncertain about for human verification.
    Focus effort on cases where human input is most valuable.
    """
    
    query = """
    SELECT 
        bwm.mapping_id,
        e.element_name,
        a.activity_name,
        bwm.confidence_score,
        bwm.is_human_verified
    FROM bim_to_work_mapping bwm
    JOIN bim_element e ON bwm.element_id = e.element_id
    JOIN activity a ON bwm.activity_id = a.activity_id
    WHERE bwm.confidence_score BETWEEN %s AND %s
        AND bwm.is_human_verified IS NULL
    ORDER BY bwm.confidence_score ASC  -- Review lowest confidence first
    LIMIT 100
    """
    
    uncertain_mappings = execute_query(query, min_confidence, max_confidence)
    
    # Present to QS/Planner for review
    # Their decisions become new training data
    # Model gets smarter with each review
    
    return uncertain_mappings
```

---

## 💰 BIM_TO_COST_MAPPING

### Purpose
Links BIM elements to cost items. Enables automated quantity takeoff and cost estimation.

### Methodology
- Explicit quantity mapping: Which element quantity drives which cost?
- `quantity_source_name`: e.g., "NetVolume" for concrete, "NetSideArea" for formwork
- Tracks mapping method for quality control

### Example
```sql
-- Wall element drives multiple cost items
-- 1. Concrete cost (by volume)
INSERT INTO bim_to_cost_mapping (
    element_id, cost_item_id,
    quantity_source_name, quantity_mapped,
    unit_cost_at_mapping, total_cost,
    mapping_method, confidence_score, is_verified
)
VALUES (
    wall_uuid, concrete_cost_item,
    'NetVolume', 12.45,  -- m³
    185.00, 2303.25,  -- 12.45 × £185
    'AUTO_QUANTITY_TAKEOFF', 0.98, TRUE
);

-- 2. Formwork cost (by surface area)
INSERT INTO bim_to_cost_mapping (
    element_id, cost_item_id,
    quantity_source_name, quantity_mapped,
    unit_cost_at_mapping, total_cost,
    mapping_method, confidence_score
)
VALUES (
    wall_uuid, formwork_cost_item,
    'NetSideArea', 45.20,  -- m²
    28.50, 1288.20,  -- 45.20 × £28.50
    'AUTO_QUANTITY_TAKEOFF', 0.98
);
```

### How It Works
```
Automated Cost Estimation Pipeline:

1. BIM ELEMENT CREATED:
   Wall: volume=12.45 m³, area=45.2 m²

2. UNICLASS MATCHING:
   Element uniclass_pr = 'Pr_20_85_16_45' (Concrete wall)
   Find cost_items with same uniclass_pr
   
3. QUANTITY MAPPING:
   Cost Item A (Concrete):
   - Needs: Volume
   - Element has: NetVolume = 12.45 m³
   - Map: quantity_mapped = 12.45
   
   Cost Item B (Formwork):
   - Needs: Area
   - Element has: NetSideArea = 45.2 m²
   - Map: quantity_mapped = 45.2

4. COST CALCULATION:
   total_cost = quantity_mapped × unit_cost_at_mapping
   
5. VERIFICATION:
   Estimator reviews and approves
   is_verified = TRUE

6. TRAINING:
   Verified mappings train ML for next project
```

### ML Contribution
**Quantity Drivers Learning:**

```python
# Learn which quantity types drive which cost items
def learn_quantity_drivers():
    query = """
    SELECT 
        ci.uniclass_pr,
        ci.item_name,
        ci.unit as cost_unit,
        bcm.quantity_source_name,
        
        -- How often is this quantity used for this cost?
        COUNT(*) as mapping_frequency,
        
        -- Average quantity and cost
        AVG(bcm.quantity_mapped) as avg_quantity,
        AVG(bcm.total_cost) as avg_cost,
        
        -- Correlation: Does quantity predict cost accurately?
        CORR(bcm.quantity_mapped, bcm.total_cost) as correlation
        
    FROM bim_to_cost_mapping bcm
    JOIN cost_item ci ON bcm.cost_item_id = ci.cost_item_id
    WHERE bcm.is_verified = TRUE
    GROUP BY ci.uniclass_pr, ci.item_name, ci.unit, bcm.quantity_source_name
    HAVING COUNT(*) > 10
    ORDER BY mapping_frequency DESC
    """
    
    drivers = execute_query(query)
    
    # ML learns rules:
    # "Concrete costs (unit='m³') driven by NetVolume (correlation=0.98)"
    # "Formwork costs (unit='m²') driven by NetSideArea (correlation=0.95)"
    # "Paint costs (unit='m²') driven by TotalSurfaceArea (correlation=0.87)"
    
    # Apply to new elements:
    # New wall → Detect NetVolume → Auto-map to concrete cost
    #         → Detect NetSideArea → Auto-map to formwork cost
    
    return drivers
```

**Cost Estimation Accuracy:**
```sql
-- Measure prediction accuracy
SELECT 
    ci.item_name,
    
    -- Predicted (from BIM quantities)
    SUM(bcm.total_cost) as predicted_cost,
    
    -- Actual (from invoices)
    SUM(ci.actual_cost) as actual_cost,
    
    -- Variance
    SUM(ci.actual_cost) - SUM(bcm.total_cost) as variance,
    100.0 * (SUM(ci.actual_cost) - SUM(bcm.total_cost)) / 
        NULLIF(SUM(bcm.total_cost), 0) as variance_pct
    
FROM bim_to_cost_mapping bcm
JOIN cost_item ci ON bcm.cost_item_id = ci.cost_item_id
WHERE ci.actual_cost > 0
    AND bcm.is_verified = TRUE
GROUP BY ci.item_name
ORDER BY ABS(variance_pct) DESC;

-- Results:
-- Concrete: -2% (slight underestimate due to waste)
-- Formwork: +5% (overestimate, reusable forms)
-- Electrical: +12% (design changes during construction)

-- ML adjusts future estimates based on patterns
```

---

# 8. ML ANALYTICS LAYER {#ml-analytics}

## 🧠 ML_FEATURE_STORE

### Purpose
Central registry of all ML features used across models. Ensures consistency and reusability.

### Methodology
- Each feature has metadata: name, type, calculation logic
- Features are versioned and documented
- Enables feature discovery and governance

### Example
```sql
INSERT INTO ml_feature_store (
    feature_name, feature_category, feature_type,
    feature_definition, calculation_logic
)
VALUES 
('element_volume_m3', 'Spatial', 'Numeric',
 'Total net volume of BIM element in cubic meters',
 'SELECT normalized_value FROM bim_quantity WHERE quantity_name=''NetVolume'' AND normalized_unit=''m3'''),

('activity_delay_days', 'Temporal', 'Numeric',
 'Number of days activity finished after baseline end date',
 'SELECT EXTRACT(DAY FROM (actual_end_date - baseline_end_date)) FROM activity'),

('element_complexity_score', 'Derived', 'Numeric',
 'Ratio of surface area to volume, indicating geometric complexity',
 'SELECT (surface_area / NULLIF(volume, 0)) FROM bim_quantity_aggregates');
```

### How It Works
```
Feature Engineering Workflow:

1. FEATURE CREATION:
   Data scientist defines new feature
   Documents calculation logic
   Registers in feature store

2. FEATURE COMPUTATION:
   Run calculation_logic on historical data
   Store results in feature-specific tables
   (ml_spatial_features, ml_temporal_features, etc.)

3. MODEL TRAINING:
   Model specifies required features by name
   System retrieves from feature store
   Ensures all models use same definitions

4. FEATURE VERSIONING:
   calculation_logic updated → new version
   Old models use old version
   New models use new version
   No breaking changes
```

### ML Contribution
**Feature Reusability:**

```python
# Instead of recalculating features per model, use feature store
def get_features_for_model(model_name):
    # Model specifies which features it needs
    required_features = {
        'duration_prediction_model': [
            'element_volume_m3',
            'element_complexity_score',
            'floor_level',
            'zone_congestion_index',
            'historical_avg_duration'
        ],
        'cost_prediction_model': [
            'element_volume_m3',
            'uniclass_pr_encoded',
            'location_cost_index',
            'supplier_distance_km'
        ]
    }
    
    features = required_features.get(model_name)
    
    # Retrieve from feature store
    feature_data = {}
    for feature_name in features:
        logic = get_feature_logic(feature_name)
        values = execute_feature_calculation(logic)
        feature_data[feature_name] = values
    
    return pd.DataFrame(feature_data)
```

---

## 📊 ML_PREDICTION_OUTPUT

### Purpose
Stores all ML predictions made by the system. Enables accuracy tracking and model comparison.

### Methodology
- Every prediction logged with timestamp
- Stores both prediction and actual outcome (when known)
- `confidence_score`: Model's certainty
- `feature_values`: JSONB snapshot of input features

### Example
```sql
-- Duration prediction for wall construction
INSERT INTO ml_prediction_output (
    model_id, entity_id, entity_type,
    prediction_type, predicted_value, confidence_score,
    feature_values
)
VALUES (
    duration_model_v3,
    wall_uuid,
    'bim_element',
    'activity_duration_days',
    8.5,  -- Predicted: 8.5 days
    0.87,  -- 87% confidence
    '{"volume_m3": 12.45, "area_m2": 45.2, "floor_level": 3, "trade": "Bricklaying"}'::jsonb
);

-- Update with actual outcome after completion
UPDATE ml_prediction_output
SET actual_value = 9.0  -- Actual: 9 days (5.9% error)
WHERE prediction_id = pred_uuid;
```

### How It Works
```
Prediction Lifecycle:

1. PLANNING PHASE:
   - New element added to project
   - ML predicts duration: 8.5 days
   - Prediction logged to ml_prediction_output

2. EXECUTION PHASE:
   - Work completed
   - Actual duration: 9.0 days

3. FEEDBACK PHASE:
   - Update ml_prediction_output.actual_value = 9.0
   - Calculate error: |9.0 - 8.5| / 9.0 = 5.9%

4. MODEL IMPROVEMENT:
   - Analyze errors across all predictions
   - Identify patterns in mispredictions
   - Retrain model with corrections
```

### ML Contribution
**Model Performance Monitoring:**

```python
def evaluate_model_performance(model_id):
    """
    Calculate accuracy metrics for a deployed model.
    """
    query = """
    SELECT 
        prediction_type,
        predicted_value,
        actual_value,
        confidence_score,
        feature_values,
        
        -- Error metrics
        ABS(predicted_value - actual_value) as absolute_error,
        100.0 * ABS(predicted_value - actual_value) / 
            NULLIF(actual_value, 0) as percentage_error
        
    FROM ml_prediction_output
    WHERE model_id = %s
        AND actual_value IS NOT NULL  -- Only completed activities
    """
    
    predictions = pd.read_sql(query, connection, params=[model_id])
    
    metrics = {
        'mae': predictions['absolute_error'].mean(),
        'mape': predictions['percentage_error'].mean(),
        'rmse': np.sqrt((predictions['absolute_error'] ** 2).mean()),
        'r2_score': calculate_r2(predictions['predicted_value'], 
                                  predictions['actual_value']),
        
        # By confidence band
        'high_conf_accuracy': predictions[
            predictions['confidence_score'] > 0.8
        ]['percentage_error'].mean(),
        
        'low_conf_accuracy': predictions[
            predictions['confidence_score'] < 0.5
        ]['percentage_error'].mean()
    }
    
    # Results:
    # Overall MAPE: 8.2%
    # High confidence predictions: 5.1% error (good!)
    # Low confidence predictions: 15.7% error (need review)
    
    return metrics
```

**Error Pattern Analysis:**
```sql
-- Find where model consistently fails
SELECT 
    (feature_values->>'ifc_type') as element_type,
    (feature_values->>'trade') as trade,
    COUNT(*) as prediction_count,
    
    -- Accuracy
    AVG(ABS(predicted_value - actual_value)) as avg_error,
    AVG(100.0 * ABS(predicted_value - actual_value) / 
        NULLIF(actual_value, 0)) as avg_pct_error,
    
    -- Bias (over vs under prediction)
    AVG(predicted_value - actual_value) as avg_bias
    
FROM ml_prediction_output
WHERE actual_value IS NOT NULL
GROUP BY 
    (feature_values->>'ifc_type'),
    (feature_values->>'trade')
HAVING COUNT(*) > 20
ORDER BY avg_pct_error DESC;

-- Results:
-- IfcCurtainWall / Glazing: 22% error (complex, variable)
-- IfcSlab / Concrete: 4% error (predictable)
-- IfcDoor / Joinery: 18% error (many design changes)

-- Action: Add more features for curtain walls, improve IfcDoor model
```

---

# 10. CROSS-DOMAIN INTEGRATION EXAMPLES {#integration-examples}

## 🔄 Complete Workflow: BIM → Work → Cost

### Example: New Wall Element Added to Project

```python
def process_new_wall_element(wall_element):
    """
    Complete integration workflow when new BIM element is added.
    Demonstrates how all tables work together.
    """
    
    # ==========================================
    # 1. BIM DOMAIN - Element Import
    # ==========================================
    wall_id = create_bim_element({
        'global_id': '2O2Fr$t4X7Zf8NOew3FLOH',
        'ifc_type': 'IfcWall',
        'element_name': 'External Wall - Grid A1-A5',
        'uniclass_pr': 'Pr_20_85_16_45',
        'uniclass_ss': 'Ss_25_10_20',
        'zone_id': zone_a101_uuid
    })
    
    # Extract quantities
    create_bim_quantities(wall_id, {
        'NetVolume': 12.45,  # m³
        'NetSideArea': 45.2,  # m²
        'Length': 15.0,  # m
        'Height': 3.5  # m
    })
    
    # Store geometry
    create_bim_geometry(wall_id, {
        'centroid_x': 10.5,
        'centroid_y': 25.3,
        'centroid_z': 1.75,  # Mid-height
        'bounding_box': {...}
    })
    
    # ==========================================
    # 2. ML PREDICTION - Work & Cost Estimation
    # ==========================================
    
    # Predict required activities
    activity_predictions = ml_model.predict_activities(wall_id)
    # Returns: [
    #   {'activity': 'Brickwork', 'confidence': 0.92, 'duration': 8.5 days},
    #   {'activity': 'Formwork', 'confidence': 0.85, 'duration': 3.2 days}
    # ]
    
    # Predict costs
    cost_predictions = ml_model.predict_costs(wall_id)
    # Returns: [
    #   {'item': 'Concrete C40', 'quantity': 12.45 m³, 'cost': £2,303},
    #   {'item': 'Formwork', 'quantity': 45.2 m², 'cost': £1,288}
    # ]
    
    # ==========================================
    # 3. WORK DOMAIN - Create Activities
    # ==========================================
    
    for pred in activity_predictions:
        activity_id = create_activity({
            'wbs_id': find_wbs_by_trade(pred['activity']),
            'target_element_id': wall_id,
            'activity_code': f"ACT_WALL_{wall_id}_{pred['activity']}",
            'activity_name': f"{pred['activity']} - Wall Grid A1-A5",
            'trade': pred['activity'],
            'baseline_start_date': calculate_start_date(),
            'baseline_end_date': calculate_end_date(pred['duration'])
        })
        
        # Create BIM-to-Work mapping
        create_mapping('bim_to_work_mapping', {
            'element_id': wall_id,
            'activity_id': activity_id,
            'confidence_score': pred['confidence'],
            'mapping_source': 'ML_ENGINE_V3',
            'is_human_verified': False  # Needs review
        })
        
        # Log prediction for later accuracy check
        log_prediction({
            'model_id': activity_model_v3,
            'entity_id': wall_id,
            'predicted_value': pred['duration'],
            'confidence_score': pred['confidence']
        })
    
    # ==========================================
    # 4. COST DOMAIN - Create Cost Items
    # ==========================================
    
    for pred in cost_predictions:
        cost_item_id = create_cost_item({
            'cbs_id': find_cbs_by_category('Superstructure'),
            'item_code': f"COST_WALL_{wall_id}_{pred['item']}",
            'item_name': f"{pred['item']} - Wall Grid A1-A5",
            'unit': pred['unit'],
            'quantity': pred['quantity'],
            'unit_cost': pred['unit_cost'],
            'budgeted_cost': pred['cost']
        })
        
        # Create BIM-to-Cost mapping
        create_mapping('bim_to_cost_mapping', {
            'element_id': wall_id,
            'cost_item_id': cost_item_id,
            'quantity_source_name': pred['quantity_type'],  # 'NetVolume'
            'quantity_mapped': pred['quantity'],
            'unit_cost_at_mapping': pred['unit_cost'],
            'total_cost': pred['cost'],
            'mapping_method': 'ML_PREDICTION',
            'is_verified': False
        })
    
    # ==========================================
    # 5. INTEGRATION - Link Work to Cost
    # ==========================================
    
    # Allocate costs to activities
    for activity_id, cost_item_id in match_activities_to_costs():
        create_mapping('work_to_cost_mapping', {
            'activity_id': activity_id,
            'cost_item_id': cost_item_id,
            'allocation_percentage': calculate_allocation(),
            'allocated_cost': calculate_cost_share()
        })
    
    # ==========================================
    # 6. DEPENDENCIES - Auto-Generate Schedule Logic
    # ==========================================
    
    # Wall depends on foundation being complete
    foundation_activity = find_structural_support_activity(wall_id)
    if foundation_activity:
        create_activity_dependency({
            'predecessor_id': foundation_activity,
            'successor_id': wall_activity_id,
            'dependency_type': 'FS',
            'lag_days': 7  # Cure time
        })
    
    # Windows depend on wall being complete
    window_activities = find_contained_element_activities(wall_id)
    for window_activity in window_activities:
        create_activity_dependency({
            'predecessor_id': wall_activity_id,
            'successor_id': window_activity,
            'dependency_type': 'FS',
            'lag_days': 2
        })
    
    # ==========================================
    # 7. VALIDATION - Check Data Quality
    # ==========================================
    
    validation_results = run_validation_rules(wall_id)
    
    if validation_results['issues']:
        for issue in validation_results['issues']:
            log_data_quality_issue({
                'entity_type': 'bim_element',
                'entity_id': wall_id,
                'issue_type': issue['type'],
                'severity': issue['severity'],
                'issue_description': issue['description']
            })
    
    # ==========================================
    # 8. OUTPUT - Summary Report
    # ==========================================
    
    return {
        'element_id': wall_id,
        'activities_created': len(activity_predictions),
        'cost_items_created': len(cost_predictions),
        'total_estimated_duration': sum(p['duration'] for p in activity_predictions),
        'total_estimated_cost': sum(p['cost'] for p in cost_predictions),
        'validation_status': validation_results['status'],
        'requires_human_review': any(
            p['confidence'] < 0.75 for p in activity_predictions + cost_predictions
        )
    }
```

---

# 11. ML TRAINING WORKFLOWS {#ml-workflows}

## 🎓 Complete Training Example: Duration Prediction Model

```python
"""
End-to-end ML training workflow using the construction database.
Demonstrates how historical data flows into production predictions.
"""

# ==========================================
# STEP 1: Extract Training Data
# ==========================================

def extract_training_dataset():
    """
    Query across all domain tables to build comprehensive training set.
    """
    
    query = """
    WITH element_features AS (
        SELECT 
            e.element_id,
            -- Element characteristics
            e.ifc_type,
            e.uniclass_pr,
            e.uniclass_ss,
            e.uniclass_ef,
            
            -- Quantities (normalized)
            MAX(CASE WHEN q.quantity_name = 'NetVolume' THEN q.normalized_value END) as volume_m3,
            MAX(CASE WHEN q.quantity_name = 'NetSideArea' THEN q.normalized_value END) as area_m2,
            MAX(CASE WHEN q.quantity_name = 'Height' THEN q.normalized_value END) as height_m,
            
            -- Properties (typed)
            MAX(CASE WHEN p.property_name = 'LoadBearing' THEN p.value_bool END) as is_load_bearing,
            MAX(CASE WHEN p.property_name = 'FireRating' THEN p.property_value_raw END) as fire_rating,
            
            -- Spatial context
            z.zone_type,
            f.floor_number,
            b.building_category,
            
            -- Geometric complexity
            g.centroid_z as placement_height,
            (SELECT COUNT(*) 
             FROM bim_physical_adjacency pa 
             WHERE pa.element_a_id = e.element_id OR pa.element_b_id = e.element_id
            ) as adjacent_elements_count,
            
            -- Structural importance
            (SELECT COUNT(*) 
             FROM bim_structural_dependency sd 
             WHERE sd.supporting_element_id = e.element_id
            ) as supports_count
            
        FROM bim_element e
        LEFT JOIN bim_quantity q ON e.element_id = q.element_id
        LEFT JOIN bim_properties p ON e.element_id = p.element_id
        LEFT JOIN bim_geometry g ON e.element_id = g.element_id
        LEFT JOIN zone z ON e.zone_id = z.zone_id
        LEFT JOIN floor f ON z.floor_id = f.floor_id
        LEFT JOIN building b ON f.building_id = b.building_id
        WHERE e.is_deleted = FALSE
        GROUP BY e.element_id, z.zone_type, f.floor_number, b.building_category, g.centroid_z
    ),
    
    activity_outcomes AS (
        SELECT 
            bwm.element_id,
            a.activity_id,
            
            -- Activity characteristics
            a.trade,
            a.uniclass_ac,
            
            -- Schedule outcomes (TARGETS)
            EXTRACT(DAY FROM (a.actual_end_date - a.actual_start_date)) as actual_duration_days,
            EXTRACT(DAY FROM (a.baseline_end_date - a.baseline_start_date)) as planned_duration_days,
            
            -- Temporal context
            EXTRACT(MONTH FROM a.actual_start_date) as start_month,
            EXTRACT(YEAR FROM a.actual_start_date) as start_year,
            
            -- Resource consumption
            (SELECT SUM(ra.actual_quantity) 
             FROM resource_assignment ra 
             WHERE ra.activity_id = a.activity_id 
               AND ra.resource_type = 'labor'
            ) as labor_hours,
            
            -- Schedule performance
            CASE 
                WHEN a.actual_end_date <= a.baseline_end_date THEN 'ON_TIME'
                WHEN a.actual_end_date <= a.baseline_end_date + INTERVAL '3 days' THEN 'MINOR_DELAY'
                ELSE 'MAJOR_DELAY'
            END as schedule_performance
            
        FROM bim_to_work_mapping bwm
        JOIN activity a ON bwm.activity_id = a.activity_id
        WHERE a.status = 'COMPLETED'
            AND a.actual_start_date IS NOT NULL
            AND a.actual_end_date IS NOT NULL
            AND bwm.is_human_verified = TRUE  -- Quality control
    )
    
    SELECT 
        ef.*,
        ao.trade,
        ao.uniclass_ac,
        ao.start_month,
        ao.start_year,
        ao.labor_hours,
        ao.schedule_performance,
        
        -- TARGET VARIABLE
        ao.actual_duration_days
        
    FROM element_features ef
    JOIN activity_outcomes ao ON ef.element_id = ao.element_id
    WHERE ao.actual_duration_days IS NOT NULL
        AND ao.actual_duration_days > 0
        AND ao.actual_duration_days < 365  -- Sanity check
    """
    
    df = pd.read_sql(query, database_connection)
    
    print(f"Training dataset: {len(df)} samples")
    print(f"Features: {df.shape[1]-1}")
    print(f"Target: actual_duration_days")
    
    return df

# ==========================================
# STEP 2: Feature Engineering
# ==========================================

def engineer_features(df):
    """
    Transform raw data into ML-ready features.
    """
    
    # Encode categorical variables
    df['ifc_type_encoded'] = LabelEncoder().fit_transform(df['ifc_type'])
    df['trade_encoded'] = LabelEncoder().fit_transform(df['trade'])
    df['zone_type_encoded'] = LabelEncoder().fit_transform(df['zone_type'].fillna('UNKNOWN'))
    
    # Derived features
    df['volume_per_height'] = df['volume_m3'] / df['height_m'].replace(0, 1)
    df['complexity_score'] = df['area_m2'] / df['volume_m3'].replace(0, 1)
    df['is_high_rise'] = (df['floor_number'] > 5).astype(int)
    df['is_winter'] = df['start_month'].isin([12, 1, 2]).astype(int)
    
    # Interaction features
    df['load_bearing_x_supports'] = df['is_load_bearing'].fillna(0) * df['supports_count']
    
    # Log transforms for skewed data
    df['log_volume'] = np.log1p(df['volume_m3'])
    df['log_area'] = np.log1p(df['area_m2'])
    
    return df

# ==========================================
# STEP 3: Train Model
# ==========================================

def train_duration_model(df):
    """
    Train gradient boosting model to predict duration.
    """
    
    # Feature columns
    feature_cols = [
        'ifc_type_encoded', 'trade_encoded', 'zone_type_encoded',
        'volume_m3', 'area_m2', 'height_m',
        'floor_number', 'placement_height',
        'adjacent_elements_count', 'supports_count',
        'is_load_bearing', 'is_high_rise', 'is_winter',
        'complexity_score', 'volume_per_height',
        'log_volume', 'log_area'
    ]
    
    X = df[feature_cols].fillna(0)
    y = df['actual_duration_days']
    
    # Train/test split
    X_train, X_test, y_train, y_test = train_test_split(
        X, y, test_size=0.2, random_state=42
    )
    
    # Model training
    model = GradientBoostingRegressor(
        n_estimators=200,
        max_depth=5,
        learning_rate=0.1,
        random_state=42
    )
    
    model.fit(X_train, y_train)
    
    # Evaluation
    y_pred = model.predict(X_test)
    
    metrics = {
        'mae': mean_absolute_error(y_test, y_pred),
        'rmse': np.sqrt(mean_squared_error(y_test, y_pred)),
        'mape': np.mean(np.abs((y_test - y_pred) / y_test)) * 100,
        'r2': r2_score(y_test, y_pred)
    }
    
    print(f"Model Performance:")
    print(f"  MAE:  {metrics['mae']:.2f} days")
    print(f"  RMSE: {metrics['rmse']:.2f} days")
    print(f"  MAPE: {metrics['mape']:.2f}%")
    print(f"  R²:   {metrics['r2']:.3f}")
    
    # Feature importance
    importance_df = pd.DataFrame({
        'feature': feature_cols,
        'importance': model.feature_importances_
    }).sort_values('importance', ascending=False)
    
    print("\nTop 10 Important Features:")
    print(importance_df.head(10))
    
    # Save model
    model_metadata = {
        'model_name': 'duration_prediction_v4',
        'model_type': 'GradientBoosting',
        'performance_metrics': metrics,
        'training_date': datetime.now().isoformat(),
        'training_samples': len(X_train),
        'feature_list': feature_cols
    }
    
    save_model_to_registry(model, model_metadata)
    
    return model, metrics

# ==========================================
# STEP 4: Deploy & Use Model
# ==========================================

def predict_new_element_duration(element_id, model):
    """
    Use trained model to predict duration for new element.
    """
    
    # Extract features for new element
    features = extract_features_for_element(element_id)
    
    # Make prediction
    predicted_duration = model.predict([features])[0]
    
    # Calculate confidence based on similar historical elements
    similar_elements = find_similar_elements(element_id, n=20)
    std_dev = np.std([e.actual_duration for e in similar_elements])
    
    confidence = 1 / (1 + std_dev)  # Lower variance = higher confidence
    
    # Log prediction
    save_prediction({
        'model_id': get_model_id('duration_prediction_v4'),
        'entity_id': element_id,
        'entity_type': 'bim_element',
        'prediction_type': 'activity_duration_days',
        'predicted_value': predicted_duration,
        'confidence_score': confidence,
        'feature_values': json.dumps(features)
    })
    
    return {
        'predicted_duration_days': round(predicted_duration, 1),
        'confidence': round(confidence, 2),
        'confidence_interval': [
            round(predicted_duration - 2*std_dev, 1),
            round(predicted_duration + 2*std_dev, 1)
        ],
        'similar_elements_used': len(similar_elements)
    }

# ==========================================
# STEP 5: Continuous Learning
# ==========================================

def update_model_with_new_data():
    """
    Retrain model periodically as new actuals come in.
    """
    
    # Get predictions that now have actual values
    new_training_data = get_predictions_with_actuals(
        model_name='duration_prediction_v4',
        since_last_training=True
    )
    
    if len(new_training_data) < 50:
        print("Not enough new data for retraining")
        return
    
    # Combine with historical data
    historical_data = extract_training_dataset()
    combined_data = pd.concat([historical_data, new_training_data])
    
    # Retrain
    new_model, new_metrics = train_duration_model(combined_data)
    
    # Compare to previous model
    old_metrics = get_model_metrics('duration_prediction_v4')
    
    if new_metrics['mape'] < old_metrics['mape']:
        print(f"New model is better! MAPE improved from {old_metrics['mape']:.2f}% to {new_metrics['mape']:.2f}%")
        deploy_model(new_model, version='v5')
    else:
        print(f"New model not better. Keeping v4.")

# ==========================================
# Execute Full Pipeline
# ==========================================

if __name__ == "__main__":
    # Extract data
    df = extract_training_dataset()
    
    # Engineer features
    df = engineer_features(df)
    
    # Train model
    model, metrics = train_duration_model(df)
    
    # Use model
    prediction = predict_new_element_duration(
        element_id='sample_wall_uuid',
        model=model
    )
    
    print(f"\nPrediction for new wall: {prediction}")
```

---

## 🎯 KEY INSIGHTS: How Tables Work Together

### Data Flow Summary

```
BIM DOMAIN (Design)
    ↓
ML PREDICTION (Intelligence)
    ↓
WORK DOMAIN (Schedule)
    ↓
COST DOMAIN (Budget)
    ↓
INTEGRATION (Feedback)
    ↓
ML TRAINING (Learning)
    ↓
IMPROVED PREDICTIONS
```

### Critical Integration Points

1. **UniClass Codes**: Universal language linking BIM, Work, and Cost
2. **Quantities**: BIM quantities drive work durations and cost estimates
3. **Spatial Hierarchy**: Enables phasing, sequencing, and resource allocation
4. **Verification Flags**: `is_human_verified` creates training labels
5. **Actual Values**: Real outcomes train future predictions

### Business Value Chain

```
Better BIM Data 
  → More Accurate Quantities
    → Better Cost Estimates
      → More Realistic Schedules
        → Fewer Delays
          → Higher Profit Margins
            → Competitive Advantage
```

---

**END OF DOCUMENTATION**

Total Tables Documented: 40+
Total Integration Points: 15+
ML Models Supported: 10+
