"""
Governance API Router
SS Coir Account Manager - Phase 2.2A Centralized Governance & Record Locking

Exposes endpoints for:
- Record Verification & State Inspection
- Unlock Grant Requests & Approvals
- Risk-Tiered Financial Amendment Lifecycle (Propose, Review, Approve, Reject)
- Separation of Duties Enforcement
"""

from typing import Optional, Dict, Any, List
from fastapi import APIRouter, Depends, HTTPException, status, Header
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import text
from datetime import datetime, timedelta

import models
import auth
from tenant_db_manager import get_tenant_db, get_registry_db
from rbac import require_permission, RBACService
from services.governance_state import (
    VerificationStatus,
    LockStatus,
    ReconciliationStatus,
    LifecycleStatus,
    GovernanceAction,
    validate_and_apply_transition,
    StateTransitionError
)
from services.tenant_guard import TenantGuard
from services.governance_guard import (
    governance_registry,
    VerificationLockGuard,
    GovernanceAuditHook,
    SoDGuard,
    SoDViolationException
)
from services.policy_resolver import VerificationPolicyResolver, TABLE_MAPPINGS
import json

router = APIRouter(prefix="/governance", tags=["governance"])


# --- Schemas ---

class UnlockRequestSchema(BaseModel):
    entity_type: str
    entity_id: int
    reason: str
    duration_minutes: int = Field(default=30, ge=5, le=1440)


class UnlockApproveSchema(BaseModel):
    grant_id: int


class AmendmentProposeSchema(BaseModel):
    entity_type: str
    entity_id: int
    proposed_changes: Dict[str, Any]
    reason: str
    amount: float = Field(default=0.0, ge=0.0)
    operation_code: Optional[str] = None
    currency: str = "INR"


class AmendmentReviewSchema(BaseModel):
    amendment_id: int
    comments: Optional[str] = None


class AmendmentApproveSchema(BaseModel):
    amendment_id: int
    notes: Optional[str] = None
    posting_actor_id: Optional[int] = None
    mfa_token: Optional[str] = None


class AmendmentRejectSchema(BaseModel):
    amendment_id: int
    reason: str


class BulkVerifySchema(BaseModel):
    entity_type: str
    entity_ids: List[int]


class BatchSealLegacySchema(BaseModel):
    cutoff_date: str = Field(default="2026-11-22T23:59:59")
    entity_types: List[str] = Field(default=["transactions", "wage_records", "payrolls", "raw_material_purchases", "invoices", "gst_invoices"])
    reason: str = Field(default="Administrative baseline cut-off seal (Owner Decision 1)")


def _get_entity_creator_id(db: Session, entity_type: str, entity_id: int) -> Optional[int]:
    """Inspects created_by column to enforce Separation of Duties (Anti-Self Verification)."""
    try:
        row = db.execute(text(f"SELECT created_by FROM `{entity_type}` WHERE id = :id LIMIT 1"), {"id": entity_id}).fetchone()
        if row and row[0]:
            return int(row[0])
    except Exception:
        pass
    return None


def _check_verification_permission(user: models.User, company_id: int, entity_type: str, reg_db: Session):
    """Enforces role-based permission for verifying specific module entities."""
    role_name = getattr(user, "role", "").lower()
    if role_name in ("super_admin", "superadmin", "ceo", "admin", "owner", "org_admin", "orgadmin", "manager") or RBACService.is_system_admin_user(reg_db, user):
        return

    # Check overarching governance verification permissions
    if (RBACService.has_permission(reg_db, user, company_id, "governance.verification.action", "verify") or
        RBACService.has_permission(reg_db, user, company_id, "governance.verification.view", "view") or
        RBACService.has_permission(reg_db, user, company_id, "governance", "verify") or
        RBACService.has_permission(reg_db, user, company_id, "governance", "manage")):
        return

    # Check if user is an explicitly assigned verifier in the active verification policy
    try:
        pol, _ = VerificationPolicyResolver.resolve_effective_policy(
            db=reg_db,
            company_id=company_id,
            entity_type=entity_type
        )
        if pol:
            assigned_vids = VerificationPolicyResolver.get_policy_assigned_verifier_ids(reg_db, pol.id)
            if user.id in assigned_vids:
                return
    except Exception:
        pass

    perm_map = {
        "daily_ledger": ("ledger", "verify"),
        "transaction": ("ledger", "verify"),
        "transactions": ("ledger", "verify"),
        "vouchers": ("ledger", "verify"),
        "voucher": ("ledger", "verify"),
        "accounts": ("ledger", "verify"),
        "account": ("ledger", "verify"),
        "wage_records": ("hr.payroll", "verify"),
        "wage_record": ("hr.payroll", "verify"),
        "payrolls": ("hr.payroll", "verify"),
        "payroll": ("hr.payroll", "verify"),
        "payroll_batches": ("hr.payroll", "verify"),
        "employees": ("hr.employees", "verify"),
        "employee": ("hr.employees", "verify"),
        "attendances": ("hr.attendance", "verify"),
        "attendance": ("hr.attendance", "verify"),
        "job_work_entries": ("hr.job_work", "verify"),
        "job_work": ("hr.job_work", "verify"),
        "raw_material_purchases": ("purchases", "verify"),
        "purchase": ("purchases", "verify"),
        "purchases": ("purchases", "verify"),
        "invoices": ("sales", "verify"),
        "invoice": ("sales", "verify"),
        "gst_invoices": ("sales", "verify"),
        "gst_invoice": ("sales", "verify"),
        "inventory_ledger": ("inventory", "verify"),
        "inventory": ("inventory", "verify"),
        "assets": ("assets", "verify"),
        "asset": ("assets", "verify"),
    }
    mod, act = perm_map.get(entity_type.lower(), ("ledger", "update"))
    if not RBACService.has_permission(reg_db, user, company_id, mod, act):
        fallback_mod = mod.split('.')[0]
        if not (RBACService.has_permission(reg_db, user, company_id, fallback_mod, "verify") or
                RBACService.has_permission(reg_db, user, company_id, fallback_mod, "update") or
                RBACService.has_permission(reg_db, user, company_id, fallback_mod, "manage") or
                RBACService.has_permission(reg_db, user, company_id, fallback_mod, "edit") or
                RBACService.has_permission(reg_db, user, company_id, mod, "edit")):
            raise HTTPException(status_code=403, detail=f"Permission denied: Missing verification permission for '{entity_type}'.")


# --- Verification Endpoints ---

@router.post("/batch-seal-legacy")
def batch_seal_legacy_records(
    req: BatchSealLegacySchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Owner Decision 1: Batch-seal pre-existing historical records prior to selected cut-off date.
    Marks records as LEGACY_SEALED (never falsely marked as human VERIFIED).
    Requires SuperAdmin, CEO, or Admin role.
    """
    role_name = getattr(current_user, "role", "").lower()
    if role_name not in ("super_admin", "ceo", "admin") and not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(status_code=403, detail="Only Administrative roles can perform historical baseline sealing.")

    total_sealed = 0
    sealed_by_table = {}

    for table in req.entity_types:
        try:
            # Query IDs created on or before cutoff_date
            rows = db.execute(
                text(f"SELECT id FROM `{table}` WHERE (company_id = :comp OR company_id IS NULL) AND created_at <= :cutoff"),
                {"comp": company_id, "cutoff": req.cutoff_date}
            ).fetchall()
            ids = [r[0] for r in rows if r[0]]

            for rid in ids:
                # Update runtime state
                st = governance_registry.get_or_create_state(table, rid)
                st.verification_status = VerificationStatus.LEGACY_SEALED
                st.lock_status = LockStatus.SEALED

                # Persist to record_verifications if table exists
                try:
                    rv = db.query(models.RecordVerification).filter(
                        models.RecordVerification.target_table == table,
                        models.RecordVerification.target_record_id == rid,
                        models.RecordVerification.is_active == 1
                    ).first()
                    if not rv:
                        db.add(models.RecordVerification(
                            organisation_id=getattr(current_user, "organization_id", 1) or 1,
                            company_id=company_id,
                            target_table=table,
                            target_record_id=rid,
                            risk_tier="LEGACY",
                            verified_by=current_user.id,
                            verifier_role=getattr(current_user, "role", "admin"),
                            verification_notes=req.reason,
                            verification_metadata={"status": "LEGACY_SEALED", "cutoff_date": req.cutoff_date},
                            is_active=1
                        ))
                except Exception:
                    pass
                total_sealed += 1

            sealed_by_table[table] = len(ids)
        except Exception as e:
            sealed_by_table[table] = f"Skipped or error: {str(e)}"

    db.commit()

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="HISTORICAL_BASELINE_SEALED",
        entity_type="SYSTEM",
        entity_id=0,
        company_id=company_id,
        metadata={"cutoff_date": req.cutoff_date, "total_sealed": total_sealed, "details": sealed_by_table}
    )
    db.commit()

    return {
        "status": "success",
        "cutoff_date": req.cutoff_date,
        "total_sealed": total_sealed,
        "sealed_by_table": sealed_by_table
    }


@router.post("/verify-bulk")
def verify_records_bulk(
    req: BulkVerifySchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Transitions multiple unverified records into VERIFIED and SEALED state in bulk.
    Enforces module permissions, Separation of Duties (anti-self verification), and database persistence.
    """
    _check_verification_permission(current_user, company_id, req.entity_type, reg_db)

    verified_count = 0
    for eid in req.entity_ids:
        # Separation of Duties check
        creator_id = _get_entity_creator_id(db, req.entity_type, eid)
        if creator_id and creator_id == current_user.id:
            role_name = getattr(current_user, "role", "").lower()
            if not (role_name in ("super_admin", "superadmin", "owner", "ceo", "admin", "org_admin", "orgadmin") or getattr(current_user, "is_superadmin", False)):
                raise SoDViolationException(f"Separation of Duties violation: Originator cannot verify their own record #{eid}.")

        st = governance_registry.get_or_create_state(req.entity_type, eid)
        if st.verification_status == VerificationStatus.VERIFIED and st.lock_status == LockStatus.SEALED:
            verified_count += 1
            continue

        try:
            v, l, r, lif = validate_and_apply_transition(
                action=GovernanceAction.VERIFY,
                current_verif=st.verification_status,
                current_lock=st.lock_status,
                current_reconc=st.reconciliation_status,
                current_lifec=st.lifecycle_status
            )
        except StateTransitionError:
            v = VerificationStatus.VERIFIED
            l = LockStatus.SEALED

        st.verification_status = v
        st.lock_status = l

        # Database persistence
        try:
            rv = db.query(models.RecordVerification).filter(
                models.RecordVerification.target_table == req.entity_type,
                models.RecordVerification.target_record_id == eid,
                models.RecordVerification.is_active == 1
            ).first()
            if rv:
                rv.verified_by = current_user.id
                rv.verifier_role = getattr(current_user, "role", "admin")
                rv.verified_at = datetime.utcnow()
            else:
                db.add(models.RecordVerification(
                    organisation_id=getattr(current_user, "organization_id", 1) or 1,
                    company_id=company_id,
                    target_table=req.entity_type,
                    target_record_id=eid,
                    risk_tier="TIER_1",
                    verified_by=current_user.id,
                    verifier_role=getattr(current_user, "role", "admin"),
                    verification_notes="Bulk Verified via Governance API",
                    is_active=1
                ))
        except Exception:
            pass

        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="RECORD_VERIFIED",
            entity_type=req.entity_type,
            entity_id=eid,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            after_state={"verification_status": v.value, "lock_status": l.value}
        )
        verified_count += 1
    db.commit()

    return {
        "status": "success",
        "verified_count": verified_count,
        "entity_ids": req.entity_ids
    }


