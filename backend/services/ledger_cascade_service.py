"""
Shared bidirectional synchronization service between Daily Ledger (`transactions`)
and originating business modules (HR Payroll, Employee Account Ledger / Advances,
Purchases, Purchase Invoices, Sales, GST Invoices, Asset & Vehicle Maintenance).
"""

from datetime import datetime
import json
from typing import Any, Iterable, Optional
from fastapi import HTTPException, status
from sqlalchemy import and_, inspect, or_
from sqlalchemy.orm import Session

import models
from services.governance_guard import GovernanceAuditHook, VerificationLockGuard


def _parse_date_str(raw: Any) -> str:
    s = str(raw or "").strip()
    if not s:
        return datetime.utcnow().strftime("%Y-%m-%d")
    return s.split("T")[0].split(" ")[0][:10]


def _parse_dt(raw: Any) -> datetime:
    s = _parse_date_str(raw)
    try:
        return datetime.strptime(s, "%Y-%m-%d")
    except Exception:
        return datetime.utcnow()


def _resolve_account_row(
    db: Session,
    company_id: Optional[int],
    account_name: Optional[str] = None,
    account_id: Optional[int] = None,
) -> Optional[models.Account]:
    acc = None
    if account_id is not None:
        acc = db.query(models.Account).filter(
            models.Account.id == account_id,
            or_(models.Account.company_id == company_id, models.Account.company_id.is_(None))
            if company_id is not None else True,
        ).first()
    if acc is None and (account_name or "").strip():
        q = db.query(models.Account).filter(models.Account.name == account_name.strip())
        if company_id is not None:
            q = q.filter(or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)))
        acc = q.order_by(models.Account.company_id.desc()).first()
    return acc


def recalculate_account_balance(
    db: Session,
    company_id: Optional[int],
    account_name: Optional[str] = None,
    account_id: Optional[int] = None,
    reg_db: Optional[Session] = None,
) -> None:
    """Recalculates Account.current_balance (and syncs across organization if Common Org Account)."""
    from services.common_account_service import recalculate_account_balance_common_aware

    recalculate_account_balance_common_aware(
        db,
        company_id,
        account_name=account_name,
        account_id=account_id,
        reg_db=reg_db,
    )


def delete_linked_ledger_transactions(
    db: Session,
    company_id: Optional[int],
    *,
    source_modules: Iterable[str] = (),
    record_ids: Iterable[int] = (),
    module_names: Iterable[str] = (),
    source_txn_types: Iterable[str] = (),
    exclude_txn_ids: Iterable[int] = (),
) -> list[int]:
    """Deletes Daily Ledger transactions matching a module record and recalculates affected account balances."""
    ids = [int(x) for x in record_ids if x is not None]
    if not ids:
        return []

    src_mods = [s for s in source_modules if s]
    mod_names = [m for m in module_names if m]
    txn_types = [t for t in source_txn_types if t]
    excl_ids = {int(x) for x in exclude_txn_ids if x is not None}

    match_clauses = []
    if src_mods:
        c = and_(
            models.Transaction.source_module.in_(src_mods),
            models.Transaction.source_record_id.in_(ids),
        )
        if txn_types:
            c = and_(c, models.Transaction.source_transaction_type.in_(txn_types))
        match_clauses.append(c)
    if mod_names:
        legacy_filter = or_(
            models.Transaction.source_module.is_(None),
            models.Transaction.source_module == "",
            models.Transaction.source_module.in_(src_mods) if src_mods else False,
        )
        match_clauses.append(
            and_(
                models.Transaction.module.in_(mod_names),
                models.Transaction.related_record_id.in_(ids),
                legacy_filter,
            )
        )
    if not match_clauses:
        return []

    q = db.query(models.Transaction).filter(or_(*match_clauses))
    if company_id is not None:
        q = q.filter(or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)))
    if excl_ids:
        q = q.filter(~models.Transaction.id.in_(excl_ids))

    rows = q.all()
    if not rows:
        return []

    affected_accounts = {
        (r.payment_account or "").strip()
        for r in rows
        if (r.payment_account or "").strip()
    }
    deleted_ids = [r.id for r in rows]
    for r in rows:
        db.delete(r)
    db.flush()

    for acc_name in affected_accounts:
        recalculate_account_balance(db, company_id, acc_name)
    return deleted_ids


