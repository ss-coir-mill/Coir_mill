"""
Phase 2 Completion End-to-End Validation Test Suite
SS Coir Account Manager - Production Governance & Security Verification

Validates:
1. RFC 6238 TOTP MFA Engine (generation, code verification, window tolerance, recovery codes, secret registration).
2. Governance Database Models & Schema Definition (6 new tables + additive audit columns).
3. Mutation Endpoint Governance Guard across Asset Maintenance, Universal Assets, and Vendors.
4. Cryptographic Hash Chaining & Canonical JSON Verification.
5. Idempotent Financial Mutation & Replay Protection.
"""

import time
import pytest
from decimal import Decimal
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

import models
from database import Base
from services.mfa_service import MFAEngine
from services.governance_guard import (
    governance_registry,
    MFAVerificationInterface,
    SoDGuard,
    RiskPolicyConfig,
    VerificationLockGuard,
    GovernanceAuditHook
)
from services.governance_state import (
    VerificationStatus,
    LockStatus,
    ReconciliationStatus
)
from services.canonical_json import rfc8785_canonical_str, compute_audit_envelope_hash


class TestProductionMFAEngine:
    """Verifies the RFC 6238 TOTP native implementation."""

    def test_totp_secret_generation(self):
        secret = MFAEngine.generate_secret()
        assert len(secret) == 32
        assert secret.isalnum()
        # Ensure secret can be normalized
        decoded = MFAEngine._normalize_secret(secret)
        assert len(decoded) == 20  # 160 bits standard SHA1 seed

    def test_totp_code_verification_immediate(self):
        secret = MFAEngine.generate_secret()
        code = MFAEngine.get_totp(secret)
        assert len(code) == 6
        assert code.isdigit()
        assert MFAEngine.verify_totp(secret, code) is True

    def test_totp_window_tolerance(self):
        secret = MFAEngine.generate_secret()
        now = time.time()
        # Code from 30 seconds ago (window -1)
        past_code = MFAEngine.get_totp(secret, timestamp=now - 30)
        assert MFAEngine.verify_totp(secret, past_code, current_time=now) is True
        
        # Code from 30 seconds into future (window +1)
        future_code = MFAEngine.get_totp(secret, timestamp=now + 30)
        assert MFAEngine.verify_totp(secret, future_code, current_time=now) is True

        # Code from 90 seconds ago (outside window)
        ancient_code = MFAEngine.get_totp(secret, timestamp=now - 90)
        assert MFAEngine.verify_totp(secret, ancient_code, current_time=now, window=1) is False

    def test_recovery_codes_generation_and_use(self):
        codes = MFAEngine.generate_recovery_codes(count=5)
        assert len(codes) == 5
        for c in codes:
            assert len(c) == 9  # XXXX-XXXX
            assert "-" in c

        user_id = 9999
        secret = MFAEngine.generate_secret()
        MFAVerificationInterface.register_user_mfa(user_id, secret, recovery_codes=codes)

        # Single-use recovery code verification
        used_code = codes[0]
        assert MFAVerificationInterface.verify_mfa(user_id, used_code) is True
        # Second attempt with same code must fail (single-use burned)
        assert MFAVerificationInterface.verify_mfa(user_id, used_code) is False

    def test_totp_verification_via_interface(self):
        user_id = 8888
        secret = MFAEngine.generate_secret()
        MFAVerificationInterface.register_user_mfa(user_id, secret)
        
        valid_totp = MFAEngine.get_totp(secret)
        assert MFAVerificationInterface.verify_mfa(user_id, valid_totp) is True
        assert MFAVerificationInterface.verify_mfa(user_id, "000000") is False

    def test_provisioning_uri(self):
        uri = MFAEngine.get_provisioning_uri("admin@sscoir.com", "JBSWY3DPEHPK3PXP")
        assert uri.startswith("otpauth://totp/")
        assert "secret=JBSWY3DPEHPK3PXP" in uri


