"""
Unified Financial Period-Based Opening & Closing Balance Engine
===============================================================
Provides period lifecycle management (Open, Close, Reopen), initial & controlled
opening balances, Decimal-safe closing & as-of balance calculation, automatic
carry-forward, backdated recalculation cascades, and closed-period mutation guards
for all four categories:
  1. employee_advance (HR & Payroll - Employee Advance)
  2. client           (Billing & Operations - Clients)
  3. vendor           (Billing & Operations - Vendors)
  4. payment_account  (Settings & Config / Daily Ledger - Payment Accounts)
"""

from __future__ import annotations

import datetime
import json
from datetime import date, timedelta
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from typing import Any, Dict, Iterable, List, Optional, Set, Tuple

from fastapi import HTTPException
from sqlalchemy import func, inspect, or_
from sqlalchemy.orm import Session
from services.schema_cache import (
    get_columns_cached,
    has_table_cached,
    invalidate_schema_cache,
    is_guard_done,
    mark_guard_done,
)

import models
from audit_service import AuditService
from services.common_account_service import (
    find_matching_common_account,
    is_common_org_account,
    parse_extra_json,
)

ENTITY_TYPES = ("employee_advance", "client", "vendor", "other_party", "payment_account")

EXCLUDED_STATUSES = {
    "draft",
    "cancelled",
    "canceled",
    "void",
    "reversed",
    "deleted",
    "failed",
    "failed-save",
    "error",
    "invalid",
    "rejected",
}

CENT = Decimal("0.01")


def to_dec(value: Any) -> Decimal:
    """Converts numbers/strings to a 2-decimal Decimal without float drift."""
    if value is None:
        return Decimal("0.00")
    try:
        if isinstance(value, Decimal):
            d = value
        else:
            d = Decimal(str(value).strip() or "0")
        return d.quantize(CENT, rounding=ROUND_HALF_UP)
    except (InvalidOperation, ValueError, TypeError):
        return Decimal("0.00")


def to_float(value: Decimal) -> float:
    return float(to_dec(value))


def _norm_date_str(val: Any) -> str:
    if val is None:
        return ""
    if isinstance(val, datetime.datetime):
        return val.date().isoformat()
    if isinstance(val, date):
        return val.isoformat()
    s = str(val).strip()
    if not s:
        return ""
    if len(s) >= 10 and s[4:5] == "-" and s[7:8] == "-":
        return s[:10]
    for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y", "%Y/%m/%d", "%m/%d/%Y"):
        try:
            return datetime.datetime.strptime(s[:10], fmt).date().isoformat()
        except ValueError:
            continue
    return s[:10]


def _parse_iso_date(s: str, field_name: str = "date") -> date:
    clean = _norm_date_str(s)
    if not clean or len(clean) != 10:
        raise HTTPException(status_code=400, detail=f"Invalid {field_name}: '{s}'. Expected YYYY-MM-DD.")
    try:
        return datetime.datetime.strptime(clean, "%Y-%m-%d").date()
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=f"Invalid {field_name}: '{s}'.") from exc


def default_direction_for_entity(entity_type: str) -> str:
    """Natural positive direction per category."""
    return "credit" if entity_type == "vendor" else "debit"


def signed_from_amount_direction(entity_type: str, amount: Decimal, direction: str) -> Decimal:
    """Maps non-negative amount + debit/credit direction into canonical signed value.

    Natural-positive conventions:
      - employee_advance: +debit (recoverable from employee), -credit
      - client:           +debit (receivable from client), -credit (client advance)
      - vendor:           +credit (payable to vendor), -debit (vendor advance)
      - payment_account:  +debit (asset/positive balance), -credit (overdrawn)
    """
    mag = abs(to_dec(amount))
    d = (direction or default_direction_for_entity(entity_type)).strip().lower()
    if d not in ("debit", "credit"):
        raise HTTPException(status_code=400, detail=f"Invalid balance_direction '{direction}'. Use 'debit' or 'credit'.")
    natural = default_direction_for_entity(entity_type)
    return mag if d == natural else -mag


def amount_direction_from_signed(entity_type: str, signed_val: Decimal) -> Tuple[Decimal, str]:
    val = to_dec(signed_val)
    natural = default_direction_for_entity(entity_type)
    opposite = "credit" if natural == "debit" else "debit"
    if val >= Decimal("0.00"):
        return val, natural
    return abs(val), opposite


def direction_label(entity_type: str, signed_val: Decimal) -> str:
    mag, d = amount_direction_from_signed(entity_type, signed_val)
    if mag == Decimal("0.00"):
        return "Settled (0.00)"
    if entity_type == "employee_advance":
        return "Dr (Recoverable)" if d == "debit" else "Cr (Excess Credit)"
    if entity_type == "client":
        return "Dr (Receivable)" if d == "debit" else "Cr (Advance / Payable)"
    if entity_type == "vendor":
        return "Cr (Payable)" if d == "credit" else "Dr (Advance / Receivable)"
    if entity_type == "other_party":
        return "Dr (Receivable)" if d == "debit" else "Cr (Payable)"
    return "Dr (Available)" if d == "debit" else "Cr (Overdrawn)"


def ensure_financial_period_tables(db: Session) -> None:
    bind = db.get_bind()
    if bind is None:
        return
    if is_guard_done(db, "financial_period_tables"):
        return
    needed = (
        "financial_periods",
        "period_opening_balances",
        "period_closing_snapshots",
        "period_opening_balance_audits",
        "other_parties",
    )
    insp = inspect(bind)
    existing = set(insp.get_table_names())
    missing = [t for t in needed if t not in existing]
    if missing:
        models.Base.metadata.create_all(
            bind=bind,
            tables=[models.Base.metadata.tables[t] for t in missing],
        )
        invalidate_schema_cache(bind)
    mark_guard_done(db, "financial_period_tables")


def _get_company(db: Session, company_id: int) -> models.Company:
    comp = db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        raise HTTPException(status_code=404, detail=f"Company {company_id} not found.")
    return comp


def suggest_default_fy_dates(reference_date: Optional[date] = None, fy_start_month: int = 4) -> Tuple[str, str, str]:
    """Returns (name, start_date, end_date) for standard financial year containing reference_date."""
    ref = reference_date or date.today()
    start_m = fy_start_month if 1 <= fy_start_month <= 12 else 4
    start_yr = ref.year if ref.month >= start_m else ref.year - 1
    s_date = date(start_yr, start_m, 1)
    if start_m == 1:
        e_date = date(start_yr, 12, 31)
        name = f"CY {start_yr}"
    else:
        e_date = date(start_yr + 1, start_m, 1) - timedelta(days=1)
        name = f"FY {start_yr}-{str(start_yr + 1)[-2:]}"
    return name, s_date.isoformat(), e_date.isoformat()


def list_financial_periods(db: Session, company_id: int) -> List[models.FinancialPeriod]:
    ensure_financial_period_tables(db)
    return (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.company_id == company_id)
        .order_by(models.FinancialPeriod.start_date.asc(), models.FinancialPeriod.id.asc())
        .all()
    )


def serialize_period(p: models.FinancialPeriod) -> Dict[str, Any]:
    return {
        "id": p.id,
        "company_id": p.company_id,
        "organisation_id": p.organisation_id,
        "name": p.name,
        "start_date": p.start_date,
        "end_date": p.end_date,
        "status": p.status,
        "is_initial": bool(p.is_initial),
        "previous_period_id": p.previous_period_id,
        "fy_start_month": int(p.fy_start_month or 4),
        "notes": p.notes,
        "closed_at": p.closed_at.isoformat() if p.closed_at else None,
        "closed_by": p.closed_by,
        "reopened_at": p.reopened_at.isoformat() if p.reopened_at else None,
        "reopened_by": p.reopened_by,
        "created_by": p.created_by,
        "created_at": p.created_at.isoformat() if p.created_at else None,
    }


def _check_period_overlap(
    db: Session,
    company_id: int,
    start_iso: str,
    end_iso: str,
    *,
    exclude_period_id: Optional[int] = None,
) -> None:
    existing = list_financial_periods(db, company_id)
    for ep in existing:
        if exclude_period_id and ep.id == exclude_period_id:
            continue
        if not (end_iso < ep.start_date or start_iso > ep.end_date):
            raise HTTPException(
                status_code=400,
                detail=f"Period dates {start_iso}..{end_iso} overlap existing period '{ep.name}' ({ep.start_date}..{ep.end_date}).",
            )


def _find_chronological_neighbors(
    db: Session, company_id: int, start_iso: str, exclude_id: Optional[int] = None
) -> Tuple[Optional[models.FinancialPeriod], List[models.FinancialPeriod]]:
    periods = [p for p in list_financial_periods(db, company_id) if p.id != exclude_id]
    prev_period = None
    later_periods: List[models.FinancialPeriod] = []
    for p in periods:
        if p.end_date < start_iso:
            prev_period = p
        elif p.start_date > start_iso:
            later_periods.append(p)
    return prev_period, later_periods


def create_financial_period(
    db: Session,
    *,
    company_id: int,
    name: str,
    start_date: str,
    end_date: str,
    fy_start_month: int = 4,
    notes: Optional[str] = None,
    previous_period_id: Optional[int] = None,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
    auto_carry_forward: bool = True,
) -> models.FinancialPeriod:
    ensure_financial_period_tables(db)
    comp = _get_company(db, company_id)
    clean_name = (name or "").strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Financial period name is required.")

    s_dt = _parse_iso_date(start_date, "start_date")
    e_dt = _parse_iso_date(end_date, "end_date")
    if s_dt > e_dt:
        raise HTTPException(status_code=400, detail="start_date must be on or before end_date.")
    s_iso, e_iso = s_dt.isoformat(), e_dt.isoformat()

    dup_name = (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.company_id == company_id, models.FinancialPeriod.name == clean_name)
        .first()
    )
    if dup_name:
        raise HTTPException(status_code=400, detail=f"Financial period '{clean_name}' already exists for this company.")

    _check_period_overlap(db, company_id, s_iso, e_iso)

    prev_auto, _ = _find_chronological_neighbors(db, company_id, s_iso)
    linked_prev_id = previous_period_id
    if linked_prev_id is not None:
        prev_obj = (
            db.query(models.FinancialPeriod)
            .filter(models.FinancialPeriod.id == linked_prev_id, models.FinancialPeriod.company_id == company_id)
            .first()
        )
        if not prev_obj:
            raise HTTPException(status_code=404, detail="Previous financial period not found in this company.")
    elif prev_auto is not None:
        linked_prev_id = prev_auto.id

    existing_count = (
        db.query(models.FinancialPeriod).filter(models.FinancialPeriod.company_id == company_id).count()
    )
    is_initial = existing_count == 0 or linked_prev_id is None

    period = models.FinancialPeriod(
        organisation_id=comp.organization_id,
        company_id=company_id,
        name=clean_name,
        start_date=s_iso,
        end_date=e_iso,
        status="Open",
        is_initial=is_initial,
        previous_period_id=linked_prev_id,
        fy_start_month=fy_start_month if 1 <= fy_start_month <= 12 else 4,
        notes=(notes or "").strip() or None,
        created_by=current_user.id if current_user else None,
    )
    db.add(period)
    db.flush()

    if auto_carry_forward and linked_prev_id is not None:
        prev_period = db.query(models.FinancialPeriod).filter(models.FinancialPeriod.id == linked_prev_id).first()
        if prev_period:
            _propagate_closing_to_next_period(
                db,
                source_period=prev_period,
                target_period=period,
                current_user=current_user,
                reg_db=reg_db,
            )

    AuditService.log(
        db=reg_db or db,
        action="CREATE_FINANCIAL_PERIOD",
        entity_type="financial_periods",
        entity_id=str(period.id),
        company_id=company_id,
        organisation_id=comp.organization_id,
        user_id=current_user.id if current_user else None,
        username=current_user.username if current_user else None,
        details={"name": clean_name, "start_date": s_iso, "end_date": e_iso, "previous_period_id": linked_prev_id},
    )
    db.commit()
    db.refresh(period)
    return period


def find_closed_period_for_date(db: Session, company_id: Optional[int], target_date: Any) -> Optional[models.FinancialPeriod]:
    if not company_id:
        return None
    ds = _norm_date_str(target_date)
    if not ds or len(ds) != 10:
        return None
    ensure_financial_period_tables(db)
    return (
        db.query(models.FinancialPeriod)
        .filter(
            models.FinancialPeriod.company_id == company_id,
            models.FinancialPeriod.status == "Closed",
            models.FinancialPeriod.start_date <= ds,
            models.FinancialPeriod.end_date >= ds,
        )
        .first()
    )