def delete_hr_payroll_and_sync_ledger(
    db: Session,
    company_id: int,
    payrolls: list[models.Payroll],
    current_user: Optional[Any] = None,
    *,
    exclude_txn_ids: Iterable[int] = (),
    commit: bool = True,
) -> list[int]:
    """
    Safely deletes Payroll row(s), reopens linked Attendance, removes payroll settlement &
    generated WageRecords while preserving standalone Advance / Job Work rows, and deletes
    all linked Daily Ledger transactions + recalculates payment account balances.
    """
    pids = [p.id for p in payrolls if p is not None and p.id is not None]
    if not pids:
        return []

    for pid in pids:
        VerificationLockGuard.check_mutation_allowed(
            db=db,
            current_user=current_user,
            entity_type="payrolls",
            entity_id=pid,
        )

    # 1. Reopen linked attendance records
    db.query(models.Attendance).filter(
        or_(models.Attendance.company_id == company_id, models.Attendance.company_id.is_(None)),
        models.Attendance.payroll_id.in_(pids),
    ).update({"is_closed": 0, "payroll_id": None}, synchronize_session=False)

    # 2. Preserve Job Work & standalone Advance records by unlinking; delete generated & settlement rows
    #    (while deleting any Excess Salary -> Employee Advance created specifically by the deleted payroll).
    excess_adv_ids: set[int] = set()
    for p in payrolls:
        if p.id is not None:
            raw_bd = getattr(p, "calculation_breakdown", None)
            if raw_bd:
                try:
                    bd_obj = json.loads(raw_bd) if isinstance(raw_bd, str) else raw_bd
                    if isinstance(bd_obj, dict) and bd_obj.get("excess_advance_wage_id") is not None:
                        excess_adv_ids.add(int(bd_obj["excess_advance_wage_id"]))
                except Exception:
                    pass
    excess_adv_txns = db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
        models.Transaction.source_module == "HR_PAYROLL",
        models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
        models.Transaction.related_record_id.in_(pids),
    ).all()
    excess_adv_accounts: set[str] = set()
    for etx in excess_adv_txns:
        off_s = (getattr(etx, "offline_id", None) or "").strip()
        if "_EXCESS_ADV" in off_s:
            if etx.source_record_id is not None:
                excess_adv_ids.add(int(etx.source_record_id))
            if (etx.payment_account or "").strip():
                excess_adv_accounts.add(etx.payment_account.strip())
            if etx.id not in exclude_txn_ids:
                db.delete(etx)

    linked_wages = db.query(models.WageRecord).filter(
        or_(models.WageRecord.company_id == company_id, models.WageRecord.company_id.is_(None)),
        models.WageRecord.payroll_id.in_(pids),
    ).all()
    for w in linked_wages:
        desc = (w.description or "").strip()
        if desc == "Advance" and w.id in excess_adv_ids:
            db.delete(w)
        elif desc.startswith("Job Work:") or desc == "Advance":
            w.payroll_id = 0
        else:
            db.delete(w)

    # 3. Remove linked Daily Ledger payroll transactions and recalculate account balances
    delete_linked_ledger_transactions(
        db,
        company_id,
        source_modules=("HR_PAYROLL",),
        record_ids=pids,
        module_names=("HR", "Payroll", "HR & Payroll"),
        source_txn_types=("CREATE_PAYROLL", "PAYROLL_PAYMENT"),
        exclude_txn_ids=exclude_txn_ids,
    )
    for acc_nm in excess_adv_accounts:
        recalculate_account_balance(db, company_id, acc_nm)

    # 3.5 Restore any older payroll rows whose unpaid/overpaid balance had been carried forward into the deleted payroll(s)
    restorable_source_ids: dict[int, dict[str, Any]] = {}
    for p in payrolls:
        raw_bd = getattr(p, "calculation_breakdown", None)
        if not raw_bd:
            continue
        try:
            bd_obj = json.loads(raw_bd) if isinstance(raw_bd, str) else raw_bd
            if isinstance(bd_obj, dict):
                for item in (bd_obj.get("carried_from_payrolls") or []):
                    if isinstance(item, dict) and item.get("id") is not None:
                        sid = int(item["id"])
                        if sid not in pids:
                            restorable_source_ids[sid] = item
        except Exception:
            pass

    if restorable_source_ids:
        src_rows = db.query(models.Payroll).filter(
            or_(models.Payroll.company_id == company_id, models.Payroll.company_id.is_(None)),
            models.Payroll.id.in_(list(restorable_source_ids.keys())),
        ).all()
        for sr in src_rows:
            if (sr.status or "").strip() == "Carried Forward":
                meta = restorable_source_ids.get(sr.id, {})
                orig_bal = round(float(meta.get("balance") or 0.0), 2)
                orig_status = (meta.get("status") or "").strip()
                try:
                    s_bd = json.loads(sr.calculation_breakdown) if isinstance(sr.calculation_breakdown, str) else (sr.calculation_breakdown or {})
                    if isinstance(s_bd, dict):
                        if s_bd.get("carried_original_balance") is not None:
                            orig_bal = round(float(s_bd.get("carried_original_balance") or 0.0), 2)
                        elif abs(orig_bal) <= 0.01:
                            orig_bal = round(float(sr.net_salary or 0.0) - float(sr.paid_amount or 0.0), 2)
                        if s_bd.get("carried_original_status") and str(s_bd.get("carried_original_status")).strip() != "Carried Forward":
                            orig_status = str(s_bd.get("carried_original_status")).strip()
                        s_bd.pop("carried_to_payroll_id", None)
                        s_bd.pop("carried_original_balance", None)
                        s_bd.pop("carried_original_status", None)
                        sr.calculation_breakdown = json.dumps(s_bd)
                except Exception:
                    pass
                if not orig_status or orig_status == "Carried Forward":
                    orig_status = "Overpaid" if orig_bal < -0.01 else ("Partial" if float(sr.paid_amount or 0.0) > 0 else "Unpaid")
                sr.balance = orig_bal
                sr.status = orig_status

    # 4. Audit and remove payroll rows
    for p in payrolls:
        if current_user is not None:
            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="PAYROLL_DELETED",
                entity_type="payrolls",
                entity_id=p.id,
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                before_state={
                    "employee_id": p.employee_id,
                    "from_date": p.from_date,
                    "to_date": p.to_date,
                    "net_salary": p.net_salary,
                },
            )
        db.delete(p)

    if commit:
        db.commit()
    else:
        db.flush()
    return pids