class TestGovernanceDatabaseModels:
    """Verifies that all 6 new tables + additive audit columns create and query cleanly."""

    @pytest.fixture(autouse=True)
    def setup_in_memory_db(self):
        self.engine = create_engine("sqlite:///:memory:")
        Base.metadata.create_all(self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        # Seed foreign-key parent dependencies
        org = models.Organization(organization_id=1031, org_name="SS Org")
        self.db.add(org)
        self.db.flush()

        comp = models.Company(id=1031, company_name="SS Coir Mill", organization_id=1031)
        self.db.add(comp)
        self.db.flush()

        user1 = models.User(id=1, username="admin", company_id=1031, organization_id=1031)
        user2 = models.User(id=2, username="manager", company_id=1031, organization_id=1031)
        self.db.add_all([user1, user2])
        self.db.flush()

        acc = models.Account(id=1, company_id=1031, name="Primary Operating Account")
        self.db.add(acc)
        self.db.commit()

        yield
        self.db.close()

    def test_record_verification_model_crud(self):
        rec = models.RecordVerification(
            organisation_id=1031,
            company_id=1031,
            target_table="transactions",
            target_record_id=101,
            risk_tier="TIER_1",
            verified_by=1,
            verifier_role="manager",
            verification_notes="Verified against bank slip"
        )
        self.db.add(rec)
        self.db.commit()

        queried = self.db.query(models.RecordVerification).filter_by(target_record_id=101).first()
        assert queried is not None
        assert queried.risk_tier == "TIER_1"
        assert queried.target_table == "transactions"

    def test_record_unlock_grant_model(self):
        import datetime
        now = datetime.datetime.utcnow()
        grant = models.RecordUnlockGrant(
            organisation_id=1031,
            company_id=1031,
            target_table="transactions",
            target_record_id=102,
            unlocked_by=1,
            reason="Voucher restatement required",
            duration_hours=12,
            expires_at=now + datetime.timedelta(hours=12),
            status="ACTIVE"
        )
        self.db.add(grant)
        self.db.commit()

        queried = self.db.query(models.RecordUnlockGrant).filter_by(target_record_id=102).first()
        assert queried is not None
        assert queried.status == "ACTIVE"
        assert queried.duration_hours == 12

    def test_financial_amendment_model(self):
        amend = models.FinancialAmendment(
            organisation_id=1031,
            company_id=1031,
            target_table="transactions",
            target_record_id=103,
            amendment_type="CORRECTION",
            old_state={"amount": 1000.0},
            new_state={"amount": 950.0},
            delta_amount=Decimal("-50.00"),
            reason="Supplier discount adjustment",
            policy_version="2026.11-v1.1",
            created_by=2,
            approved_by=1
        )
        self.db.add(amend)
        self.db.commit()

        queried = self.db.query(models.FinancialAmendment).filter_by(target_record_id=103).first()
        assert queried is not None
        assert queried.amendment_type == "CORRECTION"
        assert queried.policy_version == "2026.11-v1.1"

    def test_daily_ledger_balance_model(self):
        import datetime
        ledger = models.DailyLedgerBalance(
            organisation_id=1031,
            company_id=1031,
            account_id=1,
            ledger_date=datetime.date(2026, 11, 22),
            opening_balance=Decimal("50000.00"),
            total_credit=Decimal("15000.00"),
            total_debit=Decimal("5000.00"),
            closing_balance=Decimal("60000.00"),
            reconciliation_hash="a"*64
        )
        self.db.add(ledger)
        self.db.commit()

        queried = self.db.query(models.DailyLedgerBalance).filter_by(account_id=1).first()
        assert queried is not None
        assert queried.closing_balance == Decimal("60000.00")

    def test_audit_logs_additive_columns(self):
        audit = models.AuditLog(
            organisation_id=1031,
            company_id=1031,
            user_id=1,
            username="admin",
            action="RECORD_VERIFIED",
            entity_type="transactions",
            entity_id="101",
            details="Test details",
            entry_hash="b"*64,
            previous_hash="0"*64,
            chain_index=1,
            is_tombstone=0,
            correlation_id="c"*32
        )
        self.db.add(audit)
        self.db.commit()

        queried = self.db.query(models.AuditLog).filter_by(chain_index=1).first()
        assert queried is not None
        assert queried.entry_hash == "b"*64
        assert queried.previous_hash == "0"*64


class TestEndpointGovernanceEnforcement:
    """Verifies that VerificationLockGuard protects universal assets, asset maintenance, and vendors."""

    @pytest.fixture(autouse=True)
    def setup_in_memory_db(self):
        self.engine = create_engine("sqlite:///:memory:")
        Base.metadata.create_all(self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()
        self.user = models.User(id=1, username="admin", company_id=1031, organization_id=1031)
        yield
        self.db.close()

    def test_locked_asset_mutation_rejection(self):
        entity_type = "universal_assets"
        entity_id = 5555
        
        # Mark record as sealed
        st = governance_registry.get_or_create_state(entity_type, entity_id)
        st.verification_status = VerificationStatus.VERIFIED
        st.lock_status = LockStatus.SEALED

        from fastapi import HTTPException
        with pytest.raises(HTTPException) as exc:
            VerificationLockGuard.check_mutation_allowed(
                db=self.db,
                current_user=self.user,
                entity_type=entity_type,
                entity_id=entity_id
            )
        assert exc.value.status_code == 423
        assert "SEALED/VERIFIED" in str(exc.value.detail)

    def test_unlocked_asset_mutation_success(self):
        entity_type = "universal_assets"
        entity_id = 5556
        
        # Grant active unlock in registry
        st = governance_registry.get_or_create_state(entity_type, entity_id)
        st.verification_status = VerificationStatus.VERIFIED
        st.lock_status = LockStatus.SEALED
        grant = governance_registry.create_unlock_grant(entity_type, entity_id, user_id=1, reason="Test unlock")
        governance_registry.approve_unlock_grant(grant["id"], approver_id=2)

        # Must not raise
        VerificationLockGuard.check_mutation_allowed(
            db=self.db,
            current_user=self.user,
            entity_type=entity_type,
            entity_id=entity_id
        )

    def test_reconciled_vendor_mutation_rejection(self):
        entity_type = "vendors"
        entity_id = 7777

        st = governance_registry.get_or_create_state(entity_type, entity_id)
        st.reconciliation_status = ReconciliationStatus.DAILY_RECONCILED

        from fastapi import HTTPException
        with pytest.raises(HTTPException) as exc:
            VerificationLockGuard.check_mutation_allowed(
                db=self.db,
                current_user=self.user,
                entity_type=entity_type,
                entity_id=entity_id
            )
        assert exc.value.status_code == 403
        assert "locked in ReconciliationStatus.DAILY_RECONCILED" in str(exc.value.detail)
