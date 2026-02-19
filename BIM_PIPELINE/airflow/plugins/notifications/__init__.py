"""Notifications Package"""
from .email_alert import send_email_alert, send_classification_report_email

__all__ = [
    'send_email_alert',
    'send_classification_report_email'
]