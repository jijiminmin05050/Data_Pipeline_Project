# BIM Pipeline - Minimal Airflow Docker Image
# This Dockerfile does NOT copy dags or plugins - they're mounted as volumes instead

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

# Note: DAGs and plugins will be mounted as volumes at runtime
# Do NOT copy them into the image - this is intentional!