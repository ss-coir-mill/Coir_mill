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
from sqlalchemy import text, inspect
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
    entity_types: List[str] = Field(default=["transactions", "wage_records", "payrolls", "raw_material_purchases", "purchase_invoices", "invoices", "gst_invoices"])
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
        "purchase_invoices": ("purchases", "verify"),
        "purchase_invoice": ("purchases", "verify"),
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


def check_user_has_operation_permission(
    reg_db: Session,
    user: models.User,
    company_id: int,
    target_table: str,
    operation: str  # "EDIT" or "DELETE"
) -> bool:
    """
    Evaluates whether the user possesses active canonical Edit or Delete permissions
    for the specified entity under the RBAC hierarchy.
    """
    if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
        return False
    if RBACService.is_system_admin_user(reg_db, user):
        return True

    op = operation.upper().strip()
    tbl = target_table.lower().strip()

    perms_by_table = {
        "employees": {
            "EDIT": [("hr.employees", "edit"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.employees", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "employee": {
            "EDIT": [("hr.employees", "edit"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.employees", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "attendances": {
            "EDIT": [("hr.attendance", "mark"), ("hr.attendance", "edit"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.attendance", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "attendance": {
            "EDIT": [("hr.attendance", "mark"), ("hr.attendance", "edit"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.attendance", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "wage_records": {
            "EDIT": [("hr.job_work", "edit"), ("hr.payroll", "calculate"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.job_work", "delete"), ("hr.payroll", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "wage_record": {
            "EDIT": [("hr.job_work", "edit"), ("hr.payroll", "calculate"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.job_work", "delete"), ("hr.payroll", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "job_work_entries": {
            "EDIT": [("hr.job_work", "edit"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.job_work", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "job_work": {
            "EDIT": [("hr.job_work", "edit"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.job_work", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "payrolls": {
            "EDIT": [("hr.payroll", "calculate"), ("hr.payroll", "edit"), ("hr.payroll", "update"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.payroll", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "payroll": {
            "EDIT": [("hr.payroll", "calculate"), ("hr.payroll", "edit"), ("hr.payroll", "update"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.payroll", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "payroll_batches": {
            "EDIT": [("hr.payroll", "calculate"), ("hr.payroll", "edit"), ("hr.payroll", "update"), ("hr", "edit"), ("hr", "update"), ("hr", "manage")],
            "DELETE": [("hr.payroll", "delete"), ("hr", "delete"), ("hr", "manage")]
        },
        "vendors": {
            "EDIT": [("purchases.vendors", "edit"), ("purchases", "edit"), ("purchases", "update"), ("purchases", "manage")],
            "DELETE": [("purchases.vendors", "delete"), ("purchases", "delete"), ("purchases", "manage")]
        },
        "vendor": {
            "EDIT": [("purchases.vendors", "edit"), ("purchases", "edit"), ("purchases", "update"), ("purchases", "manage")],
            "DELETE": [("purchases.vendors", "delete"), ("purchases", "delete"), ("purchases", "manage")]
        },
        "raw_material_purchases": {
            "EDIT": [("purchases.orders", "edit"), ("purchases", "edit"), ("purchases", "update"), ("purchases", "manage")],
            "DELETE": [("purchases.orders", "cancel"), ("purchases", "delete"), ("purchases", "manage")]
        },
        "purchases": {
            "EDIT": [("purchases.orders", "edit"), ("purchases", "edit"), ("purchases", "update"), ("purchases", "manage")],
            "DELETE": [("purchases.orders", "cancel"), ("purchases", "delete"), ("purchases", "manage")]
        },
        "purchase": {
            "EDIT": [("purchases.orders", "edit"), ("purchases", "edit"), ("purchases", "update"), ("purchases", "manage")],
            "DELETE": [("purchases.orders", "cancel"), ("purchases", "delete"), ("purchases", "manage")]
        },
        "purchase_invoices": {
            "EDIT": [("purchases.orders", "edit"), ("purchases", "edit"), ("purchases", "update"), ("purchases", "manage")],
            "DELETE": [("purchases.orders", "cancel"), ("purchases", "delete"), ("purchases", "manage")]
        },
        "purchase_invoice": {
            "EDIT": [("purchases.orders", "edit"), ("purchases", "edit"), ("purchases", "update"), ("purchases", "manage")],
            "DELETE": [("purchases.orders", "cancel"), ("purchases", "delete"), ("purchases", "manage")]
        },
        "customers": {
            "EDIT": [("sales.customers", "edit"), ("sales", "edit"), ("sales", "update"), ("sales", "manage")],
            "DELETE": [("sales.customers", "delete"), ("sales", "delete"), ("sales", "manage")]
        },
        "customer": {
            "EDIT": [("sales.customers", "edit"), ("sales", "edit"), ("sales", "update"), ("sales", "manage")],
            "DELETE": [("sales.customers", "delete"), ("sales", "delete"), ("sales", "manage")]
        },
        "invoices": {
            "EDIT": [("sales.invoices", "edit"), ("sales", "edit"), ("sales", "update"), ("sales", "manage")],
            "DELETE": [("sales.invoices", "cancel"), ("sales", "delete"), ("sales", "manage")]
        },
        "invoice": {
            "EDIT": [("sales.invoices", "edit"), ("sales", "edit"), ("sales", "update"), ("sales", "manage")],
            "DELETE": [("sales.invoices", "cancel"), ("sales", "delete"), ("sales", "manage")]
        },
        "gst_invoices": {
            "EDIT": [("sales.invoices", "edit"), ("sales", "edit"), ("sales", "update"), ("sales", "manage")],
            "DELETE": [("sales.invoices", "cancel"), ("sales", "delete"), ("sales", "manage")]
        },
        "gst_invoice": {
            "EDIT": [("sales.invoices", "edit"), ("sales", "edit"), ("sales", "update"), ("sales", "manage")],
            "DELETE": [("sales.invoices", "cancel"), ("sales", "delete"), ("sales", "manage")]
        },
        "assets": {
            "EDIT": [("assets.registry", "edit"), ("assets", "edit"), ("assets", "update"), ("assets", "manage")],
            "DELETE": [("assets.registry", "delete"), ("assets", "delete"), ("assets", "manage")]
        },
        "asset": {
            "EDIT": [("assets.registry", "edit"), ("assets", "edit"), ("assets", "update"), ("assets", "manage")],
            "DELETE": [("assets.registry", "delete"), ("assets", "delete"), ("assets", "manage")]
        },
        "universal_assets": {
            "EDIT": [("assets.registry", "edit"), ("assets", "edit"), ("assets", "update"), ("assets", "manage")],
            "DELETE": [("assets.registry", "delete"), ("assets", "delete"), ("assets", "manage")]
        },
        "asset_maintenances": {
            "EDIT": [("assets.maintenance", "edit"), ("assets", "edit"), ("assets", "update"), ("assets", "manage")],
            "DELETE": [("assets.maintenance", "delete"), ("assets", "delete"), ("assets", "manage")]
        },
        "asset_maintenance_records": {
            "EDIT": [("assets.maintenance", "edit"), ("assets", "edit"), ("assets", "update"), ("assets", "manage")],
            "DELETE": [("assets.maintenance", "delete"), ("assets", "delete"), ("assets", "manage")]
        },
        "transactions": {
            "EDIT": [("ledger.vouchers", "edit"), ("ledger.daily_ledger", "edit"), ("ledger", "edit"), ("ledger", "update"), ("ledger", "manage")],
            "DELETE": [("ledger.vouchers", "reverse"), ("ledger.daily_ledger", "delete"), ("ledger", "delete"), ("ledger", "manage")]
        },
        "transaction": {
            "EDIT": [("ledger.vouchers", "edit"), ("ledger.daily_ledger", "edit"), ("ledger", "edit"), ("ledger", "update"), ("ledger", "manage")],
            "DELETE": [("ledger.vouchers", "reverse"), ("ledger.daily_ledger", "delete"), ("ledger", "delete"), ("ledger", "manage")]
        },
        "daily_ledger": {
            "EDIT": [("ledger.vouchers", "edit"), ("ledger.daily_ledger", "edit"), ("ledger", "edit"), ("ledger", "update"), ("ledger", "manage")],
            "DELETE": [("ledger.vouchers", "reverse"), ("ledger.daily_ledger", "delete"), ("ledger", "delete"), ("ledger", "manage")]
        },
        "vouchers": {
            "EDIT": [("ledger.vouchers", "edit"), ("ledger.daily_ledger", "edit"), ("ledger", "edit"), ("ledger", "update"), ("ledger", "manage")],
            "DELETE": [("ledger.vouchers", "reverse"), ("ledger.daily_ledger", "delete"), ("ledger", "delete"), ("ledger", "manage")]
        },
        "accounts": {
            "EDIT": [("ledger.accounts", "edit"), ("ledger.accounts", "manage"), ("ledger", "edit"), ("ledger", "update"), ("ledger", "manage")],
            "DELETE": [("ledger.accounts", "delete"), ("ledger.accounts", "manage"), ("ledger", "delete"), ("ledger", "manage")]
        },
        "account": {
            "EDIT": [("ledger.accounts", "edit"), ("ledger.accounts", "manage"), ("ledger", "edit"), ("ledger", "update"), ("ledger", "manage")],
            "DELETE": [("ledger.accounts", "delete"), ("ledger.accounts", "manage"), ("ledger", "delete"), ("ledger", "manage")]
        },
    }

    req_perms = perms_by_table.get(tbl, {}).get(op, [])
    if not req_perms:
        from services.policy_resolver import TABLE_MAPPINGS
        mapping = TABLE_MAPPINGS.get(tbl)
        if mapping:
            mod = mapping.get("module", tbl)
            act = "edit" if op == "EDIT" else "delete"
            req_perms = [(mod, act), (mod, "update" if op == "EDIT" else "delete"), (mod, "manage")]

    for mod, act in req_perms:
        if RBACService.has_permission(reg_db, user, company_id, mod, act):
            return True
    return False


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


class RejectRecordRequest(BaseModel):
    reason: str = Field(min_length=1)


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
    Enforces assigned verifier authorization, Separation of Duties (anti-self verification), and database persistence.
    """
    from services.verification_access_service import VerificationAccessService
    access_info = VerificationAccessService.require_governance_verification_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id
    )
    if not VerificationAccessService.can_user_act_on_table(access_info, entity_type):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Verification denied: You are not assigned to verify or reject records for table '{entity_type}'."
        )

    can_v, reason, vids, pol = VerificationPolicyResolver.can_verify_record(
        db=db,
        current_user=current_user,
        company_id=company_id,
        entity_type=entity_type,
        entity_id=entity_id
    )
    if not can_v:
        raise HTTPException(status_code=403, detail=f"Verification denied: {reason}")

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

    now = datetime.utcnow()
    policy_id = pol.id if pol else None

    # Database persistence into record_verifications
    rv = db.query(models.RecordVerification).filter(
        models.RecordVerification.target_table == entity_type,
        models.RecordVerification.target_record_id == entity_id
    ).first()
    if rv:
        rv.verified_by = current_user.id
        rv.verifier_role = getattr(current_user, "role", "admin")
        rv.verified_at = now
        rv.is_active = 1
        rv.verification_metadata = {"status": "VERIFIED", "policy_id": policy_id}
        rv.verification_notes = "Verified via Governance API"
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
            verification_metadata={"status": "VERIFIED", "policy_id": policy_id},
            is_active=1,
            verified_at=now
        ))

    # Synchronize business table columns if present
    try:
        db.execute(text(f"UPDATE `{entity_type}` SET is_verified = 1, is_locked = 1 WHERE id = :id"), {"id": entity_id})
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
        after_state={"verification_status": v.value, "lock_status": l.value, "policy_id": policy_id}
    )
    db.commit()

    return {
        "status": "success",
        "entity_type": entity_type,
        "entity_id": entity_id,
        "verification_status": v.value,
        "lock_status": l.value,
        "verified_by": current_user.id,
        "verified_at": now.isoformat()
    }


@router.post("/reject/{entity_type}/{entity_id}")
def reject_record(
    entity_type: str,
    entity_id: int,
    req: RejectRecordRequest,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Rejects a pending record with mandatory reason.
    Enforces assigned verifier authorization, Separation of Duties, and database persistence.
    """
    from services.verification_access_service import VerificationAccessService
    access_info = VerificationAccessService.require_governance_verification_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id
    )
    if not VerificationAccessService.can_user_act_on_table(access_info, entity_type):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Verification denied: You are not assigned to verify or reject records for table '{entity_type}'."
        )

    can_v, reason, vids, pol = VerificationPolicyResolver.can_verify_record(
        db=db,
        current_user=current_user,
        company_id=company_id,
        entity_type=entity_type,
        entity_id=entity_id
    )
    if not can_v:
        raise HTTPException(status_code=403, detail=f"Rejection denied: {reason}")

    st = governance_registry.get_or_create_state(entity_type, entity_id)
    st.verification_status = VerificationStatus.REJECTED
    st.lock_status = LockStatus.UNLOCKED

    now = datetime.utcnow()
    policy_id = pol.id if pol else None

    rv = db.query(models.RecordVerification).filter(
        models.RecordVerification.target_table == entity_type,
        models.RecordVerification.target_record_id == entity_id
    ).first()

    if rv:
        rv.verified_by = current_user.id
        rv.verifier_role = getattr(current_user, "role", "admin")
        rv.verification_notes = req.reason
        rv.verification_metadata = {"status": "REJECTED", "policy_id": policy_id}
        rv.verified_at = now
        rv.is_active = 0
    else:
        rv = models.RecordVerification(
            organisation_id=getattr(current_user, "organization_id", 1) or 1,
            company_id=company_id,
            target_table=entity_type,
            target_record_id=entity_id,
            risk_tier="STANDARD",
            verified_by=current_user.id,
            verifier_role=getattr(current_user, "role", "admin"),
            verification_notes=req.reason,
            verification_metadata={"status": "REJECTED", "policy_id": policy_id},
            verified_at=now,
            is_active=0
        )
        db.add(rv)

    # Synchronize business table columns if present
    try:
        db.execute(text(f"UPDATE `{entity_type}` SET is_verified = 0, is_locked = 0 WHERE id = :id"), {"id": entity_id})
    except Exception:
        pass

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="RECORD_REJECTED",
        entity_type=entity_type,
        entity_id=entity_id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={"verification_status": "REJECTED", "rejection_reason": req.reason, "policy_id": policy_id}
    )
    db.commit()

    return {
        "status": "success",
        "entity_type": entity_type,
        "entity_id": entity_id,
        "verification_status": "REJECTED",
        "lock_status": "UNLOCKED",
        "rejection_reason": req.reason,
        "rejected_by": current_user.id,
        "rejected_at": now.isoformat()
    }


@router.get("/eligibility/{entity_type}/{entity_id}")
def check_record_eligibility(
    entity_type: str,
    entity_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Authoritative server-side check returning whether current_user can see and execute
    verification or rejection on this record, as well as domain edit/delete permissions
    and status-based request eligibility.
    """
    from services.verification_access_service import VerificationAccessService
    access_info = VerificationAccessService.require_governance_verification_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id
    )
    if not VerificationAccessService.can_user_act_on_table(access_info, entity_type):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Verification denied: You are not assigned to verify or reject records for table '{entity_type}'."
        )

    can_v, reason, vids, pol = VerificationPolicyResolver.can_verify_record(
        db=db,
        current_user=current_user,
        company_id=company_id,
        entity_type=entity_type,
        entity_id=entity_id
    )

    from services.policy_resolver import get_table_aliases
    aliases = get_table_aliases(entity_type)
    rv = db.query(models.RecordVerification).filter(
        models.RecordVerification.target_table.in_(aliases),
        models.RecordVerification.target_record_id == entity_id,
        models.RecordVerification.is_active == 1
    ).first()

    rej_rv = db.query(models.RecordVerification).filter(
        models.RecordVerification.target_table.in_(aliases),
        models.RecordVerification.target_record_id == entity_id,
        models.RecordVerification.is_active == 0
    ).order_by(models.RecordVerification.id.desc()).first()

    st = governance_registry.get_or_create_state(entity_type, entity_id)

    if rv or st.verification_status in (VerificationStatus.VERIFIED, VerificationStatus.LEGACY_SEALED) or st.lock_status == LockStatus.SEALED:
        rec_status = "VERIFIED"
        rej_reason = None
    elif rej_rv and rej_rv.verification_metadata and rej_rv.verification_metadata.get("status") == "REJECTED":
        rec_status = "REJECTED"
        rej_reason = rej_rv.verification_notes
    elif st.verification_status == VerificationStatus.REJECTED:
        rec_status = "REJECTED"
        rej_reason = "Record rejected by verifier."
    else:
        rec_status = "UNVERIFIED"
        rej_reason = None

    can_edit = check_user_has_operation_permission(reg_db, current_user, company_id, entity_type, "EDIT")
    can_delete = check_user_has_operation_permission(reg_db, current_user, company_id, entity_type, "DELETE")

    return {
        "can_verify": bool(can_v and rec_status == "UNVERIFIED"),
        "can_reject": bool(can_v and rec_status == "UNVERIFIED"),
        "can_edit": can_edit,
        "can_delete": can_delete,
        "can_request_edit": bool(rec_status == "VERIFIED" and can_edit),
        "can_request_delete": bool(rec_status == "VERIFIED" and can_delete),
        "reason": reason,
        "assigned_verifier_ids": vids,
        "status": rec_status,
        "rejection_reason": rej_reason,
        "verified_by": rv.verified_by if rv else None,
        "verified_at": rv.verified_at.isoformat() if rv and rv.verified_at else None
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



def _check_policy_admin(
    user: models.User,
    company_id: Optional[int] = None,
    reg_db: Optional[Session] = None,
    db: Optional[Session] = None
) -> bool:
    """
    Authoritative Verification Management Access Guard (Section 2 & Section 3 & Section 5).
    - System-level user: Default access.
    - Organisation-level user: Requires System-granted Role Permission (system.verification.manage).
    - Company-level / Other / Verifier: Strictly DENIED access to Verification Management.
    """
    from services.verification_access_service import VerificationAccessService
    close_reg = False
    close_db = False
    if not reg_db:
        from database import SessionLocal
        reg_db = SessionLocal()
        close_reg = True
    if not db:
        from database import SessionLocal
        db = SessionLocal()
        close_db = True

    try:
        access = VerificationAccessService.resolve_verification_module_access(
            db=db,
            reg_db=reg_db,
            current_user=user,
            company_id=company_id
        )
        if not access.get("can_access_verification_management"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access denied: Verification Management requires System-level authority or a System-granted Role Permission."
            )
        return True
    finally:
        if close_reg:
            reg_db.close()
        if close_db:
            db.close()


@router.get("/module-access")
def get_verification_module_access(
    company_id: Optional[int] = None,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Authoritative Central Endpoint (Section 7)
    Returns exact verification module access rights, access tier, and assigned process scopes.
    Frontend navigation and views consume this authoritative state directly.
    """
    from services.verification_access_service import VerificationAccessService
    effective_comp_id = company_id or getattr(current_user, "company_id", None)
    return VerificationAccessService.resolve_verification_module_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=effective_comp_id
    )


@router.get("/policies/authorized-verifier-user-ids")
def get_authorized_verifier_user_ids(
    company_id: Optional[int] = None,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns list of all user IDs who are actively assigned as authorized persons / verifiers
    across global, section, and process verification policies.
    """
    effective_comp_id = company_id or getattr(current_user, "company_id", None)

    # Query all verifiers in active policies with verification_required=True and valid period
    cur_time = datetime.utcnow()
    pol_query = db.query(models.VerificationPolicy).filter(
        models.VerificationPolicy.verification_required == True,
        models.VerificationPolicy.status == "active"
    )
    if effective_comp_id:
        pol_query = pol_query.filter(
            (models.VerificationPolicy.company_id == effective_comp_id) |
            (models.VerificationPolicy.company_id.is_(None))
        )
    policies = pol_query.all()
    active_pol_ids = []
    for pol in policies:
        is_valid, _ = VerificationPolicyResolver.evaluate_policy_status(pol, cur_time)
        if is_valid:
            active_pol_ids.append(pol.id)

    verifier_uids = set()
    if active_pol_ids:
        rows = db.query(models.VerificationPolicyVerifier.user_id).filter(
            models.VerificationPolicyVerifier.policy_id.in_(active_pol_ids)
        ).all()
        for r in rows:
            if r[0]:
                verifier_uids.add(r[0])

    return {"authorized_verifier_user_ids": sorted(list(verifier_uids))}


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
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Returns overview KPI metrics for the Verification Overview card section."""
    _check_policy_admin(current_user, company_id, reg_db, db)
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
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Lists verification policies with assigned verifier summary and filters."""
    _check_policy_admin(current_user, company_id, reg_db, db)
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
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns full hierarchy with configured Global, Section, and Process policies
    so the Verification Management screen can bind all states in one single call.
    """
    _check_policy_admin(current_user, company_id, reg_db, db)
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

    # Authoritative verification eligibility check without administrator bypass
    can_verify, can_verify_reason, eligible_vids, _ = VerificationPolicyResolver.can_verify_record(
        db=db,
        current_user=current_user,
        company_id=company_id,
        entity_type=entity_type,
        entity_id=entity_id,
        process_code=process_code
    )
    # If already verified or user already approved, cannot re-verify
    if can_verify and any(a["verifier_id"] == current_user.id for a in current_approvals):
        can_verify = False
        can_verify_reason = "User has already submitted an approval for this record"

    creator_id = _get_entity_creator_id(db, entity_type, entity_id) if entity_id else None
    is_creator = bool(creator_id and creator_id == current_user.id)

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
        "can_verify_reason": can_verify_reason,
        "is_creator": is_creator
    }


@router.get("/policies/history")
def get_all_policy_history(
    policy_id: Optional[int] = None,
    limit: int = 50,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Returns company-wide policy version history across global, section, and process policies."""
    _check_policy_admin(current_user, company_id, reg_db, db)
    query = db.query(models.VerificationPolicyHistory).join(
        models.VerificationPolicy,
        models.VerificationPolicyHistory.policy_id == models.VerificationPolicy.id
    ).filter(models.VerificationPolicy.company_id == company_id)

    if policy_id:
        query = query.filter(models.VerificationPolicyHistory.policy_id == policy_id)

    histories = query.order_by(models.VerificationPolicyHistory.id.desc()).limit(limit).all()
    all_users = {u.id: (getattr(u, "display_name", None) or u.username) for u in db.query(models.User).all()}

    results = []
    for h in histories:
        pol = h.policy
        changer_name = all_users.get(h.changed_by, f"User#{h.changed_by}")
        snap = json.loads(h.snapshot_data or "{}") if isinstance(h.snapshot_data, str) else (h.snapshot_data or {})
        results.append({
            "id": h.id,
            "policy_id": h.policy_id,
            "policy_rule_name": pol.rule_name if pol else f"Policy #{h.policy_id}",
            "policy_name": pol.rule_name if pol else f"Policy #{h.policy_id}",
            "target": pol.rule_name if pol else f"Policy #{h.policy_id}",
            "scope": pol.scope_level if pol else snap.get("scope_level", "GLOBAL"),
            "scope_level": pol.scope_level if pol else snap.get("scope_level", "GLOBAL"),
            "target_module": getattr(pol, "target_module", None) or snap.get("target_module"),
            "policy_version": h.policy_version,
            "version_number": h.policy_version,
            "change_type": h.change_type,
            "changed_by": h.changed_by,
            "changer_name": changer_name,
            "changed_by_name": changer_name,
            "changed_at": h.changed_at.isoformat() if h.changed_at else None,
            "snapshot_data": snap
        })

    return {"history": results, "total": len(results)}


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
    VerificationAccessService.auto_enable_verifier_role_permissions(db, None, req.assigned_verifier_ids, company_id=company_id)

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
        VerificationAccessService.auto_enable_verifier_role_permissions(db, None, req.assigned_verifier_ids, company_id=policy.company_id)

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

    try:
        from rbac import invalidate_permissions_cache
        invalidate_permissions_cache()
    except Exception:
        pass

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
    VerificationAccessService.auto_enable_verifier_role_permissions(db, reg_db, req.assigned_verifier_ids, company_id=company_id)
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
    VerificationAccessService.auto_enable_verifier_role_permissions(db, reg_db, req.assigned_verifier_ids, company_id=company_id)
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
    VerificationAccessService.auto_enable_verifier_role_permissions(db, reg_db, req.assigned_verifier_ids, company_id=company_id)
    db.commit()

    return {"status": "SUCCESS", "policy_id": pol.id, "message": f"Process verification policy for '{req.process_code}' saved successfully."}


# --- Governance Dashboard & Activity Endpoints ---

@router.get("/dashboard")
def get_governance_dashboard_metrics(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns live metrics for Governance & Verification Dashboard.
    Scoping: Enforces backend access authorization and filters data strictly to assigned scope.
    """
    from services.verification_access_service import VerificationAccessService
    from services.policy_resolver import get_table_aliases
    access_info = VerificationAccessService.require_governance_verification_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id
    )
    is_scoped = access_info.get("is_assignment_derived", False)
    assigned_tables = set(access_info.get("assigned_tables", [])) if is_scoped else set()

    edit_q = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id,
        models.RecordEditDeleteRequest.request_type == "EDIT",
        models.RecordEditDeleteRequest.status.in_(["PENDING", "AWAITING_ASSIGNMENT"])
    )
    if is_scoped:
        edit_q = edit_q.filter(models.RecordEditDeleteRequest.target_table.in_(assigned_tables))
    edit_requests = edit_q.count()

    delete_q = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id,
        models.RecordEditDeleteRequest.request_type == "DELETE",
        models.RecordEditDeleteRequest.status.in_(["PENDING", "AWAITING_ASSIGNMENT"])
    )
    if is_scoped:
        delete_q = delete_q.filter(models.RecordEditDeleteRequest.target_table.in_(assigned_tables))
    delete_requests = delete_q.count()

    comp_q = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id,
        models.RecordEditDeleteRequest.status == "COMPLETED"
    )
    if is_scoped:
        comp_q = comp_q.filter(models.RecordEditDeleteRequest.target_table.in_(assigned_tables))
    completed = comp_q.count()

    now = datetime.utcnow()
    grant_q = db.query(models.RecordUnlockGrant).filter(
        models.RecordUnlockGrant.company_id == company_id,
        models.RecordUnlockGrant.status == "ACTIVE",
        models.RecordUnlockGrant.expires_at > now,
        models.RecordUnlockGrant.revoked_at.is_(None)
    )
    if is_scoped:
        grant_q = grant_q.filter(models.RecordUnlockGrant.target_table.in_(assigned_tables))
    unlock_approved = grant_q.count()

    verifications = db.query(models.RecordVerification).filter(
        models.RecordVerification.company_id == company_id
    ).all()
    if is_scoped:
        verifications = [
            rv for rv in verifications
            if any(a in assigned_tables for a in get_table_aliases(rv.target_table))
        ]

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
    if is_scoped:
        tracked = [t for t in tracked if any(a in assigned_tables for a in get_table_aliases(t))]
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
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Authoritative Record Verification Ledger reflecting actual persisted verification events.
    Reads ground-truth state from record_verifications, joined with policies, verifiers and tracked business records.
    """
    from services.verification_access_service import VerificationAccessService
    from services.policy_resolver import get_table_aliases
    access_info = VerificationAccessService.require_governance_verification_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id
    )

    all_users = {u.id: (getattr(u, "display_name", None) or u.username) for u in db.query(models.User).all()}

    rv_map = {}
    for rv in db.query(models.RecordVerification).filter(
        models.RecordVerification.company_id == company_id
    ).all():
        for alias in get_table_aliases(rv.target_table):
            rv_map[(alias, rv.target_record_id)] = rv

    tracked_tables = [
        "transactions", "job_work_entries", "payrolls", "attendances",
        "employees", "raw_material_purchases", "invoices", "assets", "accounts"
    ]
    if access_info.get("is_assignment_derived"):
        assigned_tables = set(access_info.get("assigned_tables", []))
        tracked_tables = [
            t for t in tracked_tables
            if any(a in assigned_tables for a in get_table_aliases(t))
        ]
    records = []

    inspector = inspect(db.bind)
    existing_table_names = set(inspector.get_table_names())

    for tbl in tracked_tables:
        if tbl not in existing_table_names:
            continue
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

        valid_cols = {col["name"] for col in inspector.get_columns(tbl)}
        c_by_col = None
        for col_name in ["created_by", "user_id", "handled_by_employee_id", "recorded_by"]:
            if col_name in valid_cols:
                c_by_col = col_name
                break

        c_at_col = None
        for col_name in ["created_at", "create_date", "txn_date", "date", "joining_date", "updated_at"]:
            if col_name in valid_cols:
                c_at_col = col_name
                break

        creator_expr = f"`{c_by_col}`" if c_by_col else "NULL"
        time_expr = f"`{c_at_col}`" if c_at_col else "NOW()"
        has_comp = "company_id" in valid_cols

        sql = f"SELECT id, {creator_expr} AS c_by, {time_expr} AS c_at FROM `{tbl}`"
        params = {}
        if has_comp:
            sql += " WHERE company_id = :comp"
            params["comp"] = company_id
        sql += " ORDER BY id DESC LIMIT 50"

        try:
            rows = db.execute(text(sql), params).fetchall()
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
                if meta.get("status") == "REJECTED" or (rv.is_active == 0 and rv.verification_notes):
                    rec_status = "REJECTED"
                    rejection_reason = rv.verification_notes
                    verified_by_name = all_users.get(rv.verified_by, f"User#{rv.verified_by}")
                    verified_at_str = rv.verified_at.isoformat() if rv.verified_at else None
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
            rec_id_str = f"{tbl[:4].upper()}#{rid}"

            if search:
                q = search.lower().strip()
                match = (
                    q in rec_id_str.lower() or
                    q in sec_name.lower() or
                    q in proc_code.lower() or
                    q in handled_by_name.lower() or
                    (verified_by_name and q in verified_by_name.lower())
                )
                if not match:
                    continue

            can_v, v_reason, _, _ = VerificationPolicyResolver.can_verify_record(
                db=db,
                current_user=current_user,
                company_id=company_id,
                entity_type=tbl,
                entity_id=rid,
                process_code=proc_code
            )

            can_edit = check_user_has_operation_permission(reg_db, current_user, company_id, tbl, "EDIT")
            can_delete = check_user_has_operation_permission(reg_db, current_user, company_id, tbl, "DELETE")

            records.append({
                "id": rid,
                "target_table": tbl,
                "section": sec_name,
                "process": proc_code,
                "record_identifier": rec_id_str,
                "handled_by": handled_by_name,
                "creator_id": c_by,
                "created_at": c_at.isoformat() if hasattr(c_at, "isoformat") else str(c_at),
                "assigned_verifiers": assigned_names,
                "assigned_verifier_ids": eligible_vids,
                "verified_by": verified_by_name,
                "verified_at": verified_at_str,
                "status": rec_status,
                "rejection_reason": rejection_reason,
                "can_current_user_verify": bool(can_v and rec_status in ("PENDING_VERIFICATION", "AWAITING_ASSIGNMENT")),
                "can_edit": can_edit,
                "can_delete": can_delete,
                "can_request_edit": bool(rec_status == "VERIFIED" and can_edit),
                "can_request_delete": bool(rec_status == "VERIFIED" and can_delete)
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
    can_v, reason, vids, pol = VerificationPolicyResolver.can_verify_record(
        db=db,
        current_user=current_user,
        company_id=company_id,
        entity_type=req.target_table,
        entity_id=req.target_record_id
    )
    if not can_v:
        raise HTTPException(status_code=403, detail=f"Verification denied: {reason}")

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

    try:
        db.execute(text(f"UPDATE `{req.target_table}` SET is_verified = 1, is_locked = 1 WHERE id = :id"), {"id": req.target_record_id})
    except Exception:
        pass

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

    can_v, reason, vids, pol = VerificationPolicyResolver.can_verify_record(
        db=db,
        current_user=current_user,
        company_id=company_id,
        entity_type=req.target_table,
        entity_id=req.target_record_id
    )
    if not can_v:
        raise HTTPException(status_code=403, detail=f"Rejection denied: {reason}")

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

    try:
        db.execute(text(f"UPDATE `{req.target_table}` SET is_verified = 0, is_locked = 0 WHERE id = :id"), {"id": req.target_record_id})
    except Exception:
        pass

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
        "status": "SUCCESS",
        "verification_status": "REJECTED",
        "lock_status": "UNLOCKED",
        "message": "Record successfully rejected."
    }


@router.get("/grants")
def get_unlock_grants(
    status: Optional[str] = None,
    search: Optional[str] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Returns real active, expired, revoked, and consumed unlock grants.
    Scoping: Enforces backend access authorization and filters data strictly to assigned scope.
    """
    from services.verification_access_service import VerificationAccessService
    access_info = VerificationAccessService.require_governance_verification_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id
    )

    now = datetime.utcnow()
    # Expire overdue grants in DB
    try:
        db.execute(text("""
            UPDATE record_unlock_grants
            SET status = 'EXPIRED'
            WHERE company_id = :comp AND status = 'ACTIVE' AND expires_at < :now
        """), {"comp": company_id, "now": now})
        db.commit()
    except Exception:
        pass

    query = db.query(models.RecordUnlockGrant).filter(
        models.RecordUnlockGrant.company_id == company_id
    )
    if access_info.get("is_assignment_derived"):
        query = query.filter(models.RecordUnlockGrant.target_table.in_(access_info.get("assigned_tables", [])))
    if status and status.upper() != "ALL":
        query = query.filter(models.RecordUnlockGrant.status == status.upper())

    grants = query.order_by(models.RecordUnlockGrant.id.desc()).all()
    all_users = {u.id: (getattr(u, "display_name", None) or u.username) for u in db.query(models.User).all()}

    results = []
    for g in grants:
        granter_name = all_users.get(g.unlocked_by, f"User#{g.unlocked_by}")
        rec_id_str = f"{g.target_table}#{g.target_record_id}"
        if search:
            q = search.lower().strip()
            if not (q in rec_id_str.lower() or q in granter_name.lower() or q in (g.reason or '').lower()):
                continue

        results.append({
            "id": g.id,
            "target_table": g.target_table,
            "target_record_id": g.target_record_id,
            "unlocked_by": g.unlocked_by,
            "unlocked_by_name": granter_name,
            "reason": g.reason,
            "duration_hours": g.duration_hours,
            "granted_at": g.granted_at.isoformat() if g.granted_at else None,
            "expires_at": g.expires_at.isoformat() if g.expires_at else None,
            "revoked_at": g.revoked_at.isoformat() if g.revoked_at else None,
            "status": g.status,
            "is_active": (g.status == "ACTIVE" and g.expires_at > now and g.revoked_at is None)
        })

    return {"grants": results, "total": len(results)}


@router.post("/grants/{grant_id}/revoke")
def revoke_unlock_grant(
    grant_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Revokes an active unlock grant and immediately re-locks the record."""
    grant = db.query(models.RecordUnlockGrant).filter(
        models.RecordUnlockGrant.id == grant_id,
        models.RecordUnlockGrant.company_id == company_id
    ).first()
    if not grant:
        raise HTTPException(status_code=404, detail="Grant not found.")

    grant.status = "REVOKED"
    grant.revoked_at = datetime.utcnow()
    grant.revoked_by = current_user.id
    db.commit()

    st = governance_registry.get_or_create_state(grant.target_table, grant.target_record_id)
    st.lock_status = LockStatus.SEALED

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="UNLOCK_GRANT_REVOKED",
        entity_type=grant.target_table,
        entity_id=grant.target_record_id,
        company_id=company_id,
        metadata={"grant_id": grant.id}
    )
    db.commit()
    return {"status": "success", "message": f"Grant #{grant_id} revoked."}


# --- Edit & Delete Requests Workflow Endpoints (Features D & E) ---

@router.post("/requests")
@router.post("/requests/submit")
def submit_edit_delete_request(
    req: EditDeleteRequestSubmitSchema,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Submits an Edit or Delete request on a verified/locked record.
    Enforces server-side validations:
    1. User authentication & active status.
    2. Company access check.
    3. Existing Edit/Delete permission validation (HTTP 403 if unauthorized).
    4. Record verification status validation (record MUST be VERIFIED or LEGACY_SEALED).
    5. Effective policy validation.
    """
    user_status = str(getattr(current_user, "status", None) or "Active").upper()
    if not current_user or not getattr(current_user, "is_active", True) or user_status not in ("ACTIVE", "APPROVED"):
        raise HTTPException(status_code=403, detail="Active user account required to submit edit or delete requests.")

    # 2. Validate company access
    if not RBACService.is_system_admin_user(reg_db, current_user):
        user_comp = getattr(current_user, "company_id", None)
        active_ur = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == current_user.id,
            models.UserRole.company_id == company_id,
            (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
        ).first()
        if not active_ur and user_comp != company_id:
            raise HTTPException(status_code=403, detail="Access denied: User does not have access to this company.")

    req_type = req.request_type.upper().strip()
    if req_type not in ("EDIT", "DELETE"):
        raise HTTPException(status_code=400, detail="Invalid request_type. Must be EDIT or DELETE.")

    # 3. Existing Edit or Delete permission for requested operation
    has_perm = check_user_has_operation_permission(reg_db, current_user, company_id, req.target_table, req_type)
    if not has_perm:
        raise HTTPException(
            status_code=403,
            detail=f"Permission denied: User lacks existing {req_type} permission for '{req.target_table}'. Unauthorized to request unlock."
        )

    # 4. Record verification status check: MUST be VERIFIED or LEGACY_SEALED
    from services.policy_resolver import get_table_aliases
    aliases = get_table_aliases(req.target_table)
    rv = db.query(models.RecordVerification).filter(
        models.RecordVerification.target_table.in_(aliases),
        models.RecordVerification.target_record_id == req.target_record_id,
        models.RecordVerification.is_active == 1
    ).first()

    st = governance_registry.get_or_create_state(req.target_table, req.target_record_id)
    is_verified_or_sealed = (rv is not None) or (st.verification_status in (VerificationStatus.VERIFIED, VerificationStatus.LEGACY_SEALED)) or (st.lock_status == LockStatus.SEALED)
    if not is_verified_or_sealed:
        raise HTTPException(
            status_code=400,
            detail=f"Unlock request rejected: Record '{req.target_table}#{req.target_record_id}' is not in VERIFIED status (current: {st.verification_status.value}). Unlock requests only apply to verified records."
        )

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
        request_type=req_type,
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
        action=f"RECORD_{req_type}_REQUESTED",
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
        "message": f"{req_type} request submitted successfully."
    }


@router.get("/requests")
def list_edit_delete_requests(
    status: Optional[str] = None,
    request_type: Optional[str] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """
    Lists Edit and Delete requests with requester/reviewer details and decision authorization.
    Scoping: Enforces backend access authorization and filters data strictly to assigned scope.
    """
    from services.verification_access_service import VerificationAccessService
    access_info = VerificationAccessService.require_governance_verification_access(
        db=db,
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id
    )

    query = db.query(models.RecordEditDeleteRequest).filter(
        models.RecordEditDeleteRequest.company_id == company_id
    )
    if access_info.get("is_assignment_derived"):
        query = query.filter(models.RecordEditDeleteRequest.target_table.in_(access_info.get("assigned_tables", [])))
    if status:
        query = query.filter(models.RecordEditDeleteRequest.status == status)
    if request_type:
        query = query.filter(models.RecordEditDeleteRequest.request_type == request_type)

    reqs = query.order_by(models.RecordEditDeleteRequest.id.desc()).all()
    all_users = {u.id: (getattr(u, "display_name", None) or u.username) for u in db.query(models.User).all()}

    results = []
    for r in reqs:
        can_decide = False
        if r.status in ("PENDING", "AWAITING_ASSIGNMENT") and r.requested_by != current_user.id:
            can_v, _, _, _ = VerificationPolicyResolver.can_verify_record(
                db=db,
                current_user=current_user,
                company_id=company_id,
                entity_type=r.target_table,
                entity_id=r.target_record_id
            )
            can_decide = can_v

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
            "can_current_user_decide": can_decide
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

    can_v, reason, vids, pol = VerificationPolicyResolver.can_verify_record(
        db=db,
        current_user=current_user,
        company_id=company_id,
        entity_type=req_obj.target_table,
        entity_id=req_obj.target_record_id
    )
    if not can_v:
        raise HTTPException(status_code=403, detail=f"Decision denied: {reason}")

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


