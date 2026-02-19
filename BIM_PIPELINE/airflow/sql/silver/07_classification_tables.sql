-- ===============================================
-- SILVER - CLASSIFICATION TABLE
-- CLASSIFICAITON LOGGING AND HUMAN REVIEW QUEUE 
-- ===============================================

-- ======================= CLASSIFICATION LOG (AUDIT TRIAL) ==========================

CREATE TABLE IF NOT EXISTS classification_log (
    log_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL REFERENCES bim_element(element_id) ON DELETE CASCADE,

    --CLASSIFICATION RESULTS
    uniclass_ef VARCHAR(20) CHECK (uniclass_ef ~* '^EF(_[0-9]{2}){1,4}$'),
    uniclass_ss VARCHAR(20) CHECK (uniclass_SS ~* '^SS(_[0-9]{2}){1,4}$'),
    uniclass_pr VARCHAR(20) CHECK (uniclass_SS ~* '^PR(_[0-9]{2}){1,4}$'),

    -- metadata
    confidence_score NUMERIC(5,4) CHECK (confidence_score BETWEEN 0 AND 1),
    classification_method VARCHAR(50) CHECK (classification_method IN ('hybrid_rag', 'human_verified','ml_model','agentic _ai')),
    reasoning TEXT,
    model_used VARCHAR(100), -- 'llama3-8b-8192'

    --TIMESTAMP
    classified_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,

    -- ADDITIONAL CONTEXT
    validation_errors JSONB, --Any code validation errors
    similar_elements_count INTEGER DEFAULT 0,

    INDEX idx_clog_element (element_id),
    INDEX idx_clog_method(classification_method),
    INDEX idx_clog_date(classified_at)
);

COMMENT ON TABLE classification_log IS 'Audit trail of all element classifications';
COMMENT ON COLUMN classification_log.classification_method IS 'Method used: hybrid_rag, human_verified, ml_model';
COMMENT ON COLUMN classification_log.reasoning IS 'Step-by-step explanation from my poor Groq - no budget man - i am broke';

-- ========================== HUMAN REVIEW QUEUE ===============================
CREATE TABLE IF NOT EXISTS classification_review_queue (
    queue_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    element_id UUID NOT NULL UNIQUE REFERENCES bim_element(element_id) ON DELETE CASCADE,

    -- Proposed classification (from AI)
    proposed_uniclass_ef VARCHAR(20) CHECK (uniclass_ef ~* '^EF(_[0-9]{2}){1,4}$'),
    proposed_uniclass_ss VARCHAR(20) CHECK (uniclass_SS ~* '^SS(_[0-9]{2}){1,4}$'),
    proposed_uniclass_pr VARCHAR(20) CHECK (uniclass_SS ~* '^PR(_[0-9]{2}){1,4}$'),

    -- AI metadata
    confidence_score NUMERIC(5,4),
    reasoning TEXT,
    uncertainties JSONB,  -- ARRAY OF UNCERTAINTY DESCRIPTIONS
    alternative_codes JSONB,     -- ARRAY OF TABLE, CODE, REASON

    -- REVIEW METADATA
    review_reason TEXT, -- Why flagged for review
    priority VARCHAR(20) DEFAULT 'NORMAL' CHECK (priority IN ('HIGH', 'NORMAL', 'LOW')), -- HIGH, NORMAL, LOW
    status VARCHAR(20) DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'IN_REVIEW', 'APPROVED', 'REJECTED')),

    -- HUMAN REVIEW RESULTS
    reviewed_uniclass_ef VARCHAR(20) CHECK (uniclass_ef ~* '^EF(_[0-9]{2}){1,4}$'),
    reviewed_uniclass_ss VARCHAR(20) CHECK (uniclass_SS ~* '^SS(_[0-9]{2}){1,4}$'),
    reviewed_uniclass_pr VARCHAR(20) CHECK (uniclass_SS ~* '^PR(_[0-9]{2}){1,4}$'),
    assigned_to VARCHAR(100), -- Person who verified

    -- TIMESTAMP
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,

    INDEX idx_review_status (status),
    INDEX idx_review_priority (priority, created_at),
    INDEX idx_review_assigned (assigned_to, status),
    INDEX idx_review_element (element_id)
);

