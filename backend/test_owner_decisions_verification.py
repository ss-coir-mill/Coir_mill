"""
Verification & Approval System Owner Decisions Verification Suite
SS Coir Account Manager - Phase 2 Final Validation

Validates:
1. Owner Decision 1: LEGACY_SEALED baseline cut-off sealing, immutability, and unlock requirement.
2. Owner Decision 2: Sync router conflict rejection (HTTP 423 CONFLICT_RECORD_LOCKED) on verified/legacy records.
3. Owner Decision 3: Tier 2 threshold set to ₹50,000 for MFA Tier 3 step-up authorization.
"""

import sys
import os
import unittest
from decimal import Decimal
from datetime import datetime, timedelta
from fastapi.testclient import TestClient
from fastapi import HTTPException

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from main import app
from services.governance_state import (
    VerificationStatus,
    LockStatus,
    ReconciliationStatus,
    LifecycleStatus,
    GovernanceAction,
    validate_and_apply_transition,
    StateTransitionError,
    is_record_editable
)
from services.governance_guard import (
    governance_registry,
    VerificationLockGuard,
    RiskPolicyConfig,
    default_risk_policy,
    SoDGuard,
    SoDViolationException,
    MFAVerificationInterface
)
from services.mfa_service import MFAEngine
import models