def ensure_period_open_for_date(db: Session, company_id: Optional[int], target_date: Any, *, action_label: str = "record transaction") -> None:
    """Blocks mutations inside a Closed financial period."""
    closed_p = find_closed_period_for_date(db, company_id, target_date)
    if closed_p:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Cannot {action_label} on {_norm_date_str(target_date)}: "
                f"Financial Period '{closed_p.name}' ({closed_p.start_date} to {closed_p.end_date}) is Closed. "
                "Reopen the period with authorization first."
            ),
        )


def _load_entities(db: Session, company_id: int, entity_type: str, entity_id: Optional[int] = None) -> List[Dict[str, Any]]:
    if entity_type == "employee_advance":
        q = db.query(models.Employee).filter(models.Employee.company_id == company_id)
        if entity_id is not None:
            q = q.filter(models.Employee.id == entity_id)
        rows = q.order_by(models.Employee.name.asc(), models.Employee.id.asc()).all()
        return [{"id": int(r.id), "name": r.name or f"Employee #{r.id}", "meta": r.wage_type or ""} for r in rows]

    if entity_type == "client":
        q = db.query(models.Client).filter((models.Client.company_id == company_id) | (models.Client.company_id.is_(None)))
        if entity_id is not None:
            q = q.filter(models.Client.id == entity_id)
        rows = q.order_by(models.Client.company_name.asc(), models.Client.id.asc()).all()
        return [{"id": int(r.id), "name": r.company_name or f"Client #{r.id}", "meta": r.gstin or r.phone or ""} for r in rows]

    if entity_type == "vendor":
        q = db.query(models.Vendor).filter((models.Vendor.company_id == company_id) | (models.Vendor.company_id.is_(None)))
        if entity_id is not None:
            q = q.filter(models.Vendor.id == entity_id)
        rows = q.order_by(models.Vendor.name.asc(), models.Vendor.id.asc()).all()
        return [{"id": int(r.id), "name": r.name or f"Vendor #{r.id}", "meta": r.gstin or r.phone or ""} for r in rows]

    if entity_type == "other_party":
        q = db.query(models.OtherParty).filter(
            (models.OtherParty.company_id == company_id) | (models.OtherParty.company_id.is_(None))
        )
        if entity_id is not None:
            q = q.filter(models.OtherParty.id == entity_id)
        rows = q.order_by(models.OtherParty.name.asc(), models.OtherParty.id.asc()).all()
        return [{"id": int(r.id), "name": r.name or f"Other Party #{r.id}", "meta": r.phone or r.address or ""} for r in rows]

    if entity_type == "payment_account":
        q = db.query(models.Account).filter(
            models.Account.company_id == company_id,
            or_(models.Account.active >= 0, models.Account.active.is_(None)),
        )
        if entity_id is not None:
            q = q.filter(models.Account.id == entity_id)
        rows = q.order_by(models.Account.name.asc(), models.Account.id.asc()).all()
        return [
            {
                "id": int(r.id),
                "name": r.name or f"Account #{r.id}",
                "meta": r.type or "Cash",
                "obj": r,
            }
            for r in rows
        ]

    raise HTTPException(status_code=400, detail=f"Unsupported entity_type '{entity_type}'.")


def _record_opening_audit(
    db: Session,
    *,
    ob: models.PeriodOpeningBalance,
    action: str,
    old_amount: Optional[Decimal],
    old_direction: Optional[str],
    reason: Optional[str],
    current_user: Optional[models.User],
) -> None:
    db.add(
        models.PeriodOpeningBalanceAudit(
            opening_balance_id=ob.id,
            company_id=ob.company_id,
            period_id=ob.period_id,
            entity_type=ob.entity_type,
            entity_id=ob.entity_id,
            action=action,
            old_amount=old_amount,
            old_direction=old_direction,
            new_amount=to_dec(ob.opening_balance),
            new_direction=ob.balance_direction,
            reason=(reason or "").strip() or None,
            changed_by=current_user.id if current_user else None,
            changed_by_username=current_user.username if current_user else None,
        )
    )


def upsert_opening_balance(
    db: Session,
    *,
    company_id: int,
    period_id: int,
    entity_type: str,
    entity_id: int,
    amount: float,
    direction: Optional[str] = None,
    opening_date: Optional[str] = None,
    reference: Optional[str] = None,
    remarks: Optional[str] = None,
    reason: Optional[str] = None,
    allow_adjustment: bool = False,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
    _sync_account_scalar: bool = True,
) -> models.PeriodOpeningBalance:
    if entity_type not in ENTITY_TYPES:
        raise HTTPException(status_code=400, detail=f"Invalid entity_type '{entity_type}'.")
    ensure_financial_period_tables(db)
    period = (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
        .first()
    )
    if not period:
        raise HTTPException(status_code=404, detail="Financial period not found.")
    if period.status == "Closed":
        raise HTTPException(
            status_code=400,
            detail=f"Financial Period '{period.name}' is Closed. Reopen the period before modifying opening balances.",
        )

    entities = _load_entities(db, company_id, entity_type, entity_id)
    if not entities:
        raise HTTPException(status_code=404, detail=f"{entity_type} #{entity_id} not found in company {company_id}.")
    entity_name = entities[0]["name"]

    amt_dec = to_dec(amount)
    if amt_dec < Decimal("0.00"):
        raise HTTPException(status_code=400, detail="Opening balance amount must be non-negative; specify debit/credit direction.")

    clean_dir = (direction or default_direction_for_entity(entity_type)).strip().lower()
    if clean_dir not in ("debit", "credit"):
        raise HTTPException(status_code=400, detail="balance_direction must be 'debit' or 'credit'.")

    open_dt_iso = _norm_date_str(opening_date) or period.start_date
    _parse_iso_date(open_dt_iso, "opening_date")

    existing = (
        db.query(models.PeriodOpeningBalance)
        .filter(
            models.PeriodOpeningBalance.company_id == company_id,
            models.PeriodOpeningBalance.period_id == period_id,
            models.PeriodOpeningBalance.entity_type == entity_type,
            models.PeriodOpeningBalance.entity_id == entity_id,
        )
        .first()
    )

    if not period.is_initial and period.previous_period_id and not allow_adjustment:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Period '{period.name}' inherits carry-forward balances from the previous period. "
                "Use an authorized opening adjustment with a reason instead of creating a manual initial entry."
            ),
        )

    if existing:
        if not allow_adjustment and not period.is_initial:
            raise HTTPException(status_code=400, detail="Duplicate opening balance entry for this period and entity.")
        if existing.is_locked and not allow_adjustment:
            raise HTTPException(status_code=400, detail="Opening balance is locked. Provide an adjustment reason.")
        if allow_adjustment and not (reason or "").strip():
            raise HTTPException(status_code=400, detail="Adjustment reason is required when modifying an opening balance.")

        old_amt = to_dec(existing.opening_balance)
        old_dir = existing.balance_direction
        existing.entity_name = entity_name
        existing.opening_balance = amt_dec
        existing.balance_direction = clean_dir
        existing.opening_date = open_dt_iso
        existing.reference = (reference or "").strip() or existing.reference
        existing.remarks = (remarks or "").strip() or existing.remarks
        existing.source_type = "adjustment" if allow_adjustment else existing.source_type
        existing.updated_by = current_user.id if current_user else None
        db.flush()
        _record_opening_audit(
            db,
            ob=existing,
            action="ADJUST",
            old_amount=old_amt,
            old_direction=old_dir,
            reason=reason or remarks,
            current_user=current_user,
        )
        target = existing
    else:
        target = models.PeriodOpeningBalance(
            organisation_id=period.organisation_id,
            company_id=company_id,
            period_id=period_id,
            entity_type=entity_type,
            entity_id=entity_id,
            entity_name=entity_name,
            opening_balance=amt_dec,
            balance_direction=clean_dir,
            opening_date=open_dt_iso,
            source_type="adjustment" if allow_adjustment and not period.is_initial else "manual",
            reference=(reference or "").strip() or None,
            remarks=(remarks or "").strip() or None,
            is_locked=False,
            created_by=current_user.id if current_user else None,
            updated_by=current_user.id if current_user else None,
        )
        db.add(target)
        db.flush()
        _record_opening_audit(
            db,
            ob=target,
            action="CREATE",
            old_amount=None,
            old_direction=None,
            reason=reason or remarks or "Initial period opening balance",
            current_user=current_user,
        )

    AuditService.log(
        db=reg_db or db,
        action="UPSERT_OPENING_BALANCE",
        entity_type="period_opening_balances",
        entity_id=str(target.id),
        company_id=company_id,
        organisation_id=period.organisation_id,
        user_id=current_user.id if current_user else None,
        username=current_user.username if current_user else None,
        details={
            "period_id": period_id,
            "entity_type": entity_type,
            "entity_id": entity_id,
            "opening_balance": float(amt_dec),
            "balance_direction": clean_dir,
            "reason": reason,
        },
    )

    # When modifying the initial period's payment account opening balance, also keep
    # accounts.opening_balance & current_balance in sync so live cash/bank views match.
    if _sync_account_scalar and entity_type == "payment_account" and period.is_initial:
        acc_obj = db.query(models.Account).filter(
            models.Account.id == entity_id,
            or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)),
        ).first()
        if acc_obj is not None:
            signed_open = float(signed_from_amount_direction("payment_account", amt_dec, clean_dir))
            acc_obj.opening_balance = signed_open
            ed = parse_extra_json(acc_obj.extra_data)
            ed["opening_balance"] = signed_open
            acc_obj.extra_data = json.dumps(ed)
            acc_obj.updated_at = datetime.datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
            db.flush()
            try:
                if is_common_org_account(acc_obj):
                    from services.common_account_service import recalculate_account_balance_common_aware
                    recalculate_account_balance_common_aware(db, company_id, account_id=acc_obj.id, reg_db=reg_db)
                else:
                    from services.ledger_cascade_service import recalculate_account_balance
                    recalculate_account_balance(db, company_id, acc_obj.name, acc_obj.id)
            except Exception:
                pass

    # Propagate changes forward if later periods exist so carry-forward stays consistent
    _, later_periods = _find_chronological_neighbors(db, company_id, period.start_date, exclude_id=period.id)
    if later_periods:
        _recalculate_chain_from_period(db, start_period=period, current_user=current_user, reg_db=reg_db)
    db.commit()
    db.refresh(target)
    return target


def _in_date_window(ds: str, start_iso: str, end_iso: str) -> bool:
    if not ds or len(ds) != 10:
        return False
    return start_iso <= ds <= end_iso


def _get_rejected_records(db: Session, target_table: str, ids: Iterable[int]) -> Set[int]:
    clean_ids = [int(i) for i in ids if i is not None]
    if not clean_ids:
        return set()
    rejected: Set[int] = set()
    try:
        if not has_table_cached(db, "record_verifications"):
            return rejected
        if hasattr(models.RecordVerification, "target_table"):
            rows = (
                db.query(models.RecordVerification)
                .filter(
                    models.RecordVerification.target_table == target_table,
                    models.RecordVerification.target_record_id.in_(clean_ids),
                )
                .all()
            )
            for rv in rows:
                meta = getattr(rv, "verification_metadata", None) or {}
                if isinstance(meta, dict) and str(meta.get("status", "")).upper() == "REJECTED":
                    rejected.add(int(rv.target_record_id))
    except Exception:
        pass
    return rejected


