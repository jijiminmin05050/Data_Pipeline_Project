# BUILDING INFORMATION MODELLING DATA PIPELINE

This is the demo data pipeline architecture that I designed for Engineering Design Consultancy Company. They manages vast amounts of complex data that bridge between design and physical ( Geospatial and GRound Data, BIM and Digital 
Twin Data, Real-time Performance and Sensor Data, Structural and Numerical Modelling Data, Operational and Productivity Data). Within this repo, I just mainly focus on Building Information Modelling Data which refers to 
digital information that represents the physical and functional characteristics of a built asset. This is an end-to-end automated pipeline for extracting, classifying, and managing BIM (Building Information Modeling) data from 
files and project management systems.Powered by AI classification with Groq API (free tier available) and comprehensive human review workflows.
This pipeline can be expanded for more inclusive purposes by adding more functions and tables for the current pipeline.

## 🚀 Quick Start
Prerequisites

Docker & Docker Compose
4GB RAM minimum
20GB disk space
(Optional) Groq API key (free at console.groq.com)

1. Clone & Setup (5 minutes)
bash# Download the project
git clone https://github.com/Irenieeee/BIM_PIPELINE.git
cd bim-pipeline

* Create environment file
cat > .env << 'EOF'
AIRFLOW_UID=1000
_AIRFLOW_WWW_USER_USERNAME=admin
_AIRFLOW_WWW_USER_PASSWORD=admin123
GROQ_API_KEY=gsk_your_key_here
EOF

* Create directory structure
mkdir -p data/uploads/{active,archived,raw} data/processed logs sql
2. Deploy (10 minutes)
bash# Build and start all services
docker-compose build
docker-compose up -d

* Initialize database
docker-compose exec postgres-bim psql -U bim_user -d bim_database -f /docker-entrypoint-initdb.d/human_review_schema.sql

* Configure Airflow connection
docker-compose exec airflow-webserver airflow connections add 'bim_postgres' \
    --conn-type 'postgres' \
    --conn-host 'postgres-bim' \
    --conn-schema 'bim_database' \
    --conn-login 'bim_user' \
    --conn-password 'bim_password' \
    --conn-port '5432'
3. Process Your First File (2 minutes)
bash# Upload an IFC file
cp /path/to/your/building.ifc ./data/uploads/active/

* Access Airflow UI: http://localhost:8080
* Login: admin / admin123

* Enable DAGs (toggle to ON):
* - 01_ingestion
* - 02_classification
* - 03_transformation

*  Check results
docker-compose exec postgres-bim psql -U bim_user -d bim_database -c "
SELECT COUNT(*) FROM bim_element;
"
Note: Ingestion function has not been fully built - it still needs to be structured according the designed schema. The base_extractor is designed for CMOA (Close for modification, open for adding functions) for better flexibility
## ✨ Features
- Automated Processing

IFC File Support: Extract geometry, properties, and relationships from IFC files
JSON Support: Ingest project data from Primavera, MS Project, or custom sources
Batch Processing: Process 100 elements every 30 minutes (configurable)
Scheduled Runs: Automatic pipeline execution (5-30 minute intervals)

- AI Classification

Free Testing: Groq API (no credit card needed, 200-300 elements/day free)
Production Ready: Claude API option for higher accuracy (92%+)
Confidence Scoring: Auto-accept high confidence (≥85%), route uncertain to review
Context-Aware: Uses element properties, materials, and relationships

-  Human-in-the-Loop

Review Queue: Database-backed review workflow
Priority Routing: Critical/High/Normal/Low based on confidence
Team Management: Multiple reviewers with assignment tracking
Audit Trail: Complete history of all classifications and reviews

- Data Quality

Three-Layer Architecture: Bronze (raw) → Silver (validated) → Gold (production)
Schema Validation: Type checking, required fields, business rules
State Management: Proper lifecycle transitions (Active/On Hold/Completed)
Error Recovery: Automatic retry logic for failed tasks

- Production Ready ( Still needed to be reviewed and developed )

Fully Containerized: Docker Compose with 4 services
Scalable: Add more workers as needed
Monitored: Comprehensive logging and metrics
Backed Up: PostgreSQL with persistent volumes

## 🧰 Tech Stack

Apache Airflow - Workflow orchestration
Groq - Fast, free AI inference
IfcOpenShell - IFC file parsing
PostgreSQL - Reliable data storage

## 🏗️ Architecture
Data Flow
Upload File → 01_ingestion (5 min) → Extract → Bronze DB
                    ↓
            02_classification (30 min) → AI → Classify
                    ↓
            Route: High (≥85%) → Auto-accept
                   Med (60-85%) → Normal review
                   Low (<60%)  → High priority
                    ↓
            03_transformation (15 min) → Validate → Gold DB
## ⚙️ Configuration
Key Settings
Classification Parameters (02_intelligent_classification_dag.py):
pythonBATCH_SIZE = 100              # Elements per batch
HIGH_CONFIDENCE = 0.85        # Auto-accept threshold
MEDIUM_CONFIDENCE = 0.60      # Normal review threshold
AI_PROVIDER = 'groq'          # 'groq' or 'claude'
Schedule Intervals:

Ingestion: Every 5 minutes
Classification: Every 30 minutes
Transformation: Every 15 minutes
Validation: Every 30 minutes

API Costs (for 1,000 elements):

Groq: FREE (rate limited to 200-300/day)
## 🧪 Testing
Quick Test
bash# Run smoke test
python tests/smoke_test.py

Full Test Suite
bash# All tests
pytest tests/ -v

* With coverage
pytest tests/ --cov=plugins --cov-report=html