def upsert_linked_ledger_transaction(
    db: Session,
    company_id: int,
    *,
    source_module: str,
    source_record_id: int,
    module: str,
    related_record_id: Optional[int] = None,
    source_section: Optional[str] = None,
    source_txn_type: Optional[str] = None,
    txn_type: str = "Debit",
    txn_date: Any = None,
    category: str = "",
    subcategory: Optional[str] = None,
    amount: float = 0.0,
    payment_account: Optional[str] = None,
    reference: Optional[str] = None,
    description: str = "",
    detail: Optional[str] = None,
    offline_id: Optional[str] = None,
    remarks: Optional[str] = None,
) -> Optional[models.Transaction]:
    """Creates, updates, or removes the Daily Ledger transaction linked to an originating module record."""
    rel_id = related_record_id if related_record_id is not None else source_record_id
    if source_module == "SALES" and source_txn_type in ("SALE_RECEIPT", "SALES_ORDER_PAYMENT"):
        sales_txn_types = ("SALE_RECEIPT", "SALES_ORDER_PAYMENT")
        match_clauses = [
            and_(
                models.Transaction.source_module == "SALES",
                models.Transaction.source_record_id == source_record_id,
                or_(
                    models.Transaction.source_transaction_type.in_(sales_txn_types),
                    models.Transaction.source_transaction_type.is_(None),
                ),
            ),
            and_(
                models.Transaction.module == module,
                models.Transaction.related_record_id == rel_id,
                or_(
                    models.Transaction.source_transaction_type.is_(None),
                    models.Transaction.source_transaction_type.in_(sales_txn_types),
                ),
            ),
        ]
    elif source_txn_type:
        match_clauses = [
            and_(
                models.Transaction.source_module == source_module,
                models.Transaction.source_record_id == source_record_id,
                models.Transaction.source_transaction_type == source_txn_type,
            ),
            and_(
                models.Transaction.module == module,
                models.Transaction.related_record_id == rel_id,
                or_(
                    models.Transaction.source_transaction_type.is_(None),
                    models.Transaction.source_transaction_type == source_txn_type,
                ),
            ),
        ]
    else:
        match_clauses = [
            and_(
                models.Transaction.source_module == source_module,
                models.Transaction.source_record_id == source_record_id,
            ),
            and_(
                models.Transaction.module == module,
                models.Transaction.related_record_id == rel_id,
            ),
        ]
    if offline_id:
        match_clauses.insert(0, models.Transaction.offline_id == offline_id)

    existing = (
        db.query(models.Transaction)
        .filter(
            or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
            or_(*match_clauses),
        )
        .order_by(models.Transaction.id.asc())
        .first()
    )

    clean_amt = round(float(amount or 0.0), 2)
    clean_acc = (payment_account or "").strip()
    old_acc = (existing.payment_account or "").strip() if existing else ""

    if clean_amt <= 0 or not clean_acc:
        if existing is not None:
            db.delete(existing)
            db.flush()
            if old_acc:
                recalculate_account_balance(db, company_id, old_acc)
        return None

    date_str = _parse_date_str(txn_date)
    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    if existing is not None:
        existing.txn_date = date_str
        existing.txn_type = txn_type
        existing.module = module
        if category:
            existing.category = category
        if subcategory is not None:
            existing.subcategory = subcategory
        if detail is not None:
            existing.detail = detail
        existing.amount = clean_amt
        existing.payment_account = clean_acc
        existing.related_record_id = rel_id
        if reference is not None:
            existing.reference = reference
        if description:
            existing.description = description
        if remarks is not None:
            existing.remarks = remarks.strip() or None
        existing.source_module = source_module
        if source_section is not None:
            existing.source_section = source_section
        existing.source_record_id = source_record_id
        if source_txn_type is not None:
            existing.source_transaction_type = source_txn_type
        existing.updated_at = now_str
        db.flush()
        target_tx = existing
    else:
        target_tx = models.Transaction(
            company_id=company_id,
            offline_id=offline_id or f"{source_module}_{source_record_id}_{source_txn_type or 'TXN'}",
            txn_date=date_str,
            txn_type=txn_type,
            module=module,
            category=category,
            subcategory=subcategory,
            detail=detail,
            amount=clean_amt,
            payment_account=clean_acc,
            related_record_id=rel_id,
            reference=reference,
            description=description,
            remarks=(remarks.strip() or None) if isinstance(remarks, str) else None,
            source_module=source_module,
            source_section=source_section,
            source_record_id=source_record_id,
            source_transaction_type=source_txn_type,
            created_at=now_str,
            updated_at=now_str,
        )
        db.add(target_tx)
        db.flush()

    if old_acc and old_acc != clean_acc:
        recalculate_account_balance(db, company_id, old_acc)
    recalculate_account_balance(db, company_id, clean_acc)
    return target_tx


def _sync_purchase_payment_from_remaining_txns(
    db: Session,
    company_id: int,
    purchase_id: int,
    exclude_txn_id: Optional[int],
) -> None:
    pur = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == purchase_id).first()
    if not pur:
        return

    # Aggregate remaining payments across Purchase Invoices (if any) and direct PURCHASE txns
    inv_paid = 0.0
    if inspect(db.bind).has_table("purchase_invoices"):
        invs = db.query(models.PurchaseInvoice).filter(
            or_(models.PurchaseInvoice.company_id == company_id, models.PurchaseInvoice.company_id.is_(None)),
            models.PurchaseInvoice.purchase_id == purchase_id,
        ).all()
        inv_paid = sum(float(i.paid_amount or 0.0) for i in invs if (i.status or "").lower() != "cancelled")

    q_direct = db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
        or_(models.Transaction.source_module.is_(None), models.Transaction.source_module != "PURCHASE_INVOICE"),
        or_(
            and_(models.Transaction.source_module.in_(("PURCHASE", "RAW_MATERIAL_PURCHASE")), models.Transaction.source_record_id == purchase_id),
            and_(models.Transaction.module == "Purchase", models.Transaction.related_record_id == purchase_id),
        ),
    )
    if exclude_txn_id is not None:
        q_direct = q_direct.filter(models.Transaction.id != exclude_txn_id)
    direct_txns = q_direct.all()
    direct_paid = sum(float(t.amount or 0.0) for t in direct_txns)

    total_paid = round(max(inv_paid, 0.0) + direct_paid, 2)
    net_cost = max(0.0, float(pur.cost or 0.0) - float(pur.discount or 0.0))
    pur.paid_amount = total_paid
    if total_paid >= net_cost - 0.01 and net_cost > 0:
        pur.payment_status = "Paid"
    elif total_paid > 0:
        pur.payment_status = "Partial"
    else:
        pur.payment_status = "Unpaid"
    if direct_txns:
        pur.payment_account = direct_txns[-1].payment_account or pur.payment_account
        pur.payment_date = _parse_date_str(direct_txns[-1].txn_date)


