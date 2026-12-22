from typing import Any, Dict, List, Optional
from fastapi import APIRouter, Body, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

import auth
import models
from rbac import RBACService
from services.financial_period_service import (
    close_financial_period,
    create_financial_period,
    ensure_financial_period_tables,
    get_active_entities_period_balances,
    get_daily_ledger_view,
    get_period_balances_summary,
    list_financial_periods,
    recalculate_period_cascade,
    reopen_financial_period,
    serialize_period,
    suggest_default_fy_dates,
    to_dec,
    to_float,
    upsert_opening_balance,
    _load_entities,
)
from tenant_db_manager import get_current_company, get_registry_db, get_tenant_db

router = APIRouter(prefix="/financial-periods", tags=["financial-periods"])


def _require_period_perm(reg_db: Session, user: models.User, company_id: int, action: str) -> None:
    if RBACService.is_read_only_user(reg_db, user, company_id) and action not in ("view", "read"):
        raise HTTPException(status_code=403, detail="Read-only access: financial period changes are not permitted.")

    checks = [("ledger.periods", action)]
    if action in ("view", "read"):
        checks.extend([
            ("ledger.daily", "view"),
            ("ledger.accounts", "view"),
            ("ledger.vouchers", "view"),
            ("ledger", "read"),
        ])
    elif action == "manage":
        checks.extend([
            ("ledger.accounts", "manage"),
            ("ledger.reconciliation", "perform"),
            ("ledger", "manage"),
        ])
    elif action == "close":
        checks.extend([
            ("ledger.reconciliation", "perform"),
            ("ledger.periods", "manage"),
            ("ledger", "manage"),
        ])
    elif action == "reopen":
        checks.extend([
            ("ledger.reconciliation", "perform"),
            ("settings.roles", "manage"),
            ("ledger", "manage"),
        ])

    if not any(RBACService.has_permission(reg_db, user, company_id, m, a) for m, a in checks):
        raise HTTPException(status_code=403, detail=f"Access Denied: Requires financial period '{action}' permission.")


class FinancialPeriodCreateIn(BaseModel):
    name: str
    start_date: str
    end_date: str
    fy_start_month: int = Field(default=4, ge=1, le=12)
    notes: Optional[str] = None
    previous_period_id: Optional[int] = None
    auto_carry_forward: bool = True


class OpeningBalanceUpsertIn(BaseModel):
    entity_type: str  # employee_advance | client | vendor | payment_account
    entity_id: int
    opening_balance: float = Field(ge=0)
    balance_direction: Optional[str] = None  # debit | credit
    opening_date: Optional[str] = None
    reference: Optional[str] = None
    remarks: Optional[str] = None
    reason: Optional[str] = None
    allow_adjustment: bool = False


class ClosePeriodIn(BaseModel):
    create_next_period: bool = True
    next_period_name: Optional[str] = None


class ReopenPeriodIn(BaseModel):
    reason: str


