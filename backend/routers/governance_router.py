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
from datetime import datetime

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
    validate_and_apply_transition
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
    if role_name in ("super_admin", "ceo", "admin", "owner", "org_admin", "orgadmin", "manager") or RBACService.is_system_admin_user(reg_db, user):
        return

    perm_map = {
        "transactions": ("ledger", "verify"),
        "accounts": ("ledger", "verify"),
        "wage_records": ("hr.payroll", "verify"),
        "payrolls": ("hr.payroll", "verify"),
        "employees": ("hr.employees", "verify"),
        "attendances": ("hr.attendance", "verify"),
        "job_work_entries": ("hr.job_work", "verify"),
        "raw_material_purchases": ("purchases", "verify"),
        "invoices": ("sales", "verify"),
        "gst_invoices": ("sales", "verify"),
        "inventory_ledger": ("inventory", "verify"),
        "assets": ("assets", "verify"),
    }
    mod, act = perm_map.get(entity_type.lower(), ("ledger", "update"))
    if not RBACService.has_permission(reg_db, user, company_id, mod, act):
        fallback_mod = mod.split('.')[0]
        if not (RBACService.has_permission(reg_db, user, company_id, fallback_mod, "update") or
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
            raise SoDViolationException(f"Separation of Duties violation: Originator cannot verify their own record #{eid}.")

        st = governance_registry.get_or_create_state(req.entity_type, eid)
        v, l, r, lif = validate_and_apply_transition(
            action=GovernanceAction.VERIFY,
            current_verif=st.verification_status,
            current_lock=st.lock_status,
            current_reconc=st.reconciliation_status,
            current_lifec=st.lifecycle_status
        )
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
        raise SoDViolationException(f"Separation of Duties violation: Originator cannot verify their own record #{entity_id}.")

    st = governance_registry.get_or_create_state(entity_type, entity_id)
    v, l, r, lif = validate_and_apply_transition(
        action=GovernanceAction.VERIFY,
        current_verif=st.verification_status,
        current_lock=st.lock_status,
        current_reconc=st.reconciliation_status,
        current_lifec=st.lifecycle_status
    )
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


class VerificationApprovalSubmitSchema(BaseModel):
    entity_type: str
    entity_id: int
    decision: str = Field(default="APPROVED", pattern="^(APPROVED|REJECTED)$")
    notes: Optional[str] = None


def _check_policy_admin(user: models.User) -> bool:
    role_str = str(getattr(user, "role", "")).lower() if getattr(user, "role", None) else ""
    admin_roles = {"superadmin", "orgadmin", "owner", "ceo", "manager", "admin"}
    if getattr(user, "is_superadmin", False) or getattr(user, "role_id", None) == 1 or any(r in role_str for r in admin_roles):
        return True
    try:
        if RBACService.has_permission(user, "settings.companies.manage") or RBACService.has_permission(user, "settings.roles.manage"):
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
    pol = VerificationPolicyResolver.resolve_effective_policy(
        db=db,
        company_id=company_id,
        entity_type=entity_type,
        process_code=process_code
    )

    if not pol:
        return {
            "has_policy": False,
            "verification_required": True,  # Fallback standard requirement
            "effective_scope": "default",
            "approval_condition": "any_one",
            "min_approvals": 1,
            "assigned_verifiers": [],
            "current_approvals": [],
            "is_fully_verified": False,
            "can_current_user_verify": True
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
    is_creator = bool(creator_id and creator_id == current_user.id)

    # Can current user verify:
    # 1. Not creator
    # 2. Must be in assigned verifiers (if assigned verifiers are configured)
    is_assigned = (not assigned_vids) or (current_user.id in assigned_vids)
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
    pol = VerificationPolicyResolver.resolve_effective_policy(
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