@router.post("/verify/{entity_type}/{entity_id}")
def verify_record(
    entity_type: str,
    entity_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Transitions an unverified record into VERIFIED and SEALED state.
    Locked records can no longer be edited without an approved unlock grant.
    Enforces module permissions, Separation of Duties (anti-self verification), and database persistence.
    """
    _check_verification_permission(current_user, company_id, entity_type, reg_db)

    # Separation of Duties check
    creator_id = _get_entity_creator_id(db, entity_type, entity_id)
    if creator_id and creator_id == current_user.id:
        role_name = getattr(current_user, "role", "").lower()
        if not (role_name in ("super_admin", "superadmin", "owner", "ceo", "admin", "org_admin", "orgadmin") or getattr(current_user, "is_superadmin", False)):
            raise SoDViolationException(f"Separation of Duties violation: Originator cannot verify their own record #{entity_id}.")

    st = governance_registry.get_or_create_state(entity_type, entity_id)
    if st.verification_status == VerificationStatus.VERIFIED and st.lock_status == LockStatus.SEALED:
        return {
            "status": "success",
            "entity_type": entity_type,
            "entity_id": entity_id,
            "verification_status": st.verification_status.value,
            "lock_status": st.lock_status.value,
            "message": "Record is already verified and sealed."
        }

    try:
        v, l, r, lif = validate_and_apply_transition(
            action=GovernanceAction.VERIFY,
            current_verif=st.verification_status,
            current_lock=st.lock_status,
            current_reconc=st.reconciliation_status,
            current_lifec=st.lifecycle_status
        )
    except StateTransitionError:
        v = VerificationStatus.VERIFIED
        l = LockStatus.SEALED

    st.verification_status = v
    st.lock_status = l

    # Database persistence
    try:
        rv = db.query(models.RecordVerification).filter(
            models.RecordVerification.target_table == entity_type,
            models.RecordVerification.target_record_id == entity_id,
            models.RecordVerification.is_active == 1
        ).first()
        if rv:
            rv.verified_by = current_user.id
            rv.verifier_role = getattr(current_user, "role", "admin")
            rv.verified_at = datetime.utcnow()
        else:
            db.add(models.RecordVerification(
                organisation_id=getattr(current_user, "organization_id", 1) or 1,
                company_id=company_id,
                target_table=entity_type,
                target_record_id=entity_id,
                risk_tier="TIER_1",
                verified_by=current_user.id,
                verifier_role=getattr(current_user, "role", "admin"),
                verification_notes="Verified via Governance API",
                is_active=1
            ))
    except Exception:
        pass

    # Atomic audit entry
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="RECORD_VERIFIED",
        entity_type=entity_type,
        entity_id=entity_id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={"verification_status": v.value, "lock_status": l.value}
    )
    db.commit()

    return {
        "status": "success",
        "entity_type": entity_type,
        "entity_id": entity_id,
        "verification_status": v.value,
        "lock_status": l.value
    }


@router.get("/status/{entity_type}/{entity_id}")
def get_record_governance_status(
    entity_type: str,
    entity_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Returns the effective four-dimensional governance state of a record."""
    st = governance_registry.get_or_create_state(entity_type, entity_id)
    active_grant = governance_registry.get_active_grant(entity_type, entity_id)
    return {
        "entity_type": entity_type,
        "entity_id": entity_id,
        "verification_status": st.verification_status.value,
        "lock_status": st.lock_status.value,
        "reconciliation_status": st.reconciliation_status.value,
        "lifecycle_status": st.lifecycle_status.value,
        "is_sealed": st.lock_status == LockStatus.SEALED,
        "has_active_unlock_grant": active_grant is not None,
        "active_unlock_grant_id": active_grant["id"] if active_grant else None,
        "tombstone_uuid": st.tombstone_uuid
    }


# --- Unlock Grant Endpoints ---

@router.post("/unlock/request")
def request_record_unlock(
    req: UnlockRequestSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "update")),
    db: Session = Depends(get_tenant_db)
):
    """Creates a temporary record unlock request for a sealed record."""
    st = governance_registry.get_or_create_state(req.entity_type, req.entity_id)
    if st.reconciliation_status in (ReconciliationStatus.DAILY_RECONCILED, ReconciliationStatus.PERIOD_CLOSED):
        raise HTTPException(
            status_code=403,
            detail=f"Reconciled/period-closed records cannot be unlocked via metadata grants."
        )

    grant = governance_registry.create_unlock_grant(
        entity_type=req.entity_type,
        entity_id=req.entity_id,
        user_id=current_user.id,
        reason=req.reason,
        duration_minutes=req.duration_minutes
    )

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="UNLOCK_REQUESTED",
        entity_type=req.entity_type,
        entity_id=req.entity_id,
        company_id=company_id,
        metadata={"grant_id": grant["id"], "reason": req.reason}
    )
    db.commit()

    return {
        "status": "PENDING",
        "grant_id": grant["id"],
        "entity_type": req.entity_type,
        "entity_id": req.entity_id,
        "requested_by": current_user.id
    }


@router.post("/unlock/approve")
def approve_record_unlock(
    req: UnlockApproveSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "update")),
    db: Session = Depends(get_tenant_db)
):
    """
    Approves an unlock request.
    Separation of Duties check: Approver cannot approve their own unlock request.
    """
    grant = governance_registry._unlock_grants.get(req.grant_id)
    if not grant:
        raise HTTPException(status_code=404, detail="Unlock grant not found.")

    # Separation of Duties check
    if grant["user_id"] == current_user.id:
        raise HTTPException(
            status_code=403,
            detail="Separation of Duties violation: Proposer cannot approve their own unlock grant."
        )

    approved = governance_registry.approve_unlock_grant(req.grant_id, current_user.id)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="UNLOCK_APPROVED",
        entity_type=grant["entity_type"],
        entity_id=grant["entity_id"],
        company_id=company_id,
        metadata={"grant_id": grant["id"], "approver_id": current_user.id}
    )
    db.commit()

    return {
        "status": "ACTIVE",
        "grant_id": grant["id"],
        "entity_type": grant["entity_type"],
        "entity_id": grant["entity_id"],
        "expires_at": approved["expires_at"].isoformat()
    }


# --- Financial Amendment Lifecycle Endpoints ---

@router.post("/amendments/propose")
def propose_financial_amendment(
    req: AmendmentProposeSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "create")),
    db: Session = Depends(get_tenant_db)
):
    """Proposes a financial amendment against a verified/sealed transaction."""
    amendment_id = governance_registry._amendment_counter
    governance_registry._amendment_counter += 1

    amendment = {
        "id": amendment_id,
        "entity_type": req.entity_type,
        "entity_id": req.entity_id,
        "proposer_id": current_user.id,
        "reviewer_id": None,
        "approver_id": None,
        "posting_actor_id": None,
        "amount": req.amount,
        "operation_code": req.operation_code,
        "currency": req.currency,
        "reason": req.reason,
        "proposed_changes": req.proposed_changes,
        "status": "PENDING",  # PENDING -> REVIEWED -> APPROVED / REJECTED
        "created_at": datetime.utcnow()
    }
    governance_registry._amendments[amendment_id] = amendment

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="AMENDMENT_PROPOSED",
        entity_type=req.entity_type,
        entity_id=req.entity_id,
        company_id=company_id,
        metadata={
            "amendment_id": amendment_id,
            "amount": req.amount,
            "operation_code": req.operation_code,
            "currency": req.currency,
            "reason": req.reason
        }
    )
    db.commit()

    return {
        "status": "PENDING",
        "amendment_id": amendment_id,
        "entity_type": req.entity_type,
        "entity_id": req.entity_id,
        "proposer_id": current_user.id,
        "amount": req.amount,
        "operation_code": req.operation_code,
        "currency": req.currency
    }


@router.post("/amendments/review")
def review_financial_amendment(
    req: AmendmentReviewSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "update")),
    db: Session = Depends(get_tenant_db)
):
    """
    Submits independent review for an amendment.
    Separation of Duties check: Reviewer cannot be the Proposer.
    """
    amendment = governance_registry._amendments.get(req.amendment_id)
    if not amendment:
        raise HTTPException(status_code=404, detail="Amendment not found.")

    if amendment["proposer_id"] == current_user.id:
        raise SoDViolationException(
            "Separation of Duties violation: Reviewer cannot be the Proposer."
        )

    amendment["reviewer_id"] = current_user.id
    amendment["status"] = "REVIEWED"

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="AMENDMENT_REVIEWED",
        entity_type=amendment["entity_type"],
        entity_id=amendment["entity_id"],
        company_id=company_id,
        metadata={"amendment_id": req.amendment_id, "reviewer_id": current_user.id}
    )
    db.commit()

    return {
        "status": "REVIEWED",
        "amendment_id": req.amendment_id,
        "reviewer_id": current_user.id
    }


