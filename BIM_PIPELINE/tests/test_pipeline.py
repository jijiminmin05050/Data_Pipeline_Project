# tests/test_pipeline_e2e.py

import os
import json
import time
from datetime import datetime
from airflow.providers.postgres.hooks.postgres import PostgresHook

class PipelineE2ETest:
    """End-to-end pipeline testing."""
    
    def __init__(self):
        self.pg_hook = PostgresHook(postgres_conn_id='bim_postgres')
        self.test_project_code = f'TEST-E2E-{int(time.time())}'
    
    def setup_test_data(self):
        """Create test files and database entries."""
        print("📝 Setting up test data...")
        
        # 1. Create test project JSON
        test_project = {
            "project_code": self.test_project_code,
            "project_name": "E2E Test Project",
            "status": "ACTIVE",
            "start_date": "2024-01-01",
            "planned_end_date": "2024-12-31",
            "client_name": "Test Client",
            "wbs": [
                {
                    "wbs_code": "WBS-01",
                    "wbs_name": "Foundation Works",
                    "level": 1
                }
            ],
            "activities": [
                {
                    "activity_code": "ACT-001",
                    "activity_name": "Excavation",
                    "wbs_code": "WBS-01",
                    "planned_start_date": "2024-02-01",
                    "planned_end_date": "2024-02-15",
                    "status": "NOT_STARTED"
                }
            ],
            "cost_items": [
                {
                    "cost_code": "COST-001",
                    "cost_name": "Concrete",
                    "quantity": 100,
                    "unit_code": "m3",
                    "budgeted_cost": 50000
                }
            ],
            "bim_elements": [
                {
                    "element_guid": "test-guid-001",
                    "ifc_type": "IfcWall",
                    "element_name": "Test Concrete Wall",
                    "properties": {
                        "material": "C30 Concrete",
                        "thickness": "0.3m"
                    }
                }
            ]
        }
        
        # Save to upload directory
        upload_path = '/data/uploads/active/test_e2e.json'
        os.makedirs(os.path.dirname(upload_path), exist_ok=True)
        
        with open(upload_path, 'w') as f:
            json.dump(test_project, f, indent=2)
        
        print(f"✓ Created test file: {upload_path}")
        
        return upload_path
    
    def trigger_pipeline(self):
        """Trigger Airflow DAGs."""
        print("\n🚀 Triggering pipeline DAGs...")
        
        os.system('airflow dags trigger 01_bim_ingestion')
        print("✓ Triggered: 01_bim_ingestion")
        
        # Wait for ingestion to complete
        time.sleep(30)
        
        os.system('airflow dags trigger 02_intelligent_classification')
        print("✓ Triggered: 02_intelligent_classification")
    
    def verify_ingestion(self):
        """Verify data was ingested correctly."""
        print("\n🔍 Verifying ingestion...")
        
        sql = """
            SELECT COUNT(*) 
            FROM bronze.file_ingestion_log 
            WHERE file_name LIKE '%test_e2e%'
        """
        result = self.pg_hook.get_first(sql)
        
        if result[0] > 0:
            print(f"✓ File ingested: {result[0]} record(s)")
            return True
        else:
            print("✗ File not ingested!")
            return False
    
    def verify_classification(self, timeout=300):
        """Verify classification completed."""
        print("\n🔍 Verifying classification...")
        
        start_time = time.time()
        
        while time.time() - start_time < timeout:
            sql = """
                SELECT 
                    e.element_name,
                    e.uniclass_ef,
                    e.uniclass_ss,
                    cl.confidence_score
                FROM bim_element e
                LEFT JOIN classification_log cl ON cl.element_id = e.element_id
                WHERE e.element_name = 'Test Concrete Wall'
                ORDER BY cl.classified_at DESC
                LIMIT 1
            """
            
            result = self.pg_hook.get_first(sql)
            
            if result and result[1]:  # Has uniclass_ef
                print(f"✓ Element classified:")
                print(f"  - Element: {result[0]}")
                print(f"  - EF: {result[1]}")
                print(f"  - SS: {result[2]}")
                print(f"  - Confidence: {result[3]:.2f}")
                return True
            
            print(f"  Waiting... ({int(time.time() - start_time)}s)")
            time.sleep(10)
        
        print("✗ Classification timeout!")
        return False
    
    def verify_transformation(self):
        """Verify transformation to production schema."""
        print("\n🔍 Verifying transformation...")
        
        sql = """
            SELECT 
                project_code,
                project_name,
                status
            FROM projects_active
            WHERE project_code = %s
        """
        
        result = self.pg_hook.get_first(sql, parameters=(self.test_project_code,))
        
        if result:
            print(f"✓ Project in production schema:")
            print(f"  - Code: {result[0]}")
            print(f"  - Name: {result[1]}")
            print(f"  - Status: {result[2]}")
            return True
        else:
            print("✗ Project not found in production!")
            return False
    
    def verify_validation(self):
        """Verify data quality validation ran."""
        print("\n🔍 Verifying validation...")
        
        sql = """
            SELECT 
                COUNT(*) 
            FROM log_quality_metrics
            WHERE created_at > NOW() - INTERVAL '1 hour'
        """
        
        result = self.pg_hook.get_first(sql)
        
        if result[0] > 0:
            print(f"✓ Quality metrics logged: {result[0]} record(s)")
            return True
        else:
            print("✗ No quality metrics found!")
            return False
    
    def cleanup(self):
        """Clean up test data."""
        print("\n🧹 Cleaning up test data...")
        
        try:
            # Delete test project
            self.pg_hook.run(
                "DELETE FROM projects_active WHERE project_code = %s",
                parameters=(self.test_project_code,)
            )
            
            # Delete test files
            os.remove('/data/uploads/active/test_e2e.json')
            
            print("✓ Cleanup complete")
        except Exception as e:
            print(f"⚠ Cleanup error: {str(e)}")
    
    def run_full_test(self):
        """Run complete end-to-end test."""
        print("=" * 60)
        print("BIM PIPELINE END-TO-END TEST")
        print("=" * 60)
        
        results = {
            'setup': False,
            'ingestion': False,
            'classification': False,
            'transformation': False,
            'validation': False
        }
        
        try:
            # Setup
            self.setup_test_data()
            results['setup'] = True
            
            # Trigger pipeline
            self.trigger_pipeline()
            
            # Wait for processing
            time.sleep(60)
            
            # Verify each stage
            results['ingestion'] = self.verify_ingestion()
            results['classification'] = self.verify_classification()
            results['transformation'] = self.verify_transformation()
            results['validation'] = self.verify_validation()
            
        except Exception as e:
            print(f"\n❌ Test failed with error: {str(e)}")
            
        finally:
            # Cleanup
            self.cleanup()
        
        # Print summary
        print("\n" + "=" * 60)
        print("TEST SUMMARY")
        print("=" * 60)
        
        for stage, passed in results.items():
            status = "✓ PASS" if passed else "✗ FAIL"
            print(f"{stage.upper():20} {status}")
        
        all_passed = all(results.values())
        print("=" * 60)
        
        if all_passed:
            print("🎉 ALL TESTS PASSED!")
        else:
            print("❌ SOME TESTS FAILED")
        
        return all_passed


# Run test
if __name__ == '__main__':
    test = PipelineE2ETest()
    success = test.run_full_test()
    exit(0 if success else 1)