def _collect_general_party_movements(
    db: Session,
    company_id: int,
    party_aliases: Tuple[str, ...],
    entity_id: int,
    start_iso: str,
    end_iso: str,
    *,
    increase_on_txn_type: str = "Debit",
) -> List[Dict[str, Any]]:
    """Collects non-invoice Daily Ledger General Transactions linked to a specific party.

    Multi-account split rows share (source_module, source_record_id) so each grouped entry
    posts once for its combined total onto the party statement without double counting.
    """
    if not has_table_cached(db, "transactions"):
        return []
    cols = get_columns_cached(db, "transactions")
    if "party_type" not in cols or "party_id" not in cols:
        return []

    rows = (
        db.query(models.Transaction)
        .filter(
            or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
            models.Transaction.party_type.in_(party_aliases),
            models.Transaction.party_id == entity_id,
        )
        .all()
    )
    if not rows:
        return []

    rejected = _get_rejected_records(db, "transactions", [int(r.id) for r in rows if r.id is not None])
    grouped: Dict[Tuple[str, int], Dict[str, Any]] = {}
    for tx in rows:
        if tx.id is None or int(tx.id) in rejected:
            continue
        src_mod = (tx.source_module or "GENERAL").strip().upper()
        # Safeguard: only count General non-invoice transactions (never double-count invoice/HR postings)
        if src_mod in ("PURCHASE_INVOICE", "GST_INVOICE", "HR_PAYROLL", "OPENING_BALANCE"):
            continue
        ds = _norm_date_str(tx.txn_date or tx.created_at)
        if not _in_date_window(ds, start_iso, end_iso):
            continue
        amt = to_dec(tx.amount)
        if amt <= Decimal("0.00"):
            continue
        rec_key = int(tx.source_record_id or tx.id)
        gk = (src_mod or "GENERAL", rec_key)
        bucket = grouped.get(gk)
        if bucket is None:
            bucket = {
                "date": ds,
                "source_module": "GENERAL_PARTY",
                "source_id": rec_key,
                "reference": (tx.reference or f"GEN-{rec_key}").strip(),
                "description": (tx.description or tx.category or "General Transaction").strip(),
                "remarks": (getattr(tx, "remarks", None) or "").strip() or None,
                "txn_type": (tx.txn_type or "Debit").strip(),
                "amount": Decimal("0.00"),
                "accounts": [],
            }
            grouped[gk] = bucket
        bucket["amount"] += amt
        acc_label = (tx.payment_account or "").strip()
        if acc_label and acc_label not in bucket["accounts"]:
            bucket["accounts"].append(acc_label)

    out: List[Dict[str, Any]] = []
    inc_target = increase_on_txn_type.strip().lower()
    for _, b in grouped.items():
        tot = to_dec(b["amount"])
        if tot <= Decimal("0.00"):
            continue
        is_increase = b["txn_type"].strip().lower() == inc_target
        acc_suffix = f" [{', '.join(b['accounts'])}]" if b["accounts"] else ""
        out.append({
            "date": b["date"],
            "source_module": b["source_module"],
            "source_id": b["source_id"],
            "reference": b["reference"],
            "description": f"{b['description']}{acc_suffix}".strip(),
            "remarks": b["remarks"],
            "direction": "increase" if is_increase else "decrease",
            "increase": to_float(tot) if is_increase else 0.0,
            "decrease": 0.0 if is_increase else to_float(tot),
            "signed_delta": tot if is_increase else -tot,
        })
    return out


def _collect_employee_advance_movements(
    db: Session, company_id: int, entity_id: int, start_iso: str, end_iso: str
) -> List[Dict[str, Any]]:
    rows = (
        db.query(models.WageRecord)
        .filter(
            or_(models.WageRecord.company_id == company_id, models.WageRecord.company_id.is_(None)),
            models.WageRecord.employee_id == entity_id,
        )
        .all()
    )
    rejected = _get_rejected_records(db, "wage_records", [r.id for r in rows])
    raw_payrolls = db.query(models.Payroll.id).filter(models.Payroll.company_id == company_id).all()
    rejected_payrolls = _get_rejected_records(db, "payrolls", [int(p.id) for p in raw_payrolls])
    valid_payroll_ids = {
        int(p.id) for p in raw_payrolls if int(p.id) not in rejected_payrolls
    }
    seen_wage_ids: Set[int] = set()
    movements: List[Dict[str, Any]] = []
    for w in rows:
        wid = int(w.id)
        if wid in seen_wage_ids or wid in rejected:
            continue
        seen_wage_ids.add(wid)
        desc = (w.description or "").strip()
        # Ordinary salary 'Payment', 'Daily Wage', etc. NEVER count as advance recovery.
        if desc not in ("Advance", "Advance Deduction"):
            continue
        if desc == "Advance Deduction" and w.payroll_id and int(w.payroll_id) not in valid_payroll_ids:
            continue
        ds = _norm_date_str(w.date)
        if not _in_date_window(ds, start_iso, end_iso):
            continue
        amt = to_dec(w.amount)
        if amt <= Decimal("0.00"):
            continue
        if desc == "Advance":
            movements.append({
                "date": ds,
                "source_module": "HR_ADVANCE",
                "source_id": int(w.id),
                "reference": f"ADV-{w.id}",
                "description": "Advance Given",
                "remarks": (getattr(w, "remarks", None) or "").strip() or None,
                "direction": "increase",
                "increase": to_float(amt),
                "decrease": 0.0,
                "signed_delta": amt,
            })
        else:
            movements.append({
                "date": ds,
                "source_module": "PAYROLL_RECOVERY",
                "source_id": int(w.id),
                "reference": f"PR-{w.payroll_id}" if w.payroll_id else f"RECV-{w.id}",
                "description": "Advance Recovery via Payroll",
                "remarks": (getattr(w, "remarks", None) or "").strip() or None,
                "direction": "decrease",
                "increase": 0.0,
                "decrease": to_float(amt),
                "signed_delta": -amt,
            })
    movements.extend(
        _collect_general_party_movements(
            db,
            company_id,
            ("employee", "employee_advance", "employees"),
            entity_id,
            start_iso,
            end_iso,
            increase_on_txn_type="Debit",
        )
    )
    movements.sort(key=lambda m: (m["date"], m["source_id"]))
    return movements


def _collect_client_movements(
    db: Session, company_id: int, entity_id: int, start_iso: str, end_iso: str
) -> List[Dict[str, Any]]:
    from services.invoice_payment_service import _gst_invoice_matches_client

    movements: List[Dict[str, Any]] = []
    linked_sale_ids: Set[int] = set()
    gst_with_payment_rows: Set[int] = set()
    sales_order_with_payment_rows: Set[int] = set()

    has_gst = has_table_cached(db, "gst_invoices")
    has_ip = has_table_cached(db, "invoice_payments")
    has_gc = has_table_cached(db, "gst_customers")

    client_obj = (
        db.query(models.Client)
        .filter(
            models.Client.id == entity_id,
            or_(models.Client.company_id == company_id, models.Client.company_id.is_(None)),
        )
        .first()
    )
    c_name = str(client_obj.company_name or "").strip().lower() if client_obj else ""
    c_gst = str(client_obj.gstin or "").strip().lower() if client_obj else ""

    inv_rows = (
        db.query(models.Invoice)
        .filter(
            (models.Invoice.company_id == company_id) | (models.Invoice.company_id.is_(None)),
            models.Invoice.client_id == entity_id,
        )
        .all()
    )
    rejected_inv = _get_rejected_records(db, "invoices", [i.id for i in inv_rows])
    client_sale_ids: Set[int] = {
        int(i.id)
        for i in inv_rows
        if int(i.id) not in rejected_inv
        and (i.payment_status or "").strip().lower() not in EXCLUDED_STATUSES
    }

    gst_customers_by_id: Dict[int, models.GstCustomer] = {}
    matching_gc_ids: Set[int] = set()
    if has_gc:
        for gc in (
            db.query(models.GstCustomer)
            .filter((models.GstCustomer.company_id == company_id) | (models.GstCustomer.company_id.is_(None)))
            .all()
        ):
            gst_customers_by_id[int(gc.id)] = gc
            gc_name = str(gc.name_board or "").strip().lower()
            gc_gst = str(gc.gstin or "").strip().lower()
            if (c_name and gc_name == c_name) or (c_gst and gc_gst == c_gst):
                matching_gc_ids.add(int(gc.id))

    all_active_gst: List[models.GstInvoice] = []
    matched_gst_rows: List[models.GstInvoice] = []
    active_gst_ids: Set[int] = set()
    if has_gst:
        gst_rows = (
            db.query(models.GstInvoice)
            .filter((models.GstInvoice.company_id == company_id) | (models.GstInvoice.company_id.is_(None)))
            .all()
        )
        rejected_gst = _get_rejected_records(db, "gst_invoices", [g.id for g in gst_rows])
        for gi in gst_rows:
            if int(gi.id) in rejected_gst:
                continue
            st = (gi.status or "").strip().lower()
            if st in EXCLUDED_STATUSES:
                continue
            if gi.sale_id:
                linked_sale_ids.add(int(gi.sale_id))
            all_active_gst.append(gi)
            active_gst_ids.add(int(gi.id))

            matched = _gst_invoice_matches_client(
                gi,
                client_id=entity_id,
                client_name_lower=c_name,
                client_gstin_lower=c_gst,
                client_sale_ids=client_sale_ids,
                matching_gst_customer_ids=matching_gc_ids,
                gst_customers_by_id=gst_customers_by_id,
            )
            # Legacy/test fallback ONLY if customer_id is not a known GstCustomer row and not bound to another sale
            if (
                not matched
                and gi.sale_id is None
                and gi.customer_id is not None
                and int(gi.customer_id) == entity_id
                and int(gi.customer_id) not in gst_customers_by_id
            ):
                matched = True
            if matched:
                matched_gst_rows.append(gi)

    if has_ip:
        existing_tx_ids = {
            int(row[0])
            for row in db.query(models.Transaction.id)
            .filter(or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)))
            .all()
        }
        all_client_ips = (
            db.query(models.InvoicePayment)
            .filter(
                or_(models.InvoicePayment.company_id == company_id, models.InvoicePayment.company_id.is_(None)),
                models.InvoicePayment.party_type == "client",
            )
            .all()
        )
        seen_ip_ids: Set[int] = set()
        for ip in all_client_ips:
            ipid = int(ip.id)
            if ipid in seen_ip_ids:
                continue
            seen_ip_ids.add(ipid)
            itype = (ip.invoice_type or "").strip().lower()
            if itype == "gst_invoice":
                if not ip.invoice_id or int(ip.invoice_id) not in active_gst_ids:
                    continue
            if ip.ledger_transaction_id and int(ip.ledger_transaction_id) not in existing_tx_ids:
                if to_dec(ip.amount) > Decimal("0.00"):
                    continue

            # Track settlement coverage globally so inline paid_amount is never double-counted
            if itype == "gst_invoice" and ip.invoice_id:
                gst_with_payment_rows.add(int(ip.invoice_id))
            elif itype in ("sales_order", "invoice") and ip.invoice_id:
                sales_order_with_payment_rows.add(int(ip.invoice_id))
            if ip.source_order_id:
                sales_order_with_payment_rows.add(int(ip.source_order_id))

            matched_gst_ids = {int(g.id) for g in matched_gst_rows}
            belongs_to_client = (
                (int(ip.party_id or 0) == entity_id)
                or (itype == "gst_invoice" and ip.invoice_id and int(ip.invoice_id) in matched_gst_ids)
                or (itype in ("sales_order", "invoice") and ip.invoice_id and int(ip.invoice_id) in client_sale_ids)
            )
            if not belongs_to_client:
                continue

            ds = _norm_date_str(ip.payment_date or ip.created_at)
            if not _in_date_window(ds, start_iso, end_iso):
                continue
            total_credit = to_dec(ip.amount) + to_dec(ip.discount_amount)
            if total_credit <= Decimal("0.00"):
                continue
            movements.append({
                "date": ds,
                "source_module": "OPENING_BALANCE_SETTLEMENT" if itype == "opening_balance" else "INVOICE_PAYMENT",
                "source_id": ipid,
                "reference": ip.bulk_payment_ref or ip.invoice_no or f"RCPT-{ipid}",
                "description": (
                    f"{'Opening Balance Receipt' if itype == 'opening_balance' else 'Receipt'} {ip.invoice_no or ''} ({ip.payment_mode or 'Payment'})"
                    + (f" + Discount {to_float(to_dec(ip.discount_amount)):.2f}" if to_dec(ip.discount_amount) > 0 else "")
                ).strip(),
                "remarks": (ip.remarks or "").strip() or None,
                "is_opening_settlement": itype == "opening_balance",
                "direction": "decrease",
                "increase": 0.0,
                "decrease": to_float(total_credit),
                "signed_delta": -total_credit,
            })

    for gi in matched_gst_rows:
        ds = _norm_date_str(gi.date or gi.created_at)
        gt = to_dec(gi.grand_total)
        if gt > Decimal("0.00") and _in_date_window(ds, start_iso, end_iso):
            movements.append({
                "date": ds,
                "source_module": "GST_INVOICE",
                "source_id": int(gi.id),
                "reference": gi.invoice_no or f"GINV-{gi.id}",
                "description": f"Sales / GST Invoice {gi.invoice_no or gi.id}",
                "remarks": (gi.remarks or "").strip() or None,
                "direction": "increase",
                "increase": to_float(gt),
                "decrease": 0.0,
                "signed_delta": gt,
            })
        # Legacy inline receipts ONLY when no InvoicePayment rows exist for this GST invoice or its linked Sales Order
        if int(gi.id) not in gst_with_payment_rows and (not gi.sale_id or int(gi.sale_id) not in sales_order_with_payment_rows):
            settled = to_dec(gi.paid_amount) + to_dec(gi.discount)
            pay_ds = _norm_date_str(gi.date)
            if settled > Decimal("0.00") and _in_date_window(pay_ds, start_iso, end_iso):
                movements.append({
                    "date": pay_ds,
                    "source_module": "GST_INVOICE_SETTLEMENT",
                    "source_id": int(gi.id),
                    "reference": gi.invoice_no or f"GINV-{gi.id}",
                    "description": f"Invoice Receipt / Discount ({gi.invoice_no or gi.id})",
                    "remarks": (gi.remarks or "").strip() or None,
                    "direction": "decrease",
                    "increase": 0.0,
                    "decrease": to_float(settled),
                    "signed_delta": -settled,
                })

    for inv in inv_rows:
        if int(inv.id) in linked_sale_ids or int(inv.id) in rejected_inv:
            continue
        st = (inv.payment_status or "").strip().lower()
        if st in EXCLUDED_STATUSES:
            continue
        ds = _norm_date_str(inv.date)
        tot = to_dec(inv.total_amount)
        if tot > Decimal("0.00") and _in_date_window(ds, start_iso, end_iso):
            movements.append({
                "date": ds,
                "source_module": "SALES_ORDER",
                "source_id": int(inv.id),
                "reference": f"SO-{inv.id}",
                "description": f"Sales Order #{inv.id}",
                "remarks": (inv.additional_notes or "").strip() or None,
                "direction": "increase",
                "increase": to_float(tot),
                "decrease": 0.0,
                "signed_delta": tot,
            })
        if int(inv.id) not in sales_order_with_payment_rows:
            settled = to_dec(inv.paid_amount) + to_dec(inv.discount)
            pay_ds = _norm_date_str(inv.payment_date or inv.date)
            if settled > Decimal("0.00") and _in_date_window(pay_ds, start_iso, end_iso):
                movements.append({
                    "date": pay_ds,
                    "source_module": "SALES_ORDER_PAYMENT",
                    "source_id": int(inv.id),
                    "reference": f"SOPAY-{inv.id}",
                    "description": f"Sales Order Payment #{inv.id}",
                    "remarks": (inv.additional_notes or "").strip() or None,
                    "direction": "decrease",
                    "increase": 0.0,
                    "decrease": to_float(settled),
                    "signed_delta": -settled,
                })

    movements.extend(
        _collect_general_party_movements(
            db,
            company_id,
            ("client", "clients", "sale", "sales"),
            entity_id,
            start_iso,
            end_iso,
            increase_on_txn_type="Debit",
        )
    )
    movements.sort(key=lambda m: (m["date"], m["source_id"]))
    return movements