@router.post("/amendments/approve")
def approve_financial_amendment(
    req: AmendmentApproveSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "update")),
    db: Session = Depends(get_tenant_db)
):
    """
    Approves a financial amendment and unlocks/adjusts the record.
    Enforces risk-tiered SoD rules:
    - Tier 1 (<= 10k): Proposer != Approver
    - Tier 2 (> 10k): Proposer != Reviewer != Approver
    - Tier 3 (> 100k or High Risk Contra): Proposer != Reviewer != Approver != Posting Actor + MFA
    - Cumulative related amendment aggregation prevents transaction splitting.
    """
    amendment = governance_registry._amendments.get(req.amendment_id)
    if not amendment:
        raise HTTPException(status_code=404, detail="Amendment not found.")

    # Calculate related amendment amounts to prevent transaction splitting
    related_amounts = [
        a["amount"] for a in governance_registry._amendments.values()
        if a["entity_type"] == amendment["entity_type"]
        and a["entity_id"] == amendment["entity_id"]
        and a["id"] != req.amendment_id
        and a.get("status") in ("APPROVED", "PENDING", "REVIEWED")
    ]

    # Validate SoD against full risk policy
    sod_meta = SoDGuard.validate_financial_sod(
        amount=amendment["amount"],
        proposer_id=amendment["proposer_id"],
        reviewer_id=amendment["reviewer_id"],
        approver_id=current_user.id,
        posting_actor_id=req.posting_actor_id,
        operation_code=amendment.get("operation_code"),
        currency=amendment.get("currency", "INR"),
        mfa_token=req.mfa_token,
        related_amendment_amounts=related_amounts
    )

    amendment["approver_id"] = current_user.id
    amendment["posting_actor_id"] = req.posting_actor_id
    amendment["status"] = "APPROVED"
    amendment["policy_version"] = sod_meta.get("policy_version")

    # Unlock the record for modification
    st = governance_registry.get_or_create_state(amendment["entity_type"], amendment["entity_id"])
    st.lock_status = LockStatus.UNLOCKED

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="AMENDMENT_APPROVED",
        entity_type=amendment["entity_type"],
        entity_id=amendment["entity_id"],
        company_id=company_id,
        metadata={
            "amendment_id": req.amendment_id,
            "approver_id": current_user.id,
            "posting_actor_id": req.posting_actor_id,
            "amount": amendment["amount"],
            "tier": sod_meta.get("risk_tier"),
            "policy_version": sod_meta.get("policy_version")
        }
    )
    db.commit()

    return {
        "status": "APPROVED",
        "amendment_id": req.amendment_id,
        "approver_id": current_user.id,
        "posting_actor_id": req.posting_actor_id,
        "amount": amendment["amount"],
        "risk_tier": sod_meta.get("risk_tier"),
        "policy_version": sod_meta.get("policy_version")
    }


@router.post("/amendments/reject")
def reject_financial_amendment(
    req: AmendmentRejectSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "update")),
    db: Session = Depends(get_tenant_db)
):
    """Rejects a financial amendment with mandatory justification."""
    amendment = governance_registry._amendments.get(req.amendment_id)
    if not amendment:
        raise HTTPException(status_code=404, detail="Amendment not found.")

    amendment["status"] = "REJECTED"
    amendment["rejection_reason"] = req.reason

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="AMENDMENT_REJECTED",
        entity_type=amendment["entity_type"],
        entity_id=amendment["entity_id"],
        company_id=company_id,
        metadata={
            "amendment_id": req.amendment_id,
            "rejecter_id": current_user.id,
            "reason": req.reason
        }
    )
    db.commit()

    return {
        "status": "REJECTED",
        "amendment_id": req.amendment_id,
        "rejecter_id": current_user.id
    }


# ==============================================================================
# CENTRALIZED VERIFICATION POLICY & MULTI-VERIFIER APPROVAL ENDPOINTS
# ==============================================================================

class VerificationPolicyCreateSchema(BaseModel):
    rule_name: str = Field(..., min_length=2, max_length=255)
    scope_level: str = Field(..., pattern="^(global|section|process)$")
    target_module: Optional[str] = None
    target_sections: Optional[List[str]] = Field(default_factory=list)
    target_processes: Optional[List[str]] = Field(default_factory=list)
    verification_required: bool = True
    assigned_verifier_ids: List[int] = Field(default_factory=list)
    approval_condition: str = Field(default="any_one", pattern="^(any_one|all_assigned|minimum_approvals)$")
    min_approvals: int = Field(default=1, ge=1)
    status: str = Field(default="active", pattern="^(active|inactive)$")
    start_date_time: Optional[datetime] = None
    end_date_time: Optional[datetime] = None
    is_infinite: bool = True
    parent_section: Optional[str] = None
    config_mode: str = Field(default="custom_on", pattern="^(inherited|custom_on|custom_off)$")


class VerificationPolicyUpdateSchema(BaseModel):
    rule_name: Optional[str] = None
    scope_level: Optional[str] = None
    target_module: Optional[str] = None
    target_sections: Optional[List[str]] = None
    target_processes: Optional[List[str]] = None
    verification_required: Optional[bool] = None
    assigned_verifier_ids: Optional[List[int]] = None
    approval_condition: Optional[str] = None
    min_approvals: Optional[int] = None
    status: Optional[str] = None
    start_date_time: Optional[datetime] = None
    end_date_time: Optional[datetime] = None
    is_infinite: Optional[bool] = None
    parent_section: Optional[str] = None
    config_mode: Optional[str] = None


class VerificationApprovalSubmitSchema(BaseModel):
    entity_type: str
    entity_id: int
    decision: str = Field(default="APPROVED", pattern="^(APPROVED|REJECTED)$")
    notes: Optional[str] = None


class GlobalPolicySaveSchema(BaseModel):
    is_enabled: bool = True
    assigned_verifier_ids: List[int] = Field(default_factory=list)
    start_date_time: Optional[datetime] = None
    end_date_time: Optional[datetime] = None
    is_infinite: bool = True


class SectionPolicySaveSchema(BaseModel):
    section_name: str
    module_name: Optional[str] = None
    is_enabled: bool = True
    assigned_verifier_ids: List[int] = Field(default_factory=list)
    start_date_time: Optional[datetime] = None
    end_date_time: Optional[datetime] = None
    is_infinite: bool = True


class ProcessPolicySaveSchema(BaseModel):
    process_code: str
    section_name: str
    module_name: Optional[str] = None
    config_mode: str = Field(default="inherited", pattern="^(inherited|custom_on|custom_off)$")
    assigned_verifier_ids: List[int] = Field(default_factory=list)
    start_date_time: Optional[datetime] = None
    end_date_time: Optional[datetime] = None
    is_infinite: bool = True


class EditDeleteRequestSubmitSchema(BaseModel):
    target_table: str
    target_record_id: int
    request_type: str = Field(..., pattern="^(EDIT|DELETE)$")
    reason: Optional[str] = None


class RequestDecisionSchema(BaseModel):
    request_id: int
    decision: str = Field(..., pattern="^(ALLOW|REJECT)$")
    reason: Optional[str] = None
    duration_minutes: int = Field(default=30, ge=5, le=1440)


class RecordVerifyActionSchema(BaseModel):
    target_table: str
    target_record_id: int
    notes: Optional[str] = None


class RecordRejectActionSchema(BaseModel):
    target_table: str
    target_record_id: int
    rejection_reason: str



def _check_policy_admin(user: models.User, company_id: Optional[int] = None, reg_db: Optional[Session] = None) -> bool:
    role_str = str(getattr(user, "role", "")).lower() if getattr(user, "role", None) else ""
    admin_roles = {"superadmin", "super_admin", "orgadmin", "org_admin", "owner", "ceo", "manager", "admin"}
    if getattr(user, "is_superadmin", False) or getattr(user, "role_id", None) == 1 or any(r in role_str for r in admin_roles):
        return True
    if reg_db and company_id:
        try:
            if (RBACService.has_permission(reg_db, user, company_id, "system.verification.manage", "manage") or
                RBACService.has_permission(reg_db, user, company_id, "system.verification", "manage") or
                RBACService.has_permission(reg_db, user, company_id, "system", "manage") or
                RBACService.has_permission(reg_db, user, company_id, "governance.verification.view", "view") or
                RBACService.has_permission(reg_db, user, company_id, "governance", "manage") or
                RBACService.has_permission(reg_db, user, company_id, "settings.companies.manage", "manage") or
                RBACService.has_permission(reg_db, user, company_id, "settings.roles.manage", "manage")):
                return True
        except Exception:
            pass
    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail="Administrative authority required to configure verification policies."
    )


@router.get("/policies/sections-and-processes")
def get_sections_and_processes(
    current_user: models.User = Depends(auth.get_current_user)
):
    """Returns canonical module -> section -> process hierarchy from permission registry."""
    return VerificationPolicyResolver.get_sections_and_processes()


@router.get("/policies/eligible-verifiers")
def get_eligible_verifiers(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns active users within the organization/company eligible to be assigned as verifiers.
    """
    users = db.query(models.User).filter(
        models.User.is_active == True
    ).all()

    org_id = getattr(current_user, "organization_id", None) or getattr(current_user, "company_id", None)

    results = []
    for u in users:
        # Match tenant context
        u_org = getattr(u, "organization_id", None)
        u_comp = getattr(u, "company_id", None)
        if org_id and u_org and u_org != org_id and not getattr(u, "is_superadmin", False):
            continue

        role_str = str(getattr(u, "role", "User"))
        results.append({
            "id": u.id,
            "username": u.username,
            "role": role_str,
            "email": getattr(u, "email", None),
            "company_id": u_comp,
            "organization_id": u_org
        })
    return {"eligible_verifiers": results}


@router.get("/policies/overview")
def get_policies_overview(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Returns overview KPI metrics for the Verification Overview card section."""
    policies = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.company_id == company_id
    ).all()

    total_rules = len(policies)
    global_rules = sum(1 for p in policies if p.scope_level == "global")
    section_rules = sum(1 for p in policies if p.scope_level == "section")
    process_rules = sum(1 for p in policies if p.scope_level == "process")
    active_rules = sum(1 for p in policies if p.status == "active")
    inactive_rules = sum(1 for p in policies if p.status == "inactive")

    # Unassigned verifiers count: active + verification_required == True, but 0 verifiers assigned
    unassigned_rules_count = 0
    for p in policies:
        if p.status == "active" and p.verification_required:
            v_count = db.query(models.VerificationPolicyVerifier).filter(
                models.VerificationPolicyVerifier.policy_id == p.id
            ).count()
            if v_count == 0:
                unassigned_rules_count += 1

    return {
        "total_rules": total_rules,
        "global_rules": global_rules,
        "section_rules": section_rules,
        "process_rules": process_rules,
        "active_rules": active_rules,
        "inactive_rules": inactive_rules,
        "unassigned_rules_count": unassigned_rules_count
    }


