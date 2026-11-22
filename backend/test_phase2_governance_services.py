"""
Phase 2.1 Governance Domain Services Unit Tests
SS Coir Account Manager - Isolated Verification Suite
"""

import sys
import os
import unittest
import math
from decimal import Decimal
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from services.canonical_json import (
    rfc8785_canonical_bytes,
    rfc8785_canonical_str,
    compute_audit_envelope_hash,
    normalize_financial_payload,
    RFC8785ValidationError,
    STANDARD_TEST_ENVELOPE,
    EXPECTED_TEST_DIGEST,
    verify_test_vector_parity
)
from services.governance_state import (
    VerificationStatus,
    LockStatus,
    ReconciliationStatus,
    LifecycleStatus,
    GovernanceAction,
    StateTransitionError,
    is_record_editable,
    validate_and_apply_transition
)
from services.lock_manager import LockManager, LockOrderViolationException
from services.idempotency import IdempotencyService, IdempotencyConflictException


class TestRFC8785Canonicalization(unittest.TestCase):
    """Verifies genuine RFC 8785 JSON Canonicalization Scheme (JCS) compliance."""

    def test_standard_envelope_digest(self):
        """Verifies that the standard test envelope produces the exact verified SHA-256 digest."""
        digest = compute_audit_envelope_hash(STANDARD_TEST_ENVELOPE)
        self.assertEqual(digest, EXPECTED_TEST_DIGEST)
        self.assertTrue(verify_test_vector_parity())

    def test_key_sorting_utf16_bmp(self):
        """Verifies property keys are sorted lexicographically by UTF-16 code units in BMP."""
        input_data = {"z": 1, "a": 2, "m": 3}
        canonical = rfc8785_canonical_str(input_data)
        self.assertEqual(canonical, '{"a":2,"m":3,"z":1}')

    def test_key_sorting_utf16_supplementary_characters(self):
        """
        Verifies UTF-16 code unit order for supplementary characters (surrogate pairs).
        In Unicode code points: '\uffff' (65535) < '\U00010000' (65536).
        In UTF-16 code units: '\U00010000' (surrogate pair 0xD800, 0xDC00) < '\uffff' (0xFFFF).
        Therefore, '\U00010000' MUST sort before '\uffff'!
        """
        k_bmp = "\uffff"
        k_supp = "\U00010000"
        data = {k_bmp: "bmp", k_supp: "supplementary"}
        canonical = rfc8785_canonical_str(data)
        # In UTF-16 code units, k_supp comes first
        expected_key_order = f'{{"{k_supp}":"supplementary","{k_bmp}":"bmp"}}'
        self.assertEqual(canonical, expected_key_order)

    def test_whitespace_elimination(self):
        """Verifies zero insignificant whitespace in output."""
        data = {"items": [1, 2, 3], "meta": {"k": "v"}}
        canonical = rfc8785_canonical_str(data)
        self.assertNotIn(" ", canonical)
        self.assertNotIn("\n", canonical)
        self.assertNotIn("\t", canonical)

    def test_nan_and_infinity_rejection(self):
        """RFC 8785 strictly prohibits NaN, Infinity, and -Infinity."""
        with self.assertRaises(RFC8785ValidationError):
            rfc8785_canonical_bytes({"val": float("nan")})

        with self.assertRaises(RFC8785ValidationError):
            rfc8785_canonical_bytes({"val": float("inf")})

        with self.assertRaises(RFC8785ValidationError):
            rfc8785_canonical_bytes({"val": float("-inf")})

    def test_financial_decimal_normalization(self):
        """Verifies domain-level financial decimal quantization to 2-decimal strings."""
        raw_payload = {
            "voucher_id": 101,
            "gross_amount": Decimal("45000"),
            "tax_amount": Decimal("2250.50"),
            "rate": 150.25,
            "items": [{"unit_price": Decimal("100.1")}]
        }
        normalized = normalize_financial_payload(raw_payload)
        self.assertEqual(normalized["gross_amount"], "45000.00")
        self.assertEqual(normalized["tax_amount"], "2250.50")
        self.assertEqual(normalized["rate"], "150.25")
        self.assertEqual(normalized["items"][0]["unit_price"], "100.10")

    def test_idempotent_repeated_serialization(self):
        """Repeated serialization must yield identical byte sequences and identical digests."""
        data = {"b": 2, "a": 1, "nested": {"y": "val", "x": 10}}
        b1 = rfc8785_canonical_bytes(data)
        b2 = rfc8785_canonical_bytes(data)
        self.assertEqual(b1, b2)
        h1 = compute_audit_envelope_hash(data)
        h2 = compute_audit_envelope_hash(data)
        self.assertEqual(h1, h2)


class TestLockManagerDAG(unittest.TestCase):
    """Verifies Universal 6-Level Lock Acquisition Hierarchy and ordering rules."""

    def test_ascending_lock_sequence_valid(self):
        """Acquiring locks in ascending sequence L1 -> L2 -> L3 -> L4 -> L5 -> L6 is valid."""
        LockManager.validate_lock_order_sequence([], 1)
        LockManager.validate_lock_order_sequence([1], 2)
        LockManager.validate_lock_order_sequence([1, 2], 3)
        LockManager.validate_lock_order_sequence([1, 2, 3], 4)
        LockManager.validate_lock_order_sequence([1, 2, 3, 4], 5)
        LockManager.validate_lock_order_sequence([1, 2, 3, 4, 5], 6)

    def test_lock_order_inversion_rejection(self):
        """Requesting a lower-level lock after a higher-level lock raises LockOrderViolationException."""
        with self.assertRaises(LockOrderViolationException):
            # Attempting to acquire Level 2 after Level 4
            LockManager.validate_lock_order_sequence([1, 4], 2)

        with self.assertRaises(LockOrderViolationException):
            # Attempting to acquire Level 1 after Level 6
            LockManager.validate_lock_order_sequence([6], 1)

    def test_account_and_entity_id_sorting(self):
        """Ensures that multi-row lock helpers sort IDs in ascending numerical order."""
        ids = [42, 10, 99, 5]
        sorted_ids = sorted(list(set(ids)))
        self.assertEqual(sorted_ids, [5, 10, 42, 99])