COMMENT ON TABLE classification_review_queue IS 'Human-in-the-loop review queue for uncertain classifications';
COMMENT ON COLUMN classification_review_queue.uncertainties IS 'JSON array of aspects AI was uncertain about';
COMMENT ON COLUMN classification_review_queue.alternative_codes IS 'JSON array of alternative codes considered by AI';

-- =============================== CLASSIFICATION METRICS (DAILY ROLL UP ) =====================================
CREATE TABLE IF NOT EXISTS classification_metrics (
    metric_id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    metric_date             DATE NOT NULL UNIQUE,
    
    -- Coverage metrics
    total_elements          INTEGER DEFAULT 0,
    classified_ef           INTEGER DEFAULT 0,
    classified_ss           INTEGER DEFAULT 0,
    classified_pr           INTEGER DEFAULT 0,
    
    -- Quality metrics
    avg_confidence          NUMERIC(5,4),
    high_confidence_count   INTEGER DEFAULT 0,  -- >= 0.85
    medium_confidence_count INTEGER DEFAULT 0,  -- 0.60-0.85
    low_confidence_count    INTEGER DEFAULT 0,  -- < 0.60
    
    -- Human review metrics
    pending_review          INTEGER DEFAULT 0,
    approved_today          INTEGER DEFAULT 0,
    rejected_today          INTEGER DEFAULT 0,
    
    -- Classification method breakdown
    hybrid_rag_count        INTEGER DEFAULT 0,
    human_verified_count    INTEGER DEFAULT 0,
    ml_model_count          INTEGER DEFAULT 0,
    
    -- Timestamps
    created_at              TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at              TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    
    INDEX idx_metrics_date (metric_date)
);

COMMENT ON TABLE classification_metrics IS 'Daily rollup of classification statistics';

-- ============================================================
-- Views for Human Reviewers
-- ============================================================

-- Priority review queue
CREATE OR REPLACE VIEW vw_priority_review_queue AS
SELECT 
    q.queue_id,
    q.element_id,
    e.element_name,
    e.ifc_type,
    p.project_code,
    p.project_name,
    q.proposed_uniclass_ef,
    q.proposed_uniclass_ss,
    q.proposed_uniclass_pr,
    q.confidence_score,
    q.review_reason,
    q.priority,
    q.status,
    q.assigned_to,
    q.created_at,
    EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - q.created_at))/3600 AS hours_in_queue
FROM classification_review_queue q
JOIN bim_element e ON q.element_id = e.element_id
JOIN projects_active p ON e.project_id = p.project_id
WHERE q.status IN ('PENDING', 'IN_REVIEW')
ORDER BY 
    CASE q.priority
        WHEN 'HIGH' THEN 1
        WHEN 'NORMAL' THEN 2
        WHEN 'LOW' THEN 3
    END,
    q.created_at;

COMMENT ON VIEW vw_priority_review_queue IS 'Prioritized queue for human reviewers';

-- Classification coverage by project
CREATE OR REPLACE VIEW vw_classification_coverage AS
SELECT 
    p.project_id,
    p.project_code,
    p.project_name,
    COUNT(e.element_id) AS total_elements,
    COUNT(e.uniclass_ef) AS has_ef,
    COUNT(e.uniclass_ss) AS has_ss,
    COUNT(e.uniclass_pr) AS has_pr,
    ROUND(COUNT(e.uniclass_ef)::NUMERIC / NULLIF(COUNT(e.element_id), 0) * 100, 1) AS ef_coverage_pct,
    ROUND(COUNT(e.uniclass_ss)::NUMERIC / NULLIF(COUNT(e.element_id), 0) * 100, 1) AS ss_coverage_pct,
    ROUND(COUNT(e.uniclass_pr)::NUMERIC / NULLIF(COUNT(e.element_id), 0) * 100, 1) AS pr_coverage_pct,
    AVG(cl.confidence_score) AS avg_confidence