def _sync_asset_maintenance_totals(db: Session, maint_id: int) -> None:
    from models_assets import AssetMaintenancePayment, AssetMaintenanceRecord

    maint = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.id == maint_id).first()
    if not maint:
        return
    payments = db.query(AssetMaintenancePayment).filter(
        AssetMaintenancePayment.maintenance_id == maint_id
    ).all()
    total_paid = round(sum(float(p.amount or 0.0) for p in payments), 2)
    total_cost = round(float(maint.total_cost or 0.0), 2)
    maint.total_paid = total_paid
    maint.total_outstanding = round(max(0.0, total_cost - total_paid), 2)
    if total_paid <= 0:
        maint.payment_status = "UNPAID"
    elif total_paid >= total_cost - 0.01:
        maint.payment_status = "FULLY PAID"
    else:
        maint.payment_status = "PARTIALLY PAID"


def validate_and_unlink_advance_from_payroll(
    db: Session,
    current_user: Optional[Any],
    adv_row: models.WageRecord,
) -> Optional[models.Payroll]:
    """
    Validates whether an Advance WageRecord linked to a Payroll may be deleted:
    - Always enforces VerificationLockGuard if the linked Payroll is verified/locked.
    - Blocks deletion if the Payroll already finalized/settled Advance Deduction or is Paid/Carried Forward.
    - Allows deletion when Payroll is only created (Unpaid/Partial with advance_deduction == 0)
      and adjusts Payroll.advance_received consistently.
    """
    pid = int(adv_row.payroll_id or 0) if getattr(adv_row, "payroll_id", None) else 0
    if pid <= 0:
        return None
    existing_p = db.query(models.Payroll).filter(models.Payroll.id == pid).first()
    if not existing_p:
        return None

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="payrolls",
        entity_id=existing_p.id,
    )

    p_status = (existing_p.status or "").strip()
    settled_ded = float(getattr(existing_p, "advance_deduction", 0.0) or 0.0)
    if p_status in ("Paid", "Carried Forward") or settled_ded > 0.01:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                f"Cannot delete this Advance because Payroll #{existing_p.id} "
                f"({existing_p.from_date} to {existing_p.to_date}) is {p_status}"
                f"{f' with Advance Deduction of ₹{settled_ded:.2f} settled' if settled_ded > 0.01 else ''}. "
                f"Delete the Payroll settlement first."
            ),
        )

    adv_amt = float(getattr(adv_row, "amount", 0.0) or 0.0)
    existing_p.advance_received = round(max(0.0, float(existing_p.advance_received or 0.0) - adv_amt), 2)
    return existing_p