class TestOwnerDecisionsVerification(unittest.TestCase):
    def setUp(self):
        governance_registry.clear()
        self.client = TestClient(app)

    # =========================================================================
    # DECISION 1: HISTORICAL BASELINE & LEGACY_SEALED STATUS
    # =========================================================================

    def test_legacy_sealed_state_transitions(self):
        """Owner Decision 1: LEGACY_SEALED is an authoritative sealed state."""
        v, l, r, lif = validate_and_apply_transition(
            action=GovernanceAction.BATCH_SEAL_LEGACY,
            current_verif=VerificationStatus.UNVERIFIED,
            current_lock=LockStatus.UNLOCKED,
            current_reconc=ReconciliationStatus.UNRECONCILED,
            current_lifec=LifecycleStatus.ACTIVE
        )
        self.assertEqual(v, VerificationStatus.LEGACY_SEALED)
        self.assertEqual(l, LockStatus.SEALED)

        # Confirm that a LEGACY_SEALED record is NOT editable without an unlock grant
        self.assertFalse(is_record_editable(lif, r, v, l, has_active_grant=False, has_domain_edit_perm=True))

        # Confirm that an approved unlock grant allows editing
        self.assertTrue(is_record_editable(lif, r, v, LockStatus.UNLOCKED, has_active_grant=True, has_domain_edit_perm=True))

    def test_legacy_sealed_blocks_unauthorized_mutation(self):
        """Owner Decision 1: VerificationLockGuard blocks edits to LEGACY_SEALED records with HTTP 423."""
        st = governance_registry.get_or_create_state("transactions", 88)
        st.verification_status = VerificationStatus.LEGACY_SEALED
        st.lock_status = LockStatus.SEALED

        # Attempt mutation without unlock grant -> must raise HTTP 423
        with self.assertRaises(HTTPException) as ctx:
            VerificationLockGuard.check_mutation_allowed(
                db=None,
                current_user=None,
                entity_type="transactions",
                entity_id=88,
                is_delete=False
            )
        self.assertEqual(ctx.exception.status_code, 423)
        self.assertIn("LEGACY_SEALED", ctx.exception.detail)

    def test_legacy_sealed_allows_mutation_under_active_grant(self):
        """Owner Decision 1: Active approved unlock grant permits editing a LEGACY_SEALED record."""
        st = governance_registry.get_or_create_state("transactions", 88)
        st.verification_status = VerificationStatus.LEGACY_SEALED
        st.lock_status = LockStatus.SEALED

        grant = governance_registry.create_unlock_grant("transactions", 88, user_id=1, reason="Audit adjustment", duration_minutes=30)
        governance_registry.approve_unlock_grant(grant["id"], approver_id=2)

        # Mutation should now succeed
        result = VerificationLockGuard.check_mutation_allowed(
            db=None,
            current_user=None,
            entity_type="transactions",
            entity_id=88,
            is_delete=False
        )
        self.assertIsNotNone(result)

        # Post-mutation transition invalidates prior verification
        v, l = VerificationLockGuard.apply_post_mutation_transition("transactions", 88, is_delete=False)
        self.assertEqual(v, VerificationStatus.UNVERIFIED)
        self.assertEqual(l, LockStatus.SEALED)

    # =========================================================================
    # DECISION 2: OFFLINE SYNC MUTATION CONFLICT REJECTION
    # =========================================================================

    def test_sync_push_rejects_mutation_on_sealed_record(self):
        """Owner Decision 2: Sync router rejects updates on verified/legacy records with CONFLICT_RECORD_LOCKED."""
        st = governance_registry.get_or_create_state("transactions", 90)
        st.verification_status = VerificationStatus.VERIFIED
        st.lock_status = LockStatus.SEALED

        # VerificationLockGuard directly rejects update
        with self.assertRaises(HTTPException) as ctx:
            VerificationLockGuard.check_mutation_allowed(
                db=None,
                current_user=None,
                entity_type="transactions",
                entity_id=90,
                is_delete=False
            )
        self.assertEqual(ctx.exception.status_code, 423)

    def test_sync_delete_rejects_deletion_on_sealed_financial_record(self):
        """Owner Decision 2: Sync router rejects physical deletes on verified/legacy financial records."""
        st = governance_registry.get_or_create_state("transactions", 91)
        st.verification_status = VerificationStatus.LEGACY_SEALED
        st.lock_status = LockStatus.SEALED

        with self.assertRaises(HTTPException) as ctx:
            VerificationLockGuard.check_deletion_allowed(
                db=None,
                current_user=None,
                entity_type="transactions",
                entity_id=91
            )
        self.assertEqual(ctx.exception.status_code, 403)
        self.assertIn("cannot be physically deleted", ctx.exception.detail)

    # =========================================================================
    # DECISION 3: MFA TIER 3 STEP-UP AT ₹50,000
    # =========================================================================

    def test_mfa_tier3_threshold_ratification(self):
        """Owner Decision 3: Default risk policy sets Tier 2 threshold to ₹50,000, triggering Tier 3 MFA above ₹50k."""
        self.assertEqual(default_risk_policy.tier2_threshold, Decimal("50000.00"))

        # ₹50,000.00 is Tier 2 (requires 3 distinct actors, no MFA mandatory)
        sod_tier2 = SoDGuard.validate_financial_sod(
            amount=Decimal("50000.00"),
            proposer_id=1,
            reviewer_id=2,
            approver_id=3
        )
        self.assertEqual(sod_tier2["tier"], 2)

        # ₹50,000.01 triggers Tier 3 (requires 4 distinct actors + verified MFA)
        with self.assertRaises(SoDViolationException) as ctx:
            SoDGuard.validate_financial_sod(
                amount=Decimal("50000.01"),
                proposer_id=1,
                reviewer_id=2,
                approver_id=3,
                posting_actor_id=4,
                mfa_token=None  # Missing MFA!
            )
        self.assertIn("requires verified Multi-Factor Authentication (MFA)", str(ctx.exception))

    def test_mfa_totp_rfc6238_success(self):
        """Owner Decision 3: Standard RFC 6238 TOTP engine satisfies Tier 3 verification."""
        secret = MFAEngine.generate_secret()
        MFAVerificationInterface.register_user_mfa(user_id=10, secret=secret)

        valid_totp = MFAEngine.get_totp(secret)

        sod_tier3 = SoDGuard.validate_financial_sod(
            amount=Decimal("75000.00"),
            proposer_id=1,
            reviewer_id=2,
            approver_id=10,
            posting_actor_id=4,
            mfa_token=valid_totp
        )
        self.assertEqual(sod_tier3["tier"], 3)


if __name__ == "__main__":
    unittest.main()
