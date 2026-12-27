import datetime
import json
from decimal import Decimal
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import or_
from sqlalchemy.orm import Session

import auth
import models
import schemas
from rbac import RBACService
from services.governance_guard import GovernanceAuditHook, VerificationLockGuard
from tenant_db_manager import get_current_company, get_registry_db, get_tenant_db

router = APIRouter(prefix="/parties", tags=["parties"])


def _require_other_party_perm(
    reg_db: Session,
    user: models.User,
    company_id: int,
    action: str,
) -> None:
    if RBACService.is_read_only_user(reg_db, user, company_id) and action != "view":
        raise HTTPException(
            status_code=403,
            detail="Read-only access: modifying Other Parties is not permitted.",
        )

    checks = [("parties.other", action)]
    if action == "view":
        # Allow lookup access for authorized ledger / financial-period users as well
        checks.extend([
            ("parties.other", "edit"),
            ("parties.other", "create"),
            ("ledger.periods", "view"),
            ("ledger.daily", "view"),
            ("ledger.vouchers", "create"),
            ("ledger", "read"),
        ])
    elif action == "create":
        checks.extend([("settings.lookups", "manage")])
    elif action == "edit":
        checks.extend([("settings.lookups", "manage")])
    elif action == "delete":
        checks.extend([("settings.lookups", "manage")])

    if not any(RBACService.has_permission(reg_db, user, company_id, m, a) for m, a in checks):
        raise HTTPException(
            status_code=403,
            detail=f"Access Denied: Requires 'parties.other.{action}' permission.",
        )


def _norm_party_type(raw: Optional[str]) -> str:
    t = (raw or "").strip().lower()
    if t in ("employee", "employee_advance", "employees"):
        return "employee"
    if t in ("vendor", "vendors", "purchase", "purchases"):
        return "vendor"
    if t in ("client", "clients", "sale", "sales"):
        return "client"
    if t in ("other", "other_party", "other_parties"):
        return "other_party"
    return t


@router.get("/other", response_model=list[schemas.OtherParty])
def list_other_parties(
    include_inactive: bool = Query(False),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_other_party_perm(reg_db, current_user, company.id, "view")
    q = db.query(models.OtherParty).filter(
        or_(models.OtherParty.company_id == company.id, models.OtherParty.company_id.is_(None))
    )
    if not include_inactive:
        q = q.filter(or_(models.OtherParty.is_active == True, models.OtherParty.is_active.is_(None)))
    return q.order_by(models.OtherParty.name.asc(), models.OtherParty.id.asc()).all()


@router.post("/other", response_model=schemas.OtherParty)
def create_other_party(
    payload: schemas.OtherPartyCreate,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_other_party_perm(reg_db, current_user, company.id, "create")
    clean_name = (payload.name or "").strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Party Name is required.")

    dup = (
        db.query(models.OtherParty)
        .filter(
            models.OtherParty.company_id == company.id,
            models.OtherParty.name.ilike(clean_name),
        )
        .first()
    )
    if dup:
        raise HTTPException(status_code=409, detail=f"Other Party '{clean_name}' already exists.")

    row = models.OtherParty(
        company_id=company.id,
        name=clean_name,
        phone=(payload.phone or "").strip() or None,
        address=(payload.address or "").strip() or None,
        bank_accounts=payload.bank_accounts,
        upi_ids=payload.upi_ids,
        remarks=(payload.remarks or "").strip() or None,
        is_active=True if payload.is_active is None else bool(payload.is_active),
    )
    db.add(row)
    db.flush()

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="CREATE",
        entity_type="other_parties",
        entity_id=row.id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={"name": row.name, "phone": row.phone, "address": row.address},
    )
    db.commit()
    db.refresh(row)
    return row


@router.put("/other/{party_id}", response_model=schemas.OtherParty)
def update_other_party(
    party_id: int,
    payload: schemas.OtherPartyCreate,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_other_party_perm(reg_db, current_user, company.id, "edit")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="other_parties",
        entity_id=party_id,
    )
    row = (
        db.query(models.OtherParty)
        .filter(
            models.OtherParty.id == party_id,
            or_(models.OtherParty.company_id == company.id, models.OtherParty.company_id.is_(None)),
        )
        .first()
    )
    if not row:
        raise HTTPException(status_code=404, detail="Other Party not found.")

    clean_name = (payload.name or "").strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Party Name is required.")

    before = {"name": row.name, "phone": row.phone, "address": row.address}
    row.name = clean_name
    row.phone = (payload.phone or "").strip() or None
    row.address = (payload.address or "").strip() or None
    row.bank_accounts = payload.bank_accounts
    row.upi_ids = payload.upi_ids
    row.remarks = (payload.remarks or "").strip() or None
    if payload.is_active is not None:
        row.is_active = bool(payload.is_active)
    row.updated_at = datetime.datetime.utcnow()

    # Keep cached party_name on linked transactions consistent when party is renamed
    db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company.id, models.Transaction.company_id.is_(None)),
        models.Transaction.party_type == "other_party",
        models.Transaction.party_id == party_id,
    ).update({"party_name": clean_name}, synchronize_session=False)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="UPDATE",
        entity_type="other_parties",
        entity_id=row.id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before,
        after_state={"name": row.name, "phone": row.phone, "address": row.address},
    )
    db.commit()
    db.refresh(row)
    VerificationLockGuard.apply_post_mutation_transition("other_parties", party_id)
    return row