@router.get("/suggest-default")
def get_default_fy_suggestion(
    fy_start_month: int = Query(4, ge=1, le=12),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    _require_period_perm(reg_db, current_user, company_id, "view")
    name, start_iso, end_iso = suggest_default_fy_dates(fy_start_month=fy_start_month)
    return {"name": name, "start_date": start_iso, "end_date": end_iso, "fy_start_month": fy_start_month}


@router.get("")
def list_company_financial_periods(
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "view")
    periods = list_financial_periods(db, company_id)
    return [serialize_period(p) for p in periods]


@router.post("")
def create_company_financial_period(
    payload: FinancialPeriodCreateIn,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "manage")
    p = create_financial_period(
        db,
        company_id=company_id,
        name=payload.name,
        start_date=payload.start_date,
        end_date=payload.end_date,
        fy_start_month=payload.fy_start_month,
        notes=payload.notes,
        previous_period_id=payload.previous_period_id,
        current_user=current_user,
        reg_db=reg_db,
        auto_carry_forward=payload.auto_carry_forward,
    )
    return serialize_period(p)


@router.get("/entity-balances")
def get_active_entity_period_balances(
    entity_type: str = Query(..., pattern="^(employee_advance|client|vendor|other_party|payment_account)$"),
    period_id: Optional[int] = Query(None),
    as_of_date: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "view")
    return get_active_entities_period_balances(
        db,
        company_id,
        entity_type,
        period_id=period_id,
        as_of_date=as_of_date,
        reg_db=reg_db,
    )


@router.get("/daily-ledger")
def get_period_aware_daily_ledger(
    period_id: Optional[int] = Query(None),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    payment_account: Optional[str] = Query(None),
    txn_type: Optional[str] = Query(None),
    module: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "view")
    return get_daily_ledger_view(
        db,
        company_id,
        period_id=period_id,
        from_date=from_date,
        to_date=to_date,
        payment_account=payment_account,
        txn_type=txn_type,
        module=module,
        reg_db=reg_db,
    )


@router.get("/{period_id}/balances")
def get_financial_period_balances(
    period_id: int,
    entity_type: Optional[str] = Query(None),
    entity_id: Optional[int] = Query(None),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    include_transactions: bool = Query(False),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "view")
    return get_period_balances_summary(
        db,
        company_id=company_id,
        period_id=period_id,
        entity_type=entity_type,
        entity_id=entity_id,
        from_date=from_date,
        to_date=to_date,
        include_transactions=include_transactions,
        reg_db=reg_db,
    )


@router.get("/{period_id}/ledger/{entity_type}/{entity_id}")
def get_entity_period_ledger(
    period_id: int,
    entity_type: str,
    entity_id: int,
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "view")
    summary = get_period_balances_summary(
        db,
        company_id=company_id,
        period_id=period_id,
        entity_type=entity_type,
        entity_id=entity_id,
        from_date=from_date,
        to_date=to_date,
        include_transactions=True,
        reg_db=reg_db,
    )
    if not summary["items"]:
        raise HTTPException(status_code=404, detail=f"{entity_type} #{entity_id} not found.")
    audits = (
        db.query(models.PeriodOpeningBalanceAudit)
        .filter(
            models.PeriodOpeningBalanceAudit.company_id == company_id,
            models.PeriodOpeningBalanceAudit.period_id == period_id,
            models.PeriodOpeningBalanceAudit.entity_type == entity_type,
            models.PeriodOpeningBalanceAudit.entity_id == entity_id,
        )
        .order_by(models.PeriodOpeningBalanceAudit.id.desc())
        .all()
    )
    return {
        "period": summary["period"],
        "statement": summary["items"][0],
        "opening_audits": [
            {
                "id": a.id,
                "action": a.action,
                "old_amount": to_float(to_dec(a.old_amount)) if a.old_amount is not None else None,
                "old_direction": a.old_direction,
                "new_amount": to_float(to_dec(a.new_amount)),
                "new_direction": a.new_direction,
                "reason": a.reason,
                "changed_by": a.changed_by,
                "changed_by_username": a.changed_by_username,
                "changed_at": a.changed_at.isoformat() if a.changed_at else None,
            }
            for a in audits
        ],
    }


@router.post("/{period_id}/opening-balances")
@router.put("/{period_id}/opening-balances")
def set_period_opening_balance(
    period_id: int,
    payload: OpeningBalanceUpsertIn,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    if payload.allow_adjustment:
        _require_period_perm(reg_db, current_user, company_id, "reopen")
    else:
        _require_period_perm(reg_db, current_user, company_id, "manage")

    ob = upsert_opening_balance(
        db,
        company_id=company_id,
        period_id=period_id,
        entity_type=payload.entity_type,
        entity_id=payload.entity_id,
        amount=payload.opening_balance,
        direction=payload.balance_direction,
        opening_date=payload.opening_date,
        reference=payload.reference,
        remarks=payload.remarks,
        reason=payload.reason,
        allow_adjustment=payload.allow_adjustment,
        current_user=current_user,
        reg_db=reg_db,
    )
    return {
        "id": ob.id,
        "period_id": ob.period_id,
        "entity_type": ob.entity_type,
        "entity_id": ob.entity_id,
        "entity_name": ob.entity_name,
        "opening_balance": to_float(to_dec(ob.opening_balance)),
        "balance_direction": ob.balance_direction,
        "opening_date": ob.opening_date,
        "source_type": ob.source_type,
        "reference": ob.reference,
        "remarks": ob.remarks,
    }


@router.post("/{period_id}/import-account-openings")
def import_payment_account_openings(
    period_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    """Explicit opt-in import of scalar `accounts.opening_balance` values into the initial Open period."""
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "manage")
    ensure_financial_period_tables(db)
    period = (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
        .first()
    )
    if not period:
        raise HTTPException(status_code=404, detail="Financial period not found.")
    if period.status == "Closed":
        raise HTTPException(status_code=400, detail="Cannot import into a Closed period.")
    if not period.is_initial:
        raise HTTPException(status_code=400, detail="Account scalar import is allowed only on the initial financial period.")

    accounts = _load_entities(db, company_id, "payment_account")
    imported = 0
    for ent in accounts:
        acc_obj: models.Account = ent["obj"]
        raw_ob = to_dec(acc_obj.opening_balance)
        existing = (
            db.query(models.PeriodOpeningBalance)
            .filter(
                models.PeriodOpeningBalance.company_id == company_id,
                models.PeriodOpeningBalance.period_id == period_id,
                models.PeriodOpeningBalance.entity_type == "payment_account",
                models.PeriodOpeningBalance.entity_id == acc_obj.id,
            )
            .first()
        )
        if existing:
            continue
        direction = "debit" if raw_ob >= 0 else "credit"
        upsert_opening_balance(
            db,
            company_id=company_id,
            period_id=period_id,
            entity_type="payment_account",
            entity_id=acc_obj.id,
            amount=float(abs(raw_ob)),
            direction=direction,
            opening_date=period.start_date,
            reference="ACC-IMPORT",
            remarks="Imported from Payment Account scalar opening balance",
            reason="Explicit user import from accounts.opening_balance",
            allow_adjustment=False,
            current_user=current_user,
            reg_db=reg_db,
        )
        imported += 1
    return {"status": "ok", "imported_count": imported}


@router.post("/{period_id}/close")
def close_company_financial_period(
    period_id: int,
    payload: ClosePeriodIn = Body(default=ClosePeriodIn()),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "close")
    return close_financial_period(
        db,
        company_id=company_id,
        period_id=period_id,
        create_next_period=payload.create_next_period,
        next_period_name=payload.next_period_name,
        current_user=current_user,
        reg_db=reg_db,
    )


@router.post("/{period_id}/reopen")
def reopen_company_financial_period(
    period_id: int,
    payload: ReopenPeriodIn,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "reopen")
    return reopen_financial_period(
        db,
        company_id=company_id,
        period_id=period_id,
        reason=payload.reason,
        current_user=current_user,
        reg_db=reg_db,
    )


@router.post("/{period_id}/recalculate")
def recalculate_company_financial_periods(
    period_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "manage")
    return recalculate_period_cascade(
        db,
        company_id=company_id,
        period_id=period_id,
        current_user=current_user,
        reg_db=reg_db,
    )


@router.get("/{period_id}/audits")
def get_period_opening_audits(
    period_id: int,
    entity_type: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    company_id = company.id
    _require_period_perm(reg_db, current_user, company_id, "view")
    ensure_financial_period_tables(db)
    q = db.query(models.PeriodOpeningBalanceAudit).filter(
        models.PeriodOpeningBalanceAudit.company_id == company_id,
        models.PeriodOpeningBalanceAudit.period_id == period_id,
    )
    if entity_type:
        q = q.filter(models.PeriodOpeningBalanceAudit.entity_type == entity_type)
    rows = q.order_by(models.PeriodOpeningBalanceAudit.id.desc()).limit(250).all()
    return [
        {
            "id": a.id,
            "entity_type": a.entity_type,
            "entity_id": a.entity_id,
            "action": a.action,
            "old_amount": to_float(to_dec(a.old_amount)) if a.old_amount is not None else None,
            "old_direction": a.old_direction,
            "new_amount": to_float(to_dec(a.new_amount)),
            "new_direction": a.new_direction,
            "reason": a.reason,
            "changed_by_username": a.changed_by_username,
            "changed_at": a.changed_at.isoformat() if a.changed_at else None,
        }
        for a in rows
    ]
