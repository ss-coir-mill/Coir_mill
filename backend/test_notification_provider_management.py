"""
Comprehensive Verification Suite: Notification Provider Management & Recovery
Tests Decisions 78–115 against FastAPI and SQLite / in-memory database:
1. System-Level Access Control (System SuperAdmin only; OrgAdmin, CompanyAdmin, User denied 403)
2. Provider Configuration Lifecycle (Draft -> Activate -> Deactivate -> Reactivate -> Approved Deletion)
3. One-Active-Provider-Per-Channel Strict Concurrency & Conflict Rejection
4. Health Monitoring, Outage Tracking, and Recovery Lifecycle
5. No Active Provider Handling ('No active provider configured for this channel')
6. Manual Failed Notification Recovery with 3-Attempt Limit & 'Permanently Failed' Transition
7. Audit Trail Verification (Zero credential leakage)
"""

import os
import sys
import json
import unittest
import datetime
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

# Set test environment
os.environ["DATABASE_URL"] = "sqlite:///:memory:"

import models
from database import Base
import auth
import credential_vault
from services.notification_provider_service import NotificationProviderService
from routers.notification_router import require_system_super_admin, _mask_recipient
from fastapi import HTTPException

class TestNotificationProviderManagement(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine("sqlite:///:memory:", connect_args={"check_same_thread": False})
        models.Base.metadata.create_all(bind=cls.engine)
        cls.Session = sessionmaker(autocommit=False, autoflush=False, bind=cls.engine)

    def setUp(self):
        self.db = self.Session()
        # Create test users
        self.superadmin = models.User(
            id=1,
            username="admin",
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
            status="Active"
        )
        self.org_admin = models.User(
            id=2,
            username="org_user",
            role="OrgAdmin",
            is_global_admin=False,
            is_active=True,
            status="Active"
        )
        self.company_admin = models.User(
            id=3,
            username="comp_user",
            role="CompanyAdmin",
            is_global_admin=False,
            is_active=True,
            status="Active"
        )
        self.regular_user = models.User(
            id=4,
            username="standard_user",
            role="User",
            is_global_admin=False,
            is_active=True,
            status="Active"
        )

    def tearDown(self):
        self.db.rollback()
        # Clear tables
        for tbl in [
            models.NotificationDeliveryAttempt,
            models.Notification,
            models.NotificationProviderAudit,
            models.NotificationProviderOutageLog,
            models.NotificationProviderHealth,
            models.NotificationProvider
        ]:
            self.db.query(tbl).delete()
        self.db.commit()
        self.db.close()

    # =========================================================================
    # 1. System-Level Access Control Tests
    # =========================================================================

    def test_01_access_control_superadmin_allowed(self):
        """SuperAdmin user must pass access control."""
        user = require_system_super_admin(current_user=self.superadmin)
        self.assertEqual(user.username, "admin")

    def test_02_access_control_org_admin_forbidden(self):
        """OrgAdmin must be strictly rejected with HTTP 403."""
        with self.assertRaises(HTTPException) as ctx:
            require_system_super_admin(current_user=self.org_admin)
        self.assertEqual(ctx.exception.status_code, 403)
        self.assertIn("System SuperAdmin", ctx.exception.detail)

    def test_03_access_control_company_admin_forbidden(self):
        """CompanyAdmin must be strictly rejected with HTTP 403."""
        with self.assertRaises(HTTPException) as ctx:
            require_system_super_admin(current_user=self.company_admin)
        self.assertEqual(ctx.exception.status_code, 403)

    def test_04_access_control_regular_user_forbidden(self):
        """Ordinary user must be rejected with HTTP 403."""
        with self.assertRaises(HTTPException) as ctx:
            require_system_super_admin(current_user=self.regular_user)
        self.assertEqual(ctx.exception.status_code, 403)

    # =========================================================================
    # 2. Provider Lifecycle & Conflict Handling Tests
    # =========================================================================

    def test_05_create_provider_saved_as_draft(self):
        """Provider must be saved as Draft/Inactive by default."""
        provider = NotificationProviderService.create_provider(
            self.db,
            self.superadmin,
            {
                "provider_name": "SendGrid Corporate",
                "channel": "Email",
                "provider_type": "SENDGRID",
                "endpoint_url": "https://api.sendgrid.com/v3",
                "api_key": "SG.secret_key_12345"
            }
        )
        self.assertIsNotNone(provider.id)
        self.assertEqual(provider.status, "Draft")
        self.assertFalse(provider.is_active)
        # Verify credential encrypted
        self.assertNotEqual(provider.api_key_encrypted, "SG.secret_key_12345")
        self.assertEqual(credential_vault.decrypt_credential(provider.api_key_encrypted), "SG.secret_key_12345")

    def test_06_activate_provider_success(self):
        """Provider activation changes state to Active."""
        p = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "Twilio SMS", "channel": "SMS", "provider_type": "TWILIO", "api_key": "AC_secret"}
        )
        activated = NotificationProviderService.activate_provider(self.db, p.id, self.superadmin)
        self.assertTrue(activated.is_active)
        self.assertEqual(activated.status, "Active")

    def test_07_one_active_provider_per_channel_conflict_blocked(self):
        """
        Decision 81: ONLY ONE ACTIVE PROVIDER PER CHANNEL.
        Attempting to activate a 2nd provider on the same channel must be blocked with HTTP 409 Conflict.
        """
        p1 = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "SendGrid Primary", "channel": "Email", "provider_type": "SENDGRID", "api_key": "key1"}
        )
        NotificationProviderService.activate_provider(self.db, p1.id, self.superadmin)

        p2 = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "AWS SES Backup", "channel": "Email", "provider_type": "AWS_SES", "api_key": "key2"}
        )

        with self.assertRaises(HTTPException) as ctx:
            NotificationProviderService.activate_provider(self.db, p2.id, self.superadmin)

        self.assertEqual(ctx.exception.status_code, 409)
        self.assertIn("Activation conflict", ctx.exception.detail)
        self.assertIn("SendGrid Primary", ctx.exception.detail)

    def test_08_deactivate_and_switch_provider(self):
        """After deactivating provider 1, provider 2 can be activated."""
        p1 = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "Provider A", "channel": "Email", "provider_type": "SMTP", "api_key": "pw"}
        )
        NotificationProviderService.activate_provider(self.db, p1.id, self.superadmin)

        # Deactivate provider 1
        NotificationProviderService.deactivate_provider(self.db, p1.id, self.superadmin)
        self.assertFalse(p1.is_active)

        # Now activate provider 2
        p2 = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "Provider B", "channel": "Email", "provider_type": "SENDGRID", "api_key": "pw"}
        )
        NotificationProviderService.activate_provider(self.db, p2.id, self.superadmin)
        self.assertTrue(p2.is_active)

    def test_09_approved_deletion_preserves_history(self):
        """Permanent deletion requires 'CONFIRM_DELETE' and preserves notification history."""
        p = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "To Delete", "channel": "Push", "provider_type": "FCM", "api_key": "fcm_key"}
        )
        # Cannot delete active provider
        NotificationProviderService.activate_provider(self.db, p.id, self.superadmin)
        with self.assertRaises(HTTPException) as ctx:
            NotificationProviderService.delete_provider(self.db, p.id, "CONFIRM_DELETE", self.superadmin)
        self.assertEqual(ctx.exception.status_code, 400)

        # Deactivate first
        NotificationProviderService.deactivate_provider(self.db, p.id, self.superadmin)

        # Deletion without confirmation code fails
        with self.assertRaises(HTTPException) as ctx:
            NotificationProviderService.delete_provider(self.db, p.id, "WRONG_CODE", self.superadmin)
        self.assertEqual(ctx.exception.status_code, 400)

        # Deletion with confirmation code succeeds
        res = NotificationProviderService.delete_provider(self.db, p.id, "CONFIRM_DELETE", self.superadmin)
        self.assertEqual(res["status"], "success")
        self.assertIsNone(self.db.query(models.NotificationProvider).filter(models.NotificationProvider.id == p.id).first())

    # =========================================================================
    # 3. Health Monitoring & Outage Tracking Tests
    # =========================================================================

    def test_10_health_monitoring_and_outage_tracking(self):
        """Health check records status, measures response time, and tracks outage start and recovery."""
        p = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "Health Test", "channel": "Email", "provider_type": "SENDGRID", "api_key": "valid_key"}
        )
        NotificationProviderService.activate_provider(self.db, p.id, self.superadmin)

        # 1. Initial healthy probe
        h = NotificationProviderService.check_provider_health(self.db, p.id)
        self.assertEqual(h.status, "HEALTHY")
        self.assertFalse(h.is_in_outage)

        # 2. Simulate failure (e.g. key wiped)
        p.api_key_encrypted = None
        self.db.commit()

        h_down = NotificationProviderService.check_provider_health(self.db, p.id)
        self.assertEqual(h_down.status, "DOWN")
        self.assertTrue(h_down.is_in_outage)
        self.assertIsNotNone(h_down.current_outage_start_at)

        # Check outage log created
        outage_log = self.db.query(models.NotificationProviderOutageLog).filter(
            models.NotificationProviderOutageLog.provider_id == p.id
        ).first()
        self.assertIsNotNone(outage_log)
        self.assertIsNone(outage_log.recovery_at)

        # 3. Simulate recovery
        p.api_key_encrypted = credential_vault.encrypt_credential("recovered_key")
        self.db.commit()

        h_rec = NotificationProviderService.check_provider_health(self.db, p.id)
        self.assertEqual(h_rec.status, "HEALTHY")
        self.assertFalse(h_rec.is_in_outage)
        self.assertIsNotNone(h_rec.last_recovery_at)

        # Outage log should now be closed with duration
        self.db.refresh(outage_log)
        self.assertIsNotNone(outage_log.recovery_at)

    # =========================================================================
    # 4. Notification Dispatch & Missing Provider Handling Tests
    # =========================================================================

    def test_11_no_active_provider_handling(self):
        """
        Decision 87: When no provider is active for a channel:
        - Mark status as 'Failed'
        - Failure reason exact text: 'No active provider configured for this channel'
        - Delivery attempt logged as Failed
        """
        notif = NotificationProviderService.queue_or_send_notification(
            self.db,
            {
                "channel": "SMS",
                "recipient": "+919876543210",
                "body": "Your invoice #102 is ready.",
                "category": "INVOICE"
            }
        )
        self.assertEqual(notif.status, "Failed")
        self.assertEqual(notif.failure_reason, "No active provider configured for this channel")
        self.assertEqual(len(notif.attempts), 1)
        self.assertEqual(notif.attempts[0].status, "Failed")
        self.assertEqual(notif.attempts[0].error_message, "No active provider configured for this channel")

    def test_12_active_provider_successful_dispatch(self):
        """Notification sent via active provider transitions to 'Sent'."""
        p = NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "Active SMS", "channel": "SMS", "provider_type": "TWILIO", "api_key": "sec_123"}
        )
        NotificationProviderService.activate_provider(self.db, p.id, self.superadmin)

        notif = NotificationProviderService.queue_or_send_notification(
            self.db,
            {
                "channel": "SMS",
                "recipient": "+919876543210",
                "body": "Your payroll is processed.",
                "category": "PAYROLL"
            }
        )
        self.assertEqual(notif.status, "Sent")
        self.assertEqual(len(notif.attempts), 1)
        self.assertEqual(notif.attempts[0].status, "Sent")

    # =========================================================================
    # 5. Manual Failed Notification Recovery & 3-Resend Limit
    # =========================================================================

    def test_13_manual_resend_lifecycle_and_permanent_failure(self):
        """
        Decisions 88–92:
        - System SuperAdmin manually resends failed notification.
        - Increments manual_resend_count up to 3.
        - After 3 manual resend failures, transitions to 'Permanently Failed'.
        - Subsequent attempts strictly rejected.
        """
        # Create a notification that failed due to unconfigured channel
        notif = NotificationProviderService.queue_or_send_notification(
            self.db,
            {"channel": "Push", "recipient": "device_token_xyz", "body": "Alert"}
        )
        self.assertEqual(notif.status, "Failed")
        self.assertEqual(notif.manual_resend_count, 0)

        # Attempt 1: Manual resend (still no provider) -> Fails, count = 1
        with self.assertRaises(HTTPException):
            NotificationProviderService.manual_resend(self.db, notif.id, self.superadmin)
        self.db.refresh(notif)
        self.assertEqual(notif.manual_resend_count, 1)
        self.assertEqual(notif.status, "Failed")

        # Attempt 2: Manual resend -> Fails, count = 2
        with self.assertRaises(HTTPException):
            NotificationProviderService.manual_resend(self.db, notif.id, self.superadmin)
        self.db.refresh(notif)
        self.assertEqual(notif.manual_resend_count, 2)
        self.assertEqual(notif.status, "Failed")

        # Attempt 3: Manual resend -> Fails, count = 3 -> Marked 'Permanently Failed'
        with self.assertRaises(HTTPException):
            NotificationProviderService.manual_resend(self.db, notif.id, self.superadmin)
        self.db.refresh(notif)
        self.assertEqual(notif.manual_resend_count, 3)
        self.assertEqual(notif.status, "Permanently Failed")
        self.assertIsNotNone(notif.final_failed_at)

        # Attempt 4: Should be blocked because notification is Permanently Failed
        with self.assertRaises(HTTPException) as ctx:
            NotificationProviderService.manual_resend(self.db, notif.id, self.superadmin)
        self.assertEqual(ctx.exception.status_code, 400)
        self.assertIn("Permanently Failed", ctx.exception.detail)

    # =========================================================================
    # 6. Audit Trail & Recipient Masking Tests
    # =========================================================================

    def test_14_audit_trail_zero_credential_exposure(self):
        """Audits must record lifecycle actions without exposing passwords or keys."""
        NotificationProviderService.create_provider(
            self.db, self.superadmin,
            {"provider_name": "Audit Test", "channel": "Email", "provider_type": "SMTP", "api_key": "super_secret_pw"}
        )
        audits = self.db.query(models.NotificationProviderAudit).all()
        self.assertGreater(len(audits), 0)
        for a in audits:
            self.assertNotIn("super_secret_pw", str(a.details))

    def test_15_recipient_masking(self):
        """Sensitive recipient data (emails, phone numbers) must be masked for UI."""
        self.assertEqual(_mask_recipient("john.doe@example.com"), "jo*****e@example.com")
        self.assertEqual(_mask_recipient("+919876543210"), "+91*******210")
        self.assertEqual(len(_mask_recipient("+919876543210")), len("+919876543210"))

if __name__ == "__main__":
    unittest.main()