def cascade_delete_from_transaction(
    db: Session,
    txn: models.Transaction,
    company_id: Optional[int],
    current_user: Optional[Any] = None,
) -> dict[str, Any]:
    """
    Reverses/deletes the originating module record(s) when a transaction is deleted from Daily Ledger.
    Does NOT delete `txn` itself (caller deletes `txn` and recalculates `txn.payment_account`).
    """
    eff_cid = txn.company_id or company_id or 1
    src_mod = (txn.source_module or "").upper().strip()
    mod = (txn.module or "").upper().strip()
    src_type = (txn.source_transaction_type or "").upper().strip()
    cat = (txn.category or "").upper().strip()
    target_id = txn.source_record_id if txn.source_record_id is not None else txn.related_record_id

    result: dict[str, Any] = {"cascaded_module": None, "affected_record_id": target_id}

    # 1. HR & Payroll / Employee Account Ledger
    if (
        src_mod in ("HR_PAYROLL", "HR", "PAYROLL")
        or mod in ("HR", "PAYROLL", "HR & PAYROLL")
        or src_type in ("CREATE_PAYROLL", "PAYROLL_PAYMENT", "EMPLOYEE_ADVANCE")
    ):
        is_advance = (src_type == "EMPLOYEE_ADVANCE") or (cat == "ADVANCE")
        if is_advance and target_id:
            adv_row = db.query(models.WageRecord).filter(
                models.WageRecord.id == target_id,
                or_(models.WageRecord.company_id == eff_cid, models.WageRecord.company_id.is_(None)),
            ).first()
            if adv_row:
                remaining_adv_txns = db.query(models.Transaction).filter(
                    or_(models.Transaction.company_id == eff_cid, models.Transaction.company_id.is_(None)),
                    models.Transaction.id != txn.id,
                    models.Transaction.source_module == "HR_PAYROLL",
                    models.Transaction.source_record_id == target_id,
                    models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
                ).all()
                if remaining_adv_txns:
                    if adv_row.payroll_id and int(adv_row.payroll_id) > 0:
                        existing_p = db.query(models.Payroll).filter(models.Payroll.id == int(adv_row.payroll_id)).first()
                        if existing_p:
                            raise HTTPException(
                                status_code=status.HTTP_409_CONFLICT,
                                detail=f"Cannot modify split Advance settled inside Payroll #{existing_p.id}.",
                            )
                    adv_row.amount = round(sum(float(t.amount or 0.0) for t in remaining_adv_txns), 2)
                else:
                    validate_and_unlink_advance_from_payroll(db, current_user, adv_row)
                    db.delete(adv_row)
                result["cascaded_module"] = "HR_ADVANCE"
            return result

        if target_id:
            payroll = db.query(models.Payroll).filter(
                models.Payroll.id == target_id,
                or_(models.Payroll.company_id == eff_cid, models.Payroll.company_id.is_(None)),
            ).first()
            if payroll:
                remaining_pay_txns = db.query(models.Transaction).filter(
                    or_(models.Transaction.company_id == eff_cid, models.Transaction.company_id.is_(None)),
                    models.Transaction.id != txn.id,
                    models.Transaction.source_module == "HR_PAYROLL",
                    models.Transaction.source_record_id == target_id,
                    models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
                ).all()
                if remaining_pay_txns and src_type == "PAYROLL_PAYMENT":
                    VerificationLockGuard.check_mutation_allowed(
                        db=db,
                        current_user=current_user,
                        entity_type="payrolls",
                        entity_id=payroll.id,
                    )
                    new_total_paid = round(sum(float(t.amount or 0.0) for t in remaining_pay_txns), 2)
                    adv_ded = float(payroll.advance_deduction or 0.0)
                    net_sal = float(payroll.net_salary or 0.0)
                    bal = round(net_sal - new_total_paid, 2)
                    payroll.paid_amount = new_total_paid
                    payroll.balance = bal
                    payroll.payment_account = ", ".join(
                        dict.fromkeys((t.payment_account or "").strip() for t in remaining_pay_txns if (t.payment_account or "").strip())
                    ) or None
                    if bal < -0.5:
                        payroll.status = "Overpaid"
                    elif abs(bal) < 0.5 and (new_total_paid > 0 or adv_ded > 0 or net_sal <= 0.5):
                        payroll.status = "Paid"
                    elif bal >= 0.5 and (new_total_paid > 0 or adv_ded > 0):
                        payroll.status = "Partial"
                    else:
                        payroll.status = "Unpaid"
                    pay_wr = db.query(models.WageRecord).filter(
                        models.WageRecord.company_id == (payroll.company_id or eff_cid),
                        models.WageRecord.payroll_id == payroll.id,
                        models.WageRecord.description == "Payment",
                    ).first()
                    if pay_wr:
                        pay_wr.amount = new_total_paid
                    VerificationLockGuard.apply_post_mutation_transition("payrolls", payroll.id)
                    result["cascaded_module"] = "HR_PAYROLL"
                    return result

                delete_hr_payroll_and_sync_ledger(
                    db,
                    eff_cid,
                    [payroll],
                    current_user,
                    exclude_txn_ids=[txn.id],
                    commit=False,
                )
                result["cascaded_module"] = "HR_PAYROLL"
                return result
        return result

    # 2. Purchase Invoices
    if src_mod == "PURCHASE_INVOICE" and target_id and inspect(db.bind).has_table("purchase_invoices"):
        inv = db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == target_id).first()
        if inv:
            remaining = db.query(models.Transaction).filter(
                models.Transaction.id != txn.id,
                models.Transaction.source_module == "PURCHASE_INVOICE",
                models.Transaction.source_record_id == inv.id,
            ).all()
            rem_paid = round(sum(float(t.amount or 0.0) for t in remaining), 2)
            inv.paid_amount = rem_paid
            net_total = max(0.0, float(inv.grand_total or 0.0) - float(inv.discount or 0.0))
            inv.balance_amount = round(max(0.0, net_total - rem_paid), 2)
            if rem_paid >= net_total - 0.01 and net_total > 0:
                inv.status = "Paid"
            elif rem_paid > 0:
                inv.status = "Partially Paid"
            else:
                inv.status = "Unpaid"
            db.flush()
            if inv.purchase_id:
                _sync_purchase_payment_from_remaining_txns(db, eff_cid, inv.purchase_id, txn.id)
            result["cascaded_module"] = "PURCHASE_INVOICE"
        return result

    # 3. Raw Material Purchases
    if (src_mod in ("PURCHASE", "RAW_MATERIAL_PURCHASE") or mod == "PURCHASE") and target_id:
        _sync_purchase_payment_from_remaining_txns(db, eff_cid, target_id, txn.id)
        result["cascaded_module"] = "PURCHASE"
        return result

    # 4. GST Sales Invoices
    if src_mod == "GST_INVOICE" and target_id and inspect(db.bind).has_table("gst_invoices"):
        ginv = db.query(models.GstInvoice).filter(models.GstInvoice.id == target_id).first()
        if ginv:
            remaining = db.query(models.Transaction).filter(
                models.Transaction.id != txn.id,
                models.Transaction.source_module == "GST_INVOICE",
                models.Transaction.source_record_id == ginv.id,
            ).all()
            rem_paid = round(sum(float(t.amount or 0.0) for t in remaining), 2)
            ginv.paid_amount = rem_paid
            net_total = max(0.0, float(ginv.grand_total or 0.0) - float(ginv.discount or 0.0))
            ginv.balance_amount = round(max(0.0, net_total - rem_paid), 2)
            if rem_paid >= net_total - 0.01 and net_total > 0:
                ginv.status = "Paid"
            elif rem_paid > 0:
                ginv.status = "Partially Paid"
            else:
                ginv.status = "Unpaid"
            if ginv.sale_id:
                sale_inv = db.query(models.Invoice).filter(models.Invoice.id == ginv.sale_id).first()
                if sale_inv:
                    sale_inv.paid_amount = rem_paid
                    sale_inv.payment_status = "Paid" if rem_paid >= net_total - 0.01 and net_total > 0 else ("Partial" if rem_paid > 0 else "Unpaid")
            result["cascaded_module"] = "GST_INVOICE"
        return result

    # 5. Sales Invoices / Orders
    if (src_mod == "SALES" or mod == "SALES") and target_id:
        sale_inv = db.query(models.Invoice).filter(models.Invoice.id == target_id).first()
        if sale_inv:
            from services.invoice_payment_service import EXCLUDED_STATUSES, _sync_sale_order_from_gst_invoices

            linked_gst = [
                gi
                for gi in db.query(models.GstInvoice)
                .filter(models.GstInvoice.sale_id == sale_inv.id)
                .all()
                if str(gi.status or "").strip().lower() not in EXCLUDED_STATUSES
            ]
            if linked_gst:
                _sync_sale_order_from_gst_invoices(db, sale_inv.id, sale_inv.company_id or txn.company_id)
            else:
                remaining = db.query(models.Transaction).filter(
                    models.Transaction.id != txn.id,
                    or_(
                        and_(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == sale_inv.id),
                        and_(models.Transaction.module == "Sales", models.Transaction.related_record_id == sale_inv.id),
                    ),
                ).all()
                rem_paid = round(sum(float(t.amount or 0.0) for t in remaining), 2)
                sale_inv.paid_amount = rem_paid
                net_total = max(0.0, float(sale_inv.total_amount or 0.0) - float(sale_inv.discount or 0.0))
                if rem_paid > net_total + 0.01 and net_total > 0:
                    sale_inv.payment_status = "Overpaid"
                elif rem_paid >= net_total - 0.01 and net_total > 0:
                    sale_inv.payment_status = "Paid"
                elif rem_paid > 0:
                    sale_inv.payment_status = "Partial"
                else:
                    sale_inv.payment_status = "Unpaid"
            result["cascaded_module"] = "SALES"
        return result

    # 6. Asset & Vehicle Maintenance Vouchers
    if (
        src_mod in ("ASSET_MAINTENANCE", "VEHICLE_MANAGEMENT", "FACTORY_MANAGEMENT")
        or mod in ("ASSET", "ASSETS", "ASSET MAINTENANCE", "VEHICLE")
    ) and inspect(db.bind).has_table("asset_maintenance_payments"):
        from models_assets import AssetMaintenancePayment

        voucher = db.query(AssetMaintenancePayment).filter(
            AssetMaintenancePayment.financial_transaction_id == txn.id
        ).first()
        if not voucher and txn.source_record_id and src_mod == "ASSET_MAINTENANCE":
            voucher = db.query(AssetMaintenancePayment).filter(
                AssetMaintenancePayment.id == txn.source_record_id
            ).first()
        if voucher:
            maint_id = voucher.maintenance_id
            db.delete(voucher)
            db.flush()
            _sync_asset_maintenance_totals(db, maint_id)
            result["cascaded_module"] = "ASSET_MAINTENANCE"
        elif target_id and inspect(db.bind).has_table("asset_maintenance_records"):
            _sync_asset_maintenance_totals(db, target_id)
            result["cascaded_module"] = "ASSET_MAINTENANCE"
        return result

    return result


