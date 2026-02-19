"""
Schema Validator
================
Purpose: Validate data against expected schema
"""

from typing import Dict, List, Any, Optional
import logging
from datetime import datetime
import re


class SchemaValidator:
    """Validates data structure and types against expected schema."""
    
    def __init__(self):
        self.logger = logging.getLogger(__name__)
        self.validation_errors = []
    
    def validate_project_schema(
        self, 
        project_data: Dict[str, Any], 
        project_type: str = 'active'
    ) -> Dict[str, Any]:
        """
        Validate project data schema.
        
        Args:
            project_data: Project data dictionary
            project_type: 'active' or 'archived'
        
        Returns:
            Dict with validation results:
                - is_valid: bool
                - errors: List of error dicts
                - error_count: int
        """
        self.validation_errors = []
        
        required_fields = self._get_required_fields(project_type)
        self._check_required_fields(project_data, required_fields)
        self._check_data_types(project_data, project_type)
        self._check_date_logic(project_data, project_type)
        self._check_code_formats(project_data)
        
        return {
            'is_valid': len(self.validation_errors) == 0,
            'errors': self.validation_errors,
            'error_count': len(self.validation_errors)
        }
    
    def _get_required_fields(self, project_type: str) -> List[str]:
        """Get required fields based on project type."""
        base = ['project_code', 'project_name', 'start_date']
        if project_type == 'active':
            return base + ['planned_end_date', 'status']
        else:
            return base + ['actual_end_date', 'archived_date']
    
    def _check_required_fields(self, data: Dict, required: List[str]) -> None:
        """Check all required fields are present."""
        for field in required:
            if field not in data or data[field] is None or data[field] == '':
                self.validation_errors.append({
                    'field': field,
                    'error_type': 'missing_required_field',
                    'message': f'Required field "{field}" is missing or empty'
                })
    
    def _check_data_types(self, data: Dict, project_type: str) -> None:
        """Validate data types."""
        type_specs = {
            'project_code': str,
            'project_name': str,
            'contract_value': (int, float, type(None)),
        }
        
        for field, expected_type in type_specs.items():
            if field in data and data[field] is not None:
                if not isinstance(data[field], expected_type):
                    self.validation_errors.append({
                        'field': field,
                        'error_type': 'invalid_type',
                        'message': f'Invalid type for "{field}"'
                    })
    
    def _check_date_logic(self, data: Dict, project_type: str) -> None:
        """Validate date logic."""
        start = self._parse_date(data.get('start_date'))
        planned_end = self._parse_date(data.get('planned_end_date'))
        actual_end = self._parse_date(data.get('actual_end_date'))
        
        if start and planned_end and planned_end < start:
            self.validation_errors.append({
                'field': 'planned_end_date',
                'error_type': 'invalid_date_logic',
                'message': 'Planned end date is before start date'
            })
        
        if start and actual_end and actual_end < start:
            self.validation_errors.append({
                'field': 'actual_end_date',
                'error_type': 'invalid_date_logic',
                'message': 'Actual end date is before start date'
            })
    
    def _check_code_formats(self, data: Dict) -> None:
        """Validate Uniclass code formats."""
        uniclass_pattern = re.compile(r'^[A-Z]{2}_\d{2}(_\d{2})*$')
        
        for field in ['uniclass_co', 'uniclass_ef', 'uniclass_ss', 'uniclass_pr']:
            if field in data and data[field]:
                if not uniclass_pattern.match(str(data[field])):
                    self.validation_errors.append({
                        'field': field,
                        'error_type': 'invalid_code_format',
                        'message': f'Invalid Uniclass code: {data[field]}'
                    })
    
    def _parse_date(self, date_str: Optional[str]) -> Optional[datetime]:
        """Parse date string."""
        if not date_str:
            return None
        try:
            return datetime.fromisoformat(date_str.replace('Z', '+00:00'))
        except:
            try:
                return datetime.strptime(date_str, '%Y-%m-%d')
            except:
                return None