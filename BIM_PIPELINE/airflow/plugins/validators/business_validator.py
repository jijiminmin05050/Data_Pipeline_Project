"""
Business Rules Validator
=========================
Purpose: Validate business rules and constraints
"""

from typing import Dict, List, Any
import logging


class BusinessValidator:
    """Validates business rules and constraints."""
    
    def __init__(self):
        self.logger = logging.getLogger(__name__)
    
    def validate_active_project(self, data: Dict[str, Any]) -> Dict[str, Any]:
        """
        Validate business rules for active projects.
        
        Args:
            data: Project data dictionary
        
        Returns:
            Dict with validation results
        """
        errors = []
        
        # Rule 1: Cannot modify completed/cancelled projects
        if data.get('status') in ['COMPLETED', 'CANCELLED']:
            errors.append({
                'rule': 'project_status',
                'error': 'Cannot modify completed or cancelled project'
            })
        
        # Rule 2: Contract value must be positive
        if data.get('contract_value') and data['contract_value'] < 0:
            errors.append({
                'rule': 'contract_value',
                'error': 'Contract value must be positive'
            })
        
        # Rule 3: Percent complete must be 0-100
        if 'percent_complete' in data:
            pct = data['percent_complete']
            if pct < 0 or pct > 100:
                errors.append({
                    'rule': 'percent_complete',
                    'error': 'Percent complete must be between 0 and 100'
                })
        
        return {
            'is_valid': len(errors) == 0,
            'errors': errors
        }
    
    def validate_cost_item(self, data: Dict[str, Any]) -> Dict[str, Any]:
        """Validate cost item business rules."""
        errors = []
        
        # Rule: Actual cost cannot exceed budget by more than 20%
        if data.get('budgeted_cost') and data.get('actual_cost'):
            budget = data['budgeted_cost']
            actual = data['actual_cost']
            
            if actual > budget * 1.20:
                errors.append({
                    'rule': 'cost_overrun',
                    'error': f'Cost overrun exceeds 20%: {actual} vs {budget}'
                })
        
        return {
            'is_valid': len(errors) == 0,
            'errors': errors
        }