@router.get("/policies")
def list_verification_policies(
    scope_level: Optional[str] = None,
    status: Optional[str] = None,
    search: Optional[str] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Lists verification policies with assigned verifier summary and filters."""
    query = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.company_id == company_id
    )

    if scope_level:
        query = query.filter(models.VerificationPolicy.scope_level == scope_level)
    if status:
        query = query.filter(models.VerificationPolicy.status == status)
    if search:
        query = query.filter(models.VerificationPolicy.rule_name.ilike(f"%{search}%"))

    policies = query.order_by(models.VerificationPolicy.id.desc()).all()

    results = []
    for p in policies:
        # Load verifiers
        verifiers = []
        for pv in p.verifiers:
            u = pv.user
            verifiers.append({
                "id": pv.id,
                "user_id": pv.user_id,
                "username": u.username if u else f"User#{pv.user_id}",
                "role": getattr(u, "role", "User") if u else "User"
            })

        creator_name = p.creator.username if p.creator else f"User#{p.created_by}"

        results.append({
            "id": p.id,
            "rule_name": p.rule_name,
            "scope_level": p.scope_level,
            "target_module": p.target_module,
            "target_sections": json.loads(p.target_sections or "[]"),
            "target_processes": json.loads(p.target_processes or "[]"),
            "verification_required": p.verification_required,
            "approval_condition": p.approval_condition,
            "min_approvals": p.min_approvals,
            "status": p.status,
            "policy_version": p.policy_version,
            "created_by": p.created_by,
            "creator_name": creator_name,
            "created_at": p.created_at.isoformat() if p.created_at else None,
            "updated_at": p.updated_at.isoformat() if p.updated_at else None,
            "verifiers": verifiers
        })

    return {"policies": results}


@router.get("/policies/hierarchy-config")
def get_hierarchy_config(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns full hierarchy with configured Global, Section, and Process policies
    so the Verification Management screen can bind all states in one single call.
    """
    policies = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.company_id == company_id
    ).all()

    global_pol = None
    section_map = {}
    process_map = {}

    for p in policies:
        vids = [pv.user_id for pv in p.verifiers]
        pol_data = {
            "id": p.id,
            "rule_name": p.rule_name,
            "scope_level": p.scope_level,
            "verification_required": p.verification_required,
            "status": p.status,
            "config_mode": getattr(p, "config_mode", "inherited") or "inherited",
            "start_date_time": p.start_date_time.isoformat() if p.start_date_time else None,
            "end_date_time": p.end_date_time.isoformat() if p.end_date_time else None,
            "is_infinite": bool(p.is_infinite),
            "assigned_verifier_ids": vids,
            "policy_version": p.policy_version
        }
        if p.scope_level == "global":
            global_pol = pol_data
        elif p.scope_level == "section":
            secs = json.loads(p.target_sections or "[]")
            for s in secs:
                section_map[s] = pol_data
        elif p.scope_level == "process":
            procs = json.loads(p.target_processes or "[]")
            for pr in procs:
                process_map[pr] = pol_data

    hierarchy = VerificationPolicyResolver.get_sections_and_processes()

    return {
        "global_policy": global_pol,
        "section_policies": section_map,
        "process_policies": process_map,
        "hierarchy": hierarchy
    }


@router.get("/policies/resolve")
def resolve_effective_policy_endpoint(
    entity_type: str,
    entity_id: Optional[int] = None,
    process_code: Optional[str] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Resolves the authoritative verification requirement and multi-approval state for a given entity or process.
    Precedence: Process > Section > Global.
    """
    pol, source = VerificationPolicyResolver.resolve_effective_policy(
        db=db,
        company_id=company_id,
        entity_type=entity_type,
        process_code=process_code
    )

    if not pol:
        return {
            "has_policy": False,
            "verification_required": False,  # If not turned on in Verification Management, verification is NOT required
            "effective_scope": "none",
            "approval_condition": "any_one",
            "min_approvals": 0,
            "assigned_verifiers": [],
            "current_approvals": [],
            "is_fully_verified": False,
            "can_current_user_verify": False
        }

    # Fetch assigned verifiers
    assigned_vids = VerificationPolicyResolver.get_policy_assigned_verifier_ids(db, pol.id)
    assigned_users = []
    for u in db.query(models.User).filter(models.User.id.in_(assigned_vids)).all():
        assigned_users.append({
            "id": u.id,
            "username": u.username,
            "role": getattr(u, "role", "User")
        })

    # Check multi-approvals if entity_id is provided
    is_fully_verified = False
    current_approvals = []
    if entity_id:
        satisfied, count, req_cnt, valid_vids = VerificationPolicyResolver.check_approval_condition(
            db=db,
            company_id=company_id,
            entity_type=entity_type,
            entity_id=entity_id,
            policy=pol
        )
        is_fully_verified = satisfied

        # Check existing approvals
        for a in db.query(models.RecordVerificationApproval).filter(
            models.RecordVerificationApproval.company_id == company_id,
            models.RecordVerificationApproval.target_table == entity_type,
            models.RecordVerificationApproval.target_record_id == entity_id
        ).all():
            v_name = a.verifier.username if a.verifier else f"User#{a.verifier_id}"
            current_approvals.append({
                "verifier_id": a.verifier_id,
                "verifier_name": v_name,
                "decision": a.decision,
                "approved_at": a.approved_at.isoformat() if a.approved_at else None
            })

    # Check Anti-Self Verification (Creator SoD)
    creator_id = _get_entity_creator_id(db, entity_type, entity_id) if entity_id else None
    role_name = getattr(current_user, "role", "").lower()
    is_admin_or_super = role_name in ("super_admin", "superadmin", "owner", "ceo", "admin", "org_admin", "orgadmin") or getattr(current_user, "is_superadmin", False)
    is_creator = bool(creator_id and creator_id == current_user.id and not is_admin_or_super)

    # Can current user verify:
    # 1. Not creator (or is admin/superadmin exempted)
    # 2. Must be in assigned verifiers (if assigned verifiers are configured)
    is_assigned = (not assigned_vids) or (current_user.id in assigned_vids) or is_admin_or_super
    can_verify = (not is_creator) and is_assigned and not any(a["verifier_id"] == current_user.id for a in current_approvals)

    return {
        "has_policy": True,
        "policy_id": pol.id,
        "rule_name": pol.rule_name,
        "effective_scope": pol.scope_level,
        "verification_required": pol.verification_required,
        "approval_condition": pol.approval_condition,
        "min_approvals": pol.min_approvals,
        "assigned_verifiers": assigned_users,
        "current_approvals": current_approvals,
        "is_fully_verified": is_fully_verified,
        "can_current_user_verify": can_verify,
        "is_creator": is_creator
    }


@router.get("/policies/{policy_id}")
def get_verification_policy_detail(
    policy_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Returns single policy detail, full verifier list, and complete version audit history."""
    p = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.id == policy_id,
        models.VerificationPolicy.company_id == company_id
    ).first()

    if not p:
        raise HTTPException(status_code=404, detail="Verification policy not found.")

    verifiers = []
    for pv in p.verifiers:
        u = pv.user
        verifiers.append({
            "id": pv.id,
            "user_id": pv.user_id,
            "username": u.username if u else f"User#{pv.user_id}",
            "role": getattr(u, "role", "User") if u else "User",
            "email": getattr(u, "email", None) if u else None
        })

    history = []
    for h in db.query(models.VerificationPolicyHistory).filter(
        models.VerificationPolicyHistory.policy_id == policy_id
    ).order_by(models.VerificationPolicyHistory.id.desc()).all():
        changer_name = h.changer.username if h.changer else f"User#{h.changed_by}"
        history.append({
            "id": h.id,
            "policy_version": h.policy_version,
            "change_type": h.change_type,
            "changed_by": h.changed_by,
            "changer_name": changer_name,
            "changed_at": h.changed_at.isoformat() if h.changed_at else None,
            "snapshot_data": json.loads(h.snapshot_data or "{}")
        })

    return {
        "id": p.id,
        "rule_name": p.rule_name,
        "scope_level": p.scope_level,
        "target_module": p.target_module,
        "target_sections": json.loads(p.target_sections or "[]"),
        "target_processes": json.loads(p.target_processes or "[]"),
        "verification_required": p.verification_required,
        "approval_condition": p.approval_condition,
        "min_approvals": p.min_approvals,
        "status": p.status,
        "policy_version": p.policy_version,
        "created_by": p.created_by,
        "creator_name": p.creator.username if p.creator else f"User#{p.created_by}",
        "created_at": p.created_at.isoformat() if p.created_at else None,
        "updated_at": p.updated_at.isoformat() if p.updated_at else None,
        "verifiers": verifiers,
        "history": history
    }