def _collect_vendor_movements(
    db: Session, company_id: int, entity_id: int, start_iso: str, end_iso: str
) -> List[Dict[str, Any]]:
    movements: List[Dict[str, Any]] = []
    linked_purchase_ids: Set[int] = set()
    pinv_with_payment_rows: Set[int] = set()
    rm_with_payment_rows: Set[int] = set()

    has_pinv = has_table_cached(db, "purchase_invoices")
    has_ip = has_table_cached(db, "invoice_payments")

    active_pinvs: List[models.PurchaseInvoice] = []
    active_pinv_ids: Set[int] = set()
    if has_pinv:
        pinv_rows = (
            db.query(models.PurchaseInvoice)
            .filter((models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)))
            .all()
        )
        rejected_pinv = _get_rejected_records(db, "purchase_invoices", [p.id for p in pinv_rows])
        for pi in pinv_rows:
            if int(pi.id) in rejected_pinv:
                continue
            st = (pi.status or "").strip().lower()
            if st in EXCLUDED_STATUSES:
                continue
            if pi.purchase_id:
                linked_purchase_ids.add(int(pi.purchase_id))
            active_pinv_ids.add(int(pi.id))
            if int(pi.vendor_id or 0) == entity_id:
                active_pinvs.append(pi)

    if has_ip:
        existing_tx_ids = {
            int(row[0])
            for row in db.query(models.Transaction.id)
            .filter(or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)))
            .all()
        }
        ip_rows = (
            db.query(models.InvoicePayment)
            .filter(
                or_(models.InvoicePayment.company_id == company_id, models.InvoicePayment.company_id.is_(None)),
                models.InvoicePayment.party_type == "vendor",
                models.InvoicePayment.party_id == entity_id,
            )
            .all()
        )
        seen_ip_ids: Set[int] = set()
        for ip in ip_rows:
            ipid = int(ip.id)
            if ipid in seen_ip_ids:
                continue
            seen_ip_ids.add(ipid)
            itype = (ip.invoice_type or "").strip().lower()
            if itype == "purchase_invoice":
                if not ip.invoice_id or int(ip.invoice_id) not in active_pinv_ids:
                    continue
                pinv_with_payment_rows.add(int(ip.invoice_id))
            elif itype in ("raw_material_purchase", "purchase_order") and ip.invoice_id:
                rm_with_payment_rows.add(int(ip.invoice_id))
            if ip.source_order_id:
                rm_with_payment_rows.add(int(ip.source_order_id))
            if ip.ledger_transaction_id and int(ip.ledger_transaction_id) not in existing_tx_ids:
                if to_dec(ip.amount) > Decimal("0.00"):
                    continue

            ds = _norm_date_str(ip.payment_date or ip.created_at)
            if not _in_date_window(ds, start_iso, end_iso):
                continue
            total_paid = to_dec(ip.amount) + to_dec(ip.discount_amount)
            if total_paid <= Decimal("0.00"):
                continue
            movements.append({
                "date": ds,
                "source_module": "OPENING_BALANCE_SETTLEMENT" if itype == "opening_balance" else "INVOICE_PAYMENT",
                "source_id": ipid,
                "reference": ip.bulk_payment_ref or ip.invoice_no or f"VPAY-{ipid}",
                "description": (
                    f"{'Opening Balance Payment' if itype == 'opening_balance' else 'Vendor Payment'} {ip.invoice_no or ''}"
                    + (f" + Discount {to_float(to_dec(ip.discount_amount)):.2f}" if to_dec(ip.discount_amount) > 0 else "")
                ).strip(),
                "remarks": (ip.remarks or "").strip() or None,
                "is_opening_settlement": itype == "opening_balance",
                "direction": "decrease",
                "increase": 0.0,
                "decrease": to_float(total_paid),
                "signed_delta": -total_paid,
            })

    for pi in active_pinvs:
        ds = _norm_date_str(pi.invoice_date or pi.created_at)
        gt = to_dec(pi.grand_total)
        if gt > Decimal("0.00") and _in_date_window(ds, start_iso, end_iso):
            movements.append({
                "date": ds,
                "source_module": "PURCHASE_INVOICE",
                "source_id": int(pi.id),
                "reference": pi.invoice_no or f"PINV-{pi.id}",
                "description": f"Purchase Invoice {pi.invoice_no or pi.id}",
                "remarks": (pi.remarks or "").strip() or None,
                "direction": "increase",
                "increase": to_float(gt),
                "decrease": 0.0,
                "signed_delta": gt,
            })
        if int(pi.id) not in pinv_with_payment_rows and (not pi.purchase_id or int(pi.purchase_id) not in rm_with_payment_rows):
            settled = to_dec(pi.paid_amount) + to_dec(pi.discount)
            pay_ds = _norm_date_str(pi.payment_date or pi.invoice_date)
            if settled > Decimal("0.00") and _in_date_window(pay_ds, start_iso, end_iso):
                movements.append({
                    "date": pay_ds,
                    "source_module": "PURCHASE_INVOICE_PAYMENT",
                    "source_id": int(pi.id),
                    "reference": pi.invoice_no or f"PINV-{pi.id}",
                    "description": f"Purchase Settlement ({pi.invoice_no or pi.id})",
                    "remarks": (pi.remarks or "").strip() or None,
                    "direction": "decrease",
                    "increase": 0.0,
                    "decrease": to_float(settled),
                    "signed_delta": -settled,
                })

    rm_rows = (
        db.query(models.RawMaterialPurchase)
        .filter(
            (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)),
            models.RawMaterialPurchase.vendor_id == entity_id,
        )
        .all()
    )
    rejected_rm = _get_rejected_records(db, "raw_material_purchases", [r.id for r in rm_rows])
    for rm in rm_rows:
        if int(rm.id) in linked_purchase_ids or int(rm.id) in rejected_rm:
            continue
        st = (rm.payment_status or "").strip().lower()
        if st in EXCLUDED_STATUSES:
            continue
        ds = _norm_date_str(rm.date)
        cost = to_dec(rm.cost)
        if cost > Decimal("0.00") and _in_date_window(ds, start_iso, end_iso):
            movements.append({
                "date": ds,
                "source_module": "PURCHASE_ORDER",
                "source_id": int(rm.id),
                "reference": f"PO-{rm.id}",
                "description": f"Raw Material Purchase #{rm.id}",
                "remarks": None,
                "direction": "increase",
                "increase": to_float(cost),
                "decrease": 0.0,
                "signed_delta": cost,
            })
        if int(rm.id) not in rm_with_payment_rows:
            settled = to_dec(rm.paid_amount) + to_dec(rm.discount)
            pay_ds = _norm_date_str(rm.payment_date or rm.date)
            if settled > Decimal("0.00") and _in_date_window(pay_ds, start_iso, end_iso):
                movements.append({
                    "date": pay_ds,
                    "source_module": "PURCHASE_ORDER_PAYMENT",
                    "source_id": int(rm.id),
                    "reference": f"POPAY-{rm.id}",
                    "description": f"Purchase Payment #{rm.id}",
                    "remarks": None,
                    "direction": "decrease",
                    "increase": 0.0,
                    "decrease": to_float(settled),
                    "signed_delta": -settled,
                })

    movements.extend(
        _collect_general_party_movements(
            db,
            company_id,
            ("vendor", "vendors", "purchase", "purchases"),
            entity_id,
            start_iso,
            end_iso,
            increase_on_txn_type="Credit",
        )
    )
    movements.sort(key=lambda m: (m["date"], m["source_id"]))
    return movements


def _collect_other_party_movements(
    db: Session, company_id: int, entity_id: int, start_iso: str, end_iso: str
) -> List[Dict[str, Any]]:
    movements = _collect_general_party_movements(
        db,
        company_id,
        ("other_party", "other", "other_parties"),
        entity_id,
        start_iso,
        end_iso,
        increase_on_txn_type="Debit",
    )
    movements.sort(key=lambda m: (m["date"], m["source_id"]))
    return movements


def _collect_payment_account_movements(
    db: Session,
    company_id: int,
    acc_obj: models.Account,
    start_iso: str,
    end_iso: str,
    *,
    reg_db: Optional[Session] = None,
) -> List[Dict[str, Any]]:
    movements: List[Dict[str, Any]] = []
    seen_tx_keys: Set[Tuple[int, int]] = set()
    names = {acc_obj.name}
    ed = parse_extra_json(acc_obj.extra_data)
    common_key = str(ed.get("common_account_key") or "").strip()

    db_sessions: List[Tuple[int, Session, Set[str]]] = [(company_id, db, names)]
    if is_common_org_account(acc_obj) and common_key:
        try:
            from services.common_account_service import _open_org_company_sessions
            with _open_org_company_sessions(db, company_id, reg_db=reg_db) as (_org_id, _src, cs_list):
                for comp, c_db, _is_ext in cs_list:
                    if comp.id == company_id:
                        continue
                    mirror = find_matching_common_account(c_db, comp.id, common_key=common_key)
                    m_names = {acc_obj.name}
                    if mirror and mirror.name:
                        m_names.add(mirror.name)
                    m_names_low = [n.strip().lower() for n in m_names if n and n.strip()]
                    txns = (
                        c_db.query(models.Transaction)
                        .filter(
                            or_(models.Transaction.company_id == comp.id, models.Transaction.company_id.is_(None)),
                            func.lower(func.trim(models.Transaction.payment_account)).in_(m_names_low),
                        )
                        .all()
                    )
                    db_ident = id(c_db.bind) if getattr(c_db, "bind", None) is not None else id(c_db)
                    _append_tx_rows(db_ident, seen_tx_keys, txns, start_iso, end_iso, movements)
        except Exception:
            pass

    for cid, c_db, match_names in db_sessions:
        match_low = [n.strip().lower() for n in match_names if n and n.strip()]
        txns = (
            c_db.query(models.Transaction)
            .filter(
                or_(models.Transaction.company_id == cid, models.Transaction.company_id.is_(None)),
                func.lower(func.trim(models.Transaction.payment_account)).in_(match_low),
            )
            .all()
        )
        db_ident = id(c_db.bind) if getattr(c_db, "bind", None) is not None else id(c_db)
        _append_tx_rows(db_ident, seen_tx_keys, txns, start_iso, end_iso, movements)

    movements.sort(key=lambda m: (m["date"], m["source_id"]))
    return movements


