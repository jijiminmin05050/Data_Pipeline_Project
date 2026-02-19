"""
Base Extractor Module
======================
Purpose: Abstract base class for all data extractors
Pattern: Template Method + Strategy
Author: BIM Pipeline Team
Version: 1.0
"""

from abc import ABC, abstractmethod
from typing import Dict, List, Any, Optional
import logging
from datetime import datetime
import json
import os


class BaseExtractor(ABC):
    """
    Abstract base class for data extraction from various sources.
    
    Implements Template Method pattern for extraction workflow:
    1. Validate input
    2. Extract data
    3. Transform data
    4. Validate output
    
    Example:
        class MyExtractor(BaseExtractor):
            def _validate_input(self, source, **kwargs):
                return os.path.exists(source)
            
            def _extract_data(self, source, **kwargs):
                with open(source, 'r') as f:
                    return json.load(f)
            
            def _transform_data(self, raw_data, **kwargs):
                return {'records': [raw_data]}
        
        extractor = MyExtractor()
        result = extractor.extract('/path/to/file.json')
    """
    
    def __init__(self, pg_hook=None):
        """
        Initialize extractor with database connection.
        
        Args:
            pg_hook: PostgresHook instance for database operations (optional)
        """
        self.pg_hook = pg_hook
        self.logger = logging.getLogger(self.__class__.__name__)
        self.extraction_metadata = {
            'extractor': self.__class__.__name__,
            'started_at': None,
            'completed_at': None,
            'records_extracted': 0,
            'errors': []
        }
    
    def extract(self, source: Any, **kwargs) -> Dict[str, Any]:
        """
        Main extraction workflow (Template Method).
        
        This is the main entry point for all extractors. It orchestrates
        the extraction process through several steps.
        
        Args:
            source: Data source (file path, database query, API endpoint, etc.)
            **kwargs: Additional extraction parameters
        
        Returns:
            Dict containing:
                - data: Extracted and transformed data
                - metadata: Extraction metadata (timing, counts, errors)
                - status: 'success' or 'failed'
                - error: Error message if failed
        
        Example:
            result = extractor.extract('/path/to/file.json')
            if result['status'] == 'success':
                data = result['data']
                print(f"Extracted {result['metadata']['records_extracted']} records")
        """
        self.extraction_metadata['started_at'] = datetime.now()
        
        try:
            # Step 1: Validate input
            self.logger.info(f"Validating input source: {source}")
            if not self._validate_input(source, **kwargs):
                raise ValueError(f"Input validation failed for: {source}")
            
            # Step 2: Extract raw data
            self.logger.info(f"Extracting data from: {source}")
            raw_data = self._extract_data(source, **kwargs)
            
            # Step 3: Transform data
            self.logger.info(f"Transforming extracted data")
            transformed_data = self._transform_data(raw_data, **kwargs)
            
            # Step 4: Validate output
            self.logger.info(f"Validating extracted data")
            if not self._validate_output(transformed_data):
                raise ValueError("Output validation failed")
            
            # Update metadata
            self.extraction_metadata['records_extracted'] = len(
                transformed_data.get('records', [])
            )
            self.extraction_metadata['completed_at'] = datetime.now()
            
            self.logger.info(
                f"Extraction successful: {self.extraction_metadata['records_extracted']} records"
            )
            
            return {
                'data': transformed_data,
                'metadata': self.extraction_metadata,
                'status': 'success'
            }
        
        except Exception as e:
            self.logger.error(f"Extraction failed: {str(e)}", exc_info=True)
            self.extraction_metadata['errors'].append(str(e))
            self.extraction_metadata['completed_at'] = datetime.now()
            
            return {
                'data': None,
                'metadata': self.extraction_metadata,
                'status': 'failed',
                'error': str(e)
            }
    
    @abstractmethod
    def _validate_input(self, source: Any, **kwargs) -> bool:
        """
        Validate input source before extraction.
        
        This method should be implemented by subclasses to check if the
        input source is valid and accessible.
        
        Args:
            source: Data source to validate
            **kwargs: Additional validation parameters
        
        Returns:
            bool: True if valid, False otherwise
        
        Example:
            def _validate_input(self, source, **kwargs):
                return os.path.exists(source) and source.endswith('.json')
        """
        pass
    
    @abstractmethod
    def _extract_data(self, source: Any, **kwargs) -> Any:
        """
        Extract raw data from source.
        
        This method should be implemented by subclasses to perform the
        actual data extraction.
        
        Args:
            source: Data source
            **kwargs: Extraction parameters
        
        Returns:
            Raw extracted data (any format)
        
        Example:
            def _extract_data(self, source, **kwargs):
                with open(source, 'r') as f:
                    return json.load(f)
        """
        pass
    
    @abstractmethod
    def _transform_data(self, raw_data: Any, **kwargs) -> Dict[str, Any]:
        """
        Transform raw data into standardized format.
        
        This method should be implemented by subclasses to convert raw
        extracted data into a standardized format.
        
        Args:
            raw_data: Raw extracted data
            **kwargs: Transformation parameters
        
        Returns:
            Transformed data in standard format with 'records' key
        
        Example:
            def _transform_data(self, raw_data, **kwargs):
                return {
                    'records': [
                        {'id': item['id'], 'name': item['name']}
                        for item in raw_data
                    ]
                }
        """
        pass
    
    def _validate_output(self, transformed_data: Dict[str, Any]) -> bool:
        """
        Validate transformed data before returning.
        
        Default implementation checks for required 'records' key.
        Override for custom validation.
        
        Args:
            transformed_data: Transformed data to validate
        
        Returns:
            bool: True if valid, False otherwise
        """
        if not isinstance(transformed_data, dict):
            self.logger.error("Transformed data must be a dictionary")
            return False
        
        if 'records' not in transformed_data:
            self.logger.error("Transformed data must contain 'records' key")
            return False
        
        if not isinstance(transformed_data['records'], list):
            self.logger.error("'records' must be a list")
            return False
        
        return True
    
    def get_extraction_stats(self) -> Dict[str, Any]:
        """
        Get extraction statistics.
        
        Returns:
            Dict containing:
                - extractor: Name of extractor class
                - records_extracted: Number of records extracted
                - duration_seconds: Time taken for extraction
                - errors_count: Number of errors
                - errors: List of error messages
        """
        if self.extraction_metadata['started_at'] and self.extraction_metadata['completed_at']:
            duration = (
                self.extraction_metadata['completed_at'] - 
                self.extraction_metadata['started_at']
            ).total_seconds()
        else:
            duration = None
        
        return {
            'extractor': self.extraction_metadata['extractor'],
            'records_extracted': self.extraction_metadata['records_extracted'],
            'duration_seconds': duration,
            'errors_count': len(self.extraction_metadata['errors']),
            'errors': self.extraction_metadata['errors']
        }
    
    def log_extraction(self, extraction_type: str, source_info: str) -> None:
        """
        Log extraction to database for audit trail.
        
        Args:
            extraction_type: Type of extraction (e.g., 'active_project', 'archived_project')
            source_info: Information about the data source
        """
        if not self.pg_hook:
            self.logger.warning("No database connection - skipping extraction log")
            return
        
        try:
            sql = """
                INSERT INTO log_file_processing (
                    file_path,
                    file_name,
                    stage_name,
                    stage_status,
                    records_processed,
                    error_message,
                    started_at,
                    completed_at
                ) VALUES (
                    %(source_info)s,
                    %(extraction_type)s,
                    'extraction',
                    %(status)s,
                    %(records)s,
                    %(errors)s,
                    %(started_at)s,
                    %(completed_at)s
                )
            """
            
            self.pg_hook.run(
                sql,
                parameters={
                    'source_info': source_info,
                    'extraction_type': extraction_type,
                    'status': 'COMPLETED' if not self.extraction_metadata['errors'] else 'FAILED',
                    'records': self.extraction_metadata['records_extracted'],
                    'errors': json.dumps(self.extraction_metadata['errors']),
                    'started_at': self.extraction_metadata['started_at'],
                    'completed_at': self.extraction_metadata['completed_at']
                }
            )
            
            self.logger.info("Extraction logged to database")
        
        except Exception as e:
            self.logger.error(f"Failed to log extraction: {str(e)}")


