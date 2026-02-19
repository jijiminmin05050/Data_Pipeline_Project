# tests/test_validators.py

import unittest
from airflow.plugins.validators import SchemaValidator, StateValidationEngine

class TestSchemaValidator(unittest.TestCase):
    
    def setUp(self):
        self.validator = SchemaValidator()
    
    def test_valid_active_project(self):
        """Test validation passes for valid project."""
        valid_project = {
            'project_code': 'PRJ-001',
            'project_name': 'Test Project',
            'start_date': '2024-01-01',
            'planned_end_date': '2024-12-31',
            'status': 'ACTIVE'
        }
        
        result = self.validator.validate_project_schema(valid_project, 'active')
        
        self.assertTrue(result['is_valid'])
        self.assertEqual(result['error_count'], 0)
    
    def test_missing_required_field(self):
        """Test validation fails with missing required field."""
        invalid_project = {
            'project_code': 'PRJ-001',
            # Missing project_name
            'start_date': '2024-01-01',
            'planned_end_date': '2024-12-31'
        }
        
        result = self.validator.validate_project_schema(invalid_project, 'active')
        
        self.assertFalse(result['is_valid'])
        self.assertGreater(result['error_count'], 0)
        
        # Check error details
        errors = result['errors']
        field_errors = [e for e in errors if e['field'] == 'project_name']
        self.assertGreater(len(field_errors), 0)
    
    def test_invalid_date_logic(self):
        """Test validation fails when end date is before start date."""
        invalid_project = {
            'project_code': 'PRJ-001',
            'project_name': 'Test Project',
            'start_date': '2024-12-31',
            'planned_end_date': '2024-01-01',  # Before start!
            'status': 'ACTIVE'
        }
        
        result = self.validator.validate_project_schema(invalid_project, 'active')
        
        self.assertFalse(result['is_valid'])
        
        # Check for date logic error
        date_errors = [e for e in result['errors'] if e['error_type'] == 'invalid_date_logic']
        self.assertGreater(len(date_errors), 0)


class TestStateValidationEngine(unittest.TestCase):
    
    def setUp(self):
        self.engine = StateValidationEngine()
    
    def test_valid_project_transition(self):
        """Test valid state transitions."""
        # CONSTRUCTION -> COMMISSIONING is valid
        self.assertTrue(
            self.engine.can_transition_project('CONSTRUCTION', 'COMMISSIONING')
        )
    
    def test_invalid_project_transition(self):
        """Test invalid state transitions."""
        # COMPLETED -> ACTIVE is invalid
        self.assertFalse(
            self.engine.can_transition_project('COMPLETED', 'ACTIVE')
        )
    
    def test_get_valid_transitions(self):
        """Test getting list of valid transitions."""
        valid = self.engine.get_valid_transitions('CONSTRUCTION', 'project')
        
        self.assertIn('COMMISSIONING', valid)
        self.assertIn('ON_HOLD', valid)
        self.assertNotIn('TENDER', valid)


if __name__ == '__main__':
    unittest.main()