def _append_tx_rows(
    db_ident: int,
    seen_tx_keys: Set[Tuple[int, int]],
    txns: List[models.Transaction],
    start_iso: str,
    end_iso: str,
    movements: List[Dict[str, Any]],
) -> None:
    for tx in txns:
        key = (db_ident, int(tx.id))
        if key in seen_tx_keys:
            continue
        seen_tx_keys.add(key)
        ds = _norm_date_str(tx.txn_date or tx.created_at)
        if not _in_date_window(ds, start_iso, end_iso):
            continue
        amt = to_dec(tx.amount)
        if amt <= Decimal("0.00"):
            continue
        t_type = (tx.txn_type or "").strip().lower()
        mod_u = (tx.module or tx.source_module or "").upper()
        is_transfer = "TRANSFER" in mod_u or "ACCOUNT TRANSFER" in (tx.category or "").upper()
        if t_type == "credit":
            movements.append({
                "date": ds,
                "source_module": tx.source_module or tx.module or "LEDGER",
                "source_id": int(tx.id),
                "reference": tx.reference or f"TX-{tx.id}",
                "description": tx.description or tx.category or "Receipt",
                "remarks": (tx.remarks or "").strip() or None,
                "is_transfer": is_transfer,
                "direction": "increase",
                "increase": to_float(amt),
                "decrease": 0.0,
                "signed_delta": amt,
            })
        elif t_type == "debit":
            movements.append({
                "date": ds,
                "source_module": tx.source_module or tx.module or "LEDGER",
                "source_id": int(tx.id),
                "reference": tx.reference or f"TX-{tx.id}",
                "description": tx.description or tx.category or "Payment",
                "remarks": (tx.remarks or "").strip() or None,
                "is_transfer": is_transfer,
                "direction": "decrease",
                "increase": 0.0,
                "decrease": to_float(amt),
                "signed_delta": -amt,
            })