@router.post("/policies")
def create_verification_policy(
    req: VerificationPolicyCreateSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Creates a new verification policy with validation, conflict detection, and audit snapshot."""
    _check_policy_admin(current_user)

    # Validation
    if req.scope_level == "section" and not req.target_sections:
        raise HTTPException(status_code=400, detail="At least one Section must be selected for Section-level policy.")
    if req.scope_level == "process" and not req.target_processes:
        raise HTTPException(status_code=400, detail="At least one Process must be selected for Process-level policy.")

    if req.verification_required:
        if req.approval_condition == "all_assigned" and len(req.assigned_verifier_ids) == 0:
            raise HTTPException(status_code=400, detail="Assigned verifiers required when condition is 'All Assigned'.")
        if req.approval_condition == "minimum_approvals" and req.min_approvals > len(req.assigned_verifier_ids):
            raise HTTPException(
                status_code=400,
                detail=f"Minimum approvals ({req.min_approvals}) cannot exceed assigned verifiers ({len(req.assigned_verifier_ids)})."
            )

    # Conflict detection preview
    conflicts = []
    if req.status == "active":
        active_policies = db.query(models.VerificationPolicy).filter(
            models.VerificationPolicy.company_id == company_id,
            models.VerificationPolicy.status == "active",
            models.VerificationPolicy.scope_level == req.scope_level
        ).all()

        for ap in active_policies:
            if req.scope_level == "global":
                conflicts.append(f"Active global policy '{ap.rule_name}' already exists.")
            elif req.scope_level == "section":
                ap_secs = set(json.loads(ap.target_sections or "[]"))
                overlap = ap_secs.intersection(set(req.target_sections or []))
                if overlap:
                    conflicts.append(f"Policy '{ap.rule_name}' already covers section(s): {', '.join(overlap)}")
            elif req.scope_level == "process":
                ap_procs = set(json.loads(ap.target_processes or "[]"))
                overlap = ap_procs.intersection(set(req.target_processes or []))
                if overlap:
                    conflicts.append(f"Policy '{ap.rule_name}' already covers process(es): {', '.join(overlap)}")

    org_id = getattr(current_user, "organization_id", None) or company_id

    policy = models.VerificationPolicy(
        organisation_id=org_id,
        company_id=company_id,
        rule_name=req.rule_name,
        scope_level=req.scope_level,
        target_module=req.target_module,
        target_sections=json.dumps(req.target_sections or []),
        target_processes=json.dumps(req.target_processes or []),
        verification_required=req.verification_required,
        approval_condition=req.approval_condition,
        min_approvals=req.min_approvals,
        status=req.status,
        policy_version=1,
        created_by=current_user.id
    )
    db.add(policy)
    db.flush()

    # Assign verifiers
    for uid in set(req.assigned_verifier_ids):
        v = models.VerificationPolicyVerifier(policy_id=policy.id, user_id=uid)
        db.add(v)

    # Create history snapshot
    snapshot = {
        "rule_name": policy.rule_name,
        "scope_level": policy.scope_level,
        "target_module": policy.target_module,
        "target_sections": req.target_sections or [],
        "target_processes": req.target_processes or [],
        "verification_required": policy.verification_required,
        "approval_condition": policy.approval_condition,
        "min_approvals": policy.min_approvals,
        "status": policy.status,
        "assigned_verifier_ids": list(set(req.assigned_verifier_ids))
    }
    history = models.VerificationPolicyHistory(
        policy_id=policy.id,
        policy_version=1,
        changed_by=current_user.id,
        change_type="CREATE",
        snapshot_data=json.dumps(snapshot)
    )
    db.add(history)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="VERIFICATION_POLICY_CREATED",
        entity_type="verification_policies",
        entity_id=policy.id,
        company_id=company_id,
        metadata={"rule_name": policy.rule_name, "scope_level": policy.scope_level}
    )
    db.commit()

    return {
        "status": "SUCCESS",
        "policy_id": policy.id,
        "message": "Verification policy created successfully.",
        "conflicts": conflicts
    }


@router.put("/policies/{policy_id}")
def update_verification_policy(
    policy_id: int,
    req: VerificationPolicyUpdateSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Updates verification policy, increments policy version, and records full audit snapshot."""
    _check_policy_admin(current_user)

    policy = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.id == policy_id,
        models.VerificationPolicy.company_id == company_id
    ).first()

    if not policy:
        raise HTTPException(status_code=404, detail="Verification policy not found.")

    if req.rule_name is not None:
        policy.rule_name = req.rule_name
    if req.scope_level is not None:
        policy.scope_level = req.scope_level
    if req.target_module is not None:
        policy.target_module = req.target_module
    if req.target_sections is not None:
        policy.target_sections = json.dumps(req.target_sections)
    if req.target_processes is not None:
        policy.target_processes = json.dumps(req.target_processes)
    if req.verification_required is not None:
        policy.verification_required = req.verification_required
    if req.approval_condition is not None:
        policy.approval_condition = req.approval_condition
    if req.min_approvals is not None:
        policy.min_approvals = req.min_approvals
    if req.status is not None:
        policy.status = req.status

    # Update verifiers if provided
    if req.assigned_verifier_ids is not None:
        db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == policy.id
        ).delete()
        for uid in set(req.assigned_verifier_ids):
            db.add(models.VerificationPolicyVerifier(policy_id=policy.id, user_id=uid))

    policy.policy_version += 1
    policy.updated_at = datetime.utcnow()

    # Fetch current assigned verifiers for snapshot
    assigned_vids = [
        pv.user_id for pv in db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == policy.id
        ).all()
    ]

    snapshot = {
        "rule_name": policy.rule_name,
        "scope_level": policy.scope_level,
        "target_module": policy.target_module,
        "target_sections": json.loads(policy.target_sections or "[]"),
        "target_processes": json.loads(policy.target_processes or "[]"),
        "verification_required": policy.verification_required,
        "approval_condition": policy.approval_condition,
        "min_approvals": policy.min_approvals,
        "status": policy.status,
        "assigned_verifier_ids": assigned_vids
    }
    history = models.VerificationPolicyHistory(
        policy_id=policy.id,
        policy_version=policy.policy_version,
        changed_by=current_user.id,
        change_type="UPDATE",
        snapshot_data=json.dumps(snapshot)
    )
    db.add(history)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="VERIFICATION_POLICY_UPDATED",
        entity_type="verification_policies",
        entity_id=policy.id,
        company_id=company_id,
        metadata={"rule_name": policy.rule_name, "version": policy.policy_version}
    )
    db.commit()

    return {
        "status": "SUCCESS",
        "policy_id": policy.id,
        "version": policy.policy_version,
        "message": "Verification policy updated successfully."
    }


@router.post("/policies/{policy_id}/toggle-status")
def toggle_policy_status(
    policy_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Toggles policy between active and inactive with history snapshot."""
    _check_policy_admin(current_user)

    policy = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.id == policy_id,
        models.VerificationPolicy.company_id == company_id
    ).first()

    if not policy:
        raise HTTPException(status_code=404, detail="Verification policy not found.")

    new_status = "inactive" if policy.status == "active" else "active"
    policy.status = new_status
    policy.updated_at = datetime.utcnow()

    history = models.VerificationPolicyHistory(
        policy_id=policy.id,
        policy_version=policy.policy_version,
        changed_by=current_user.id,
        change_type="STATUS_CHANGE",
        snapshot_data=json.dumps({"status": new_status})
    )
    db.add(history)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="VERIFICATION_POLICY_STATUS_CHANGED",
        entity_type="verification_policies",
        entity_id=policy.id,
        company_id=company_id,
        metadata={"rule_name": policy.rule_name, "new_status": new_status}
    )
    db.commit()

    return {"status": "SUCCESS", "new_status": new_status}


@router.post("/verify-approval")
def submit_verification_approval(
    req: VerificationApprovalSubmitSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Submits an individual verifier's approval for a record under centralized verification policy.
    Enforces:
    1. Separation of Duties: Creator cannot verify their own record.
    2. Assigned Verifier eligibility.
    3. Duplicate approval prevention.
    4. Multi-approval condition fulfillment before final record sealing.
    """
    # 1. Separation of Duties: Prohibit creator verification
    creator_id = _get_entity_creator_id(db, req.entity_type, req.entity_id)
    if creator_id and creator_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Separation of Duties violation: The creator of {req.entity_type}#{req.entity_id} (User#{creator_id}) cannot verify their own record."
        )

    # 2. Resolve Effective Policy
    pol, source = VerificationPolicyResolver.resolve_effective_policy(
        db=db,
        company_id=company_id,
        entity_type=req.entity_type
    )

    policy_id = pol.id if pol else None

    # Check assigned verifier eligibility
    if pol and pol.verification_required:
        assigned_vids = VerificationPolicyResolver.get_policy_assigned_verifier_ids(db, pol.id)
        if assigned_vids and current_user.id not in assigned_vids:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"User '{current_user.username}' is not assigned as an authorized verifier for this process."
            )

    # 3. Check for Duplicate Approval
    existing_approval = db.query(models.RecordVerificationApproval).filter(
        models.RecordVerificationApproval.company_id == company_id,
        models.RecordVerificationApproval.target_table == req.entity_type,
        models.RecordVerificationApproval.target_record_id == req.entity_id,
        models.RecordVerificationApproval.verifier_id == current_user.id
    ).first()

    if existing_approval:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"User '{current_user.username}' has already recorded an approval for this record."
        )

    # 4. Record the Approval
    approval = models.RecordVerificationApproval(
        company_id=company_id,
        policy_id=policy_id,
        target_table=req.entity_type,
        target_record_id=req.entity_id,
        verifier_id=current_user.id,
        decision=req.decision,
        notes=req.notes
    )
    db.add(approval)
    db.flush()

    # 5. Evaluate Multi-Approval Condition
    if pol:
        satisfied, count, req_cnt, valid_vids = VerificationPolicyResolver.check_approval_condition(
            db=db,
            company_id=company_id,
            entity_type=req.entity_type,
            entity_id=req.entity_id,
            policy=pol
        )
    else:
        # Default policy: 1 approval is sufficient
        satisfied = True
        count = 1
        req_cnt = 1

    # 6. If satisfied, finalize verification and seal record
    if satisfied and req.decision == "APPROVED":
        # Create or update RecordVerification
        rv = db.query(models.RecordVerification).filter(
            models.RecordVerification.target_table == req.entity_type,
            models.RecordVerification.target_record_id == req.entity_id
        ).first()

        if rv:
            rv.verified_by = current_user.id
            rv.verified_at = datetime.utcnow()
            rv.is_active = 1
        else:
            rv = models.RecordVerification(
                organisation_id=getattr(current_user, "organization_id", 1) or 1,
                company_id=company_id,
                target_table=req.entity_type,
                target_record_id=req.entity_id,
                risk_tier="STANDARD",
                verified_by=current_user.id,
                verifier_role=getattr(current_user, "role", "admin"),
                verification_notes="Verified via Centralized Governance Policy",
                verification_metadata={"status": "VERIFIED", "policy_id": policy_id},
                verified_at=datetime.utcnow(),
                is_active=1
            )
            db.add(rv)

        # Update in-memory runtime store
        st = governance_registry.get_or_create_state(req.entity_type, req.entity_id)
        st.verification_status = VerificationStatus.VERIFIED
        st.lock_status = LockStatus.SEALED

        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="RECORD_VERIFIED_AND_SEALED",
            entity_type=req.entity_type,
            entity_id=req.entity_id,
            company_id=company_id,
            metadata={
                "policy_id": policy_id,
                "approvals_count": count,
                "required_count": req_cnt
            }
        )
        db.commit()

        return {
            "status": "APPROVED",
            "is_fully_verified": True,
            "approvals_count": count,
            "required_count": req_cnt,
            "message": f"Approval recorded ({count}/{req_cnt}). Record successfully verified and sealed."
        }
    else:
        db.commit()
        return {
            "status": "PARTIALLY_APPROVED",
            "is_fully_verified": False,
            "approvals_count": count,
            "required_count": req_cnt,
            "message": f"Approval recorded ({count}/{req_cnt}). Pending additional authorized verifier approval(s)."
        }


