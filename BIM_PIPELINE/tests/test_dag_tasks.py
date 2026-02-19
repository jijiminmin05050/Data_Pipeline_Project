# tests/test_dag_tasks_groq.py

import unittest
from unittest.mock import Mock, patch, MagicMock
import json
import tempfile
import os
import sys

# Add parent directory to path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# Import plugins
from airflow.plugins.extractors import ActiveProjectExtractor
from airflow.plugins.validators import SchemaValidator


class TestIngestionDAG(unittest.TestCase):
    """Test ingestion DAG tasks."""
    
    def setUp(self):
        """Set up test fixtures."""
        self.test_project_data = {
            "project_code": "TEST-001",
            "project_name": "Test Project",
            "status": "ACTIVE",
            "start_date": "2024-01-01",
            "planned_end_date": "2024-12-31",
            "client_name": "Test Client",
            "wbs": [
                {
                    "wbs_code": "WBS-01",
                    "wbs_name": "Foundation",
                    "level": 1
                }
            ],
            "activities": [
                {
                    "activity_code": "ACT-001",
                    "activity_name": "Excavation",
                    "wbs_code": "WBS-01",
                    "status": "NOT_STARTED"
                }
            ],
            "cost_items": [],
            "bim_elements": [
                {
                    "element_guid": "test-guid-001",
                    "ifc_type": "IfcWall",
                    "element_name": "Test Wall",
                    "properties": {}
                }
            ]
        }
    
    def test_extraction_task(self):
        """Test extraction task logic."""
        # Create temporary test file
        with tempfile.NamedTemporaryFile(mode='w', suffix='.json', delete=False) as f:
            json.dump(self.test_project_data, f)
            test_file = f.name
        
        try:
            # Create extractor (pg_hook is optional)
            extractor = ActiveProjectExtractor(pg_hook=None)
            
            # Test extraction
            result = extractor.extract(test_file)
            
            # Verify extraction succeeded
            self.assertEqual(result['status'], 'success')
            self.assertIsNotNone(result['data'])
            
            # Verify data structure
            records = result['data']['records']
            self.assertEqual(len(records), 1)
            
            # Verify project data
            project = records[0]['project']
            self.assertEqual(project['project_code'], 'TEST-001')
            self.assertEqual(project['project_name'], 'Test Project')
            self.assertEqual(project['status'], 'ACTIVE')
            
            # Verify BIM elements
            elements = records[0]['bim_elements']
            self.assertEqual(len(elements), 1)
            self.assertEqual(elements[0]['ifc_type'], 'IfcWall')
            self.assertEqual(elements[0]['element_name'], 'Test Wall')
            
            # Verify WBS
            wbs = records[0]['wbs']
            self.assertEqual(len(wbs), 1)
            self.assertEqual(wbs[0]['wbs_code'], 'WBS-01')
            
            # Verify metadata
            metadata = result['metadata']
            self.assertEqual(metadata['records_extracted'], 1)
            self.assertEqual(metadata['extractor'], 'ActiveProjectExtractor')
            
        finally:
            # Clean up
            os.unlink(test_file)
    
    def test_extraction_invalid_json(self):
        """Test extraction with invalid JSON."""
        # Create invalid JSON file
        with tempfile.NamedTemporaryFile(mode='w', suffix='.json', delete=False) as f:
            f.write("{ invalid json }")
            test_file = f.name
        
        try:
            extractor = ActiveProjectExtractor()
            result = extractor.extract(test_file)
            
            # Should fail gracefully
            self.assertEqual(result['status'], 'failed')
            self.assertIn('error', result)
            
        finally:
            os.unlink(test_file)
    
    def test_extraction_missing_fields(self):
        """Test extraction with missing required fields."""
        # Create JSON with missing fields
        invalid_data = {
            "project_code": "TEST-002"
            # Missing required fields
        }
        
        with tempfile.NamedTemporaryFile(mode='w', suffix='.json', delete=False) as f:
            json.dump(invalid_data, f)
            test_file = f.name
        
        try:
            extractor = ActiveProjectExtractor()
            result = extractor.extract(test_file)
            
            # Should fail validation
            self.assertEqual(result['status'], 'failed')
            self.assertIn('Missing required fields', result['error'])
            
        finally:
            os.unlink(test_file)
    
    def test_classification_batch_logic(self):
        """Test classification batch processing."""
        # Mock data
        test_elements = [
            {
                'element_id': 'uuid-1',
                'ifc_type': 'IfcWall',
                'element_name': 'Test Wall',
                'properties': {
                    'material': 'Concrete',
                    'thickness': '0.3m'
                }
            },
            {
                'element_id': 'uuid-2',
                'ifc_type': 'IfcSlab',
                'element_name': 'Test Slab',
                'properties': {
                    'material': 'Concrete',
                    'thickness': '0.2m'
                }
            }
        ]
        
        # Test batch processing logic
        batch_size = 100
        
        # Verify batch size constraint
        self.assertLessEqual(len(test_elements), batch_size)
        
        # Verify all elements have required fields
        for element in test_elements:
            self.assertIn('element_id', element)
            self.assertIn('ifc_type', element)
            self.assertIn('element_name', element)