@router.delete("/other/{party_id}")
def delete_other_party(
    party_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_other_party_perm(reg_db, current_user, company.id, "delete")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="other_parties",
        entity_id=party_id,
        is_delete=True,
    )
    row = (
        db.query(models.OtherParty)
        .filter(
            models.OtherParty.id == party_id,
            or_(models.OtherParty.company_id == company.id, models.OtherParty.company_id.is_(None)),
        )
        .first()
    )
    if not row:
        raise HTTPException(status_code=404, detail="Other Party not found.")

    linked_tx = (
        db.query(models.Transaction)
        .filter(
            or_(models.Transaction.company_id == company.id, models.Transaction.company_id.is_(None)),
            models.Transaction.party_type == "other_party",
            models.Transaction.party_id == party_id,
        )
        .first()
    )
    if linked_tx:
        raise HTTPException(
            status_code=409,
            detail="Cannot delete Other Party because ledger transactions already exist. Edit or deactivate instead.",
        )

    linked_ob = (
        db.query(models.PeriodOpeningBalance)
        .filter(
            models.PeriodOpeningBalance.company_id == company.id,
            models.PeriodOpeningBalance.entity_type == "other_party",
            models.PeriodOpeningBalance.entity_id == party_id,
            models.PeriodOpeningBalance.opening_balance > Decimal("0.00"),
        )
        .first()
    )
    if linked_ob:
        raise HTTPException(
            status_code=409,
            detail="Cannot delete Other Party because it has a non-zero Financial Period opening balance.",
        )

    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="other_parties",
        entity_id=party_id,
        parent_record=row,
        actor=current_user,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted Other Party '{row.name}'",
    )
    db.delete(row)
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="other_parties",
        entity_id=party_id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state={"name": row.name},
    )
    db.commit()
    VerificationLockGuard.apply_post_mutation_transition("other_parties", party_id, is_delete=True)
    return {"status": "deleted"}


@router.get("/{party_type}/{party_id}/general-transactions")
def get_party_general_transactions(
    party_type: str,
    party_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    """Lists non-invoice General Transactions linked to a specific Employee, Vendor, Client, or Other Party."""
    norm_t = _norm_party_type(party_type)
    if norm_t not in ("employee", "vendor", "client", "other_party"):
        raise HTTPException(status_code=400, detail=f"Unsupported party_type '{party_type}'.")

    aliases = {
        "employee": ("employee", "employee_advance", "employees"),
        "vendor": ("vendor", "vendors", "purchase", "purchases"),
        "client": ("client", "clients", "sale", "sales"),
        "other_party": ("other_party", "other", "other_parties"),
    }[norm_t]

    txns = (
        db.query(models.Transaction)
        .filter(
            or_(models.Transaction.company_id == company.id, models.Transaction.company_id.is_(None)),
            models.Transaction.party_type.in_(aliases),
            models.Transaction.party_id == party_id,
        )
        .order_by(models.Transaction.txn_date.desc(), models.Transaction.id.desc())
        .all()
    )

    grouped = {}
    ordered_keys = []
    for tx in txns:
        gk = f"{tx.source_module or 'GENERAL'}_{tx.source_record_id or tx.id}"
        if gk not in grouped:
            ordered_keys.append(gk)
            grouped[gk] = {
                "source_record_id": tx.source_record_id or tx.id,
                "source_module": tx.source_module or "GENERAL",
                "txn_date": tx.txn_date,
                "txn_type": tx.txn_type,
                "category": tx.category,
                "description": tx.description,
                "remarks": tx.remarks,
                "reference": tx.reference,
                "party_type": norm_t,
                "party_id": party_id,
                "party_name": tx.party_name,
                "total_amount": 0.0,
                "splits": [],
            }
        grouped[gk]["total_amount"] = round(grouped[gk]["total_amount"] + float(tx.amount or 0.0), 2)
        grouped[gk]["splits"].append({
            "id": tx.id,
            "payment_account": tx.payment_account,
            "payment_mode": tx.subcategory,
            "amount": round(float(tx.amount or 0.0), 2),
            "reference": tx.reference,
        })

    return [grouped[k] for k in ordered_keys]