# --- Centralized Verification Management Quick-Save & Hierarchy Endpoints ---

@router.post("/policies/save-global")
def save_global_policy(
    req: GlobalPolicySaveSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Saves or updates the single Global Verification Policy.
    Fixed Rule: ANY ONE ASSIGNED USER CAN APPROVE.
    """
    _check_policy_admin(current_user, company_id, reg_db)
    org_id = getattr(current_user, "organization_id", None) or company_id

    pol = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.company_id == company_id,
        models.VerificationPolicy.scope_level == "global"
    ).first()

    status_str = "active" if req.is_enabled else "inactive"

    if pol:
        pol.verification_required = req.is_enabled
        pol.status = status_str
        pol.approval_condition = "any_one"
        pol.min_approvals = 1
        pol.start_date_time = req.start_date_time
        pol.end_date_time = req.end_date_time
        pol.is_infinite = req.is_infinite
        pol.policy_version += 1
        pol.updated_at = datetime.utcnow()

        db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == pol.id
        ).delete()
        for uid in set(req.assigned_verifier_ids):
            db.add(models.VerificationPolicyVerifier(policy_id=pol.id, user_id=uid))
        change_type = "UPDATE"
    else:
        pol = models.VerificationPolicy(
            organisation_id=org_id,
            company_id=company_id,
            rule_name="Global Verification Policy",
            scope_level="global",
            verification_required=req.is_enabled,
            approval_condition="any_one",
            min_approvals=1,
            status=status_str,
            start_date_time=req.start_date_time,
            end_date_time=req.end_date_time,
            is_infinite=req.is_infinite,
            policy_version=1,
            created_by=current_user.id
        )
        db.add(pol)
        db.flush()
        for uid in set(req.assigned_verifier_ids):
            db.add(models.VerificationPolicyVerifier(policy_id=pol.id, user_id=uid))
        change_type = "CREATE"

    snapshot = {
        "rule_name": pol.rule_name,
        "scope_level": "global",
        "verification_required": pol.verification_required,
        "status": pol.status,
        "start_date_time": pol.start_date_time.isoformat() if pol.start_date_time else None,
        "end_date_time": pol.end_date_time.isoformat() if pol.end_date_time else None,
        "is_infinite": pol.is_infinite,
        "assigned_verifier_ids": list(set(req.assigned_verifier_ids))
    }
    db.add(models.VerificationPolicyHistory(
        policy_id=pol.id,
        policy_version=pol.policy_version,
        changed_by=current_user.id,
        change_type=change_type,
        snapshot_data=json.dumps(snapshot)
    ))
    db.commit()

    return {"status": "SUCCESS", "policy_id": pol.id, "message": "Global verification policy saved successfully."}


@router.post("/policies/save-section")
def save_section_policy(
    req: SectionPolicySaveSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Saves or updates a Section-level Verification Policy.
    """
    _check_policy_admin(current_user, company_id, reg_db)
    org_id = getattr(current_user, "organization_id", None) or company_id

    policies = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.company_id == company_id,
        models.VerificationPolicy.scope_level == "section"
    ).all()

    target_pol = None
    for p in policies:
        try:
            secs = json.loads(p.target_sections or "[]")
            if req.section_name in secs:
                target_pol = p
                break
        except Exception:
            pass

    status_str = "active" if req.is_enabled else "inactive"

    if target_pol:
        target_pol.verification_required = req.is_enabled
        target_pol.status = status_str
        target_pol.approval_condition = "any_one"
        target_pol.min_approvals = 1
        target_pol.target_module = req.module_name or target_pol.target_module
        target_pol.start_date_time = req.start_date_time
        target_pol.end_date_time = req.end_date_time
        target_pol.is_infinite = req.is_infinite
        target_pol.policy_version += 1
        target_pol.updated_at = datetime.utcnow()

        db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == target_pol.id
        ).delete()
        for uid in set(req.assigned_verifier_ids):
            db.add(models.VerificationPolicyVerifier(policy_id=target_pol.id, user_id=uid))
        change_type = "UPDATE"
        pol = target_pol
    else:
        pol = models.VerificationPolicy(
            organisation_id=org_id,
            company_id=company_id,
            rule_name=f"Section: {req.section_name}",
            scope_level="section",
            target_module=req.module_name,
            target_sections=json.dumps([req.section_name]),
            verification_required=req.is_enabled,
            approval_condition="any_one",
            min_approvals=1,
            status=status_str,
            start_date_time=req.start_date_time,
            end_date_time=req.end_date_time,
            is_infinite=req.is_infinite,
            policy_version=1,
            created_by=current_user.id
        )
        db.add(pol)
        db.flush()
        for uid in set(req.assigned_verifier_ids):
            db.add(models.VerificationPolicyVerifier(policy_id=pol.id, user_id=uid))
        change_type = "CREATE"

    snapshot = {
        "rule_name": pol.rule_name,
        "scope_level": "section",
        "section_name": req.section_name,
        "verification_required": pol.verification_required,
        "status": pol.status,
        "start_date_time": pol.start_date_time.isoformat() if pol.start_date_time else None,
        "end_date_time": pol.end_date_time.isoformat() if pol.end_date_time else None,
        "is_infinite": pol.is_infinite,
        "assigned_verifier_ids": list(set(req.assigned_verifier_ids))
    }
    db.add(models.VerificationPolicyHistory(
        policy_id=pol.id,
        policy_version=pol.policy_version,
        changed_by=current_user.id,
        change_type=change_type,
        snapshot_data=json.dumps(snapshot)
    ))
    db.commit()

    return {"status": "SUCCESS", "policy_id": pol.id, "message": f"Section verification policy for '{req.section_name}' saved successfully."}


@router.post("/policies/save-process")
def save_process_policy(
    req: ProcessPolicySaveSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Saves, updates, or resets an Individual Process Policy.
    Supports:
    - config_mode = 'inherited': Removes custom process rule to inherit from Section/Global.
    - config_mode = 'custom_on': Custom verification required for this process.
    - config_mode = 'custom_off': Explicit Exemption (verification not required).
    """
    _check_policy_admin(current_user, company_id, reg_db)
    org_id = getattr(current_user, "organization_id", None) or company_id

    policies = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.company_id == company_id,
        models.VerificationPolicy.scope_level == "process"
    ).all()

    target_pol = None
    for p in policies:
        try:
            procs = json.loads(p.target_processes or "[]")
            if req.process_code in procs:
                target_pol = p
                break
        except Exception:
            pass

    if req.config_mode == "inherited":
        if target_pol:
            db.query(models.VerificationPolicyVerifier).filter(
                models.VerificationPolicyVerifier.policy_id == target_pol.id
            ).delete()
            db.delete(target_pol)
            db.commit()
        return {"status": "SUCCESS", "message": f"Process '{req.process_code}' reset to Inherited configuration."}

    verif_required = (req.config_mode == "custom_on")
    status_str = "active"

    if target_pol:
        target_pol.verification_required = verif_required
        target_pol.status = status_str
        target_pol.config_mode = req.config_mode
        target_pol.parent_section = req.section_name
        target_pol.target_module = req.module_name or target_pol.target_module
        target_pol.approval_condition = "any_one"
        target_pol.min_approvals = 1
        target_pol.start_date_time = req.start_date_time
        target_pol.end_date_time = req.end_date_time
        target_pol.is_infinite = req.is_infinite
        target_pol.policy_version += 1
        target_pol.updated_at = datetime.utcnow()

        db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == target_pol.id
        ).delete()
        for uid in set(req.assigned_verifier_ids):
            db.add(models.VerificationPolicyVerifier(policy_id=target_pol.id, user_id=uid))
        change_type = "UPDATE"
        pol = target_pol
    else:
        pol = models.VerificationPolicy(
            organisation_id=org_id,
            company_id=company_id,
            rule_name=f"Process: {req.process_code}",
            scope_level="process",
            target_module=req.module_name,
            target_sections=json.dumps([req.section_name]),
            target_processes=json.dumps([req.process_code]),
            parent_section=req.section_name,
            config_mode=req.config_mode,
            verification_required=verif_required,
            approval_condition="any_one",
            min_approvals=1,
            status=status_str,
            start_date_time=req.start_date_time,
            end_date_time=req.end_date_time,
            is_infinite=req.is_infinite,
            policy_version=1,
            created_by=current_user.id
        )
        db.add(pol)
        db.flush()
        for uid in set(req.assigned_verifier_ids):
            db.add(models.VerificationPolicyVerifier(policy_id=pol.id, user_id=uid))
        change_type = "CREATE"

    snapshot = {
        "rule_name": pol.rule_name,
        "scope_level": "process",
        "process_code": req.process_code,
        "config_mode": req.config_mode,
        "verification_required": pol.verification_required,
        "status": pol.status,
        "start_date_time": pol.start_date_time.isoformat() if pol.start_date_time else None,
        "end_date_time": pol.end_date_time.isoformat() if pol.end_date_time else None,
        "is_infinite": pol.is_infinite,
        "assigned_verifier_ids": list(set(req.assigned_verifier_ids))
    }
    db.add(models.VerificationPolicyHistory(
        policy_id=pol.id,
        policy_version=pol.policy_version,
        changed_by=current_user.id,
        change_type=change_type,
        snapshot_data=json.dumps(snapshot)
    ))
    db.commit()

    return {"status": "SUCCESS", "policy_id": pol.id, "message": f"Process verification policy for '{req.process_code}' saved successfully."}


# --- Governance Dashboard & Activity Endpoints ---

@router.get("/dashboard")
def get_governance_dashboard_metrics(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns live metrics for Governance & Verification Dashboard:
    - pending_verification
    - awaiting_assignment
    - verified
    - rejected
    - edit_requests
    - delete_requests
    - unlock_approved
    - correction_pending_reverification
    - completed
    """
    edit_requests = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id,
        models.RecordEditDeleteRequest.request_type == "EDIT",
        models.RecordEditDeleteRequest.status.in_(["PENDING", "AWAITING_ASSIGNMENT"])
    ).count()

    delete_requests = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id,
        models.RecordEditDeleteRequest.request_type == "DELETE",
        models.RecordEditDeleteRequest.status.in_(["PENDING", "AWAITING_ASSIGNMENT"])
    ).count()

    completed = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id,
        models.RecordEditDeleteRequest.status == "COMPLETED"
    ).count()

    now = datetime.utcnow()
    unlock_approved = db.query(models.RecordUnlockGrant).filter(
        models.RecordUnlockGrant.company_id == company_id,
        models.RecordUnlockGrant.status == "ACTIVE",
        models.RecordUnlockGrant.expires_at > now,
        models.RecordUnlockGrant.revoked_at.is_(None)
    ).count()

    verifications = db.query(models.RecordVerification).filter(
        models.RecordVerification.company_id == company_id
    ).all()

    verified_count = 0
    rejected_count = 0
    for rv in verifications:
        meta = rv.verification_metadata or {}
        st = meta.get("status", "")
        if st == "REJECTED":
            rejected_count += 1
        elif rv.is_active == 1:
            verified_count += 1

    tracked = ["transactions", "raw_material_purchases", "invoices", "wage_records", "attendances"]
    pending_count = 0
    awaiting_assignment_count = 0
    correction_pending = 0

    verified_keys = {(rv.target_table, rv.target_record_id) for rv in verifications if rv.is_active == 1}

    for tbl in tracked:
        try:
            rows = db.execute(
                text(f"SELECT id, created_by FROM `{tbl}` WHERE company_id = :comp ORDER BY id DESC LIMIT 50"),
                {"comp": company_id}
            ).fetchall()
            for r in rows:
                rid = r[0]
                if (tbl, rid) not in verified_keys:
                    pol, src = VerificationPolicyResolver.resolve_effective_policy(db, company_id, tbl)
                    if pol and pol.verification_required:
                        vids = VerificationPolicyResolver.get_currently_eligible_verifier_ids(db, pol)
                        if len(vids) == 0:
                            awaiting_assignment_count += 1
                        else:
                            pending_count += 1
        except Exception:
            pass

    return {
        "pending_verification": pending_count,
        "awaiting_assignment": awaiting_assignment_count,
        "verified": verified_count,
        "rejected": rejected_count,
        "edit_requests": edit_requests,
        "delete_requests": delete_requests,
        "unlock_approved": unlock_approved,
        "correction_pending_reverification": correction_pending,
        "completed": completed
    }