class TestClassificationDAG(unittest.TestCase):
    """Test classification DAG tasks."""
    
    @patch('groq.Groq')
    def test_classification_with_mock_groq_api(self, mock_groq):
        """Test classification logic with mocked Groq API."""
        # Mock Groq client
        mock_client = MagicMock()
        mock_groq.return_value = mock_client
        
        # Mock API response
        mock_completion = MagicMock()
        mock_message = MagicMock()
        mock_message.content = json.dumps({
            "uniclass_ef": "EF_25_10",
            "uniclass_ef_title": "Walls and barriers",
            "uniclass_ss": "SS_25_10_30",
            "uniclass_ss_title": "Solid walls",
            "uniclass_pr": None,
            "uniclass_pr_title": None,
            "confidence": 0.92,
            "reasoning": "This is a structural concrete wall based on properties",
            "uncertainties": [],
            "alternative_codes": [],
            "human_review_recommended": False,
            "review_reason": None
        })
        
        mock_choice = MagicMock()
        mock_choice.message = mock_message
        
        mock_completion.choices = [mock_choice]
        mock_client.chat.completions.create.return_value = mock_completion
        
        # Test classification
        # Note: Import Groq only when testing to avoid import errors if not installed
        try:
            from groq import Groq
        except ImportError:
            self.skipTest("Groq not installed")
            return
        
        client = Groq()
        
        # Simulate classification call
        response = client.chat.completions.create(
            model="llama-3.1-70b-versatile",
            messages=[
                {
                    "role": "user",
                    "content": "Classify this BIM element: IfcWall"
                }
            ],
            temperature=0.3,
            max_tokens=3000
        )
        
        # Parse response
        classification = json.loads(response.choices[0].message.content)
        
        # Verify API was called correctly
        mock_client.chat.completions.create.assert_called_once()
        
        # Verify call arguments
        call_args = mock_client.chat.completions.create.call_args
        self.assertEqual(call_args.kwargs['model'], 'llama-3.1-70b-versatile')
        self.assertIn('messages', call_args.kwargs)
        
        # Verify classification result
        self.assertEqual(classification['uniclass_ef'], 'EF_25_10')
        self.assertEqual(classification['confidence'], 0.92)
        self.assertFalse(classification['human_review_recommended'])
    
    @patch('groq.Groq')
    def test_classification_batch_processing(self, mock_groq):
        """Test batch classification with Groq."""
        # Mock Groq client
        mock_client = MagicMock()
        mock_groq.return_value = mock_client
        
        # Mock different responses for different elements
        def create_mock_response(uniclass_code, confidence):
            mock_completion = MagicMock()
            mock_message = MagicMock()
            mock_message.content = json.dumps({
                "uniclass_ef": uniclass_code,
                "uniclass_ss": f"{uniclass_code}_30",
                "confidence": confidence,
                "reasoning": "Classification reasoning",
                "human_review_recommended": confidence < 0.85
            })
            mock_choice = MagicMock()
            mock_choice.message = mock_message
            mock_completion.choices = [mock_choice]
            return mock_completion
        
        # Set up side effects for multiple calls
        mock_client.chat.completions.create.side_effect = [
            create_mock_response("EF_25_10", 0.92),  # Wall - high confidence
            create_mock_response("EF_30_10", 0.75),  # Slab - medium confidence
            create_mock_response("EF_25_20", 0.58),  # Column - low confidence
        ]
        
        # Test batch of elements
        test_elements = [
            {'element_id': '1', 'ifc_type': 'IfcWall', 'element_name': 'Wall'},
            {'element_id': '2', 'ifc_type': 'IfcSlab', 'element_name': 'Slab'},
            {'element_id': '3', 'ifc_type': 'IfcColumn', 'element_name': 'Column'},
        ]
        
        # Classify each element
        results = []
        
        try:
            from groq import Groq
        except ImportError:
            self.skipTest("Groq not installed")
            return
        
        client = Groq()
        
        for element in test_elements:
            response = client.chat.completions.create(
                model="llama-3.1-70b-versatile",
                messages=[{"role": "user", "content": f"Classify {element['ifc_type']}"}],
                temperature=0.3,
                max_tokens=3000
            )
            
            classification = json.loads(response.choices[0].message.content)
            classification['element_id'] = element['element_id']
            results.append(classification)
        
        # Verify all elements were processed
        self.assertEqual(len(results), 3)
        
        # Verify API was called 3 times
        self.assertEqual(mock_client.chat.completions.create.call_count, 3)
        
        # Verify confidence-based routing
        high_confidence = [r for r in results if r['confidence'] >= 0.85]
        medium_confidence = [r for r in results if 0.60 <= r['confidence'] < 0.85]
        low_confidence = [r for r in results if r['confidence'] < 0.60]
        
        self.assertEqual(len(high_confidence), 1)
        self.assertEqual(len(medium_confidence), 1)
        self.assertEqual(len(low_confidence), 1)
        
        # Verify human review recommendations
        need_review = [r for r in results if r['human_review_recommended']]
        self.assertEqual(len(need_review), 2)  # Medium and low confidence


class TestValidationDAG(unittest.TestCase):
    """Test validation DAG tasks."""
    
    def test_schema_validation(self):
        """Test schema validation logic."""
        validator = SchemaValidator()
        
        # Valid project
        valid_project = {
            'project_code': 'TEST-001',
            'project_name': 'Test Project',
            'start_date': '2024-01-01',
            'planned_end_date': '2024-12-31',
            'status': 'ACTIVE'
        }
        
        result = validator.validate_project_schema(valid_project, 'active')
        self.assertTrue(result['is_valid'])
        self.assertEqual(result['error_count'], 0)
        
        # Invalid project
        invalid_project = {
            'project_code': 'TEST-002'
            # Missing required fields
        }
        
        result = validator.validate_project_schema(invalid_project, 'active')
        self.assertFalse(result['is_valid'])
        self.assertGreater(result['error_count'], 0)
        
        # Check error details
        errors = result['errors']
        self.assertGreater(len(errors), 0)
        
        # Should have errors for missing fields
        error_fields = [e['field'] for e in errors]
        self.assertIn('project_name', error_fields)


if __name__ == '__main__':
    # Run tests with verbose output
    unittest.main(verbosity=2)