def cascade_update_from_transaction(
    db: Session,
    txn: models.Transaction,
    company_id: Optional[int],
    current_user: Optional[Any] = None,
) -> dict[str, Any]:
    """
    Propagates edits/modifications made in Daily Ledger (`transactions`) back to the
    originating module (HR Payroll, Employee Account Ledger / Advance, Purchases,
    Purchase Invoices, Sales, GST Invoices, Asset & Vehicle Maintenance).
    Caller commits the transaction and recalculates affected Payment Account balances.
    """
    eff_cid = txn.company_id or company_id or 1
    src_mod = (txn.source_module or "").upper().strip()
    mod = (txn.module or "").upper().strip()
    src_type = (txn.source_transaction_type or "").upper().strip()
    cat = (txn.category or "").upper().strip()
    target_id = txn.source_record_id if txn.source_record_id is not None else txn.related_record_id
    new_amt = round(float(txn.amount or 0.0), 2)
    date_str = _parse_date_str(txn.txn_date)
    pay_dt = _parse_dt(txn.txn_date)
    new_acc_name = (txn.payment_account or "").strip()

    result: dict[str, Any] = {"cascaded_module": None, "affected_record_id": target_id}

    # 1. HR & Payroll / Employee Account Ledger
    if (
        src_mod in ("HR_PAYROLL", "HR", "PAYROLL")
        or mod in ("HR", "PAYROLL", "HR & PAYROLL")
        or src_type in ("CREATE_PAYROLL", "PAYROLL_PAYMENT", "EMPLOYEE_ADVANCE")
    ):
        is_advance = (src_type == "EMPLOYEE_ADVANCE") or (cat == "ADVANCE")
        if is_advance and target_id:
            adv_row = db.query(models.WageRecord).filter(
                models.WageRecord.id == target_id,
                or_(models.WageRecord.company_id == eff_cid, models.WageRecord.company_id.is_(None)),
            ).first()
            if adv_row:
                sibling_adv_txns = db.query(models.Transaction).filter(
                    or_(models.Transaction.company_id == eff_cid, models.Transaction.company_id.is_(None)),
                    models.Transaction.id != txn.id,
                    models.Transaction.source_module == "HR_PAYROLL",
                    models.Transaction.source_record_id == target_id,
                    models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
                ).all()
                total_adv_amt = round(new_amt + sum(float(t.amount or 0.0) for t in sibling_adv_txns), 2)
                old_adv_amt = float(adv_row.amount or 0.0)
                if adv_row.payroll_id and int(adv_row.payroll_id) > 0 and abs(old_adv_amt - total_adv_amt) > 0.01:
                    existing_p = db.query(models.Payroll).filter(models.Payroll.id == int(adv_row.payroll_id)).first()
                    if existing_p:
                        raise HTTPException(
                            status_code=status.HTTP_409_CONFLICT,
                            detail=f"This Employee Advance is settled in Payroll #{existing_p.id}. Update the Payroll record instead.",
                        )
                adv_row.amount = total_adv_amt
                adv_row.date = pay_dt
                if getattr(txn, "remarks", None) is not None:
                    adv_row.remarks = (txn.remarks or "").strip() or None
                result["cascaded_module"] = "HR_ADVANCE"
            return result

        if target_id:
            payroll = db.query(models.Payroll).filter(
                models.Payroll.id == target_id,
                or_(models.Payroll.company_id == eff_cid, models.Payroll.company_id.is_(None)),
            ).first()
            if payroll:
                VerificationLockGuard.check_mutation_allowed(
                    db=db,
                    current_user=current_user,
                    entity_type="payrolls",
                    entity_id=payroll.id,
                )
                sibling_pay_txns = db.query(models.Transaction).filter(
                    or_(models.Transaction.company_id == eff_cid, models.Transaction.company_id.is_(None)),
                    models.Transaction.id != txn.id,
                    models.Transaction.source_module == "HR_PAYROLL",
                    models.Transaction.source_record_id == target_id,
                    models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
                ).all()
                total_paid_amt = round(new_amt + sum(float(t.amount or 0.0) for t in sibling_pay_txns), 2)
                adv_ded = float(payroll.advance_deduction or 0.0)
                net_sal = float(payroll.net_salary or 0.0)
                bal = round(net_sal - total_paid_amt, 2)
                payroll.paid_amount = total_paid_amt
                payroll.balance = bal
                if getattr(txn, "remarks", None) is not None and (txn.remarks or "").strip():
                    from services.remark_utils import append_remark
                    payroll.remarks = append_remark(getattr(payroll, "remarks", None), txn.remarks)
                if sibling_pay_txns:
                    all_acc_names = [
                        (t.payment_account or "").strip()
                        for t in [txn] + sibling_pay_txns
                        if (t.payment_account or "").strip()
                    ]
                    payroll.payment_account = ", ".join(dict.fromkeys(all_acc_names))[:240]
                elif new_acc_name:
                    acc_row = _resolve_account_row(db, eff_cid, account_name=new_acc_name)
                    payroll.payment_account = acc_row.name if acc_row else new_acc_name
                    payroll.payment_account_id = acc_row.id if acc_row else None
                if bal < -0.5:
                    payroll.status = "Overpaid"
                elif abs(bal) < 0.5 and (total_paid_amt > 0 or adv_ded > 0 or net_sal <= 0.5):
                    payroll.status = "Paid"
                elif bal >= 0.5 and (total_paid_amt > 0 or adv_ded > 0):
                    payroll.status = "Partial"
                else:
                    payroll.status = "Unpaid"

                # Keep settlement WageRecord ("Payment") in sync for Employee Account Ledger
                pay_wr = db.query(models.WageRecord).filter(
                    models.WageRecord.company_id == (payroll.company_id or eff_cid),
                    models.WageRecord.payroll_id == payroll.id,
                    models.WageRecord.description == "Payment",
                ).first()
                if total_paid_amt > 0:
                    if pay_wr:
                        pay_wr.amount = total_paid_amt
                        pay_wr.date = pay_dt
                    else:
                        db.add(models.WageRecord(
                            company_id=payroll.company_id or eff_cid,
                            employee_id=payroll.employee_id,
                            date=pay_dt,
                            description="Payment",
                            amount=total_paid_amt,
                            is_paid=False,
                            payroll_id=payroll.id,
                        ))
                elif pay_wr:
                    db.delete(pay_wr)

                # Keep payment_amount inside structured Daily Ledger JSON breakdown in sync
                if txn.detail and txn.detail.strip().startswith("{"):
                    try:
                        parsed_det = json.loads(txn.detail)
                        if isinstance(parsed_det, dict) and "payment_amount" in parsed_det:
                            parsed_det["payment_amount"] = new_amt
                            txn.detail = json.dumps(parsed_det)
                    except Exception:
                        pass

                VerificationLockGuard.apply_post_mutation_transition("payrolls", payroll.id)
                result["cascaded_module"] = "HR_PAYROLL"
            return result
        return result

    # 2. Purchase Invoices
    if src_mod == "PURCHASE_INVOICE" and target_id and inspect(db.bind).has_table("purchase_invoices"):
        inv = db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == target_id).first()
        if inv:
            linked_txns = db.query(models.Transaction).filter(
                models.Transaction.source_module == "PURCHASE_INVOICE",
                models.Transaction.source_record_id == inv.id,
            ).all()
            rem_paid = round(sum(float(t.amount or 0.0) for t in linked_txns), 2)
            inv.paid_amount = rem_paid
            net_total = max(0.0, float(inv.grand_total or 0.0) - float(inv.discount or 0.0))
            inv.balance_amount = round(max(0.0, net_total - rem_paid), 2)
            if new_acc_name:
                acc_row = _resolve_account_row(db, eff_cid, account_name=new_acc_name)
                inv.payment_account = acc_row.name if acc_row else new_acc_name
                inv.payment_account_id = acc_row.id if acc_row else inv.payment_account_id
            inv.payment_date = date_str
            if rem_paid >= net_total - 0.01 and net_total > 0:
                inv.status = "Paid"
            elif rem_paid > 0:
                inv.status = "Partially Paid"
            else:
                inv.status = "Unpaid"
            db.flush()
            if inv.purchase_id:
                _sync_purchase_payment_from_remaining_txns(db, eff_cid, inv.purchase_id, exclude_txn_id=None)
            result["cascaded_module"] = "PURCHASE_INVOICE"
        return result

    # 3. Raw Material Purchases
    if (src_mod in ("PURCHASE", "RAW_MATERIAL_PURCHASE") or mod == "PURCHASE") and target_id:
        _sync_purchase_payment_from_remaining_txns(db, eff_cid, target_id, exclude_txn_id=None)
        result["cascaded_module"] = "PURCHASE"
        return result

    # 4. GST Sales Invoices
    if src_mod == "GST_INVOICE" and target_id and inspect(db.bind).has_table("gst_invoices"):
        ginv = db.query(models.GstInvoice).filter(models.GstInvoice.id == target_id).first()
        if ginv:
            linked_txns = db.query(models.Transaction).filter(
                models.Transaction.source_module == "GST_INVOICE",
                models.Transaction.source_record_id == ginv.id,
            ).all()
            rem_paid = round(sum(float(t.amount or 0.0) for t in linked_txns), 2)
            ginv.paid_amount = rem_paid
            net_total = max(0.0, float(ginv.grand_total or 0.0) - float(ginv.discount or 0.0))
            ginv.balance_amount = round(max(0.0, net_total - rem_paid), 2)
            if new_acc_name:
                ginv.payment_account = new_acc_name
            ginv.payment_date = date_str
            if rem_paid >= net_total - 0.01 and net_total > 0:
                ginv.status = "Paid"
            elif rem_paid > 0:
                ginv.status = "Partially Paid"
            else:
                ginv.status = "Unpaid"
            if ginv.sale_id:
                sale_inv = db.query(models.Invoice).filter(models.Invoice.id == ginv.sale_id).first()
                if sale_inv:
                    sale_inv.paid_amount = rem_paid
                    if new_acc_name:
                        sale_inv.payment_account = new_acc_name
                    sale_inv.payment_date = date_str
                    sale_inv.payment_status = "Paid" if rem_paid >= net_total - 0.01 and net_total > 0 else ("Partial" if rem_paid > 0 else "Unpaid")
            result["cascaded_module"] = "GST_INVOICE"
        return result

    # 5. Sales Invoices / Orders
    if (src_mod == "SALES" or mod == "SALES") and target_id:
        sale_inv = db.query(models.Invoice).filter(models.Invoice.id == target_id).first()
        if sale_inv:
            from services.invoice_payment_service import EXCLUDED_STATUSES, _sync_sale_order_from_gst_invoices

            linked_gst = [
                gi
                for gi in db.query(models.GstInvoice)
                .filter(models.GstInvoice.sale_id == sale_inv.id)
                .all()
                if str(gi.status or "").strip().lower() not in EXCLUDED_STATUSES
            ]
            if linked_gst:
                _sync_sale_order_from_gst_invoices(db, sale_inv.id, sale_inv.company_id or txn.company_id)
            else:
                linked_txns = db.query(models.Transaction).filter(
                    or_(
                        and_(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == sale_inv.id),
                        and_(models.Transaction.module == "Sales", models.Transaction.related_record_id == sale_inv.id),
                    ),
                ).all()
                rem_paid = round(sum(float(t.amount or 0.0) for t in linked_txns), 2)
                sale_inv.paid_amount = rem_paid
                if new_acc_name:
                    sale_inv.payment_account = new_acc_name
                sale_inv.payment_date = date_str
                net_total = max(0.0, float(sale_inv.total_amount or 0.0) - float(sale_inv.discount or 0.0))
                if rem_paid > net_total + 0.01 and net_total > 0:
                    sale_inv.payment_status = "Overpaid"
                elif rem_paid >= net_total - 0.01 and net_total > 0:
                    sale_inv.payment_status = "Paid"
                elif rem_paid > 0:
                    sale_inv.payment_status = "Partial"
                else:
                    sale_inv.payment_status = "Unpaid"
            result["cascaded_module"] = "SALES"
        return result

    # 6. Asset & Vehicle Maintenance Vouchers
    if (
        src_mod in ("ASSET_MAINTENANCE", "VEHICLE_MANAGEMENT", "FACTORY_MANAGEMENT")
        or mod in ("ASSET", "ASSETS", "ASSET MAINTENANCE", "VEHICLE")
    ) and inspect(db.bind).has_table("asset_maintenance_payments"):
        from models_assets import AssetMaintenancePayment

        voucher = db.query(AssetMaintenancePayment).filter(
            AssetMaintenancePayment.financial_transaction_id == txn.id
        ).first()
        if not voucher and txn.source_record_id and src_mod == "ASSET_MAINTENANCE":
            voucher = db.query(AssetMaintenancePayment).filter(
                AssetMaintenancePayment.id == txn.source_record_id
            ).first()
        if voucher:
            voucher.amount = new_amt
            if new_acc_name:
                voucher.payment_account = new_acc_name
            voucher.payment_date = pay_dt
            db.flush()
            _sync_asset_maintenance_totals(db, voucher.maintenance_id)
            result["cascaded_module"] = "ASSET_MAINTENANCE"
        elif target_id and inspect(db.bind).has_table("asset_maintenance_records"):
            _sync_asset_maintenance_totals(db, target_id)
            result["cascaded_module"] = "ASSET_MAINTENANCE"
        return result

    return result