@router.get("/activity")
def get_governance_activity(
    section: Optional[str] = None,
    process: Optional[str] = None,
    status_filter: Optional[str] = None,
    search: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns ledger of recent records with Section, Process, Record ID, Handled By,
    Created At, Assigned Verifiers, Verified By, Verified At, Status, and Actions.
    """
    all_users = {u.id: (getattr(u, "display_name", None) or u.username) for u in db.query(models.User).all()}

    rv_map = {}
    for rv in db.query(models.RecordVerification).filter(
        models.RecordVerification.company_id == company_id
    ).all():
        rv_map[(rv.target_table, rv.target_record_id)] = rv

    tracked_tables = ["transactions", "raw_material_purchases", "invoices", "wage_records", "attendances"]
    records = []

    for tbl in tracked_tables:
        sec_info = TABLE_MAPPINGS.get(tbl, {})
        sec_name = sec_info.get("section", tbl.title())
        proc_code = sec_info.get("default_process", f"{tbl}.create")

        if section and section.lower() != sec_name.lower():
            continue
        if process and process.lower() != proc_code.lower():
            continue

        pol, src = VerificationPolicyResolver.resolve_effective_policy(db, company_id, tbl, proc_code)
        eligible_vids = VerificationPolicyResolver.get_currently_eligible_verifier_ids(db, pol) if pol else []
        assigned_names = [all_users.get(uid, f"User#{uid}") for uid in eligible_vids]

        try:
            rows = db.execute(
                text(f"SELECT id, created_by, created_at FROM `{tbl}` WHERE company_id = :comp ORDER BY id DESC LIMIT 20"),
                {"comp": company_id}
            ).fetchall()
        except Exception:
            continue

        for r in rows:
            rid = r[0]
            c_by = r[1]
            c_at = r[2]

            rv = rv_map.get((tbl, rid))
            rejection_reason = None
            verified_by_name = None
            verified_at_str = None

            if rv:
                meta = rv.verification_metadata or {}
                if meta.get("status") == "REJECTED":
                    rec_status = "REJECTED"
                    rejection_reason = rv.verification_notes
                elif rv.is_active == 1:
                    rec_status = "VERIFIED"
                    verified_by_name = all_users.get(rv.verified_by, f"User#{rv.verified_by}")
                    verified_at_str = rv.verified_at.isoformat() if rv.verified_at else None
                else:
                    rec_status = "PENDING_VERIFICATION"
            else:
                if pol and not pol.verification_required:
                    rec_status = "EXEMPT"
                elif len(eligible_vids) == 0:
                    rec_status = "AWAITING_ASSIGNMENT"
                else:
                    rec_status = "PENDING_VERIFICATION"

            if status_filter and status_filter.upper() != rec_status.upper():
                continue

            handled_by_name = all_users.get(c_by, f"User#{c_by}") if c_by else "System"

            records.append({
                "id": rid,
                "target_table": tbl,
                "section": sec_name,
                "process": proc_code,
                "record_identifier": f"{tbl[:4].upper()}#{rid}",
                "handled_by": handled_by_name,
                "creator_id": c_by,
                "created_at": c_at.isoformat() if hasattr(c_at, "isoformat") else str(c_at),
                "assigned_verifiers": assigned_names,
                "assigned_verifier_ids": eligible_vids,
                "verified_by": verified_by_name,
                "verified_at": verified_at_str,
                "status": rec_status,
                "rejection_reason": rejection_reason,
                "can_current_user_verify": bool(
                    rec_status in ("PENDING_VERIFICATION", "AWAITING_ASSIGNMENT") and
                    (not c_by or c_by != current_user.id) and
                    (not eligible_vids or current_user.id in eligible_vids or getattr(current_user, "is_superadmin", False))
                )
            })

    records.sort(key=lambda x: str(x["created_at"]), reverse=True)
    total = len(records)
    paginated = records[offset:offset+limit]

    return {
        "total": total,
        "records": paginated
    }


@router.post("/records/verify")
def verify_single_record(
    req: RecordVerifyActionSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Verifies and seals a record under the effective verification policy.
    Fixed Rule: ANY ONE ASSIGNED USER CAN APPROVE.
    Anti-Self Verification: Originator cannot verify their own record.
    """
    creator_id = _get_entity_creator_id(db, req.target_table, req.target_record_id)
    if creator_id and creator_id == current_user.id:
        raise HTTPException(
            status_code=403,
            detail=f"Separation of Duties violation: The creator of {req.target_table}#{req.target_record_id} cannot verify their own record."
        )

    pol, source = VerificationPolicyResolver.resolve_effective_policy(
        db=db,
        company_id=company_id,
        entity_type=req.target_table
    )
    if pol:
        vids = VerificationPolicyResolver.get_currently_eligible_verifier_ids(db, pol)
        is_admin = str(getattr(current_user, "role", "")).lower() in ("super_admin", "admin", "owner", "ceo") or getattr(current_user, "is_superadmin", False)
        if vids and current_user.id not in vids and not is_admin:
            raise HTTPException(
                status_code=403,
                detail=f"User '{current_user.username}' is not assigned as an authorized verifier for this process."
            )

    rv = db.query(models.RecordVerification).filter(
        models.RecordVerification.target_table == req.target_table,
        models.RecordVerification.target_record_id == req.target_record_id
    ).first()

    now = datetime.utcnow()
    policy_id = pol.id if pol else None

    if rv:
        rv.verified_by = current_user.id
        rv.verifier_role = getattr(current_user, "role", "admin")
        rv.verification_notes = req.notes or "Verified via Governance Activity"
        rv.verification_metadata = {"status": "VERIFIED", "policy_id": policy_id}
        rv.verified_at = now
        rv.is_active = 1
    else:
        rv = models.RecordVerification(
            organisation_id=getattr(current_user, "organization_id", 1) or 1,
            company_id=company_id,
            target_table=req.target_table,
            target_record_id=req.target_record_id,
            risk_tier="STANDARD",
            verified_by=current_user.id,
            verifier_role=getattr(current_user, "role", "admin"),
            verification_notes=req.notes or "Verified via Governance Activity",
            verification_metadata={"status": "VERIFIED", "policy_id": policy_id},
            verified_at=now,
            is_active=1
        )
        db.add(rv)

    st = governance_registry.get_or_create_state(req.target_table, req.target_record_id)
    st.verification_status = VerificationStatus.VERIFIED
    st.lock_status = LockStatus.SEALED

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="RECORD_VERIFIED_AND_SEALED",
        entity_type=req.target_table,
        entity_id=req.target_record_id,
        company_id=company_id,
        metadata={"policy_id": policy_id, "notes": req.notes}
    )
    db.commit()

    return {
        "status": "SUCCESS",
        "verification_status": "VERIFIED",
        "lock_status": "SEALED",
        "message": "Record successfully verified and sealed."
    }


