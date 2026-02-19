"""
Lifecycle Management Engine
============================
Purpose: Manage project lifecycle (archive/reactivate)
"""

from typing import Dict, Optional
import logging


class LifecycleEngine:
    """Manages project lifecycle transitions."""
    
    def __init__(self):
        self.logger = logging.getLogger(__name__)
    
    def archive_project(
        self, 
        project_id: str, 
        pg_hook, 
        archived_by: str = 'system'
    ) -> Dict:
        """
        Archive an active project.
        
        Args:
            project_id: UUID of project to archive
            pg_hook: PostgresHook instance
            archived_by: User/system performing archival
        
        Returns:
            Dict with success status and details
        """
        try:
            sql = """
                SELECT * FROM silver.archive_project(
                    p_project_id := %s::UUID,
                    p_archived_by := %s
                )
            """
            
            result = pg_hook.get_first(sql, parameters=(project_id, archived_by))
            
            if result and result[0]:
                self.logger.info(f"Successfully archived project: {project_id}")
                return {
                    'success': True,
                    'project_id': project_id,
                    'archived_project_id': str(result[1]) if result[1] else None
                }
            else:
                self.logger.warning(f"Archive failed for project: {project_id}")
                return {
                    'success': False,
                    'project_id': project_id,
                    'error': 'Archive function returned false'
                }
        
        except Exception as e:
            self.logger.error(f"Error archiving project {project_id}: {str(e)}")
            return {
                'success': False,
                'project_id': project_id,
                'error': str(e)
            }
    
    def reactivate_project(
        self,
        archived_project_id: str,
        pg_hook,
        reactivated_by: str = 'system'
    ) -> Dict:
        """
        Reactivate an archived project.
        
        Args:
            archived_project_id: UUID of archived project
            pg_hook: PostgresHook instance
            reactivated_by: User/system performing reactivation
        
        Returns:
            Dict with success status and details
        """
        try:
            sql = """
                SELECT * FROM silver.reactivate_project(
                    p_archived_project_id := %s::UUID,
                    p_reactivated_by := %s
                )
            """
            
            result = pg_hook.get_first(sql, parameters=(archived_project_id, reactivated_by))
            
            if result and result[0]:
                self.logger.info(f"Successfully reactivated project: {archived_project_id}")
                return {
                    'success': True,
                    'archived_project_id': archived_project_id,
                    'new_project_id': str(result[1]) if result[1] else None
                }
            else:
                self.logger.warning(f"Reactivation failed for project: {archived_project_id}")
                return {
                    'success': False,
                    'archived_project_id': archived_project_id,
                    'error': 'Reactivation function returned false'
                }
        
        except Exception as e:
            self.logger.error(f"Error reactivating project {archived_project_id}: {str(e)}")
            return {
                'success': False,
                'archived_project_id': archived_project_id,
                'error': str(e)
            }
    
    def validate_archive_eligibility(self, project_id: str, pg_hook) -> Dict:
        """
        Check if project is eligible for archival.
        
        Args:
            project_id: UUID of project
            pg_hook: PostgresHook instance
        
        Returns:
            Dict with eligibility status and reasons
        """
        sql = """
            SELECT 
                p.status,
                p.actual_end_date,
                (SELECT COUNT(*) FROM activity a
                 JOIN work_breakdown_structure wbs ON wbs.wbs_id = a.wbs_id
                 WHERE wbs.project_id = p.project_id
                   AND a.status NOT IN ('COMPLETED', 'CANCELLED')) AS incomplete_activities
            FROM projects_active p
            WHERE p.project_id = %s::UUID
        """
        
        result = pg_hook.get_first(sql, parameters=(project_id,))
        
        if not result:
            return {'eligible': False, 'reasons': ['Project not found']}
        
        status, actual_end, incomplete = result
        reasons = []
        
        if status not in ['COMPLETED', 'CANCELLED']:
            reasons.append(f'Project status is {status}, must be COMPLETED or CANCELLED')
        
        if not actual_end:
            reasons.append('Project has no actual end date')
        
        if incomplete > 0:
            reasons.append(f'{incomplete} activities are not completed')
        
        return {
            'eligible': len(reasons) == 0,
            'reasons': reasons
        }