#!/bin/bash
# Fix Docker Build Issues - Complete Solution

set -e

echo "=========================================="
echo "FIXING DOCKER BUILD ISSUES"
echo "=========================================="
echo ""

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Step 1: Check current Dockerfile
echo "Step 1: Checking Dockerfile..."

if [ -f "Dockerfile" ]; then
    echo -e "${YELLOW}Current Dockerfile found${NC}"
    
    # Check if it has problematic COPY commands
    if grep -q "COPY.*dags/" Dockerfile || grep -q "COPY.*plugins/" Dockerfile || grep -q "COPY.*config" Dockerfile; then
        echo -e "${RED}✗${NC} Dockerfile has problematic COPY commands for dags/plugins/config"
        echo "  These folders don't exist in build context and aren't needed"
        echo ""
        
        # Backup old Dockerfile
        cp Dockerfile Dockerfile.backup
        echo -e "${GREEN}✓${NC} Backed up old Dockerfile to Dockerfile.backup"
        
        # Create new minimal Dockerfile
        cat > Dockerfile << 'DOCKEREOF'
# BIM Pipeline - Minimal Airflow Docker Image
FROM apache/airflow:2.7.0-python3.10

USER root

# Install system dependencies
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
    build-essential \
    libpq-dev \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

USER airflow

# Copy and install Python dependencies
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt

# Set environment variables
ENV PYTHONUNBUFFERED=1
ENV AIRFLOW__CORE__LOAD_EXAMPLES=False

# Set working directory
WORKDIR /opt/airflow

# DAGs and plugins will be mounted as volumes - not copied into image
DOCKEREOF
        
        echo -e "${GREEN}✓${NC} Created new minimal Dockerfile (without COPY dags/plugins)"
    else
        echo -e "${GREEN}✓${NC} Dockerfile looks okay"
    fi
else
    echo -e "${RED}✗${NC} No Dockerfile found! Creating one..."
    
    cat > Dockerfile << 'DOCKEREOF'
# BIM Pipeline - Minimal Airflow Docker Image
FROM apache/airflow:2.7.0-python3.10

USER root

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
    build-essential \
    libpq-dev \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

USER airflow

COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt

ENV PYTHONUNBUFFERED=1
ENV AIRFLOW__CORE__LOAD_EXAMPLES=False

WORKDIR /opt/airflow
DOCKEREOF
    
    echo -e "${GREEN}✓${NC} Created new Dockerfile"
fi

echo ""

# Step 2: Check requirements.txt
echo "Step 2: Checking requirements.txt..."

if [ ! -f "requirements.txt" ]; then
    echo -e "${YELLOW}No requirements.txt found - creating minimal one${NC}"
    
    cat > requirements.txt << 'REQEOF'
# BIM Pipeline - Python Dependencies
apache-airflow-providers-postgres==5.7.1
psycopg2-binary==2.9.9
groq==0.4.1
anthropic==0.8.1
pandas==2.1.4
numpy==1.26.2
python-dotenv==1.0.0
pydantic==2.5.3
REQEOF
    
    echo -e "${GREEN}✓${NC} Created requirements.txt"
else
    echo -e "${GREEN}✓${NC} requirements.txt found"
fi

echo ""

# Step 3: Create necessary directories
echo "Step 3: Creating directory structure..."

mkdir -p airflow/dags
mkdir -p airflow/plugins
mkdir -p airflow/logs
mkdir -p data/uploads/{active,archived,raw}

echo -e "${GREEN}✓${NC} Directories created"
echo ""

# Step 4: Fix docker-compose filename
echo "Step 4: Checking docker-compose file..."

if [ -f "docker_compose.yml" ] && [ ! -f "docker-compose.yml" ]; then
    echo -e "${YELLOW}Renaming docker_compose.yml to docker-compose.yml${NC}"
    mv docker_compose.yml docker-compose.yml
    echo -e "${GREEN}✓${NC} Renamed"
elif [ -f "docker-compose.yml" ]; then
    echo -e "${GREEN}✓${NC} docker-compose.yml found"