def compute_entity_period_statement(
    db: Session,
    *,
    company_id: int,
    period: models.FinancialPeriod,
    entity_type: str,
    entity: Dict[str, Any],
    from_date: Optional[str] = None,
    to_date: Optional[str] = None,
    opening_row: Optional[models.PeriodOpeningBalance] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    """Computes opening, movements, closing, and optional sub-range / as-of balances."""
    eff_from = _norm_date_str(from_date) or period.start_date
    eff_to = _norm_date_str(to_date) or period.end_date
    if eff_from < period.start_date:
        eff_from = period.start_date
    if eff_to > period.end_date:
        eff_to = period.end_date

    if opening_row is not None:
        period_open_signed = signed_from_amount_direction(
            entity_type,
            to_dec(opening_row.opening_balance),
            opening_row.balance_direction,
        )
        open_source = opening_row.source_type
        open_ref = opening_row.reference
        open_remarks = opening_row.remarks
        open_date = opening_row.opening_date
        has_explicit_opening = True
    else:
        if entity_type == "payment_account" and period.is_initial and entity.get("obj") is not None:
            period_open_signed = to_dec(entity["obj"].opening_balance)
            open_source = "account_opening"
        else:
            period_open_signed = Decimal("0.00")
            open_source = "unconfigured"
        open_ref = None
        open_remarks = None
        open_date = period.start_date
        has_explicit_opening = False

    if eff_to < period.start_date:
        all_movements: List[Dict[str, Any]] = []
    else:
        if entity_type == "employee_advance":
            all_movements = _collect_employee_advance_movements(db, company_id, entity["id"], period.start_date, eff_to)
        elif entity_type == "client":
            all_movements = _collect_client_movements(db, company_id, entity["id"], period.start_date, eff_to)
        elif entity_type == "vendor":
            all_movements = _collect_vendor_movements(db, company_id, entity["id"], period.start_date, eff_to)
        elif entity_type == "other_party":
            all_movements = _collect_other_party_movements(db, company_id, entity["id"], period.start_date, eff_to)
        elif entity_type == "payment_account":
            all_movements = _collect_payment_account_movements(db, company_id, entity["obj"], period.start_date, eff_to, reg_db=reg_db)
        else:
            all_movements = []

    pre_window_delta = Decimal("0.00")
    window_movements: List[Dict[str, Any]] = []
    tot_inc = Decimal("0.00")
    tot_dec = Decimal("0.00")
    opening_settled_dec = Decimal("0.00")
    running_signed = period_open_signed

    for mv in all_movements:
        delta = to_dec(mv["signed_delta"])
        if mv.get("is_opening_settlement"):
            opening_settled_dec += to_dec(mv["decrease"])
        if mv["date"] < eff_from:
            pre_window_delta += delta
            running_signed += delta
        else:
            running_signed += delta
            tot_inc += to_dec(mv["increase"])
            tot_dec += to_dec(mv["decrease"])
            clean_mv = {k: v for k, v in mv.items() if k not in ("signed_delta", "is_opening_settlement")}
            mag_r, dir_r = amount_direction_from_signed(entity_type, running_signed)
            clean_mv["running_balance"] = to_float(mag_r)
            clean_mv["running_signed"] = to_float(running_signed)
            clean_mv["running_direction"] = dir_r
            clean_mv["running_direction_label"] = direction_label(entity_type, running_signed)
            window_movements.append(clean_mv)

    effective_open_signed = period_open_signed + pre_window_delta
    closing_signed = effective_open_signed + tot_inc - tot_dec
    opening_remaining_dec = (
        max(Decimal("0.00"), period_open_signed - opening_settled_dec)
        if entity_type in ("client", "vendor") and period_open_signed > Decimal("0.00")
        else Decimal("0.00")
    )

    open_mag, open_dir = amount_direction_from_signed(entity_type, effective_open_signed)
    close_mag, close_dir = amount_direction_from_signed(entity_type, closing_signed)

    res: Dict[str, Any] = {
        "entity_type": entity_type,
        "entity_id": entity["id"],
        "entity_name": entity["name"],
        "entity_meta": entity.get("meta", ""),
        "period_id": period.id,
        "period_name": period.name,
        "from_date": eff_from,
        "to_date": eff_to,
        "opening_signed": to_float(effective_open_signed),
        "opening_balance": to_float(open_mag),
        "opening_direction": open_dir,
        "opening_direction_label": direction_label(entity_type, effective_open_signed),
        "opening_settled": to_float(opening_settled_dec),
        "opening_remaining": to_float(opening_remaining_dec),
        "opening_source_type": open_source,
        "opening_date": open_date,
        "opening_reference": open_ref,
        "opening_remarks": open_remarks,
        "has_explicit_opening": has_explicit_opening,
        "total_increases": to_float(tot_inc),
        "total_decreases": to_float(tot_dec),
        "closing_signed": to_float(closing_signed),
        "closing_balance": to_float(close_mag),
        "closing_direction": close_dir,
        "closing_direction_label": direction_label(entity_type, closing_signed),
        "as_of_date": eff_to,
        "as_of_balance": to_float(close_mag),
        "as_of_signed": to_float(closing_signed),
        "as_of_direction": close_dir,
        "transaction_count": len(window_movements),
        "transactions": window_movements,
    }
    if entity_type == "payment_account" and entity.get("obj") is not None:
        res["legacy_scalar_opening_balance"] = round(float(entity["obj"].opening_balance or 0.0), 2)
    return res


def get_period_balances_summary(
    db: Session,
    *,
    company_id: int,
    period_id: int,
    entity_type: Optional[str] = None,
    entity_id: Optional[int] = None,
    from_date: Optional[str] = None,
    to_date: Optional[str] = None,
    include_transactions: bool = False,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    ensure_financial_period_tables(db)
    period = (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
        .first()
    )
    if not period:
        raise HTTPException(status_code=404, detail="Financial period not found.")

    types = [entity_type] if entity_type else list(ENTITY_TYPES)
    for t in types:
        if t not in ENTITY_TYPES:
            raise HTTPException(status_code=400, detail=f"Invalid entity_type '{t}'.")

    opening_rows = (
        db.query(models.PeriodOpeningBalance)
        .filter(
            models.PeriodOpeningBalance.company_id == company_id,
            models.PeriodOpeningBalance.period_id == period_id,
        )
        .all()
    )
    ob_map = {(r.entity_type, int(r.entity_id)): r for r in opening_rows}

    items: List[Dict[str, Any]] = []
    totals_by_type: Dict[str, Dict[str, float]] = {}

    for etype in types:
        entities = _load_entities(db, company_id, etype, entity_id=entity_id)
        t_open = Decimal("0.00")
        t_inc = Decimal("0.00")
        t_dec = Decimal("0.00")
        t_close = Decimal("0.00")
        for ent in entities:
            st = compute_entity_period_statement(
                db,
                company_id=company_id,
                period=period,
                entity_type=etype,
                entity=ent,
                from_date=from_date,
                to_date=to_date,
                opening_row=ob_map.get((etype, ent["id"])),
                reg_db=reg_db,
            )
            t_open += to_dec(st["opening_signed"])
            t_inc += to_dec(st["total_increases"])
            t_dec += to_dec(st["total_decreases"])
            t_close += to_dec(st["closing_signed"])
            if not include_transactions:
                st.pop("transactions", None)
            items.append(st)
        totals_by_type[etype] = {
            "opening_signed": to_float(t_open),
            "total_increases": to_float(t_inc),
            "total_decreases": to_float(t_dec),
            "closing_signed": to_float(t_close),
        }

    return {
        "period": serialize_period(period),
        "entity_type": entity_type,
        "from_date": _norm_date_str(from_date) or period.start_date,
        "to_date": _norm_date_str(to_date) or period.end_date,
        "totals_by_type": totals_by_type,
        "items": items,
    }


def _persist_closing_snapshots(
    db: Session,
    *,
    period: models.FinancialPeriod,
    user_id: Optional[int],
    reg_db: Optional[Session] = None,
) -> Dict[Tuple[str, int], Tuple[Decimal, str, str]]:
    summary = get_period_balances_summary(
        db,
        company_id=period.company_id,
        period_id=period.id,
        include_transactions=False,
        reg_db=reg_db,
    )
    existing = {
        (s.entity_type, int(s.entity_id)): s
        for s in db.query(models.PeriodClosingSnapshot)
        .filter(
            models.PeriodClosingSnapshot.company_id == period.company_id,
            models.PeriodClosingSnapshot.period_id == period.id,
        )
        .all()
    }
    closing_map: Dict[Tuple[str, int], Tuple[Decimal, str, str]] = {}
    now_dt = datetime.datetime.utcnow()

    for row in summary["items"]:
        etype = row["entity_type"]
        eid = int(row["entity_id"])
        ename = row["entity_name"]
        c_signed = to_dec(row["closing_signed"])
        c_mag, c_dir = amount_direction_from_signed(etype, c_signed)
        closing_map[(etype, eid)] = (c_mag, c_dir, ename)

        snap = existing.get((etype, eid))
        if snap:
            snap.entity_name = ename
            snap.opening_signed = to_dec(row["opening_signed"])
            snap.total_increases = to_dec(row["total_increases"])
            snap.total_decreases = to_dec(row["total_decreases"])
            snap.closing_signed = c_signed
            snap.closing_balance = c_mag
            snap.closing_direction = c_dir
            snap.computed_at = now_dt
            snap.computed_by = user_id
        else:
            db.add(
                models.PeriodClosingSnapshot(
                    organisation_id=period.organisation_id,
                    company_id=period.company_id,
                    period_id=period.id,
                    entity_type=etype,
                    entity_id=eid,
                    entity_name=ename,
                    opening_signed=to_dec(row["opening_signed"]),
                    total_increases=to_dec(row["total_increases"]),
                    total_decreases=to_dec(row["total_decreases"]),
                    closing_signed=c_signed,
                    closing_balance=c_mag,
                    closing_direction=c_dir,
                    computed_at=now_dt,
                    computed_by=user_id,
                )
            )
    db.flush()
    return closing_map


def _propagate_closing_to_next_period(
    db: Session,
    *,
    source_period: models.FinancialPeriod,
    target_period: models.FinancialPeriod,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
) -> int:
    closing_map = _persist_closing_snapshots(
        db,
        period=source_period,
        user_id=current_user.id if current_user else None,
        reg_db=reg_db,
    )
    existing_target = {
        (r.entity_type, int(r.entity_id)): r
        for r in db.query(models.PeriodOpeningBalance)
        .filter(
            models.PeriodOpeningBalance.company_id == target_period.company_id,
            models.PeriodOpeningBalance.period_id == target_period.id,
        )
        .all()
    }

    updated_count = 0
    for (etype, eid), (c_mag, c_dir, ename) in closing_map.items():
        ob = existing_target.get((etype, eid))
        if ob:
            # Preserve explicit manual adjustments only if source_type == 'adjustment';
            # auto carry-forward rows update automatically when prior periods recalculate.
            if ob.source_type == "adjustment":
                continue
            old_amt = to_dec(ob.opening_balance)
            old_dir = ob.balance_direction
            if old_amt != c_mag or old_dir != c_dir or ob.source_period_id != source_period.id:
                ob.entity_name = ename
                ob.opening_balance = c_mag
                ob.balance_direction = c_dir
                ob.opening_date = target_period.start_date
                ob.source_type = "carry_forward"
                ob.source_period_id = source_period.id
                ob.reference = f"CF:{source_period.name}"
                ob.updated_by = current_user.id if current_user else None
                db.flush()
                _record_opening_audit(
                    db,
                    ob=ob,
                    action="RECALCULATE",
                    old_amount=old_amt,
                    old_direction=old_dir,
                    reason=f"Recalculated carry-forward from {source_period.name}",
                    current_user=current_user,
                )
                updated_count += 1
        else:
            ob = models.PeriodOpeningBalance(
                organisation_id=target_period.organisation_id,
                company_id=target_period.company_id,
                period_id=target_period.id,
                entity_type=etype,
                entity_id=eid,
                entity_name=ename,
                opening_balance=c_mag,
                balance_direction=c_dir,
                opening_date=target_period.start_date,
                source_type="carry_forward",
                source_period_id=source_period.id,
                reference=f"CF:{source_period.name}",
                remarks=f"Carried forward from {source_period.name}",
                is_locked=True,
                created_by=current_user.id if current_user else None,
                updated_by=current_user.id if current_user else None,
            )
            db.add(ob)
            db.flush()
            _record_opening_audit(
                db,
                ob=ob,
                action="CARRY_FORWARD",
                old_amount=None,
                old_direction=None,
                reason=f"Carried forward closing balance from {source_period.name}",
                current_user=current_user,
            )
            updated_count += 1
    db.flush()
    return updated_count


def _recalculate_chain_from_period(
    db: Session,
    *,
    start_period: models.FinancialPeriod,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
) -> int:
    periods = list_financial_periods(db, start_period.company_id)
    idx = next((i for i, p in enumerate(periods) if p.id == start_period.id), -1)
    if idx < 0:
        return 0
    total_updates = 0
    for i in range(idx, len(periods)):
        cur_p = periods[i]
        _persist_closing_snapshots(db, period=cur_p, user_id=current_user.id if current_user else None, reg_db=reg_db)
        if i + 1 < len(periods):
            nxt_p = periods[i + 1]
            if not nxt_p.previous_period_id:
                nxt_p.previous_period_id = cur_p.id
            total_updates += _propagate_closing_to_next_period(
                db,
                source_period=cur_p,
                target_period=nxt_p,
                current_user=current_user,
                reg_db=reg_db,
            )
    return total_updates


def close_financial_period(
    db: Session,
    *,
    company_id: int,
    period_id: int,
    create_next_period: bool = True,
    next_period_name: Optional[str] = None,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    ensure_financial_period_tables(db)
    period = (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
        .first()
    )
    if not period:
        raise HTTPException(status_code=404, detail="Financial period not found.")
    if period.status == "Closed":
        raise HTTPException(status_code=400, detail=f"Financial Period '{period.name}' is already Closed.")

    # Ensure chronologically earlier period is closed first if present
    if period.previous_period_id:
        prev_p = db.query(models.FinancialPeriod).filter(models.FinancialPeriod.id == period.previous_period_id).first()
        if prev_p and prev_p.status != "Closed":
            raise HTTPException(
                status_code=400,
                detail=f"Close previous Financial Period '{prev_p.name}' before closing '{period.name}'.",
            )

    closing_map = _persist_closing_snapshots(
        db,
        period=period,
        user_id=current_user.id if current_user else None,
        reg_db=reg_db,
    )
    period.status = "Closed"
    period.closed_at = datetime.datetime.utcnow()
    period.closed_by = current_user.id if current_user else None

    # Lock opening balances of the closed period
    db.query(models.PeriodOpeningBalance).filter(
        models.PeriodOpeningBalance.company_id == company_id,
        models.PeriodOpeningBalance.period_id == period.id,
    ).update({"is_locked": True}, synchronize_session=False)

    all_periods = list_financial_periods(db, company_id)
    idx = next((i for i, p in enumerate(all_periods) if p.id == period.id), -1)
    next_period: Optional[models.FinancialPeriod] = all_periods[idx + 1] if 0 <= idx < len(all_periods) - 1 else None

    if next_period is None and create_next_period:
        end_dt = _parse_iso_date(period.end_date, "end_date")
        nxt_start = end_dt + timedelta(days=1)
        auto_name, _, nxt_end_iso = suggest_default_fy_dates(nxt_start, int(period.fy_start_month or 4))
        clean_next_name = (next_period_name or "").strip() or auto_name
        # Avoid name collision if custom period names exist
        if db.query(models.FinancialPeriod).filter(
            models.FinancialPeriod.company_id == company_id,
            models.FinancialPeriod.name == clean_next_name,
        ).first():
            clean_next_name = f"{clean_next_name} ({nxt_start.isoformat()})"
        next_period = models.FinancialPeriod(
            organisation_id=period.organisation_id,
            company_id=company_id,
            name=clean_next_name,
            start_date=nxt_start.isoformat(),
            end_date=nxt_end_iso,
            status="Open",
            is_initial=False,
            previous_period_id=period.id,
            fy_start_month=period.fy_start_month,
            created_by=current_user.id if current_user else None,
        )
        db.add(next_period)
        db.flush()

    carried_count = 0
    if next_period is not None:
        if not next_period.previous_period_id:
            next_period.previous_period_id = period.id
        carried_count = _propagate_closing_to_next_period(
            db,
            source_period=period,
            target_period=next_period,
            current_user=current_user,
            reg_db=reg_db,
        )
        # Recompute any downstream periods beyond next_period too
        _recalculate_chain_from_period(db, start_period=next_period, current_user=current_user, reg_db=reg_db)

    AuditService.log(
        db=reg_db or db,
        action="CLOSE_FINANCIAL_PERIOD",
        entity_type="financial_periods",
        entity_id=str(period.id),
        company_id=company_id,
        organisation_id=period.organisation_id,
        user_id=current_user.id if current_user else None,
        username=current_user.username if current_user else None,
        details={
            "period_name": period.name,
            "entities_snapshotted": len(closing_map),
            "next_period_id": next_period.id if next_period else None,
            "carried_forward_entries": carried_count,
        },
    )
    db.commit()
    db.refresh(period)
    return {
        "status": "Closed",
        "period": serialize_period(period),
        "next_period": serialize_period(next_period) if next_period else None,
        "carried_forward_count": carried_count,
    }


def reopen_financial_period(
    db: Session,
    *,
    company_id: int,
    period_id: int,
    reason: str,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    ensure_financial_period_tables(db)
    if not (reason or "").strip():
        raise HTTPException(status_code=400, detail="A clear reason is required to reopen a closed financial period.")
    period = (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
        .first()
    )
    if not period:
        raise HTTPException(status_code=404, detail="Financial period not found.")
    if period.status != "Closed":
        raise HTTPException(status_code=400, detail=f"Financial Period '{period.name}' is already Open.")

    period.status = "Open"
    period.reopened_at = datetime.datetime.utcnow()
    period.reopened_by = current_user.id if current_user else None
    db.flush()

    AuditService.log(
        db=reg_db or db,
        action="REOPEN_FINANCIAL_PERIOD",
        entity_type="financial_periods",
        entity_id=str(period.id),
        company_id=company_id,
        organisation_id=period.organisation_id,
        user_id=current_user.id if current_user else None,
        username=current_user.username if current_user else None,
        details={"period_name": period.name, "reason": reason.strip()},
    )
    db.commit()
    db.refresh(period)
    return {"status": "Open", "period": serialize_period(period)}


def recalculate_period_cascade(
    db: Session,
    *,
    company_id: int,
    period_id: int,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    ensure_financial_period_tables(db)
    period = (
        db.query(models.FinancialPeriod)
        .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
        .first()
    )
    if not period:
        raise HTTPException(status_code=404, detail="Financial period not found.")

    updated = _recalculate_chain_from_period(db, start_period=period, current_user=current_user, reg_db=reg_db)
    AuditService.log(
        db=reg_db or db,
        action="RECALCULATE_PERIOD_CASCADE",
        entity_type="financial_periods",
        entity_id=str(period.id),
        company_id=company_id,
        organisation_id=period.organisation_id,
        user_id=current_user.id if current_user else None,
        username=current_user.username if current_user else None,
        details={"start_period_id": period_id, "updated_carry_forward_entries": updated},
    )
    db.commit()
    return {"status": "ok", "start_period_id": period_id, "updated_carry_forward_entries": updated}


def get_active_period_for_company(
    db: Session,
    company_id: int,
    as_of_date: Optional[str] = None,
) -> Optional[models.FinancialPeriod]:
    """Returns the company's current Open period covering `as_of_date` (or latest Open / latest period)."""
    ensure_financial_period_tables(db)
    periods = list_financial_periods(db, company_id)
    if not periods:
        return None
    ref_ds = _norm_date_str(as_of_date) or datetime.date.today().isoformat()
    open_periods = [p for p in periods if (p.status or "Open") == "Open"]
    for p in reversed(open_periods):
        if p.start_date <= ref_ds <= p.end_date:
            return p
    if open_periods:
        return open_periods[-1]
    for p in reversed(periods):
        if p.start_date <= ref_ds <= p.end_date:
            return p
    return periods[-1]


def sync_account_opening_to_initial_period(
    db: Session,
    *,
    company_id: int,
    account: models.Account,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
) -> Optional[models.PeriodOpeningBalance]:
    """Keeps an existing initial Open Financial Period's payment_account opening balance synced with `accounts` edits."""
    ensure_financial_period_tables(db)
    periods = list_financial_periods(db, company_id)
    initial_open = next((p for p in periods if bool(p.is_initial) and (p.status or "Open") == "Open"), None)
    if not initial_open or account is None or getattr(account, "id", None) is None:
        return None
    raw_open = to_dec(account.opening_balance)
    direction = "debit" if raw_open >= Decimal("0.00") else "credit"
    mag = abs(raw_open)
    existing = (
        db.query(models.PeriodOpeningBalance)
        .filter(
            models.PeriodOpeningBalance.company_id == company_id,
            models.PeriodOpeningBalance.period_id == initial_open.id,
            models.PeriodOpeningBalance.entity_type == "payment_account",
            models.PeriodOpeningBalance.entity_id == int(account.id),
        )
        .first()
    )
    if existing and to_dec(existing.opening_balance) == mag and existing.balance_direction == direction:
        return existing
    return upsert_opening_balance(
        db,
        company_id=company_id,
        period_id=initial_open.id,
        entity_type="payment_account",
        entity_id=int(account.id),
        amount=float(mag),
        direction=direction,
        opening_date=initial_open.start_date,
        reference="PAYMENT-ACC-SYNC",
        remarks="Synced from Payment Account settings",
        reason="Updated Payment Account Opening Balance",
        allow_adjustment=existing is not None,
        current_user=current_user,
        reg_db=reg_db,
        _sync_account_scalar=False,
    )


def get_employee_advance_period_ledger(
    db: Session,
    company_id: int,
    employee_id: int,
    *,
    period_id: Optional[int] = None,
    to_date: Optional[str] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    """Returns period-aware Employee Advance Opening Balance, movements, and true current balance."""
    ensure_financial_period_tables(db)
    emp = db.query(models.Employee).filter(
        models.Employee.id == employee_id,
        or_(models.Employee.company_id == company_id, models.Employee.company_id.is_(None)),
    ).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found.")

    eff_to_ds = _norm_date_str(to_date) or None
    period = None
    if period_id is not None:
        period = (
            db.query(models.FinancialPeriod)
            .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
            .first()
        )
    else:
        period = get_active_period_for_company(db, company_id, as_of_date=eff_to_ds)

    if period is not None:
        opening_row = (
            db.query(models.PeriodOpeningBalance)
            .filter(
                models.PeriodOpeningBalance.company_id == company_id,
                models.PeriodOpeningBalance.period_id == period.id,
                models.PeriodOpeningBalance.entity_type == "employee_advance",
                models.PeriodOpeningBalance.entity_id == employee_id,
            )
            .first()
        )
        summary = compute_entity_period_statement(
            db,
            company_id=company_id,
            period=period,
            entity_type="employee_advance",
            entity={"id": emp.id, "name": emp.name, "meta": emp.wage_type or ""},
            to_date=eff_to_ds,
            opening_row=opening_row,
            reg_db=reg_db,
        )
        summary["has_period"] = True
        summary["period"] = serialize_period(period)
        summary["current_advance_balance"] = summary["closing_signed"]
        return summary

    mvs = _collect_employee_advance_movements(
        db, company_id, employee_id, "1900-01-01", eff_to_ds or "2999-12-31"
    )
    running = Decimal("0.00")
    tot_inc = Decimal("0.00")
    tot_dec = Decimal("0.00")
    out_mvs = []
    for mv in mvs:
        delta = to_dec(mv["signed_delta"])
        running += delta
        tot_inc += to_dec(mv["increase"])
        tot_dec += to_dec(mv["decrease"])
        clean = {k: v for k, v in mv.items() if k != "signed_delta"}
        mag_r, dir_r = amount_direction_from_signed("employee_advance", running)
        clean["running_balance"] = to_float(mag_r)
        clean["running_signed"] = to_float(running)
        clean["running_direction"] = dir_r
        clean["running_direction_label"] = direction_label("employee_advance", running)
        out_mvs.append(clean)
    close_mag, close_dir = amount_direction_from_signed("employee_advance", running)
    return {
        "entity_type": "employee_advance",
        "entity_id": emp.id,
        "entity_name": emp.name,
        "has_period": False,
        "period": None,
        "period_id": None,
        "period_name": None,
        "opening_signed": 0.0,
        "opening_balance": 0.0,
        "opening_direction": "debit",
        "opening_direction_label": direction_label("employee_advance", Decimal("0.00")),
        "opening_source_type": "unconfigured",
        "opening_date": None,
        "has_explicit_opening": False,
        "total_increases": to_float(tot_inc),
        "total_decreases": to_float(tot_dec),
        "closing_signed": to_float(running),
        "closing_balance": to_float(close_mag),
        "closing_direction": close_dir,
        "closing_direction_label": direction_label("employee_advance", running),
        "current_advance_balance": to_float(running),
        "transaction_count": len(out_mvs),
        "transactions": out_mvs,
    }


def get_active_entities_period_balances(
    db: Session,
    company_id: int,
    entity_type: str,
    *,
    period_id: Optional[int] = None,
    as_of_date: Optional[str] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    """Returns period opening/closing summaries for the requested category using the active or selected period."""
    ensure_financial_period_tables(db)
    period = None
    if period_id is not None:
        period = (
            db.query(models.FinancialPeriod)
            .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
            .first()
        )
    else:
        period = get_active_period_for_company(db, company_id, as_of_date=as_of_date)
    if not period:
        return {"has_period": False, "period": None, "entity_type": entity_type, "items": []}
    summary = get_period_balances_summary(
        db,
        company_id=company_id,
        period_id=period.id,
        entity_type=entity_type,
        include_transactions=False,
        reg_db=reg_db,
    )
    return {"has_period": True, **summary}


def _tx_matches_module_filter(tx: models.Transaction, module: str) -> bool:
    m = (module or "").strip().lower()
    if not m or m == "all":
        return True
    mod_val = (tx.module or "").strip().lower()
    src_val = (tx.source_module or "").strip().lower()
    if m in ("asset", "asset management", "assets", "universal asset", "asset maintenance"):
        return mod_val in ("asset", "asset management", "assets", "universal asset", "asset maintenance") or src_val in ("asset", "asset_maintenance")
    if m in ("hr", "hr & payroll", "payroll", "hr_payroll"):
        return mod_val in ("hr", "hr & payroll", "payroll", "hr_payroll") or src_val in ("hr", "hr_payroll", "payroll")
    if m in ("sales", "sales & billing", "billing", "sales_billing"):
        return mod_val in ("sales", "sales & billing", "billing", "sales") or src_val in ("sales", "sales_billing")
    if m in ("purchase", "purchases"):
        return mod_val in ("purchase", "purchases") or src_val in ("purchase", "purchase_invoice")
    if m in ("vehicle", "vehicle management"):
        return mod_val in ("vehicle", "vehicle management") or src_val == "vehicle"
    if m in ("general", "general transaction"):
        return mod_val in ("general", "general transaction") or src_val == "general"
    if m in ("inter-company transfer", "intercompany_transfer", "transaction between companies", "intercompany"):
        return mod_val in ("inter-company transfer", "transaction between companies", "intercompany_transfer") or src_val == "intercompany_transfer"
    if m in ("factory machine", "machine", "factory"):
        return mod_val in ("factory machine", "machine", "factory")
    return mod_val == m or src_val == m


def get_daily_ledger_view(
    db: Session,
    company_id: int,
    *,
    period_id: Optional[int] = None,
    from_date: Optional[str] = None,
    to_date: Optional[str] = None,
    payment_account: Optional[str] = None,
    txn_type: Optional[str] = None,
    module: Optional[str] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    """
    Computes Daily Ledger rows with synthesized Opening Balance entries, exact per-account
    running balances, and Financial Period filtering without duplicating transactions.
    """
    ensure_financial_period_tables(db)
    period = None
    if period_id is not None:
        period = (
            db.query(models.FinancialPeriod)
            .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
            .first()
        )
        if not period:
            raise HTTPException(status_code=404, detail="Financial period not found.")

    eff_from = _norm_date_str(from_date)
    eff_to = _norm_date_str(to_date)
    if period is not None:
        if not eff_from or eff_from < period.start_date:
            eff_from = period.start_date
        if not eff_to or eff_to > period.end_date:
            eff_to = period.end_date

    acc_entities = _load_entities(db, company_id, "payment_account")
    if payment_account and payment_account.strip():
        target_name_low = payment_account.strip().lower()
        acc_entities = [e for e in acc_entities if (e["name"] or "").strip().lower() == target_name_low]

    opening_rows_map: Dict[int, models.PeriodOpeningBalance] = {}
    if period is not None:
        for ob in (
            db.query(models.PeriodOpeningBalance)
            .filter(
                models.PeriodOpeningBalance.company_id == company_id,
                models.PeriodOpeningBalance.period_id == period.id,
                models.PeriodOpeningBalance.entity_type == "payment_account",
            )
            .all()
        ):
            opening_rows_map[int(ob.entity_id)] = ob

    opening_entries: List[Dict[str, Any]] = []
    acc_running_map: Dict[str, Decimal] = {}
    total_opening_signed = Decimal("0.00")

    base_tx_q = db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None))
    )
    raw_company_txns = base_tx_q.all()
    seen_dl_tx_ids: Set[int] = set()
    all_company_txns: List[models.Transaction] = []
    for tx in raw_company_txns:
        tid = int(tx.id)
        if tid in seen_dl_tx_ids:
            continue
        seen_dl_tx_ids.add(tid)
        all_company_txns.append(tx)
    all_company_txns.sort(
        key=lambda t: (
            _norm_date_str(t.txn_date or t.created_at),
            str(getattr(t, "created_at", None) or ""),
            int(t.id),
        )
    )

    # Pre-aggregate pre-eff_from deltas per payment account in one linear pass (avoids O(Accounts * Txns))
    window_start_for_pre = period.start_date if period is not None else "0000-01-01"
    pre_delta_by_acc: Dict[str, Decimal] = {}
    if eff_from:
        for tx in all_company_txns:
            ds = _norm_date_str(tx.txn_date or tx.created_at)
            if window_start_for_pre <= ds < eff_from:
                acc_key = (tx.payment_account or "").strip().lower()
                amt = to_dec(tx.amount)
                delta = amt if (tx.txn_type or "").strip().lower() == "credit" else -amt
                pre_delta_by_acc[acc_key] = pre_delta_by_acc.get(acc_key, Decimal("0.00")) + delta

    for ent in acc_entities:
        acc_obj: models.Account = ent["obj"]
        acc_name = (acc_obj.name or "").strip()
        ob_row = opening_rows_map.get(int(acc_obj.id))
        if period is not None:
            if ob_row is not None:
                open_signed = signed_from_amount_direction("payment_account", to_dec(ob_row.opening_balance), ob_row.balance_direction)
                open_src = ob_row.source_type or "manual"
            elif period.is_initial:
                open_signed = to_dec(acc_obj.opening_balance)
                open_src = "account_opening"
            else:
                open_signed = Decimal("0.00")
                open_src = "unconfigured"
        else:
            open_signed = to_dec(acc_obj.opening_balance)
            open_src = "account_opening"

        pre_delta = pre_delta_by_acc.get(acc_name.lower(), Decimal("0.00")) if eff_from else Decimal("0.00")

        eff_acc_open = open_signed + pre_delta
        acc_running_map[acc_name.lower()] = eff_acc_open
        total_opening_signed += eff_acc_open

        open_mag, open_dir = amount_direction_from_signed("payment_account", eff_acc_open)
        opening_entries.append({
            "id": -int(acc_obj.id),
            "is_opening_entry": True,
            "txn_date": eff_from or (period.start_date if period else ""),
            "txn_type": "Credit" if eff_acc_open >= Decimal("0.00") else "Debit",
            "module": "Opening Balance",
            "category": f"Opening Balance ({period.name})" if period else "Opening Balance",
            "payment_account": acc_name,
            "payment_account_type": acc_obj.type or "Cash",
            "amount": to_float(open_mag),
            "signed_amount": to_float(eff_acc_open),
            "balance_direction": open_dir,
            "direction_label": direction_label("payment_account", eff_acc_open),
            "opening_source_type": open_src,
            "balance_after": to_float(eff_acc_open),
            "description": f"Opening Balance • {acc_name} ({period.name if period else 'Account Master'})",
            "remarks": ob_row.remarks if ob_row else None,
        })

    # Chronological transaction walk so running balance per account is always accurate
    filtered_txns: List[Dict[str, Any]] = []
    tot_credit = Decimal("0.00")
    tot_debit = Decimal("0.00")
    target_acc_low = payment_account.strip().lower() if (payment_account and payment_account.strip()) else None
    target_type_low = txn_type.strip().lower() if (txn_type and txn_type.strip()) else None

    for tx in all_company_txns:
        ds = _norm_date_str(tx.txn_date or tx.created_at)
        if period is not None and not _in_date_window(ds, period.start_date, period.end_date):
            continue
        if eff_from and ds < eff_from:
            continue
        if eff_to and ds > eff_to:
            continue

        acc_key = (tx.payment_account or "Cash").strip().lower()
        amt = to_dec(tx.amount)
        is_credit = (tx.txn_type or "").strip().lower() == "credit"
        delta = amt if is_credit else -amt
        if acc_key not in acc_running_map:
            acc_running_map[acc_key] = Decimal("0.00")
        before_val = acc_running_map[acc_key]
        acc_running_map[acc_key] = before_val + delta
        running_val = acc_running_map[acc_key]

        if target_acc_low and acc_key != target_acc_low:
            continue
        if target_type_low and (tx.txn_type or "").strip().lower() != target_type_low:
            continue
        if module and not _tx_matches_module_filter(tx, module):
            continue

        if is_credit:
            tot_credit += amt
        else:
            tot_debit += amt

        filtered_txns.append({
            "id": tx.id,
            "is_opening_entry": False,
            "company_id": tx.company_id,
            "txn_date": ds or tx.txn_date,
            "txn_type": tx.txn_type,
            "module": tx.module,
            "category": tx.category,
            "subcategory": tx.subcategory,
            "detail": tx.detail,
            "amount": to_float(amt),
            "payment_account": tx.payment_account,
            "related_record_id": tx.related_record_id,
            "reference": tx.reference,
            "description": tx.description,
            "remarks": getattr(tx, "remarks", None),
            "source_module": tx.source_module,
            "source_section": tx.source_section,
            "source_record_id": tx.source_record_id,
            "source_transaction_type": tx.source_transaction_type,
            "created_at": tx.created_at,
            "updated_at": tx.updated_at,
            "balance_before": to_float(before_val),
            "balance_after": to_float(running_val),
        })

    closing_signed = total_opening_signed + tot_credit - tot_debit
    open_mag_tot, open_dir_tot = amount_direction_from_signed("payment_account", total_opening_signed)
    close_mag_tot, close_dir_tot = amount_direction_from_signed("payment_account", closing_signed)

    return {
        "period": serialize_period(period) if period else None,
        "from_date": eff_from,
        "to_date": eff_to,
        "summary": {
            "opening_signed": to_float(total_opening_signed),
            "opening_balance": to_float(open_mag_tot),
            "opening_direction": open_dir_tot,
            "opening_direction_label": direction_label("payment_account", total_opening_signed),
            "total_credit": to_float(tot_credit),
            "total_debit": to_float(tot_debit),
            "closing_signed": to_float(closing_signed),
            "closing_balance": to_float(close_mag_tot),
            "closing_direction": close_dir_tot,
            "closing_direction_label": direction_label("payment_account", closing_signed),
        },
        "opening_entries": opening_entries,
        "transactions": filtered_txns,
    }


def compute_balance_before_transaction(
    db: Session,
    *,
    company_id: int,
    account_id: Optional[int] = None,
    account_name: Optional[str] = None,
    txn_date: Optional[str] = None,
    exclude_txn_id: Optional[int] = None,
    period_id: Optional[int] = None,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    """
    Computes the deterministic account balance immediately BEFORE a target transaction
    (excluding `exclude_txn_id` so the edited transaction is never counted twice).
    """
    ensure_financial_period_tables(db)

    acc_obj: Optional[models.Account] = None
    if account_id is not None:
        acc_obj = (
            db.query(models.Account)
            .filter(
                models.Account.id == account_id,
                or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)),
            )
            .first()
        )
    if acc_obj is None and (account_name or "").strip():
        clean_acc = account_name.strip().lower()
        cands = (
            db.query(models.Account)
            .filter(or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)))
            .order_by(models.Account.id.asc())
            .all()
        )
        for c in cands:
            if (c.name or "").strip().lower() == clean_acc:
                acc_obj = c
                break

    if acc_obj is None:
        return {
            "account_id": account_id,
            "account_name": account_name or "",
            "opening_balance": 0.0,
            "balance_before": 0.0,
            "current_balance": 0.0,
            "txn_date": _norm_date_str(txn_date) or None,
        }

    excl_tx: Optional[models.Transaction] = None
    if exclude_txn_id is not None:
        excl_tx = (
            db.query(models.Transaction)
            .filter(
                models.Transaction.id == exclude_txn_id,
                or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
            )
            .first()
        )

    eff_date = _norm_date_str(txn_date) or (
        _norm_date_str(excl_tx.txn_date or excl_tx.created_at) if excl_tx is not None else datetime.utcnow().strftime("%Y-%m-%d")
    )
    target_ts = str(getattr(excl_tx, "created_at", None) or "") if excl_tx is not None else ""

    period = None
    if period_id is not None:
        period = (
            db.query(models.FinancialPeriod)
            .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
            .first()
        )
    if period is None:
        period = get_active_period_for_company(db, company_id, as_of_date=eff_date)

    if period is not None:
        ob_row = (
            db.query(models.PeriodOpeningBalance)
            .filter(
                models.PeriodOpeningBalance.company_id == company_id,
                models.PeriodOpeningBalance.period_id == period.id,
                models.PeriodOpeningBalance.entity_type == "payment_account",
                models.PeriodOpeningBalance.entity_id == acc_obj.id,
            )
            .first()
        )
        if ob_row is not None:
            open_signed = signed_from_amount_direction(
                "payment_account", to_dec(ob_row.opening_balance), ob_row.balance_direction
            )
        elif period.is_initial:
            open_signed = to_dec(acc_obj.opening_balance)
        else:
            open_signed = Decimal("0.00")
        window_start = period.start_date
    else:
        open_signed = to_dec(acc_obj.opening_balance)
        window_start = "0000-01-01"

    # Gather account transactions (include Common Org sibling companies if applicable)
    tx_rows: List[Tuple[int, models.Transaction]] = []
    seen_tx_keys: Set[Tuple[int, int]] = set()
    acc_name_low = (acc_obj.name or "").strip().lower()
    ed = parse_extra_json(acc_obj.extra_data)
    common_key = str(ed.get("common_account_key") or "").strip()

    local_txns = (
        db.query(models.Transaction)
        .filter(
            or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
            func.lower(func.trim(models.Transaction.payment_account)) == acc_name_low,
        )
        .all()
    )
    local_ident = id(db.bind) if getattr(db, "bind", None) is not None else id(db)
    for tx in local_txns:
        k = (local_ident, int(tx.id))
        if k not in seen_tx_keys:
            seen_tx_keys.add(k)
            tx_rows.append((local_ident, tx))

    if is_common_org_account(acc_obj) and common_key:
        try:
            from services.common_account_service import _open_org_company_sessions
            with _open_org_company_sessions(db, company_id, reg_db=reg_db) as (_org_id, _src, cs_list):
                for comp, c_db, _is_ext in cs_list:
                    if comp.id == company_id:
                        continue
                    mirror = find_matching_common_account(c_db, comp.id, common_key=common_key)
                    m_names = {acc_obj.name}
                    if mirror and mirror.name:
                        m_names.add(mirror.name)
                    m_names_low = [n.strip().lower() for n in m_names if n and n.strip()]
                    c_txns = (
                        c_db.query(models.Transaction)
                        .filter(
                            or_(models.Transaction.company_id == comp.id, models.Transaction.company_id.is_(None)),
                            func.lower(func.trim(models.Transaction.payment_account)).in_(m_names_low),
                        )
                        .all()
                    )
                    c_ident = id(c_db.bind) if getattr(c_db, "bind", None) is not None else id(c_db)
                    for tx in c_txns:
                        k = (c_ident, int(tx.id))
                        if k not in seen_tx_keys:
                            seen_tx_keys.add(k)
                            tx_rows.append((c_ident, tx))
        except Exception:
            pass

    def _tx_sort_key(item: Tuple[int, models.Transaction]) -> Tuple[str, str, int]:
        tx = item[1]
        return (_norm_date_str(tx.txn_date or tx.created_at), str(getattr(tx, "created_at", None) or ""), int(tx.id))

    tx_rows.sort(key=_tx_sort_key)

    running = open_signed
    for _ident, tx in tx_rows:
        if exclude_txn_id is not None and int(tx.id) == int(exclude_txn_id):
            continue
        ds = _norm_date_str(tx.txn_date or tx.created_at)
        if ds < window_start:
            continue
        ts = str(getattr(tx, "created_at", None) or "")
        if exclude_txn_id is not None:
            if (ds, ts, int(tx.id)) >= (eff_date, target_ts, int(exclude_txn_id)):
                continue
        else:
            if ds > eff_date:
                continue

        amt = to_dec(tx.amount)
        is_credit = (tx.txn_type or "").strip().lower() == "credit"
        running += amt if is_credit else -amt

    return {
        "account_id": int(acc_obj.id),
        "account_name": acc_obj.name,
        "opening_balance": to_float(open_signed),
        "balance_before": to_float(running),
        "current_balance": round(float(acc_obj.current_balance or 0.0), 2),
        "txn_date": eff_date,
    }


def get_invoice_party_period_summary(
    db: Session,
    *,
    company_id: int,
    entity_type: str,
    entity_id: Optional[int],
    party_name: Optional[str] = None,
    party_gstin: Optional[str] = None,
    invoice_id: Optional[int] = None,
    linked_order_id: Optional[int] = None,
    invoice_date: Optional[str] = None,
    invoice_grand_total: float = 0.0,
    period_id: Optional[int] = None,
    reg_db: Optional[Session] = None,
) -> Optional[Dict[str, Any]]:
    """Computes opening, other period activity, current invoice, payments, and closing balance without double-counting."""
    if entity_type not in ("client", "vendor"):
        return None
    ensure_financial_period_tables(db)
    period = None
    if period_id is not None:
        period = (
            db.query(models.FinancialPeriod)
            .filter(models.FinancialPeriod.id == period_id, models.FinancialPeriod.company_id == company_id)
            .first()
        )
    else:
        period = get_active_period_for_company(db, company_id, as_of_date=invoice_date)
    if not period:
        return None

    resolved_entity_id: Optional[int] = None
    if entity_type == "vendor":
        resolved_entity_id = int(entity_id) if entity_id is not None else None
    else:
        # Resolve canonical models.Client.id cleanly (never confuse GstCustomer.id with Client.id)
        if linked_order_id is not None:
            so = db.query(models.Invoice).filter(models.Invoice.id == linked_order_id).first()
            if so and so.client_id is not None:
                resolved_entity_id = int(so.client_id)
        if resolved_entity_id is None:
            all_clients = _load_entities(db, company_id, "client")
            clean_gst = (party_gstin or "").strip().lower()
            clean_name = (party_name or "").strip().lower()
            if clean_gst:
                for c in all_clients:
                    if str(c.get("meta") or "").strip().lower() == clean_gst:
                        resolved_entity_id = int(c["id"])
                        break
            if resolved_entity_id is None and clean_name:
                for c in all_clients:
                    if str(c.get("name") or "").strip().lower() == clean_name:
                        resolved_entity_id = int(c["id"])
                        break
            if resolved_entity_id is None and entity_id is not None:
                for c in all_clients:
                    if int(c["id"]) == int(entity_id):
                        resolved_entity_id = int(c["id"])
                        break

    if resolved_entity_id is None:
        return None

    entities = _load_entities(db, company_id, entity_type, entity_id=resolved_entity_id)
    if not entities:
        return None
    ent = entities[0]

    ob_row = (
        db.query(models.PeriodOpeningBalance)
        .filter(
            models.PeriodOpeningBalance.company_id == company_id,
            models.PeriodOpeningBalance.period_id == period.id,
            models.PeriodOpeningBalance.entity_type == entity_type,
            models.PeriodOpeningBalance.entity_id == resolved_entity_id,
        )
        .first()
    )

    st = compute_entity_period_statement(
        db,
        company_id=company_id,
        period=period,
        entity_type=entity_type,
        entity=ent,
        opening_row=ob_row,
        reg_db=reg_db,
    )

    target_inv_mod = "PURCHASE_INVOICE" if entity_type == "vendor" else "GST_INVOICE"
    target_legacy_settle_mod = "PURCHASE_INVOICE_PAYMENT" if entity_type == "vendor" else "GST_INVOICE_SETTLEMENT"
    target_ip_type = "purchase_invoice" if entity_type == "vendor" else "gst_invoice"

    linked_ip_ids: Set[int] = set()
    if invoice_id is not None and has_table_cached(db, "invoice_payments"):
        ip_q = db.query(models.InvoicePayment.id).filter(
            or_(models.InvoicePayment.company_id == company_id, models.InvoicePayment.company_id.is_(None)),
            models.InvoicePayment.invoice_type == target_ip_type,
            models.InvoicePayment.invoice_id == invoice_id,
        )
        linked_ip_ids = {int(r[0]) for r in ip_q.all()}

    this_inv_increase = Decimal("0.00")
    this_inv_decrease = Decimal("0.00")
    if invoice_id is not None:
        for mv in st.get("transactions") or []:
            mod = str(mv.get("source_module") or "")
            sid = int(mv.get("source_id") or 0)
            if mod == target_inv_mod and sid == int(invoice_id):
                this_inv_increase += to_dec(mv.get("increase"))
            elif mod == target_legacy_settle_mod and sid == int(invoice_id):
                this_inv_decrease += to_dec(mv.get("decrease"))
            elif mod == "INVOICE_PAYMENT" and sid in linked_ip_ids:
                this_inv_decrease += to_dec(mv.get("decrease"))

    open_signed = to_dec(st["opening_signed"])
    tot_inc = to_dec(st["total_increases"])
    tot_dec = to_dec(st["total_decreases"])
    other_inc = max(Decimal("0.00"), tot_inc - this_inv_increase)
    other_dec = max(Decimal("0.00"), tot_dec - this_inv_decrease)
    prev_bal_signed = open_signed + other_inc - other_dec

    cur_inv_dec = this_inv_increase if this_inv_increase > Decimal("0.00") else to_dec(invoice_grand_total)
    closing_signed = to_dec(st["closing_signed"])
    if invoice_id is not None and this_inv_increase == Decimal("0.00") and cur_inv_dec > Decimal("0.00"):
        closing_signed = prev_bal_signed + cur_inv_dec - this_inv_decrease

    prev_mag, prev_dir = amount_direction_from_signed(entity_type, prev_bal_signed)
    close_mag, close_dir = amount_direction_from_signed(entity_type, closing_signed)

    return {
        "period_id": period.id,
        "period_name": period.name,
        "entity_type": entity_type,
        "entity_id": resolved_entity_id,
        "entity_name": ent["name"],
        "opening_balance": st["opening_balance"],
        "opening_direction": st["opening_direction"],
        "opening_direction_label": st["opening_direction_label"],
        "opening_signed": st["opening_signed"],
        "opening_settled": st.get("opening_settled", 0.0),
        "opening_remaining": st.get("opening_remaining", 0.0),
        "other_invoices_total": to_float(other_inc),
        "other_payments_total": to_float(other_dec),
        "previous_balance": to_float(prev_mag),
        "previous_direction": prev_dir,
        "previous_direction_label": direction_label(entity_type, prev_bal_signed),
        "previous_balance_signed": to_float(prev_bal_signed),
        "current_invoice_total": to_float(cur_inv_dec),
        "current_invoice_payments": to_float(this_inv_decrease),
        "total_payments_adjustments": to_float(other_dec + this_inv_decrease),
        "closing_balance": to_float(close_mag),
        "closing_direction": close_dir,
        "closing_direction_label": direction_label(entity_type, closing_signed),
        "closing_signed": to_float(closing_signed),
    }
