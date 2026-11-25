"""
Four-Dimensional Governance State Machine
SS Coir Account Manager - Phase 2 Verification & Record Locking
"""

from enum import Enum
from typing import Optional, Set


class VerificationStatus(str, Enum):
    UNVERIFIED = "UNVERIFIED"
    VERIFIED = "VERIFIED"
    LEGACY_SEALED = "LEGACY_SEALED"
    REJECTED = "REJECTED"


class LockStatus(str, Enum):
    UNLOCKED = "UNLOCKED"
    SEALED = "SEALED"


class ReconciliationStatus(str, Enum):
    UNRECONCILED = "UNRECONCILED"
    DAILY_RECONCILED = "DAILY_RECONCILED"
    PERIOD_CLOSED = "PERIOD_CLOSED"


class LifecycleStatus(str, Enum):
    ACTIVE = "ACTIVE"
    TOMBSTONED = "TOMBSTONED"


class GovernanceAction(str, Enum):
    CREATE = "CREATE"
    VERIFY = "VERIFY"
    BATCH_SEAL_LEGACY = "BATCH_SEAL_LEGACY"
    REJECT = "REJECT"
    UPDATE_DRAFT = "UPDATE_DRAFT"
    APPROVE_UNLOCK = "APPROVE_UNLOCK"
    EXPIRE_UNLOCK = "EXPIRE_UNLOCK"
    UPDATE_UNLOCKED = "UPDATE_UNLOCKED"
    RECONCILE_DAY = "RECONCILE_DAY"
    CLOSE_PERIOD = "CLOSE_PERIOD"
    TOMBSTONE = "TOMBSTONE"


class StateTransitionError(Exception):
    """Raised when an illegal or contradictory state transition is attempted."""
    pass


def is_record_editable(
    lifecycle_status: LifecycleStatus,
    reconciliation_status: ReconciliationStatus,
    verification_status: VerificationStatus,
    lock_status: LockStatus,
    has_active_grant: bool,
    has_domain_edit_perm: bool
) -> bool:
    """
    Evaluates server-side effective editability:
    1. Tombstoned records can never be edited.
    2. Reconciled or closed periods can never be edited via ordinary metadata unlock.
    3. User must hold domain edit permission.
    4. Must be an unverified draft OR hold an active approved unlock grant with UNLOCKED state.
    """
    if lifecycle_status != LifecycleStatus.ACTIVE:
        return False

    if reconciliation_status in (ReconciliationStatus.DAILY_RECONCILED, ReconciliationStatus.PERIOD_CLOSED):
        return False

    if not has_domain_edit_perm:
        return False

    # Unverified draft or rejected record awaiting correction
    if verification_status in (VerificationStatus.UNVERIFIED, VerificationStatus.REJECTED) and lock_status == LockStatus.UNLOCKED:
        return True

    if lock_status == LockStatus.UNLOCKED and has_active_grant:
        return True

    return False


def validate_and_apply_transition(
    action: GovernanceAction,
    current_verif: VerificationStatus,
    current_lock: LockStatus,
    current_reconc: ReconciliationStatus,
    current_lifec: LifecycleStatus,
    has_active_grant: bool = False
) -> tuple[VerificationStatus, LockStatus, ReconciliationStatus, LifecycleStatus]:
    """
    Validates and computes the new 4-dimensional state following a governance action.
    """
    if current_lifec == LifecycleStatus.TOMBSTONED:
        raise StateTransitionError("Tombstoned records are terminal and immutable.")

    if action == GovernanceAction.VERIFY:
        if current_verif not in (VerificationStatus.UNVERIFIED, VerificationStatus.REJECTED):
            raise StateTransitionError(f"Cannot verify record in state {current_verif}.")
        return (VerificationStatus.VERIFIED, LockStatus.SEALED, current_reconc, current_lifec)

    elif action == GovernanceAction.BATCH_SEAL_LEGACY:
        if current_verif not in (VerificationStatus.UNVERIFIED, VerificationStatus.LEGACY_SEALED):
            raise StateTransitionError(f"Cannot baseline seal record in state {current_verif}.")
        return (VerificationStatus.LEGACY_SEALED, LockStatus.SEALED, current_reconc, current_lifec)

    elif action == GovernanceAction.REJECT:
        if current_verif != VerificationStatus.UNVERIFIED:
            raise StateTransitionError(f"Cannot reject record in state {current_verif}.")
        # Rejected records unlock for originator rework
        return (VerificationStatus.REJECTED, LockStatus.UNLOCKED, current_reconc, current_lifec)

    elif action == GovernanceAction.UPDATE_DRAFT:
        if current_lock != LockStatus.UNLOCKED:
            raise StateTransitionError("Cannot update sealed record without active unlock grant.")
        # If updating a rejected record, it returns to UNVERIFIED draft state
        return (VerificationStatus.UNVERIFIED, LockStatus.UNLOCKED, current_reconc, current_lifec)

    elif action == GovernanceAction.APPROVE_UNLOCK:
        if current_reconc in (ReconciliationStatus.DAILY_RECONCILED, ReconciliationStatus.PERIOD_CLOSED):
            raise StateTransitionError("Cannot unlock daily-reconciled or period-closed records. Use financial contra-reversal.")
        if current_lock == LockStatus.UNLOCKED:
            raise StateTransitionError("Record is already unlocked.")
        return (current_verif, LockStatus.UNLOCKED, current_reconc, current_lifec)

    elif action == GovernanceAction.EXPIRE_UNLOCK:
        # Expired grants transition directly back to SEALED
        return (current_verif, LockStatus.SEALED, current_reconc, current_lifec)

    elif action == GovernanceAction.UPDATE_UNLOCKED:
        if current_lock != LockStatus.UNLOCKED or not has_active_grant:
            raise StateTransitionError("Record must have an active approved unlock grant to edit.")
        # Automatic verification invalidation rule: prior verification is revoked!
        return (VerificationStatus.UNVERIFIED, LockStatus.SEALED, current_reconc, current_lifec)

    elif action == GovernanceAction.RECONCILE_DAY:
        if current_reconc != ReconciliationStatus.UNRECONCILED:
            raise StateTransitionError(f"Record already in reconciliation state {current_reconc}.")
        # Daily reconciliation seals the record permanently
        return (current_verif, LockStatus.SEALED, ReconciliationStatus.DAILY_RECONCILED, current_lifec)

    elif action == GovernanceAction.CLOSE_PERIOD:
        # Year-end closing
        return (current_verif, LockStatus.SEALED, ReconciliationStatus.PERIOD_CLOSED, current_lifec)

    elif action == GovernanceAction.TOMBSTONE:
        if current_verif in (VerificationStatus.VERIFIED, VerificationStatus.LEGACY_SEALED):
            raise StateTransitionError("Verified or legacy-sealed records cannot be deleted/tombstoned. Must post reversal.")
        if current_reconc != ReconciliationStatus.UNRECONCILED:
            raise StateTransitionError("Reconciled records cannot be deleted/tombstoned.")
        return (current_verif, LockStatus.SEALED, current_reconc, LifecycleStatus.TOMBSTONED)

    raise StateTransitionError(f"Unknown governance action: {action}")