else
    echo -e "${RED}✗${NC} No docker-compose file found!"
    exit 1
fi

echo ""

# Step 5: Clean Docker build cache
echo "Step 5: Cleaning Docker build cache..."
echo "This will remove old cached layers that might be causing issues"

read -p "Clean Docker build cache? (y/n): " clean_cache
if [ "$clean_cache" = "y" ]; then
    docker builder prune -f
    echo -e "${GREEN}✓${NC} Docker cache cleaned"
else
    echo "Skipping cache clean"
fi

echo ""

# Step 6: Verify structure
echo "Step 6: Verifying structure..."
echo ""
echo "Current directory structure:"
echo "$(pwd)/"

if [ -f "Dockerfile" ]; then echo -e "${GREEN}✓${NC} Dockerfile"; else echo -e "${RED}✗${NC} Dockerfile"; fi
if [ -f "docker-compose.yml" ]; then echo -e "${GREEN}✓${NC} docker-compose.yml"; else echo -e "${RED}✗${NC} docker-compose.yml"; fi
if [ -f "requirements.txt" ]; then echo -e "${GREEN}✓${NC} requirements.txt"; else echo -e "${RED}✗${NC} requirements.txt"; fi
if [ -f ".env" ]; then echo -e "${GREEN}✓${NC} .env"; else echo -e "${YELLOW}⚠${NC}  .env (you'll need to create this)"; fi
if [ -d "airflow/dags" ]; then echo -e "${GREEN}✓${NC} airflow/dags/"; else echo -e "${RED}✗${NC} airflow/dags/"; fi
if [ -d "airflow/plugins" ]; then echo -e "${GREEN}✓${NC} airflow/plugins/"; else echo -e "${RED}✗${NC} airflow/plugins/"; fi

DAG_COUNT=$(find airflow/dags -name "*.py" -type f 2>/dev/null | wc -l)
echo ""
echo "DAG files found: $DAG_COUNT"

echo ""
echo "=========================================="
echo "FIX COMPLETE!"
echo "=========================================="
echo ""

if [ ! -f ".env" ]; then
    echo -e "${YELLOW}WARNING:${NC} You still need to create a .env file"
    echo ""
    echo "Create it with:"
    echo "  cat > .env << 'EOF'"
    echo "  AIRFLOW_UID=50000"
    echo "  _AIRFLOW_WWW_USER_USERNAME=admin"
    echo "  _AIRFLOW_WWW_USER_PASSWORD=admin123"
    echo "  POSTGRES_USER=bim_user"
    echo "  POSTGRES_PASSWORD=bim_password"
    echo "  POSTGRES_DB=bim_database"
    echo "  GROQ_API_KEY=gsk_your_key_here"
    echo "  EOF"
    echo ""
fi

if [ "$DAG_COUNT" -eq 0 ]; then
    echo -e "${YELLOW}WARNING:${NC} No DAG files found in airflow/dags/"
    echo ""
    echo "Copy your DAG files with:"
    echo "  cp *_dag.py airflow/dags/"
    echo ""
fi

echo "Next steps:"
echo "1. If you haven't already, create .env file with your API key"
echo "2. Copy your DAG files to airflow/dags/"
echo "3. Run: docker-compose build"
echo "4. Run: docker-compose up -d"
echo ""
echo "Or simply run: ./deploy-fixed.sh"
echo ""

read -p "Try building Docker images now? (y/n): " build_now
if [ "$build_now" = "y" ]; then
    echo ""
    echo "Building Docker images..."
    echo "This may take 5-10 minutes..."
    echo ""
    
    # Detect docker-compose command
    if command -v docker-compose &> /dev/null; then
        docker-compose build
    else
        docker compose build
    fi
    
    if [ $? -eq 0 ]; then
        echo ""
        echo -e "${GREEN}✓${NC} Build successful!"
        echo ""
        echo "You can now run: docker-compose up -d"
    else
        echo ""
        echo -e "${RED}✗${NC} Build failed - check errors above"
    fi
fi