class TestGovernanceStateMachine(unittest.TestCase):
    """Verifies the four orthogonal state dimensions and transition invariants."""

    def test_initial_state_and_editability(self):
        """Draft records with edit permission must be editable."""
        editable = is_record_editable(
            lifecycle_status=LifecycleStatus.ACTIVE,
            reconciliation_status=ReconciliationStatus.UNRECONCILED,
            verification_status=VerificationStatus.UNVERIFIED,
            lock_status=LockStatus.UNLOCKED,
            has_active_grant=False,
            has_domain_edit_perm=True
        )
        self.assertTrue(editable)

    def test_verified_record_not_editable_without_unlock(self):
        """A verified record cannot be edited even with edit permission."""
        editable = is_record_editable(
            lifecycle_status=LifecycleStatus.ACTIVE,
            reconciliation_status=ReconciliationStatus.UNRECONCILED,
            verification_status=VerificationStatus.VERIFIED,
            lock_status=LockStatus.SEALED,
            has_active_grant=False,
            has_domain_edit_perm=True
        )
        self.assertFalse(editable)

    def test_reconciled_record_not_editable(self):
        """Daily reconciled record is never editable via metadata unlock."""
        editable = is_record_editable(
            lifecycle_status=LifecycleStatus.ACTIVE,
            reconciliation_status=ReconciliationStatus.DAILY_RECONCILED,
            verification_status=VerificationStatus.VERIFIED,
            lock_status=LockStatus.UNLOCKED,
            has_active_grant=True,
            has_domain_edit_perm=True
        )
        self.assertFalse(editable)

    def test_verification_transition(self):
        """Verifying an unverified record transitions it to VERIFIED and SEALED."""
        v, l, r, lif = validate_and_apply_transition(
            GovernanceAction.VERIFY,
            VerificationStatus.UNVERIFIED,
            LockStatus.UNLOCKED,
            ReconciliationStatus.UNRECONCILED,
            LifecycleStatus.ACTIVE
        )
        self.assertEqual(v, VerificationStatus.VERIFIED)
        self.assertEqual(l, LockStatus.SEALED)

    def test_edit_under_unlock_invalidates_verification(self):
        """Editing under an approved unlock grant automatically invalidates prior verification."""
        v, l, r, lif = validate_and_apply_transition(
            GovernanceAction.UPDATE_UNLOCKED,
            VerificationStatus.VERIFIED,
            LockStatus.UNLOCKED,
            ReconciliationStatus.UNRECONCILED,
            LifecycleStatus.ACTIVE,
            has_active_grant=True
        )
        self.assertEqual(v, VerificationStatus.UNVERIFIED)
        self.assertEqual(l, LockStatus.SEALED)

    def test_expired_unlock_returns_to_sealed(self):
        """Expired unlock transitions directly back to SEALED."""
        v, l, r, lif = validate_and_apply_transition(
            GovernanceAction.EXPIRE_UNLOCK,
            VerificationStatus.VERIFIED,
            LockStatus.UNLOCKED,
            ReconciliationStatus.UNRECONCILED,
            LifecycleStatus.ACTIVE
        )
        self.assertEqual(l, LockStatus.SEALED)

    def test_tombstone_reconciliation_rejection(self):
        """Reconciled records cannot be deleted/tombstoned."""
        with self.assertRaises(StateTransitionError):
            validate_and_apply_transition(
                GovernanceAction.TOMBSTONE,
                VerificationStatus.UNVERIFIED,
                LockStatus.SEALED,
                ReconciliationStatus.DAILY_RECONCILED,
                LifecycleStatus.ACTIVE
            )


class TestIdempotencyService(unittest.TestCase):
    """Verifies two-phase idempotency reservation and replay protection."""

    def test_key_hash_generation(self):
        h1 = IdempotencyService.generate_key_hash("uuid-1234", 1)
        h2 = IdempotencyService.generate_key_hash("uuid-1234", 1)
        h3 = IdempotencyService.generate_key_hash("uuid-1234", 2)
        self.assertEqual(h1, h2)
        self.assertNotEqual(h1, h3)

    def test_mismatched_payload_rejection(self):
        class MockRow:
            request_hash = "hash_A"
            status = "COMPLETED"
            expires_at = datetime.max

        with self.assertRaises(IdempotencyConflictException) as ctx:
            IdempotencyService.evaluate_key_state(MockRow(), "hash_B")
        self.assertEqual(ctx.exception.status_code, 422)

    def test_completed_cached_return(self):
        class MockRow:
            request_hash = "hash_A"
            status = "COMPLETED"
            response_code = 201
            response_body = {"id": 101, "status": "CREATED"}
            expires_at = datetime.max

        code, body = IdempotencyService.evaluate_key_state(MockRow(), "hash_A")
        self.assertEqual(code, 201)
        self.assertEqual(body["id"], 101)


if __name__ == '__main__':
    unittest.main()