class FileExtractor(BaseExtractor):
    """
    Base class for file-based extractors (JSON, XML, CSV, etc.).
    
    Provides common file validation logic.
    
    Example:
        class JSONExtractor(FileExtractor):
            def _extract_data(self, source, **kwargs):
                with open(source, 'r') as f:
                    return json.load(f)
    """
    
    def _validate_input(self, source: str, **kwargs) -> bool:
        """Validate that file exists and is readable."""
        if not isinstance(source, str):
            self.logger.error("Source must be a file path string")
            return False
        
        if not os.path.exists(source):
            self.logger.error(f"File does not exist: {source}")
            return False
        
        if not os.access(source, os.R_OK):
            self.logger.error(f"File is not readable: {source}")
            return False
        
        file_size = os.path.getsize(source)
        if file_size == 0:
            self.logger.error(f"File is empty: {source}")
            return False
        
        # Check file size limit (default 1GB)
        max_size = kwargs.get('max_file_size', 1024 * 1024 * 1024)
        if file_size > max_size:
            self.logger.error(
                f"File too large: {file_size} bytes (max: {max_size} bytes)"
            )
            return False
        
        return True


class DatabaseExtractor(BaseExtractor):
    """
    Base class for database-based extractors.
    
    Provides common database query validation and execution logic.
    
    Example:
        class ProjectExtractor(DatabaseExtractor):
            def _transform_data(self, raw_data, **kwargs):
                return {
                    'records': [
                        {'id': row[0], 'name': row[1]}
                        for row in raw_data
                    ]
                }
    """
    
    def __init__(self, pg_hook):
        """
        Initialize database extractor.
        
        Args:
            pg_hook: PostgresHook instance (required for database extractors)
        """
        if not pg_hook:
            raise ValueError("pg_hook is required for DatabaseExtractor")
        
        super().__init__(pg_hook)
    
    def _validate_input(self, source: str, **kwargs) -> bool:
        """Validate SQL query."""
        if not isinstance(source, str):
            self.logger.error("Source must be a SQL query string")
            return False
        
        if not source.strip():
            self.logger.error("SQL query cannot be empty")
            return False
        
        # Basic SQL injection prevention
        dangerous_keywords = ['DROP', 'DELETE', 'TRUNCATE', 'ALTER', 'CREATE']
        query_upper = source.upper()
        
        for keyword in dangerous_keywords:
            if keyword in query_upper and not kwargs.get('allow_ddl', False):
                self.logger.error(f"Potentially dangerous SQL keyword: {keyword}")
                return False
        
        if not query_upper.strip().startswith('SELECT'):
            self.logger.error("Query must be a SELECT statement")
            return False
        
        return True
    
    def _extract_data(self, source: str, **kwargs) -> List:
        """
        Execute SQL query and return results.
        
        Args:
            source: SQL query string
            **kwargs: 
                - parameters: Query parameters for parameterized queries
                - columns: Column names for result dict mapping
        
        Returns:
            List of tuples or dicts (if columns provided)
        """
        parameters = kwargs.get('parameters', None)
        columns = kwargs.get('columns', None)
        
        # Execute query
        if parameters:
            results = self.pg_hook.get_records(source, parameters=parameters)
        else:
            results = self.pg_hook.get_records(source)
        
        # Convert to list of dicts if column names provided
        if columns:
            return [
                dict(zip(columns, row))
                for row in results
            ]
        
        return results