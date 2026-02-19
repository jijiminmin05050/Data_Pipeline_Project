"""
Active Project Extractor
=========================
Purpose: Extract data from active (ongoing) projects
Handles: Projects currently in progress (ACTIVE, DESIGN, CONSTRUCTION, etc.)
"""

from typing import Dict, List, Any, Optional
import json
from datetime import datetime
from .base_extractor import FileExtractor, DatabaseExtractor


class ActiveProjectExtractor(FileExtractor):
    """
    Extractor for active project data from JSON files.
    
    Expected input format:
    {
        "project_code": "PRJ-001",
        "project_name": "Office Building A",
        "status": "ACTIVE",
        "start_date": "2024-01-01",
        "planned_end_date": "2025-12-31",
        "wbs": [...],
        "activities": [...],
        "cost_items": [...],
        "bim_elements": [...]
    }
    """
    
    def __init__(self, pg_hook=None):
        super().__init__(pg_hook)
        self.required_fields = [
            'project_code',
            'project_name',
            'start_date',
            'planned_end_date'
        ]
        self.valid_statuses = [
            'ACTIVE', 'TENDER', 'DESIGN', 'PROCUREMENT',
            'CONSTRUCTION', 'COMMISSIONING', 'HANDOVER', 'ON_HOLD'
        ]
    
    def _validate_input(self, source: str, **kwargs) -> bool:
        """Validate file exists and is JSON."""
        if not super()._validate_input(source, **kwargs):
            return False
        
        if not source.lower().endswith('.json'):
            self.logger.error(f"Expected JSON file, got: {source}")
            return False
        
        return True
    
    def _extract_data(self, source: str, **kwargs) -> Dict[str, Any]:
        """Extract data from JSON file."""
        try:
            with open(source, 'r', encoding='utf-8') as f:
                data = json.load(f)
            
            self.logger.info(f"Successfully read JSON from: {source}")
            return data
        
        except json.JSONDecodeError as e:
            self.logger.error(f"Invalid JSON in file {source}: {str(e)}")
            raise
        except Exception as e:
            self.logger.error(f"Error reading file {source}: {str(e)}")
            raise
    
    def _transform_data(self, raw_data: Dict[str, Any], **kwargs) -> Dict[str, Any]:
        """Transform raw JSON into standardized active project format."""
        # Validate required fields
        missing_fields = [
            field for field in self.required_fields
            if field not in raw_data
        ]
        
        if missing_fields:
            raise ValueError(f"Missing required fields: {missing_fields}")
        
        # Validate status
        status = raw_data.get('status', 'ACTIVE')
        if status not in self.valid_statuses:
            self.logger.warning(
                f"Invalid status '{status}', defaulting to 'ACTIVE'. "
                f"Valid statuses: {self.valid_statuses}"
            )
            status = 'ACTIVE'
        
        # Extract and standardize project data
        project_data = {
            'project_code': raw_data['project_code'],
            'project_name': raw_data['project_name'],
            'status': status,
            'start_date': self._parse_date(raw_data['start_date']),
            'planned_end_date': self._parse_date(raw_data['planned_end_date']),
            'actual_end_date': self._parse_date(raw_data.get('actual_end_date')),
            'client_name': raw_data.get('client_name'),
            'contract_value': raw_data.get('contract_value'),
            'uniclass_co': raw_data.get('uniclass_co'),
            'location': raw_data.get('location'),
            'description': raw_data.get('description')
        }
        
        # Extract nested data
        wbs_data = self._extract_wbs(raw_data.get('wbs', []))
        activities_data = self._extract_activities(raw_data.get('activities', []))
        cost_items_data = self._extract_cost_items(raw_data.get('cost_items', []))
        bim_elements_data = self._extract_bim_elements(raw_data.get('bim_elements', []))
        
        return {
            'records': [
                {
                    'project': project_data,
                    'wbs': wbs_data,
                    'activities': activities_data,
                    'cost_items': cost_items_data,
                    'bim_elements': bim_elements_data
                }
            ]
        }
    
    def _parse_date(self, date_str: Optional[str]) -> Optional[str]:
        """Parse and validate date string."""
        if not date_str:
            return None
        
        try:
            datetime.fromisoformat(date_str.replace('Z', '+00:00'))
            return date_str
        except:
            try:
                for fmt in ['%Y-%m-%d', '%d/%m/%Y', '%m/%d/%Y']:
                    try:
                        dt = datetime.strptime(date_str, fmt)
                        return dt.strftime('%Y-%m-%d')
                    except:
                        continue
                self.logger.warning(f"Could not parse date: {date_str}")
                return None
            except:
                return None
    
    def _extract_wbs(self, wbs_list: List[Dict]) -> List[Dict]:
        """Extract Work Breakdown Structure."""
        return [
            {
                'wbs_code': wbs.get('wbs_code'),
                'wbs_name': wbs.get('wbs_name'),
                'parent_wbs_code': wbs.get('parent_wbs_code'),
                'level': wbs.get('level', 1),
                'description': wbs.get('description')
            }
            for wbs in wbs_list
        ]
    
    def _extract_activities(self, activities_list: List[Dict]) -> List[Dict]:
        """Extract activity data."""
        return [
            {
                'activity_code': act.get('activity_code'),
                'activity_name': act.get('activity_name'),
                'wbs_code': act.get('wbs_code'),
                'trade': act.get('trade'),
                'planned_start_date': self._parse_date(act.get('planned_start_date')),
                'planned_end_date': self._parse_date(act.get('planned_end_date')),
                'actual_start_date': self._parse_date(act.get('actual_start_date')),
                'actual_end_date': self._parse_date(act.get('actual_end_date')),
                'planned_duration': act.get('planned_duration'),
                'actual_duration': act.get('actual_duration'),
                'status': act.get('status', 'NOT_STARTED'),
                'percent_complete': act.get('percent_complete', 0),
                'uniclass_ac': act.get('uniclass_ac'),
                'uniclass_ss': act.get('uniclass_ss')
            }
            for act in activities_list
        ]
    
    def _extract_cost_items(self, cost_items_list: List[Dict]) -> List[Dict]:
        """Extract cost item data."""
        return [
            {
                'cost_code': item.get('cost_code'),
                'cost_name': item.get('cost_name'),
                'cbs_code': item.get('cbs_code'),
                'uniclass_pr': item.get('uniclass_pr'),
                'uniclass_ss': item.get('uniclass_ss'),
                'uniclass_ef': item.get('uniclass_ef'),
                'quantity': item.get('quantity'),
                'unit_code': item.get('unit_code'),
                'unit_cost': item.get('unit_cost'),
                'budgeted_cost': item.get('budgeted_cost'),
                'actual_cost': item.get('actual_cost'),
                'committed_cost': item.get('committed_cost')
            }
            for item in cost_items_list
        ]
    
    def _extract_bim_elements(self, elements_list: List[Dict]) -> List[Dict]:
        """Extract BIM element data."""
        return [
            {
                'element_guid': elem.get('element_guid') or elem.get('guid'),
                'ifc_type': elem.get('ifc_type'),
                'element_name': elem.get('element_name') or elem.get('name'),
                'description': elem.get('description'),
                'uniclass_ef': elem.get('uniclass_ef'),
                'uniclass_ss': elem.get('uniclass_ss'),
                'uniclass_pr': elem.get('uniclass_pr'),
                'properties': elem.get('properties', {}),
                'geometry': elem.get('geometry', {}),
                'quantities': elem.get('quantities', [])
            }
            for elem in elements_list
        ]


class ActiveProjectDatabaseExtractor(DatabaseExtractor):
    """Extractor for active projects from database."""
    
    def _transform_data(self, raw_data: List[Dict], **kwargs) -> Dict[str, Any]:
        """Transform database query results into standardized format."""
        records = []
        
        for project_row in raw_data:
            records.append({
                'project': project_row,
                'wbs': project_row.get('wbs', []),
                'activities': project_row.get('activities', []),
                'cost_items': project_row.get('cost_items', []),
                'bim_elements': project_row.get('bim_elements', [])
            })
        
        return {'records': records}