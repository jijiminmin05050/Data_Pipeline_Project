"""
State Validation Engine
========================
Purpose: Validate state transitions
"""

from typing import Dict, List


class StateValidationEngine:
    """Validates state transitions for projects and activities."""
    
    VALID_PROJECT_TRANSITIONS = {
        'TENDER': ['DESIGN', 'CANCELLED'],
        'DESIGN': ['PROCUREMENT', 'ON_HOLD', 'CANCELLED'],
        'PROCUREMENT': ['CONSTRUCTION', 'ON_HOLD', 'CANCELLED'],
        'CONSTRUCTION': ['COMMISSIONING', 'ON_HOLD', 'CANCELLED'],
        'COMMISSIONING': ['HANDOVER', 'ON_HOLD'],
        'HANDOVER': ['COMPLETED'],
        'ON_HOLD': ['DESIGN', 'PROCUREMENT', 'CONSTRUCTION', 'CANCELLED'],
        'COMPLETED': [],
        'CANCELLED': []
    }
    
    VALID_ACTIVITY_TRANSITIONS = {
        'NOT_STARTED': ['PLANNED', 'CANCELLED'],
        'PLANNED': ['IN_PROGRESS', 'CANCELLED'],
        'IN_PROGRESS': ['COMPLETED', 'DELAYED', 'CANCELLED'],
        'DELAYED': ['IN_PROGRESS', 'COMPLETED', 'CANCELLED'],
        'COMPLETED': [],
        'CANCELLED': []
    }
    
    def can_transition_project(self, from_state: str, to_state: str) -> bool:
        """
        Check if project state transition is valid.
        
        Args:
            from_state: Current state
            to_state: Desired state
        
        Returns:
            bool: True if transition is valid
        """
        valid_states = self.VALID_PROJECT_TRANSITIONS.get(from_state, [])
        return to_state in valid_states
    
    def can_transition_activity(self, from_state: str, to_state: str) -> bool:
        """Check if activity state transition is valid."""
        valid_states = self.VALID_ACTIVITY_TRANSITIONS.get(from_state, [])
        return to_state in valid_states
    
    def get_valid_transitions(self, current_state: str, entity_type: str = 'project') -> List[str]:
        """
        Get list of valid next states.
        
        Args:
            current_state: Current state
            entity_type: 'project' or 'activity'
        
        Returns:
            List of valid next states
        """
        if entity_type == 'project':
            return self.VALID_PROJECT_TRANSITIONS.get(current_state, [])
        else:
            return self.VALID_ACTIVITY_TRANSITIONS.get(current_state, [])