FROM projects_active p
JOIN bim_element e ON p.project_id = e.project_id
LEFT JOIN classification_log cl ON e.element_id = cl.element_id
WHERE e.is_deleted = FALSE
GROUP BY p.project_id, p.project_code, p.project_name
ORDER BY ef_coverage_pct DESC;

COMMENT ON VIEW vw_classification_coverage IS 'Classification coverage metrics by project';

-- Recent classifications for quality monitoring
CREATE OR REPLACE VIEW vw_recent_classifications AS
SELECT 
    cl.log_id,
    cl.element_id,
    e.element_name,
    e.ifc_type,
    cl.uniclass_ef,
    cl.uniclass_ss,
    cl.uniclass_pr,
    cl.confidence_score,
    cl.classification_method,
    cl.classified_at,
    CASE 
        WHEN cl.confidence_score >= 0.85 THEN 'HIGH'
        WHEN cl.confidence_score >= 0.60 THEN 'MEDIUM'
        ELSE 'LOW'
    END AS confidence_tier
FROM classification_log cl
JOIN bim_element e ON cl.element_id = e.element_id
WHERE cl.classified_at > CURRENT_TIMESTAMP - INTERVAL '7 days'
ORDER BY cl.classified_at DESC
LIMIT 100;

COMMENT ON VIEW vw_recent_classifications IS 'Last 100 classifications for quality monitoring';

-- ============================================================
-- Helper Functions
-- ============================================================

-- Function to approve a review
CREATE OR REPLACE FUNCTION approve_classification(
    p_queue_id UUID,
    p_reviewer_email VARCHAR,
    p_use_proposed BOOLEAN DEFAULT TRUE,
    p_custom_ef VARCHAR DEFAULT NULL,
    p_custom_ss VARCHAR DEFAULT NULL,
    p_custom_pr VARCHAR DEFAULT NULL,
    p_notes TEXT DEFAULT NULL
)
RETURNS VOID AS $$
DECLARE
    v_element_id UUID;
    v_final_ef VARCHAR;
    v_final_ss VARCHAR;
    v_final_pr VARCHAR;
BEGIN
    -- Get element_id and determine final codes
    SELECT 
        element_id,
        CASE WHEN p_use_proposed THEN proposed_uniclass_ef ELSE p_custom_ef END,
        CASE WHEN p_use_proposed THEN proposed_uniclass_ss ELSE p_custom_ss END,
        CASE WHEN p_use_proposed THEN proposed_uniclass_pr ELSE p_custom_pr END
    INTO v_element_id, v_final_ef, v_final_ss, v_final_pr
    FROM classification_review_queue
    WHERE queue_id = p_queue_id;
    
    -- Update element with final classification
    UPDATE bim_element
    SET 
        uniclass_ef = v_final_ef,
        uniclass_ss = v_final_ss,
        uniclass_pr = v_final_pr,
        updated_at = CURRENT_TIMESTAMP
    WHERE element_id = v_element_id;
    
    -- Update review queue
    UPDATE classification_review_queue
    SET 
        status = 'APPROVED',
        reviewed_uniclass_ef = v_final_ef,
        reviewed_uniclass_ss = v_final_ss,
        reviewed_uniclass_pr = v_final_pr,
        reviewer_notes = p_notes,
        assigned_to = p_reviewer_email,
        reviewed_at = CURRENT_TIMESTAMP
    WHERE queue_id = p_queue_id;
    
    -- Log human verification
    INSERT INTO classification_log (
        element_id,
        uniclass_ef,
        uniclass_ss,
        uniclass_pr,
        confidence_score,
        classification_method,
        reasoning,
        model_used
    ) VALUES (
        v_element_id,
        v_final_ef,
        v_final_ss,
        v_final_pr,
        1.0,  -- Human verified = 100% confidence
        'human_verified',
        COALESCE(p_notes, 'Reviewed and approved by human'),
        'human_reviewer'
    );
END;
$$ LANGUAGE plpgsql;

COMMENT ON FUNCTION approve_classification IS 'Approve a classification from the review queue';

-- ============================================================
-- Initial Data
-- ============================================================

-- Insert initial metrics row for today
INSERT INTO classification_metrics (metric_date)
VALUES (CURRENT_DATE)
ON CONFLICT (metric_date) DO NOTHING;