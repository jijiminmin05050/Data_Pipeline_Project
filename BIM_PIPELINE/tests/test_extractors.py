# tests/test_extractors.py

import unittest
import json
import tempfile
import os
from airflow.plugins.extractors import ActiveProjectExtractor

class TestActiveProjectExtractor(unittest.TestCase):
    
    def setUp(self):
        """Create test data."""
        self.test_data = {
            "project_code": "TEST-001",
            "project_name": "Test Project",
            "status": "ACTIVE",
            "start_date": "2024-01-01",
            "planned_end_date": "2024-12-31",
            "client_name": "Test Client",
            "wbs": [
                {
                    "wbs_code": "WBS-01",
                    "wbs_name": "Test WBS",
                    "level": 1
                }
            ],
            "activities": [],
            "cost_items": [],
            "bim_elements": []
        }
        
        # Create temporary test file
        self.test_file = tempfile.NamedTemporaryFile(
            mode='w',
            suffix='.json',
            delete=False
        )
        json.dump(self.test_data, self.test_file)
        self.test_file.close()
    
    def tearDown(self):
        """Clean up test file."""
        os.unlink(self.test_file.name)
    
    def test_extract_valid_file(self):
        """Test extraction from valid JSON file."""
        extractor = ActiveProjectExtractor()
        result = extractor.extract(self.test_file.name)
        
        # Verify success
        self.assertEqual(result['status'], 'success')
        self.assertIsNotNone(result['data'])
        
        # Verify data structure
        records = result['data']['records']
        self.assertEqual(len(records), 1)
        
        project = records[0]['project']
        self.assertEqual(project['project_code'], 'TEST-001')
        self.assertEqual(project['project_name'], 'Test Project')
    
    def test_extract_missing_required_fields(self):
        """Test extraction fails with missing required fields."""
        # Create invalid data
        invalid_data = {"project_code": "TEST-001"}  # Missing required fields
        
        invalid_file = tempfile.NamedTemporaryFile(
            mode='w',
            suffix='.json',
            delete=False
        )
        json.dump(invalid_data, invalid_file)
        invalid_file.close()
        
        try:
            extractor = ActiveProjectExtractor()
            result = extractor.extract(invalid_file.name)
            
            # Should fail
            self.assertEqual(result['status'], 'failed')
            self.assertIn('error', result)
        finally:
            os.unlink(invalid_file.name)
    
    def test_extract_nonexistent_file(self):
        """Test extraction fails with non-existent file."""
        extractor = ActiveProjectExtractor()
        result = extractor.extract('/nonexistent/file.json')
        
        self.assertEqual(result['status'], 'failed')
        self.assertIn('error', result)

# Run tests
if __name__ == '__main__':
    unittest.main()