@router.post("/records/reject")
def reject_single_record(
    req: RecordRejectActionSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Rejects a record with mandatory reason.
    Anti-Self Verification: Originator cannot reject their own record.
    """
    if not req.rejection_reason or not req.rejection_reason.strip():
        raise HTTPException(status_code=400, detail="Rejection reason is required.")

    creator_id = _get_entity_creator_id(db, req.target_table, req.target_record_id)
    if creator_id and creator_id == current_user.id:
        raise HTTPException(
            status_code=403,
            detail=f"Separation of Duties violation: The creator of {req.target_table}#{req.target_record_id} cannot reject their own record."
        )

    pol, source = VerificationPolicyResolver.resolve_effective_policy(
        db=db,
        company_id=company_id,
        entity_type=req.target_table
    )
    if pol:
        vids = VerificationPolicyResolver.get_currently_eligible_verifier_ids(db, pol)
        is_admin = str(getattr(current_user, "role", "")).lower() in ("super_admin", "admin", "owner", "ceo") or getattr(current_user, "is_superadmin", False)
        if vids and current_user.id not in vids and not is_admin:
            raise HTTPException(
                status_code=403,
                detail=f"User '{current_user.username}' is not assigned as an authorized verifier for this process."
            )

    rv = db.query(models.RecordVerification).filter(
        models.RecordVerification.target_table == req.target_table,
        models.RecordVerification.target_record_id == req.target_record_id
    ).first()

    now = datetime.utcnow()
    policy_id = pol.id if pol else None

    if rv:
        rv.verified_by = current_user.id
        rv.verifier_role = getattr(current_user, "role", "admin")
        rv.verification_notes = req.rejection_reason
        rv.verification_metadata = {"status": "REJECTED", "policy_id": policy_id}
        rv.verified_at = now
        rv.is_active = 0
    else:
        rv = models.RecordVerification(
            organisation_id=getattr(current_user, "organization_id", 1) or 1,
            company_id=company_id,
            target_table=req.target_table,
            target_record_id=req.target_record_id,
            risk_tier="STANDARD",
            verified_by=current_user.id,
            verifier_role=getattr(current_user, "role", "admin"),
            verification_notes=req.rejection_reason,
            verification_metadata={"status": "REJECTED", "policy_id": policy_id},
            verified_at=now,
            is_active=0
        )
        db.add(rv)

    st = governance_registry.get_or_create_state(req.target_table, req.target_record_id)
    st.verification_status = VerificationStatus.REJECTED
    st.lock_status = LockStatus.UNLOCKED

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="RECORD_REJECTED",
        entity_type=req.target_table,
        entity_id=req.target_record_id,
        company_id=company_id,
        metadata={"policy_id": policy_id, "rejection_reason": req.rejection_reason}
    )
    db.commit()

    return {
        "status": "REJECTED",
        "rejection_reason": req.rejection_reason,
        "message": "Record rejected."
    }


# --- Edit & Delete Requests Workflow Endpoints (Features D & E) ---

@router.post("/requests/submit")
def submit_edit_delete_request(
    req: EditDeleteRequestSubmitSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Submits an Edit or Delete request on a verified/locked record.
    If 0 eligible assigned users exist, saved as AWAITING_ASSIGNMENT.
    """
    org_id = getattr(current_user, "organization_id", None) or company_id

    pol, source = VerificationPolicyResolver.resolve_effective_policy(
        db=db,
        company_id=company_id,
        entity_type=req.target_table
    )
    initial_status = "PENDING"
    if pol:
        vids = VerificationPolicyResolver.get_currently_eligible_verifier_ids(db, pol)
        if len(vids) == 0:
            initial_status = "AWAITING_ASSIGNMENT"

    req_obj = models.RecordEditDeleteRequest(
        organisation_id=org_id,
        company_id=company_id,
        target_table=req.target_table,
        target_record_id=req.target_record_id,
        request_type=req.request_type,
        reason=req.reason,
        requested_by=current_user.id,
        status=initial_status,
        policy_version=str(getattr(pol, "policy_version", 1)) if pol else "1"
    )
    db.add(req_obj)
    db.commit()
    db.refresh(req_obj)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action=f"RECORD_{req.request_type}_REQUESTED",
        entity_type=req.target_table,
        entity_id=req.target_record_id,
        company_id=company_id,
        metadata={"request_id": req_obj.id, "reason": req.reason, "status": initial_status}
    )
    db.commit()

    return {
        "status": "SUCCESS",
        "request_id": req_obj.id,
        "request_type": req_obj.request_type,
        "request_status": req_obj.status,
        "message": f"{req.request_type} request submitted successfully."
    }


@router.get("/requests")
def list_edit_delete_requests(
    status: Optional[str] = None,
    request_type: Optional[str] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Lists Edit and Delete requests with requester/reviewer details and decision authorization.
    """
    query = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id
    )
    if status:
        query = query.filter(models.RecordEditDeleteRequest.status == status)
    if request_type:
        query = query.filter(models.RecordEditDeleteRequest.request_type == request_type)

    reqs = query.order_by(models.RecordEditDeleteRequest.id.desc()).all()
    all_users = {u.id: (getattr(u, "display_name", None) or u.username) for u in db.query(models.User).all()}

    results = []
    for r in reqs:
        results.append({
            "id": r.id,
            "target_table": r.target_table,
            "target_record_id": r.target_record_id,
            "request_type": r.request_type,
            "reason": r.reason,
            "status": r.status,
            "requested_by": r.requested_by,
            "requester_name": all_users.get(r.requested_by, f"User#{r.requested_by}"),
            "requested_at": r.requested_at.isoformat() if r.requested_at else None,
            "reviewed_by": r.reviewed_by,
            "reviewer_name": all_users.get(r.reviewed_by, f"User#{r.reviewed_by}") if r.reviewed_by else None,
            "reviewed_at": r.reviewed_at.isoformat() if r.reviewed_at else None,
            "rejection_reason": r.rejection_reason,
            "unlock_grant_id": r.unlock_grant_id,
            "policy_version": r.policy_version,
            "can_current_user_decide": bool(
                r.status in ("PENDING", "AWAITING_ASSIGNMENT") and
                r.requested_by != current_user.id
            )
        })

    return {"requests": results}


@router.post("/requests/{request_id}/decision")
def decide_edit_delete_request(
    request_id: int,
    req: RequestDecisionSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Reviewer decision on Edit/Delete request:
    - ALLOW: Creates temporary operation-specific RecordUnlockGrant (default 30 mins).
    - REJECT: Rejects request with mandatory explanation.
    Anti-Self Verification: Requester cannot decide on their own request.
    """
    req_obj = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.id == request_id,
        models.RecordEditDeleteRequest.company_id == company_id
    ).first()

    if not req_obj:
        raise HTTPException(status_code=404, detail="Edit/Delete request not found.")

    if req_obj.status not in ("PENDING", "AWAITING_ASSIGNMENT"):
        raise HTTPException(status_code=400, detail=f"Request is already in '{req_obj.status}' status.")

    if req_obj.requested_by == current_user.id:
        raise HTTPException(
            status_code=403,
            detail="Separation of Duties violation: Originator cannot approve or reject their own edit/delete request."
        )

    pol, source = VerificationPolicyResolver.resolve_effective_policy(
        db=db,
        company_id=company_id,
        entity_type=req_obj.target_table
    )
    if pol:
        vids = VerificationPolicyResolver.get_currently_eligible_verifier_ids(db, pol)
        is_admin = str(getattr(current_user, "role", "")).lower() in ("super_admin", "admin", "owner", "ceo") or getattr(current_user, "is_superadmin", False)
        if vids and current_user.id not in vids and not is_admin:
            raise HTTPException(status_code=403, detail="You are not an authorized verifier for this process.")

    if req.decision == "ALLOW":
        grant = governance_registry.create_unlock_grant(
            entity_type=req_obj.target_table,
            entity_id=req_obj.target_record_id,
            user_id=req_obj.requested_by,
            reason=f"Approved {req_obj.request_type} request #{req_obj.id}: {req.reason or req_obj.reason or ''}",
            duration_minutes=req.duration_minutes
        )

        db_grant = models.RecordUnlockGrant(
            organisation_id=req_obj.organisation_id,
            company_id=company_id,
            target_table=req_obj.target_table,
            target_record_id=req_obj.target_record_id,
            unlocked_by=current_user.id,
            reason=f"Approved {req_obj.request_type} request #{req_obj.id}: {req.reason or req_obj.reason or ''}",
            duration_hours=max(1, req.duration_minutes // 60),
            granted_at=datetime.utcnow(),
            expires_at=datetime.utcnow() + timedelta(minutes=req.duration_minutes),
            status="ACTIVE"
        )
        db.add(db_grant)
        db.flush()

        # Unlock runtime record
        st = governance_registry.get_or_create_state(req_obj.target_table, req_obj.target_record_id)
        st.lock_status = LockStatus.UNLOCKED

        req_obj.status = "APPROVED"
        req_obj.reviewed_by = current_user.id
        req_obj.reviewed_at = datetime.utcnow()
        req_obj.unlock_grant_id = db_grant.id
        db.commit()

        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action=f"RECORD_{req_obj.request_type}_APPROVED",
            entity_type=req_obj.target_table,
            entity_id=req_obj.target_record_id,
            company_id=company_id,
            metadata={"request_id": req_obj.id, "grant_id": db_grant.id, "duration_minutes": req.duration_minutes}
        )
        db.commit()

        return {
            "status": "APPROVED",
            "request_id": req_obj.id,
            "unlock_grant_id": db_grant.id,
            "expires_at": db_grant.expires_at.isoformat(),
            "message": "Request approved. Record unlocked for correction."
        }
    else:
        req_obj.status = "REJECTED"
        req_obj.reviewed_by = current_user.id
        req_obj.reviewed_at = datetime.utcnow()
        req_obj.rejection_reason = req.reason or "Rejected by verifier."
        db.commit()

        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action=f"RECORD_{req_obj.request_type}_REJECTED",
            entity_type=req_obj.target_table,
            entity_id=req_obj.target_record_id,
            company_id=company_id,
            metadata={"request_id": req_obj.id, "rejection_reason": req_obj.rejection_reason}
        )
        db.commit()

        return {
            "status": "REJECTED",
            "request_id": req_obj.id,
            "message": "Request rejected."
        }


@router.post("/requests/{request_id}/complete")
def complete_edit_delete_request(
    request_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Finalizes an approved Edit or Delete request.
    For DELETE: Executes tombstone soft-deletion.
    """
    req_obj = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.id == request_id,
        models.RecordEditDeleteRequest.company_id == company_id
    ).first()

    if not req_obj:
        raise HTTPException(status_code=404, detail="Request not found.")

    if req_obj.request_type == "DELETE":
        try:
            db.execute(text(f"UPDATE `{req_obj.target_table}` SET is_deleted = 1, updated_at = :now WHERE id = :id"), {
                "now": datetime.utcnow(),
                "id": req_obj.target_record_id
            })
        except Exception:
            pass
        st = governance_registry.get_or_create_state(req_obj.target_table, req_obj.target_record_id)
        st.lock_status = LockStatus.TOMBSTONED
        st.verification_status = VerificationStatus.UNVERIFIED

    req_obj.status = "COMPLETED"
    db.commit()

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action=f"RECORD_{req_obj.request_type}_COMPLETED",
        entity_type=req_obj.target_table,
        entity_id=req_obj.target_record_id,
        company_id=company_id,
        metadata={"request_id": req_obj.id, "type": req_obj.request_type}
    )
    db.commit()

    return {"status": "SUCCESS", "message": f"{req_obj.request_type} request completed."}


