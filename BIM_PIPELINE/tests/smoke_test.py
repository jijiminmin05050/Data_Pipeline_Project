#!/usr/bin/env python
"""
Simple Smoke Test
=================
Quick test to verify your setup is working before running full test suite.
"""

import sys
import os

# Add parent directory to path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

def test_imports():
    """Test that all modules can be imported."""
    print("Testing imports...")
    
    try:
        from airflow.plugins.extractors import ActiveProjectExtractor
        print("✓ ActiveProjectExtractor imported")
    except ImportError as e:
        print(f"✗ Failed to import ActiveProjectExtractor: {e}")
        return False
    
    try:
        from airflow.plugins.validators import SchemaValidator
        print("✓ SchemaValidator imported")
    except ImportError as e:
        print(f"✗ Failed to import SchemaValidator: {e}")
        return False
    
    try:
        from airflow.plugins.extractors import IFC_EXTRACTOR_AVAILABLE
        if IFC_EXTRACTOR_AVAILABLE:
            from airflow.plugins.extractors import IFCFileExtractor
            print("✓ IFCFileExtractor available")
        else:
            print("⚠ IFCFileExtractor not available (ifcopenshell not installed)")
    except ImportError as e:
        print(f"⚠ IFC extractor issue: {e}")
    
    return True


def test_extractor():
    """Test basic extractor functionality."""
    print("\nTesting extractor...")
    
    import json
    import tempfile
    from airflow.plugins.extractors import ActiveProjectExtractor
    
    # Create test data
    test_data = {
        "project_code": "SMOKE-TEST-001",
        "project_name": "Smoke Test Project",
        "status": "ACTIVE",
        "start_date": "2024-01-01",
        "planned_end_date": "2024-12-31",
        "wbs": [],
        "activities": [],
        "cost_items": [],
        "bim_elements": []
    }
    
    # Save to temp file
    with tempfile.NamedTemporaryFile(mode='w', suffix='.json', delete=False) as f:
        json.dump(test_data, f)
        temp_file = f.name
    
    try:
        # Test extraction
        extractor = ActiveProjectExtractor()
        result = extractor.extract(temp_file)
        
        if result['status'] == 'success':
            print("✓ Extractor works correctly")
            return True
        else:
            print(f"✗ Extractor failed: {result['error']}")
            return False
    
    except Exception as e:
        print(f"✗ Extractor error: {e}")
        return False
    
    finally:
        os.unlink(temp_file)


def test_validator():
    """Test basic validator functionality."""
    print("\nTesting validator...")
    
    from airflow.plugins.validators import SchemaValidator
    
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
    
    if result['is_valid']:
        print("✓ Validator works correctly")
        return True
    else:
        print(f"✗ Validator failed: {result['errors']}")
        return False


def test_groq_mock():
    """Test that Groq mocking works."""
    print("\nTesting Groq mock capability...")
    
    try:
        from unittest.mock import MagicMock, patch
        import json
        
        # Mock Groq
        with patch('groq.Groq') as mock_groq:
            mock_client = MagicMock()
            mock_groq.return_value = mock_client
            
            # Mock response
            mock_completion = MagicMock()
            mock_message = MagicMock()
            mock_message.content = json.dumps({
                "uniclass_ef": "EF_25_10",
                "confidence": 0.92
            })
            
            mock_choice = MagicMock()
            mock_choice.message = mock_message
            mock_completion.choices = [mock_choice]
            
            mock_client.chat.completions.create.return_value = mock_completion
            
            # Test
            try:
                from groq import Groq
                client = Groq()
                response = client.chat.completions.create(
                    model="llama-3.1-70b-versatile",
                    messages=[{"role": "user", "content": "test"}],
                    temperature=0.3,
                    max_tokens=3000
                )
                
                result = json.loads(response.choices[0].message.content)
                
                if result['uniclass_ef'] == 'EF_25_10':
                    print("✓ Groq mocking works")
                    return True
                else:
                    print("✗ Groq mock returned wrong data")
                    return False
            
            except ImportError:
                print("⚠ Groq not installed (OK for testing with mocks)")
                return True
    
    except Exception as e:
        print(f"✗ Groq mock error: {e}")
        return False


def main():
    """Run all smoke tests."""
    print("=" * 60)
    print("SMOKE TEST - BIM Pipeline")
    print("=" * 60)
    
    tests = [
        ("Import Test", test_imports),
        ("Extractor Test", test_extractor),
        ("Validator Test", test_validator),
        ("Groq Mock Test", test_groq_mock),
    ]
    
    results = []
    for name, test_func in tests:
        try:
            passed = test_func()
            results.append((name, passed))
        except Exception as e:
            print(f"✗ {name} crashed: {e}")
            results.append((name, False))
    
    # Summary
    print("\n" + "=" * 60)
    print("SUMMARY")
    print("=" * 60)
    
    for name, passed in results:
        status = "✓ PASS" if passed else "✗ FAIL"
        print(f"{name:30} {status}")
    
    print("=" * 60)
    
    all_passed = all(passed for _, passed in results)
    
    if all_passed:
        print("\n✓ All smoke tests passed!")
        print("You can now run the full test suite:")
        print("  python -m pytest tests/ -v")
        return 0
    else:
        print("\n✗ Some tests failed")
        print("Fix issues before running full test suite")
        return 1


if __name__ == '__main__':
    sys.exit(main())