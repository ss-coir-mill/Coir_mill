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


def _normalize_entity_type(entity_type: str) -> str:
    """Normalizes entity names between frontend singular names and backend table names."""
    et = entity_type.strip().lower()
    mapping = {
        "transaction": "transactions",
        "employee": "employees",
        "wage_record": "wage_records",
        "payroll": "payrolls",
        "purchase": "raw_material_purchases",
        "raw_material_purchase": "raw_material_purchases",
        "invoice": "invoices",
        "gst_invoice": "gst_invoices",
        "asset": "assets",
        "account": "accounts",
        "attendance": "attendances",
        "inventory": "inventory_ledger"
    }
    return mapping.get(et, et)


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
    if role_name in ("super_admin", "ceo", "admin") or RBACService.is_system_admin_user(reg_db, user):
        return

    perm_map = {
        "transactions": ("ledger", "verify"),
        "accounts": ("ledger", "verify"),
        "wage_records": ("hr.payroll", "verify"),
        "payrolls": ("hr.payroll", "verify"),
        "employees": ("hr.employees", "verify"),
        "raw_material_purchases": ("purchases", "verify"),
        "invoices": ("sales", "verify"),
        "gst_invoices": ("sales", "verify"),
        "inventory_ledger": ("inventory", "verify"),
        "assets": ("assets", "verify"),
    }
    mod, act = perm_map.get(entity_type.lower(), ("ledger", "update"))
    if not RBACService.has_permission(reg_db, user, company_id, mod, act):
        fallback_mod = mod.split('.')[0]
        if not RBACService.has_permission(reg_db, user, company_id, fallback_mod, "update"):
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
    normalized_type = _normalize_entity_type(req.entity_type)
    _check_verification_permission(current_user, company_id, normalized_type, reg_db)

    verified_count = 0
    for eid in req.entity_ids:
        # Separation of Duties check
        creator_id = _get_entity_creator_id(db, normalized_type, eid)
        if creator_id and creator_id == current_user.id:
            raise SoDViolationException(f"Separation of Duties violation: Originator cannot verify their own record #{eid}.")

        st = governance_registry.get_or_create_state(normalized_type, eid)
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
                models.RecordVerification.target_table == normalized_type,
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
                    target_table=normalized_type,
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
            entity_type=normalized_type,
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
    normalized_type = _normalize_entity_type(entity_type)
    _check_verification_permission(current_user, company_id, normalized_type, reg_db)

    # Separation of Duties check
    creator_id = _get_entity_creator_id(db, normalized_type, entity_id)
    if creator_id and creator_id == current_user.id:
        raise SoDViolationException(f"Separation of Duties violation: Originator cannot verify their own record #{entity_id}.")

    st = governance_registry.get_or_create_state(normalized_type, entity_id)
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
            models.RecordVerification.target_table == normalized_type,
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
                target_table=normalized_type,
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
        entity_type=normalized_type,
        entity_id=entity_id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={"verification_status": v.value, "lock_status": l.value}
    )
    db.commit()

    return {
        "status": "success",
        "entity_type": normalized_type,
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
