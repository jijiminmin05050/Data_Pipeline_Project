"""
Completed/Archived Project Extractor
=====================================
Purpose: Extract data from completed/archived projects
"""

from typing import Dict, List, Any, Optional
import json
from datetime import datetime
from .base_extractor import FileExtractor


class CompletedProjectExtractor(FileExtractor):
    """Extractor for completed/archived project data."""
    
    def __init__(self, pg_hook=None):
        super().__init__(pg_hook)
        self.required_fields = [
            'project_code',
            'project_name',
            'start_date',
            'actual_end_date',
            'archived_date'
        ]
        self.valid_statuses = ['COMPLETED', 'CANCELLED', 'SUSPENDED']
    
    def _validate_input(self, source: str, **kwargs) -> bool:
        if not super()._validate_input(source, **kwargs):
            return False
        if not source.lower().endswith('.json'):
            self.logger.error(f"Expected JSON file")
            return False
        return True
    
    def _extract_data(self, source: str, **kwargs) -> Dict[str, Any]:
        try:
            with open(source, 'r', encoding='utf-8') as f:
                return json.load(f)
        except Exception as e:
            self.logger.error(f"Error reading file: {str(e)}")
            raise
    
    def _transform_data(self, raw_data: Dict[str, Any], **kwargs) -> Dict[str, Any]:
        missing = [f for f in self.required_fields if f not in raw_data]
        if missing:
            raise ValueError(f"Missing required fields: {missing}")
        
        project_data = {
            'project_code': raw_data['project_code'],
            'project_name': raw_data['project_name'],
            'status': raw_data.get('status', 'COMPLETED'),
            'start_date': raw_data['start_date'],
            'actual_end_date': raw_data['actual_end_date'],
            'archived_date': raw_data['archived_date'],
            'archived_by': raw_data.get('archived_by', 'system'),
            'client_name': raw_data.get('client_name'),
            'final_cost': raw_data.get('final_cost')
        }
        
        return {
            'records': [{
                'project': project_data,
                'wbs': raw_data.get('wbs', []),
                'activities': raw_data.get('activities', []),
                'cost_items': raw_data.get('cost_items', []),
                'bim_elements': raw_data.get('bim_elements', [])
            }]
        }