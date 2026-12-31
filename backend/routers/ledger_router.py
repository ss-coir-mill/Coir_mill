from fastapi import APIRouter, Body, Depends, File, HTTPException, Header, Query, Response, UploadFile
from pydantic import BaseModel
from sqlalchemy import or_, text
from sqlalchemy.orm import Session
from datetime import datetime
from typing import Optional
import json
import os
import time
import uuid
import models, schemas, auth, database
from services.media_storage_service import get_media_blob, upsert_media_blob
from tenant_db_manager import TenantDatabaseManager, get_current_company, get_registry_db, get_tenant_db
from rbac import require_permission
from services.lock_manager import LockManager
from services.tenant_guard import TenantGuard
from services.ledger_cascade_service import (
    cascade_delete_from_transaction,
    cascade_update_from_transaction,
    recalculate_account_balance,
)
from services.governance_guard import (
    VerificationLockGuard,
    GovernanceAuditHook,
    IdempotencyGuard,
    SoDGuard
)

router = APIRouter(prefix="/ledger", tags=["ledger"])

@router.post("/transactions", response_model=list[schemas.Transaction])
def sync_transactions(
    transactions: list[schemas.TransactionBase],
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "create")),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None)
):
    # Idempotency evaluation
    raw_payload = [t.dict() for t in transactions]
    cached = IdempotencyGuard.check_or_reserve(x_idempotency_key, current_user.id, raw_payload)
    if cached:
        return cached[1]

    # Pre-sort account IDs for Level 4 lock acquisition DAG
    account_ids = []
    for tx_data in transactions:
        if getattr(tx_data, "account_id", None):
            account_ids.append(tx_data.account_id)
        if getattr(tx_data, "to_account_id", None):
            account_ids.append(tx_data.to_account_id)
    if account_ids:
        LockManager.acquire_level4_accounts_sorted(db, models.Account, account_ids)

    synced_txns = []
    from services.financial_period_service import ensure_period_open_for_date
    for tx_data in transactions:
        ensure_period_open_for_date(db, company_id, getattr(tx_data, "txn_date", None), action_label="post ledger transaction")
        # Check SoD if this is a reversal or amendment transaction
        tx_type = str(getattr(tx_data, 'source_transaction_type', '')).lower()
        if 'reversal' in tx_type or 'amend' in tx_type:
            # Enforce SoD: Creator/Proposer cannot self-approve or self-reverse
            SoDGuard.validate_financial_sod(
                amount=getattr(tx_data, 'amount', 0.0),
                proposer_id=getattr(tx_data, 'user_id', current_user.id),
                reversal_poster_id=current_user.id
            )

        # 1. Check for existing by offline_id for idempotency
        existing = None
        if tx_data.offline_id:
            existing = db.query(models.Transaction).filter(
                models.Transaction.company_id == company_id,
                models.Transaction.offline_id == tx_data.offline_id
            ).first()
        
        # 2. Check for existing by module posting identity
        if not existing and tx_data.source_module and tx_data.source_record_id and tx_data.source_transaction_type:
            existing = db.query(models.Transaction).filter(
                models.Transaction.company_id == company_id,
                models.Transaction.source_module == tx_data.source_module,
                models.Transaction.source_record_id == tx_data.source_record_id,
                models.Transaction.source_transaction_type == tx_data.source_transaction_type
            ).first()
            
        if existing:
            # Check verification & lock before modifying existing financial record
            VerificationLockGuard.check_mutation_allowed(
                db=db,
                current_user=current_user,
                entity_type="transactions",
                entity_id=existing.id
            )
            old_acc = (existing.payment_account or "").strip()

            # Upsert logic - update existing if needed
            for key, value in tx_data.dict().items():
                if value is not None:
                    setattr(existing, key, value)
            existing.company_id = company_id
            existing.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
            db.flush()

            cascade_update_from_transaction(db, existing, company_id, current_user)
            if old_acc and old_acc != (existing.payment_account or "").strip():
                recalculate_account_balance(db, company_id, old_acc)
            if (existing.payment_account or "").strip():
                recalculate_account_balance(db, company_id, existing.payment_account)

            # Invalidate verification on update
            VerificationLockGuard.apply_post_mutation_transition("transactions", existing.id)

            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="UPDATE",
                entity_type="transactions",
                entity_id=existing.id,
                company_id=company_id,
                after_state=tx_data.dict()
            )

            db.commit()
            db.refresh(existing)
            synced_txns.append(existing)
        else:
            new_tx = models.Transaction(
                company_id=company_id,
                **tx_data.dict()
            )
            db.add(new_tx)
            db.flush()

            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="CREATE",
                entity_type="transactions",
                entity_id=new_tx.id,
                company_id=company_id,
                after_state=tx_data.dict()
            )

            db.commit()
            db.refresh(new_tx)
            synced_txns.append(new_tx)

    if x_idempotency_key:
        IdempotencyGuard.record_completed(x_idempotency_key, current_user.id, 200, synced_txns)

    return synced_txns

def _parse_extra_json(raw_extra: Optional[str]) -> dict:
    if not raw_extra:
        return {}
    try:
        parsed = json.loads(raw_extra)
        return parsed if isinstance(parsed, dict) else {}
    except Exception:
        return {}


def _is_truthy_default(val) -> bool:
    return val is True or val == 1 or str(val).strip().lower() in ("true", "1")


def _clear_other_default_accounts(db: Session, company_id: int, keep_account_id: int) -> None:
    others = db.query(models.Account).filter(
        models.Account.company_id == company_id,
        models.Account.id != keep_account_id,
        or_(models.Account.active >= 0, models.Account.active.is_(None)),
    ).all()
    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    for other in others:
        ed = _parse_extra_json(other.extra_data)
        if _is_truthy_default(ed.get("is_default")):
            ed["is_default"] = False
            other.extra_data = json.dumps(ed)
            other.updated_at = now_str


@router.post("/accounts", response_model=list[schemas.Account])
def sync_accounts(
    accounts: list[schemas.AccountBase],
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "create")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    from services.common_account_service import is_common_org_account, recalculate_account_balance_common_aware

    synced_accounts = []
    for acc_data in accounts:
        # Avoid duplicate names in same company
        existing = db.query(models.Account).filter(
            models.Account.company_id == company_id,
            models.Account.name == acc_data.name
        ).first()
        
        if existing:
            # Update balances and details safely
            existing.opening_balance = acc_data.opening_balance
            existing.current_balance = acc_data.current_balance
            existing.type = acc_data.type
            existing.active = acc_data.active
            if acc_data.extra_data is not None:
                existing.extra_data = acc_data.extra_data
            existing.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
            db.flush()
            if _is_truthy_default(_parse_extra_json(existing.extra_data).get("is_default")):
                _clear_other_default_accounts(db, company_id, existing.id)
            if is_common_org_account(existing):
                recalculate_account_balance_common_aware(db, company_id, account_id=existing.id, reg_db=reg_db)
            else:
                from services.ledger_cascade_service import recalculate_account_balance
                recalculate_account_balance(db, company_id, existing.name, existing.id)
            try:
                from services.financial_period_service import sync_account_opening_to_initial_period
                sync_account_opening_to_initial_period(
                    db, company_id=company_id, account=existing, current_user=current_user, reg_db=reg_db
                )
            except Exception:
                pass
            db.commit()
            db.refresh(existing)
            synced_accounts.append(existing)
        else:
            new_acc = models.Account(
                company_id=company_id,
                **acc_data.dict()
            )
            db.add(new_acc)
            db.flush()
            if _is_truthy_default(_parse_extra_json(new_acc.extra_data).get("is_default")):
                _clear_other_default_accounts(db, company_id, new_acc.id)
            if is_common_org_account(new_acc):
                recalculate_account_balance_common_aware(db, company_id, account_id=new_acc.id, reg_db=reg_db)
            else:
                from services.ledger_cascade_service import recalculate_account_balance
                recalculate_account_balance(db, company_id, new_acc.name, new_acc.id)
            try:
                from services.financial_period_service import sync_account_opening_to_initial_period
                sync_account_opening_to_initial_period(
                    db, company_id=company_id, account=new_acc, current_user=current_user, reg_db=reg_db
                )
            except Exception:
                pass
            db.commit()
            db.refresh(new_acc)
            synced_accounts.append(new_acc)
    return synced_accounts


@router.post("/accounts/{account_id}/recalculate")
def recalculate_single_payment_account(
    account_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    from services.common_account_service import recalculate_account_balance_common_aware

    acc = recalculate_account_balance_common_aware(
        db,
        company_id,
        account_id=account_id,
        reg_db=reg_db,
    )
    if not acc:
        raise HTTPException(status_code=404, detail="Payment Account not found.")
    db.commit()
    db.refresh(acc)
    return {
        "status": "ok",
        "account_id": acc.id,
        "name": acc.name,
        "current_balance": round(float(acc.current_balance or 0.0), 2),
    }


@router.post("/accounts/{account_id}/set-default")
def set_default_payment_account(
    account_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger.accounts", "set_default", fallback="ledger.accounts.manage")),
    db: Session = Depends(get_tenant_db),
):
    acc = db.query(models.Account).filter(
        models.Account.id == account_id,
        models.Account.company_id == company_id,
        or_(models.Account.active >= 0, models.Account.active.is_(None)),
    ).first()
    if not acc:
        raise HTTPException(status_code=404, detail="Payment Account not found.")

    _clear_other_default_accounts(db, company_id, acc.id)
    ed = _parse_extra_json(acc.extra_data)
    ed["is_default"] = True
    if "account_type" not in ed:
        ed["account_type"] = acc.type or "Cash"
    if "opening_balance" not in ed:
        ed["opening_balance"] = float(acc.opening_balance or 0.0)
    acc.active = 1
    acc.extra_data = json.dumps(ed)
    acc.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    db.commit()
    db.refresh(acc)
    return {
        "status": "ok",
        "account_id": acc.id,
        "name": acc.name,
        "is_default": True,
    }

@router.get("/accounts", response_model=list[schemas.Account])
def get_accounts(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    db: Session = Depends(get_tenant_db)
):
    accounts = db.query(models.Account).filter(
        models.Account.company_id == company_id,
        or_(models.Account.active >= 0, models.Account.active.is_(None)),
    ).all()
    return accounts


@router.get("/balance-before")
def get_balance_before_transaction(
    account_id: Optional[int] = None,
    account_name: Optional[str] = None,
    txn_date: Optional[str] = None,
    exclude_txn_id: Optional[int] = None,
    period_id: Optional[int] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    """
    Read-only calculation of an account's balance immediately before a selected
    (or candidate) transaction date/id without modifying stored balances.
    """
    from services.financial_period_service import compute_balance_before_transaction

    return compute_balance_before_transaction(
        db,
        company_id=company_id,
        account_id=account_id,
        account_name=account_name,
        txn_date=txn_date,
        exclude_txn_id=exclude_txn_id,
        period_id=period_id,
        reg_db=reg_db,
    )

@router.get("/transactions", response_model=list[schemas.Transaction])
def get_transactions(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    db: Session = Depends(get_tenant_db)
):
    txns = db.query(models.Transaction).filter(
        models.Transaction.company_id == company_id
    ).order_by(models.Transaction.id.desc()).all()
    return txns


@router.get("/transactions/{txn_id}/source-detail")
def get_transaction_source_detail(
    txn_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    db: Session = Depends(get_tenant_db),
):
    """
    Resolves the originating source record and exact party name (Client, Vendor,
    Employee, Asset, etc.) for a Daily Ledger transaction so the frontend can
    display both the true party name and a rich source detail popup without
    navigating away from the Daily Ledger.
    """
    txn = db.query(models.Transaction).filter(
        models.Transaction.id == txn_id,
        models.Transaction.company_id == company_id,
    ).first()
    if not txn:
        raise HTTPException(status_code=404, detail="Transaction not found")

    src_mod = (txn.source_module or "").strip().upper()
    src_sec = (txn.source_section or "").strip().upper()
    src_type = (txn.source_transaction_type or "").strip().upper()
    mod_lower = (txn.module or "").strip().lower()
    rec_id = txn.source_record_id or txn.related_record_id

    party_label = "Party Name"
    party_name = (txn.party_name or "").strip()
    source_title = f"{txn.module or 'Ledger'} Transaction #{txn.id}"
    fields: list[dict] = []
    items: list[dict] = []

    def _fmt_money(v) -> str:
        try:
            return f"₹{float(v or 0.0):,.2f}"
        except Exception:
            return "₹0.00"

    def _extract_snapshot_name(snap) -> str:
        if not snap:
            return ""
        s = str(snap).strip()
        if s.startswith("{"):
            try:
                parsed = json.loads(s)
                if isinstance(parsed, dict):
                    return str(parsed.get("name") or parsed.get("company_name") or "").strip()
            except Exception:
                pass
        return s

    try:
        # 1. GST Invoice (Sales)
        if src_mod == "GST_INVOICE" or src_sec == "GST_INVOICE":
            party_label = "Client Name"
            gst_inv = None
            if rec_id:
                gst_inv = db.query(models.GstInvoice).filter(
                    models.GstInvoice.id == rec_id,
                    models.GstInvoice.company_id == company_id,
                ).first()
            if gst_inv:
                if gst_inv.customer_id:
                    cli = db.query(models.Client).filter(models.Client.id == gst_inv.customer_id).first()
                    if cli:
                        party_name = (getattr(cli, "company_name", None) or getattr(cli, "name", None) or "").strip()
                if not party_name:
                    party_name = _extract_snapshot_name(gst_inv.customer_snapshot)
                inv_no = gst_inv.invoice_no or f"#{gst_inv.id}"
                source_title = f"GST Invoice {inv_no}"
                tax_total = float(gst_inv.cgst_amount or 0) + float(gst_inv.sgst_amount or 0) + float(gst_inv.igst_amount or 0)
                fields = [
                    {"label": "Invoice No", "value": inv_no},
                    {"label": "Client Name", "value": party_name or "—"},
                    {"label": "Invoice Date", "value": str(gst_inv.date or "—")},
                    {"label": "Subtotal", "value": _fmt_money(gst_inv.subtotal)},
                    {"label": "GST / Tax", "value": _fmt_money(tax_total)},
                    {"label": "Grand Total", "value": _fmt_money(gst_inv.grand_total)},
                    {"label": "Paid Amount", "value": _fmt_money(gst_inv.paid_amount)},
                    {"label": "Balance Due", "value": _fmt_money(gst_inv.balance_amount)},
                    {"label": "Status", "value": str(gst_inv.status or "—")},
                ]
                if gst_inv.remarks:
                    fields.append({"label": "Remarks", "value": str(gst_inv.remarks).strip()})
                inv_items = db.query(models.GstInvoiceItem).filter(
                    models.GstInvoiceItem.invoice_id == gst_inv.id
                ).all()
                for it in inv_items:
                    nm = getattr(it, "description", None) or getattr(it, "product_name", None) or getattr(it, "item_name", None) or "Item"
                    qty = getattr(it, "quantity", None) or getattr(it, "qty", None) or ""
                    amt = getattr(it, "total_amount", None) or getattr(it, "amount", None) or 0.0
                    items.append({"name": str(nm), "qty": str(qty), "amount": _fmt_money(amt)})

        # 2. Sales Order
        elif src_mod == "SALES" or mod_lower == "sales":
            party_label = "Client Name"
            sale = None
            if rec_id and hasattr(models, "Invoice"):
                sale = db.query(models.Invoice).filter(
                    models.Invoice.id == rec_id,
                    models.Invoice.company_id == company_id,
                ).first()
            if sale:
                cid = getattr(sale, "client_id", None)
                if cid:
                    cli = db.query(models.Client).filter(models.Client.id == cid).first()
                    if cli:
                        party_name = (getattr(cli, "company_name", None) or getattr(cli, "name", None) or "").strip()
                inv_no = getattr(sale, "invoice_number", None) or f"#{sale.id}"
                source_title = f"Sales Order {inv_no}"
                fields = [
                    {"label": "Order / Invoice", "value": str(inv_no)},
                    {"label": "Client Name", "value": party_name or "—"},
                    {"label": "Date", "value": str(getattr(sale, "date", None) or txn.txn_date or "—")},
                    {"label": "Total Amount", "value": _fmt_money(getattr(sale, "total_amount", 0))},
                    {"label": "Paid Amount", "value": _fmt_money(getattr(sale, "paid_amount", 0))},
                    {"label": "Status", "value": str(getattr(sale, "status", None) or "—")},
                ]

        # 3. Purchase Invoice / Raw Material Purchase
        elif src_mod in ("PURCHASE", "PURCHASE_INVOICE") or mod_lower == "purchase":
            party_label = "Vendor Name"
            p_inv = None
            if rec_id:
                p_inv = db.query(models.PurchaseInvoice).filter(
                    models.PurchaseInvoice.id == rec_id,
                    models.PurchaseInvoice.company_id == company_id,
                ).first()
            if p_inv:
                if p_inv.vendor_id:
                    vnd = db.query(models.Vendor).filter(models.Vendor.id == p_inv.vendor_id).first()
                    if vnd and vnd.name:
                        party_name = vnd.name.strip()
                if not party_name:
                    party_name = _extract_snapshot_name(p_inv.vendor_snapshot)
                inv_no = p_inv.invoice_no or f"#{p_inv.id}"
                source_title = f"Purchase Invoice {inv_no}"
                fields = [
                    {"label": "Invoice No", "value": inv_no},
                    {"label": "Vendor Name", "value": party_name or "—"},
                    {"label": "Invoice Date", "value": str(p_inv.invoice_date or "—")},
                    {"label": "Grand Total", "value": _fmt_money(p_inv.grand_total)},
                    {"label": "Paid Amount", "value": _fmt_money(p_inv.paid_amount)},
                    {"label": "Balance Due", "value": _fmt_money(p_inv.balance_amount)},
                    {"label": "Status", "value": str(p_inv.status or "—")},
                ]
            elif rec_id:
                rmp = db.query(models.RawMaterialPurchase).filter(
                    models.RawMaterialPurchase.id == rec_id,
                    models.RawMaterialPurchase.company_id == company_id,
                ).first()
                if rmp:
                    if getattr(rmp, "vendor_id", None):
                        vnd = db.query(models.Vendor).filter(models.Vendor.id == rmp.vendor_id).first()
                        if vnd and vnd.name:
                            party_name = vnd.name.strip()
                    if not party_name:
                        party_name = str(getattr(rmp, "supplier_name", None) or "").strip()
                    source_title = f"Purchase #{rmp.id}"
                    fields = [
                        {"label": "Purchase ID", "value": f"#{rmp.id}"},
                        {"label": "Vendor Name", "value": party_name or "—"},
                        {"label": "Date", "value": str(getattr(rmp, "date", None) or txn.txn_date or "—")},
                        {"label": "Total Amount", "value": _fmt_money(getattr(rmp, "total_amount", 0))},
                        {"label": "Paid Amount", "value": _fmt_money(getattr(rmp, "paid_amount", 0))},
                    ]

        # 4. HR Payroll / Employee Advance
        elif src_mod in ("HR", "HR_PAYROLL") or mod_lower == "hr":
            party_label = "Employee Name"
            if src_sec == "PAYROLL" or src_type == "PAYROLL_PAYMENT":
                pr = None
                if rec_id:
                    pr = db.query(models.Payroll).filter(
                        models.Payroll.id == rec_id,
                        models.Payroll.company_id == company_id,
                    ).first()
                if pr:
                    emp = db.query(models.Employee).filter(models.Employee.id == pr.employee_id).first()
                    if emp and emp.name:
                        party_name = emp.name.strip()
                    source_title = f"Payroll #{pr.id}"
                    fields = [
                        {"label": "Employee Name", "value": party_name or "—"},
                        {"label": "Period", "value": f"{pr.from_date or ''} to {pr.to_date or ''}"},
                        {"label": "Gross Salary", "value": _fmt_money(pr.gross_salary)},
                        {"label": "Advance Deduction", "value": _fmt_money(pr.advance_deduction)},
                        {"label": "Net Salary", "value": _fmt_money(pr.net_salary)},
                        {"label": "Paid Amount", "value": _fmt_money(pr.paid_amount)},
                        {"label": "Balance", "value": _fmt_money(pr.balance)},
                        {"label": "Status", "value": str(pr.status or "—")},
                    ]
            else:
                wr = None
                if rec_id:
                    wr = db.query(models.WageRecord).filter(
                        models.WageRecord.id == rec_id,
                        models.WageRecord.company_id == company_id,
                    ).first()
                if wr:
                    emp = db.query(models.Employee).filter(models.Employee.id == wr.employee_id).first()
                    if emp and emp.name:
                        party_name = emp.name.strip()
                    source_title = f"Employee Advance #{wr.id}"
                    fields = [
                        {"label": "Employee Name", "value": party_name or "—"},
                        {"label": "Date", "value": str(wr.date or txn.txn_date or "—")},
                        {"label": "Type", "value": str(wr.description or "Advance")},
                        {"label": "Amount", "value": _fmt_money(wr.amount)},
                    ]
                    if wr.remarks:
                        fields.append({"label": "Remarks", "value": str(wr.remarks).strip()})

        # 5. Asset Maintenance
        elif src_mod == "ASSET_MAINTENANCE" or mod_lower == "asset":
            party_label = "Asset Name"
            maint_id = txn.related_record_id or txn.source_record_id
            if maint_id:
                row = db.execute(
                    text(
                        "SELECT m.id, m.maintenance_type, m.priority, m.status, m.total_cost, "
                        "m.total_paid, m.total_outstanding, m.description, m.scheduled_date, "
                        "a.name AS asset_name, a.asset_code "
                        "FROM asset_maintenances m "
                        "LEFT JOIN assets a ON a.id = m.asset_id "
                        "WHERE m.id = :mid AND m.company_id = :cid"
                    ),
                    {"mid": maint_id, "cid": company_id},
                ).mappings().first()
                if not row and txn.source_record_id:
                    row = db.execute(
                        text(
                            "SELECT m.id, m.maintenance_type, m.priority, m.status, m.total_cost, "
                            "m.total_paid, m.total_outstanding, m.description, m.scheduled_date, "
                            "a.name AS asset_name, a.asset_code "
                            "FROM asset_maintenance_vouchers v "
                            "JOIN asset_maintenances m ON m.id = v.maintenance_id "
                            "LEFT JOIN assets a ON a.id = m.asset_id "
                            "WHERE v.id = :vid AND m.company_id = :cid"
                        ),
                        {"vid": txn.source_record_id, "cid": company_id},
                    ).mappings().first()
                if row:
                    a_name = (row.get("asset_name") or "").strip()
                    a_code = (row.get("asset_code") or "").strip()
                    party_name = f"{a_name} ({a_code})" if a_name and a_code else (a_name or a_code)
                    source_title = f"Asset Maintenance #{row['id']}"
                    fields = [
                        {"label": "Asset Name", "value": party_name or "—"},
                        {"label": "Maintenance Type", "value": str(row.get("maintenance_type") or "—")},
                        {"label": "Status", "value": str(row.get("status") or "—")},
                        {"label": "Total Cost", "value": _fmt_money(row.get("total_cost"))},
                        {"label": "Total Paid", "value": _fmt_money(row.get("total_paid"))},
                        {"label": "Outstanding", "value": _fmt_money(row.get("total_outstanding"))},
                    ]
                    if row.get("description"):
                        fields.append({"label": "Description", "value": str(row.get("description")).strip()})
                    parts = db.execute(
                        text(
                            "SELECT item_description, amount FROM asset_maintenance_particulars "
                            "WHERE maintenance_id = :mid"
                        ),
                        {"mid": row["id"]},
                    ).mappings().all()
                    for p_row in parts:
                        items.append({
                            "name": str(p_row.get("item_description") or "Item"),
                            "qty": "",
                            "amount": _fmt_money(p_row.get("amount")),
                        })

        # Fallback: resolve party_type + party_id if still missing
        if not party_name and txn.party_id:
            pt = (txn.party_type or "").strip().lower()
            if pt in ("client", "clients"):
                party_label = "Client Name"
                c = db.query(models.Client).filter(models.Client.id == txn.party_id).first()
                if c:
                    party_name = (getattr(c, "company_name", None) or getattr(c, "name", None) or "").strip()
            elif pt in ("vendor", "vendors", "supplier"):
                party_label = "Vendor Name"
                v = db.query(models.Vendor).filter(models.Vendor.id == txn.party_id).first()
                if v:
                    party_name = (v.name or "").strip()
            elif pt in ("employee", "employees", "employee_advance"):
                party_label = "Employee Name"
                e = db.query(models.Employee).filter(models.Employee.id == txn.party_id).first()
                if e:
                    party_name = (e.name or "").strip()
    except Exception as exc:
        print(f"[ledger_router] source-detail lookup warning for txn {txn_id}: {exc}")

    if not fields:
        fields = [
            {"label": "Transaction ID", "value": f"#{txn.id}"},
            {"label": "Date", "value": str(txn.txn_date or "—")},
            {"label": "Module", "value": str(txn.module or "—")},
            {"label": "Category", "value": str(txn.category or "—")},
            {"label": "Payment Account", "value": str(txn.payment_account or "—")},
            {"label": "Amount", "value": _fmt_money(txn.amount)},
        ]
        if txn.description:
            fields.append({"label": "Description", "value": str(txn.description).strip()})
        if txn.remarks:
            fields.append({"label": "Remarks", "value": str(txn.remarks).strip()})

    return {
        "transaction_id": txn.id,
        "party_label": party_label,
        "party_name": party_name,
        "source_title": source_title,
        "source_module": src_mod or txn.module,
        "source_record_id": rec_id,
        "fields": fields,
        "items": items,
    }


@router.put("/transactions/{txn_id}", response_model=schemas.Transaction)
def update_transaction(
    txn_id: int,
    tx_update: schemas.TransactionBase,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "update", fallback="ledger.vouchers.edit")),
    db: Session = Depends(get_tenant_db),
):
    """
    Updates a Daily Ledger transaction, cascades updated amount / account / date back
    to the originating module (HR Payroll, Employee Account Ledger / Advance, Purchase,
    Purchase Invoice, Sales, GST Invoice, Asset & Vehicle Maintenance), and recalculates
    old and new Payment Account balances.
    """
    txn = db.query(models.Transaction).filter(
        models.Transaction.id == txn_id,
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
    ).first()
    if not txn:
        raise HTTPException(status_code=404, detail="Transaction not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="transactions",
        entity_id=txn_id,
    )

    eff_company_id = txn.company_id or company_id
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, eff_company_id, txn.txn_date, action_label="modify ledger transaction")
    if getattr(tx_update, "txn_date", None):
        ensure_period_open_for_date(db, eff_company_id, tx_update.txn_date, action_label="move ledger transaction")
    old_account = (txn.payment_account or "").strip()
    before_state = {
        "txn_date": txn.txn_date,
        "txn_type": txn.txn_type,
        "module": txn.module,
        "category": txn.category,
        "amount": txn.amount,
        "payment_account": txn.payment_account,
        "reference": txn.reference,
        "description": txn.description,
    }

    update_fields = tx_update.dict(exclude_unset=True)
    # Keep originating source link immutable when caller omits or passes nulls
    source_link_keys = ("source_module", "source_section", "source_record_id", "source_transaction_type", "related_record_id", "offline_id")
    for k, v in update_fields.items():
        if k in source_link_keys and v is None:
            continue
        if k == "attachment_path":
            txn.attachment_path = (str(v).strip() or None) if v is not None else None
            continue
        if v is not None and hasattr(txn, k):
            setattr(txn, k, v)
    txn.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    db.flush()

    cascade_info = cascade_update_from_transaction(db, txn, eff_company_id, current_user)

    new_account = (txn.payment_account or "").strip()
    if "party_type" in update_fields or "party_id" in update_fields:
        pt, pid, pname = _resolve_and_validate_txn_party(
            db,
            eff_company_id,
            {"party_type": txn.party_type, "party_id": txn.party_id, "party_name": txn.party_name},
        )
        txn.party_type = pt
        txn.party_id = pid
        txn.party_name = pname
        db.flush()
    if old_account and old_account != new_account:
        recalculate_account_balance(db, eff_company_id, old_account)
    if new_account:
        recalculate_account_balance(db, eff_company_id, new_account)

    VerificationLockGuard.apply_post_mutation_transition(
        entity_type="transactions",
        entity_id=txn_id,
        is_delete=False,
        db=db,
        actor=current_user,
        company_id=eff_company_id,
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="UPDATE",
        entity_type="transactions",
        entity_id=txn_id,
        company_id=eff_company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
        after_state={
            "txn_date": txn.txn_date,
            "amount": txn.amount,
            "payment_account": txn.payment_account,
            "description": txn.description,
            "cascade": cascade_info,
        },
    )

    db.commit()
    db.refresh(txn)
    return txn


@router.delete("/transactions/{txn_id}")
def delete_transaction(
    txn_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "delete", fallback="ledger.vouchers.reverse")),
    db: Session = Depends(get_tenant_db),
):
    """
    Deletes a Daily Ledger transaction, cascades removal/recalculation back to the
    originating module (HR Payroll, Employee Account Ledger / Advance, Purchase, Sales,
    Asset/Vehicle Maintenance), and recalculates affected Payment Account balances.
    """
    txn = db.query(models.Transaction).filter(
        models.Transaction.id == txn_id,
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
    ).first()
    if not txn:
        raise HTTPException(status_code=404, detail="Transaction not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="transactions",
        entity_id=txn_id,
        is_delete=True,
    )

    affected_account = (txn.payment_account or "").strip()
    eff_company_id = txn.company_id or company_id
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, eff_company_id, txn.txn_date, action_label="delete ledger transaction")
    before_state = {
        "txn_date": txn.txn_date,
        "txn_type": txn.txn_type,
        "module": txn.module,
        "category": txn.category,
        "amount": txn.amount,
        "payment_account": txn.payment_account,
        "source_module": txn.source_module,
        "source_record_id": txn.source_record_id,
    }

    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="transactions",
        entity_id=txn_id,
        parent_record=txn,
        actor=current_user,
        company_id=eff_company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="LEDGER_TRANSACTION_DELETED",
        summary=f"Deleted {txn.txn_type or 'Ledger'} TXN #{txn_id}: {txn.description or txn.category or ''} ({float(txn.amount or 0):.2f})",
    )

    cascade_info = cascade_delete_from_transaction(db, txn, eff_company_id, current_user)

    db.delete(txn)
    db.flush()

    if affected_account:
        recalculate_account_balance(db, eff_company_id, affected_account)

    VerificationLockGuard.apply_post_mutation_transition(
        entity_type="transactions",
        entity_id=txn_id,
        is_delete=True,
        db=db,
        actor=current_user,
        company_id=eff_company_id,
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="LEDGER_TRANSACTION_DELETED",
        entity_type="transactions",
        entity_id=txn_id,
        company_id=eff_company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
        metadata=cascade_info,
    )
    db.commit()
    return {"status": "deleted", "id": txn_id, **cascade_info}


class IntercompanyTransferRequest(BaseModel):
    target_company_id: int
    source_account_id: Optional[int] = None
    source_account_name: Optional[str] = None
    source_splits: Optional[list[dict]] = None
    target_account_id: Optional[int] = None
    target_account_name: Optional[str] = None
    target_payment_mode: Optional[str] = None
    target_splits: Optional[list[dict]] = None
    amount: Optional[float] = None
    txn_date: Optional[str] = None
    payment_mode: Optional[str] = None
    reference: Optional[str] = None
    notes: Optional[str] = None
    offline_id: Optional[str] = None


def _resolve_and_validate_txn_party(
    db: Session,
    company_id: int,
    payload: dict,
) -> tuple[Optional[str], Optional[int], Optional[str]]:
    raw_type = str(payload.get("party_type") or "").strip().lower()
    if not raw_type or raw_type == "none":
        return None, None, None

    norm_map = {
        "employee": "employee",
        "employees": "employee",
        "employee_advance": "employee",
        "vendor": "vendor",
        "vendors": "vendor",
        "purchase": "vendor",
        "purchases": "vendor",
        "client": "client",
        "clients": "client",
        "sale": "client",
        "sales": "client",
        "other": "other_party",
        "other_party": "other_party",
        "other_parties": "other_party",
    }
    norm_type = norm_map.get(raw_type)
    if not norm_type:
        raise HTTPException(status_code=400, detail=f"Unsupported party_type '{raw_type}'.")

    raw_pid = payload.get("party_id")
    if raw_pid is None or str(raw_pid).strip() == "":
        raise HTTPException(status_code=400, detail=f"Please select a valid party for '{norm_type}'.")
    try:
        party_id = int(raw_pid)
    except (TypeError, ValueError):
        raise HTTPException(status_code=400, detail=f"Invalid party_id '{raw_pid}'.")

    if norm_type == "employee":
        row = db.query(models.Employee).filter(
            models.Employee.id == party_id,
            or_(models.Employee.company_id == company_id, models.Employee.company_id.is_(None)),
        ).first()
        if not row:
            raise HTTPException(status_code=404, detail=f"Employee #{party_id} not found in company {company_id}.")
        return "employee", party_id, (row.name or f"Employee #{party_id}").strip()

    if norm_type == "vendor":
        row = db.query(models.Vendor).filter(
            models.Vendor.id == party_id,
            or_(models.Vendor.company_id == company_id, models.Vendor.company_id.is_(None)),
        ).first()
        if not row:
            raise HTTPException(status_code=404, detail=f"Vendor #{party_id} not found in company {company_id}.")
        return "vendor", party_id, (row.name or f"Vendor #{party_id}").strip()

    if norm_type == "client":
        row = db.query(models.Client).filter(
            models.Client.id == party_id,
            or_(models.Client.company_id == company_id, models.Client.company_id.is_(None)),
        ).first()
        if not row:
            raise HTTPException(status_code=404, detail=f"Client #{party_id} not found in company {company_id}.")
        return "client", party_id, (row.company_name or row.contact_person or f"Client #{party_id}").strip()

    row = db.query(models.OtherParty).filter(
        models.OtherParty.id == party_id,
        or_(models.OtherParty.company_id == company_id, models.OtherParty.company_id.is_(None)),
    ).first()
    if not row:
        raise HTTPException(status_code=404, detail=f"Other Party #{party_id} not found in company {company_id}.")
    return "other_party", party_id, (row.name or f"Other Party #{party_id}").strip()


@router.post("/multi-transactions")
def create_multi_split_ledger_transaction(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "create")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    """Creates a Daily Ledger entry (single or multi-account splits) atomically under one shared source_record_id."""
    cached = IdempotencyGuard.check_or_reserve(
        x_idempotency_key, current_user.id, payload, tenant_id=company_id
    )
    if cached:
        return cached[1]

    from services.financial_period_service import ensure_period_open_for_date
    from services.multi_payment_service import (
        build_split_detail_json,
        normalize_and_validate_payment_splits,
        serialize_splits_public,
    )

    txn_date = str(payload.get("txn_date") or datetime.utcnow().strftime("%Y-%m-%d")).strip()[:10]
    ensure_period_open_for_date(db, company_id, txn_date, action_label="post multi-account ledger transaction")

    txn_type = str(payload.get("txn_type") or "Debit").strip()
    if txn_type not in ("Debit", "Credit"):
        raise HTTPException(status_code=400, detail="txn_type must be 'Debit' or 'Credit'.")

    raw_splits = payload.get("payment_splits")
    amount_val = payload.get("amount")
    if (amount_val is None or float(amount_val or 0.0) <= 0) and isinstance(raw_splits, list) and raw_splits:
        total_amt = round(sum(float(s.get("amount") or 0.0) for s in raw_splits if isinstance(s, dict)), 2)
    else:
        total_amt = round(float(amount_val or 0.0), 2)
    if total_amt <= 0:
        raise HTTPException(status_code=400, detail="Total transaction amount must be greater than zero.")

    normalized_splits = normalize_and_validate_payment_splits(
        db,
        company_id,
        expected_total=total_amt,
        payment_splits=raw_splits if isinstance(raw_splits, list) and raw_splits else None,
        fallback_account_id=payload.get("account_id") if payload.get("account_id") is not None else payload.get("payment_account_id"),
        fallback_account_name=payload.get("payment_account"),
        fallback_payment_mode=payload.get("subcategory") or payload.get("payment_mode") or "Cash",
        fallback_reference_no=payload.get("reference"),
    )
    LockManager.acquire_level4_accounts_sorted(
        db, models.Account, [s["payment_account_id"] for s in normalized_splits]
    )

    src_mod = str(payload.get("source_module") or "GENERAL").strip() or "GENERAL"
    src_sec = str(payload.get("source_section") or "GENERAL_TRANSACTION").strip() or "GENERAL_TRANSACTION"
    src_txn_type = str(payload.get("source_transaction_type") or txn_type).strip() or txn_type
    module_name = str(payload.get("module") or "General").strip() or "General"
    category = str(payload.get("category") or "General").strip() or "General"
    detail_txt = str(payload.get("detail") or "").strip()
    description = str(payload.get("description") or detail_txt or category).strip()
    remarks = str(payload.get("remarks") or "").strip() or None
    ref_base = str(payload.get("reference") or "").strip() or None
    party_type, party_id, party_name = _resolve_and_validate_txn_party(db, company_id, payload)

    rec_id = payload.get("source_record_id")
    if rec_id is not None:
        rec_id = int(rec_id)
    else:
        rec_id = int(uuid.uuid4().int % 2000000000) or 1

    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    attachment_path = str(payload.get("attachment_path") or "").strip() or None
    split_group = f"{src_mod}_{rec_id}"
    created_rows: list[models.Transaction] = []
    affected_accounts = set()

    for idx, sp in enumerate(normalized_splits):
        affected_accounts.add(sp["payment_account"])
        desc_i = (
            f"{description} [{idx + 1}/{len(normalized_splits)}: {sp['payment_account']}]"
            if len(normalized_splits) > 1
            else description
        )
        base_det_map = {"particulars": detail_txt, "note": detail_txt} if detail_txt else {}
        if party_type and party_id:
            base_det_map["party_type"] = party_type
            base_det_map["party_id"] = party_id
            base_det_map["party_name"] = party_name
        det_json = build_split_detail_json(
            normalized_splits,
            base_detail=base_det_map or None,
            split_group=split_group,
            split_index=idx,
        )
        off_id = f"{src_mod}_{rec_id}_{src_txn_type}" if len(normalized_splits) == 1 else f"{src_mod}_{rec_id}_{src_txn_type}_SPLIT_{idx}"
        tx = models.Transaction(
            company_id=company_id,
            offline_id=off_id,
            txn_date=txn_date,
            txn_type=txn_type,
            module=module_name,
            category=category,
            subcategory=sp["payment_mode"],
            detail=det_json,
            amount=sp["amount"],
            payment_account=sp["payment_account"],
            related_record_id=rec_id,
            reference=sp.get("reference_no") or ref_base,
            description=desc_i,
            remarks=remarks,
            attachment_path=attachment_path,
            source_module=src_mod,
            source_section=src_sec,
            source_record_id=rec_id,
            source_transaction_type=src_txn_type,
            party_type=party_type,
            party_id=party_id,
            party_name=party_name,
            created_at=now_str,
            updated_at=now_str,
        )
        db.add(tx)
        created_rows.append(tx)

    db.flush()
    for acc_nm in affected_accounts:
        recalculate_account_balance(db, company_id, acc_nm, reg_db=reg_db)

    for tx in created_rows:
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="CREATE",
            entity_type="transactions",
            entity_id=tx.id,
            company_id=company_id,
            after_state={
                "txn_date": txn_date,
                "txn_type": txn_type,
                "payment_account": tx.payment_account,
                "amount": tx.amount,
                "split_group": split_group,
            },
        )
    db.commit()
    for tx in created_rows:
        db.refresh(tx)

    res = {
        "status": "success",
        "source_module": src_mod,
        "source_record_id": rec_id,
        "total_amount": total_amt,
        "party_type": party_type,
        "party_id": party_id,
        "party_name": party_name,
        "payment_splits": serialize_splits_public(normalized_splits),
        "transactions": [
            {
                "id": t.id,
                "txn_date": t.txn_date,
                "txn_type": t.txn_type,
                "module": t.module,
                "category": t.category,
                "subcategory": t.subcategory,
                "payment_account": t.payment_account,
                "amount": t.amount,
                "description": t.description,
                "detail": t.detail,
                "reference": t.reference,
                "attachment_path": getattr(t, "attachment_path", None),
                "source_record_id": t.source_record_id,
                "party_type": t.party_type,
                "party_id": t.party_id,
                "party_name": t.party_name,
            }
            for t in created_rows
        ],
    }
    if x_idempotency_key:
        IdempotencyGuard.record_completed(
            x_idempotency_key, current_user.id, 200, res, tenant_id=company_id
        )
    return res


@router.get("/multi-transactions/{source_record_id}")
def get_multi_split_ledger_transaction(
    source_record_id: int,
    source_module: str = "GENERAL",
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    db: Session = Depends(get_tenant_db),
):
    rows = db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
        models.Transaction.source_module == source_module,
        models.Transaction.source_record_id == source_record_id,
    ).order_by(models.Transaction.id.asc()).all()
    if not rows:
        raise HTTPException(status_code=404, detail="Multi-payment transaction group not found.")
    from services.multi_payment_service import extract_payment_splits_from_txns, parse_detail_dict
    det0 = parse_detail_dict(rows[0].detail)
    return {
        "source_module": source_module,
        "source_record_id": source_record_id,
        "txn_date": rows[0].txn_date,
        "txn_type": rows[0].txn_type,
        "module": rows[0].module,
        "category": rows[0].category,
        "detail": det0.get("particulars") or det0.get("note") or rows[0].detail,
        "description": rows[0].description,
        "remarks": rows[0].remarks,
        "attachment_path": getattr(rows[0], "attachment_path", None),
        "party_type": getattr(rows[0], "party_type", None) or det0.get("party_type"),
        "party_id": getattr(rows[0], "party_id", None) or det0.get("party_id"),
        "party_name": getattr(rows[0], "party_name", None) or det0.get("party_name"),
        "total_amount": round(sum(float(r.amount or 0.0) for r in rows), 2),
        "payment_splits": extract_payment_splits_from_txns(rows),
    }


@router.put("/multi-transactions/{source_record_id}")
def update_multi_split_ledger_transaction(
    source_record_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "update", fallback="ledger.vouchers.edit")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    src_mod = str(payload.get("source_module") or "GENERAL").strip() or "GENERAL"
    existing_txns = db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
        models.Transaction.source_module == src_mod,
        models.Transaction.source_record_id == source_record_id,
    ).order_by(models.Transaction.id.asc()).all()
    if not existing_txns:
        raise HTTPException(status_code=404, detail="Transaction group not found.")

    from services.financial_period_service import ensure_period_open_for_date
    from services.multi_payment_service import (
        build_split_detail_json,
        normalize_and_validate_payment_splits,
        serialize_splits_public,
    )

    for tx in existing_txns:
        VerificationLockGuard.check_mutation_allowed(
            db=db, current_user=current_user, entity_type="transactions", entity_id=tx.id
        )
        ensure_period_open_for_date(db, company_id, tx.txn_date, action_label="edit multi-account ledger transaction")

    txn_date = str(payload.get("txn_date") or existing_txns[0].txn_date or datetime.utcnow().strftime("%Y-%m-%d")).strip()[:10]
    ensure_period_open_for_date(db, company_id, txn_date, action_label="update multi-account ledger transaction")

    raw_splits = payload.get("payment_splits")
    amount_val = payload.get("amount")
    if (amount_val is None or float(amount_val or 0.0) <= 0) and isinstance(raw_splits, list) and raw_splits:
        total_amt = round(sum(float(s.get("amount") or 0.0) for s in raw_splits if isinstance(s, dict)), 2)
    else:
        total_amt = round(float(amount_val or sum(float(t.amount or 0.0) for t in existing_txns)), 2)

    normalized_splits = normalize_and_validate_payment_splits(
        db,
        company_id,
        expected_total=total_amt,
        payment_splits=raw_splits if isinstance(raw_splits, list) and raw_splits else None,
        fallback_account_id=payload.get("account_id") if payload.get("account_id") is not None else payload.get("payment_account_id"),
        fallback_account_name=payload.get("payment_account") or existing_txns[0].payment_account,
        fallback_payment_mode=payload.get("subcategory") or payload.get("payment_mode") or existing_txns[0].subcategory or "Cash",
        fallback_reference_no=payload.get("reference") or existing_txns[0].reference,
    )
    LockManager.acquire_level4_accounts_sorted(
        db, models.Account, [s["payment_account_id"] for s in normalized_splits]
    )

    txn_type = str(payload.get("txn_type") or existing_txns[0].txn_type or "Debit").strip()
    module_name = str(payload.get("module") or existing_txns[0].module or "General").strip()
    category = str(payload.get("category") or existing_txns[0].category or "General").strip()
    detail_txt = str(payload.get("detail") or "").strip()
    description = str(payload.get("description") or existing_txns[0].description or category).strip()
    remarks = str(payload.get("remarks") if "remarks" in payload else (existing_txns[0].remarks or "")).strip() or None
    attachment_path = (
        str(payload.get("attachment_path") or "").strip() or None
        if "attachment_path" in payload
        else getattr(existing_txns[0], "attachment_path", None)
    )
    if "party_type" in payload or "party_id" in payload:
        party_type, party_id, party_name = _resolve_and_validate_txn_party(db, company_id, payload)
    else:
        party_type = getattr(existing_txns[0], "party_type", None)
        party_id = getattr(existing_txns[0], "party_id", None)
        party_name = getattr(existing_txns[0], "party_name", None)
    src_txn_type = existing_txns[0].source_transaction_type or txn_type
    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    split_group = f"{src_mod}_{source_record_id}"

    affected_accounts = {
        (t.payment_account or "").strip() for t in existing_txns if (t.payment_account or "").strip()
    }
    for sp in normalized_splits:
        affected_accounts.add(sp["payment_account"])

    result_txns = []
    for idx, sp in enumerate(normalized_splits):
        desc_i = (
            f"{description} [{idx + 1}/{len(normalized_splits)}: {sp['payment_account']}]"
            if len(normalized_splits) > 1
            else description
        )
        base_det_map = {"particulars": detail_txt, "note": detail_txt} if detail_txt else {}
        if party_type and party_id:
            base_det_map["party_type"] = party_type
            base_det_map["party_id"] = party_id
            base_det_map["party_name"] = party_name
        det_json = build_split_detail_json(
            normalized_splits,
            base_detail=base_det_map or None,
            split_group=split_group,
            split_index=idx,
        )
        off_id = (
            f"{src_mod}_{source_record_id}_{src_txn_type}"
            if len(normalized_splits) == 1
            else f"{src_mod}_{source_record_id}_{src_txn_type}_SPLIT_{idx}"
        )
        if idx < len(existing_txns):
            tx = existing_txns[idx]
            tx.offline_id = off_id
            tx.txn_date = txn_date
            tx.txn_type = txn_type
            tx.module = module_name
            tx.category = category
            tx.subcategory = sp["payment_mode"]
            tx.detail = det_json
            tx.amount = sp["amount"]
            tx.payment_account = sp["payment_account"]
            tx.reference = sp.get("reference_no") or tx.reference
            tx.description = desc_i
            tx.remarks = remarks
            tx.attachment_path = attachment_path
            tx.party_type = party_type
            tx.party_id = party_id
            tx.party_name = party_name
            tx.updated_at = now_str
        else:
            tx = models.Transaction(
                company_id=company_id,
                offline_id=off_id,
                txn_date=txn_date,
                txn_type=txn_type,
                module=module_name,
                category=category,
                subcategory=sp["payment_mode"],
                detail=det_json,
                amount=sp["amount"],
                payment_account=sp["payment_account"],
                related_record_id=source_record_id,
                reference=sp.get("reference_no"),
                description=desc_i,
                remarks=remarks,
                attachment_path=attachment_path,
                source_module=src_mod,
                source_section=existing_txns[0].source_section or "GENERAL_TRANSACTION",
                source_record_id=source_record_id,
                source_transaction_type=src_txn_type,
                party_type=party_type,
                party_id=party_id,
                party_name=party_name,
                created_at=now_str,
                updated_at=now_str,
            )
            db.add(tx)
        result_txns.append(tx)

    for stale in existing_txns[len(normalized_splits):]:
        db.delete(stale)

    db.flush()
    for acc_nm in affected_accounts:
        recalculate_account_balance(db, company_id, acc_nm, reg_db=reg_db)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="UPDATE",
        entity_type="transactions",
        entity_id=result_txns[0].id,
        company_id=company_id,
        after_state={
            "source_record_id": source_record_id,
            "total_amount": total_amt,
            "payment_splits": serialize_splits_public(normalized_splits),
        },
    )
    db.commit()
    return {
        "status": "success",
        "source_record_id": source_record_id,
        "total_amount": total_amt,
        "party_type": party_type,
        "party_id": party_id,
        "party_name": party_name,
        "payment_splits": serialize_splits_public(normalized_splits),
    }


@router.delete("/multi-transactions/{source_record_id}")
def delete_multi_split_ledger_transaction(
    source_record_id: int,
    source_module: str = "GENERAL",
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "delete", fallback="ledger.vouchers.reverse")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    rows = db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
        models.Transaction.source_module == source_module,
        models.Transaction.source_record_id == source_record_id,
    ).order_by(models.Transaction.id.asc()).all()
    if not rows:
        raise HTTPException(status_code=404, detail="Transaction group not found.")

    from services.financial_period_service import ensure_period_open_for_date
    affected_accounts = set()
    for tx in rows:
        VerificationLockGuard.check_mutation_allowed(
            db=db, current_user=current_user, entity_type="transactions", entity_id=tx.id, is_delete=True
        )
        ensure_period_open_for_date(db, company_id, tx.txn_date, action_label="delete ledger transaction group")
        if (tx.payment_account or "").strip():
            affected_accounts.add((tx.payment_account or "").strip())

    for tx in rows:
        VerificationLockGuard.apply_post_mutation_transition(
            entity_type="transactions", entity_id=tx.id, is_delete=True, db=db, actor=current_user, company_id=company_id
        )
        from services.audit_recycle_service import archive_to_recycle_bin
        archive_to_recycle_bin(
            db,
            entity_type="transactions",
            entity_id=tx.id,
            parent_record=tx,
            actor=current_user,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            action="DELETE",
            summary=f"Deleted {tx.txn_type} ledger entry #{tx.id} ({tx.payment_account}, Rs.{float(tx.amount or 0):.2f})",
        )
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="DELETE",
            entity_type="transactions",
            entity_id=tx.id,
            company_id=company_id,
            before_state={
                "txn_date": tx.txn_date,
                "amount": tx.amount,
                "payment_account": tx.payment_account,
                "party_type": getattr(tx, "party_type", None),
                "party_id": getattr(tx, "party_id", None),
            },
        )
        db.delete(tx)

    db.flush()
    for acc_nm in affected_accounts:
        recalculate_account_balance(db, company_id, acc_nm, reg_db=reg_db)
    db.commit()
    return {"status": "deleted", "source_record_id": source_record_id, "deleted_count": len(rows)}


@router.post("/transactions/upload-attachment")
async def upload_ledger_transaction_attachment(
    file: UploadFile = File(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "create", fallback="ledger.update")),
    db: Session = Depends(get_tenant_db),
):
    """Stores an optional supporting document (PDF/image) for a Daily Ledger General Transaction."""
    allowed_exts = {".pdf", ".jpg", ".jpeg", ".png", ".webp", ".gif"}
    orig_name = os.path.basename(file.filename or "document.pdf")
    _, ext = os.path.splitext(orig_name)
    ext = ext.lower()
    content_type = (file.content_type or "").lower()
    if ext not in allowed_exts and not (content_type.startswith("image/") or content_type == "application/pdf"):
        raise HTTPException(status_code=400, detail="Unsupported document type. Use PDF, JPG, PNG, or WEBP.")
    if ext not in allowed_exts:
        ext = ".pdf" if content_type == "application/pdf" else ".jpg"

    raw_bytes = await file.read()
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded document is empty.")
    if len(raw_bytes) > 10 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Supporting document exceeds 10 MB limit.")

    filename = f"ledger_c{company_id}_{int(time.time())}_{uuid.uuid4().hex[:8]}{ext}"
    upsert_media_blob(
        db,
        media_category="ledger_attachment",
        storage_key=filename,
        original_filename=orig_name,
        content_type=file.content_type or ("application/pdf" if ext == ".pdf" else "image/jpeg"),
        blob_data=raw_bytes,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        user_id=getattr(current_user, "id", None),
    )
    try:
        folder = os.path.join("uploads", "ledger_attachments", f"c{company_id}")
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, filename), "wb+") as buf:
            buf.write(raw_bytes)
    except Exception:
        pass
    db.commit()
    return {
        "status": "success",
        "attachment_path": f"/ledger/transactions/attachments/{filename}",
        "file_name": orig_name,
        "size_bytes": len(raw_bytes),
    }


@router.get("/transactions/attachments/{filename}")
def get_ledger_transaction_attachment(
    filename: str,
    download: int = Query(0),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    db: Session = Depends(get_tenant_db),
):
    """Retrieves an uploaded ledger supporting document with company isolation."""
    safe_name = os.path.basename(filename)
    if f"c{company_id}_" not in safe_name:
        raise HTTPException(status_code=404, detail="Supporting document not found")
    found = get_media_blob(db, storage_key=safe_name, media_category="ledger_attachment")
    headers = {"Cache-Control": "private, max-age=3600"}
    if found:
        data_bytes, media_type, orig_name = found
        dl_name = orig_name or safe_name
        disp = "attachment" if download else "inline"
        headers["Content-Disposition"] = f'{disp}; filename="{dl_name}"'
        return Response(
            content=data_bytes,
            media_type=media_type or "application/octet-stream",
            headers=headers,
        )
    disk_path = os.path.join("uploads", "ledger_attachments", f"c{company_id}", safe_name)
    if os.path.isfile(disk_path):
        from fastapi.responses import FileResponse
        return FileResponse(
            disk_path,
            filename=safe_name if download else None,
        )
    raise HTTPException(status_code=404, detail="Supporting document not found")


def _get_company_org_id(company: models.Company) -> Optional[int]:
    return getattr(company, "organization_id", None) or getattr(company, "organisation_id", None)


def _is_bank_payment_account(acc: models.Account) -> bool:
    """Identifies non-cash bank/digital payment accounts for inter-company receiver selection."""
    ed = _parse_extra_json(getattr(acc, "extra_data", None))
    ed_type = str(ed.get("account_type") or "").strip().lower()
    if ed_type:
        return ed_type not in ("cash", "petty cash")
    acc_type = (getattr(acc, "type", None) or "").strip().lower()
    if not acc_type:
        return False
    return acc_type not in ("cash", "petty cash")


def _get_target_company_bank_accounts(
    db: Session,
    company_id: int,
    *,
    include_all_active: bool = False,
) -> list[dict]:
    """
    Returns ONLY sanitized selector metadata (id, name, type, is_default, is_common_org,
    common_account_key) for active payment accounts. For sibling companies only bank
    accounts are listed (falling back to active accounts if none exist); for same-company
    transfers all active accounts are listed bank-first. Strictly omits balances and secrets.
    """
    accounts = (
        db.query(models.Account)
        .filter(
            models.Account.company_id == company_id,
            or_(models.Account.active >= 1, models.Account.active.is_(None)),
        )
        .order_by(models.Account.id.asc())
        .all()
    )
    bank_accounts = [acc for acc in accounts if _is_bank_payment_account(acc)]
    selectable = accounts if include_all_active else (bank_accounts if bank_accounts else accounts)

    rows = []
    for acc in selectable:
        ed = _parse_extra_json(getattr(acc, "extra_data", None))
        is_def = _is_truthy_default(ed.get("is_default"))
        is_common = _is_truthy_default(ed.get("is_common_org"))
        common_key = str(ed.get("common_account_key") or "").strip() or None
        is_bank = _is_bank_payment_account(acc)
        rows.append(
            {
                "id": acc.id,
                "name": acc.name,
                "type": acc.type or ("Bank" if is_bank else "Cash"),
                "is_default": is_def,
                "is_common_org": is_common,
                "common_account_key": common_key,
                "_is_bank": is_bank,
            }
        )
    rows.sort(key=lambda item: (not item["_is_bank"], not item["is_default"], item["id"]))
    for item in rows:
        item.pop("_is_bank", None)
    return rows


def _resolve_target_receiving_account(
    db: Session,
    company_id: int,
    target_account_id: Optional[int] = None,
    target_account_name: Optional[str] = None,
) -> models.Account:
    """
    Server-side resolution of a receiving company's active target account (explicitly
    selected by ID/name or defaulted) without exposing target balances or bank details.
    """
    base_q = db.query(models.Account).filter(
        models.Account.company_id == company_id,
        or_(models.Account.active >= 1, models.Account.active.is_(None)),
    )

    if target_account_id is not None:
        selected = base_q.filter(models.Account.id == target_account_id).first()
        if not selected:
            raise HTTPException(
                status_code=404,
                detail="Selected receiver payment account not found or inactive in destination company.",
            )
        return selected

    clean_target_name = (target_account_name or "").strip()
    if clean_target_name:
        selected = base_q.filter(models.Account.name == clean_target_name).first()
        if not selected:
            all_active = base_q.order_by(models.Account.id.asc()).all()
            selected = next(
                (a for a in all_active if (a.name or "").strip().lower() == clean_target_name.lower()),
                None,
            )
        if not selected:
            raise HTTPException(
                status_code=404,
                detail="Selected receiver payment account not found or inactive in destination company.",
            )
        return selected

    accounts = base_q.order_by(models.Account.id.asc()).all()
    for acc in accounts:
        ed = _parse_extra_json(getattr(acc, "extra_data", None))
        if _is_truthy_default(ed.get("is_default")):
            return acc
    for acc in accounts:
        if (acc.name or "").strip().lower() == "petty cash":
            return acc
    for acc in accounts:
        if "cash" in (acc.type or "").strip().lower():
            return acc
    if accounts:
        return accounts[0]

    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    default_acc = models.Account(
        company_id=company_id,
        name="Petty Cash",
        type="Cash",
        opening_balance=0.0,
        current_balance=0.0,
        active=1,
        created_at=now_str,
        updated_at=now_str,
    )
    db.add(default_acc)
    db.flush()
    return default_acc


@router.get("/intercompany/targets")
def get_intercompany_targets(
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("ledger.intercompany", "transfer")),
    source_db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    """
    Returns the current active company (for intra-company account-to-account transfers)
    plus active sibling companies within the SAME organization for inter-company fund
    transfers along with sanitized receiver bank account names/IDs only.
    Strictly withholds sibling balances, account numbers, IFSCs, and sensitive details.
    """
    org_id = _get_company_org_id(company)
    siblings = []
    if org_id:
        siblings = (
            reg_db.query(models.Company)
            .filter(
                models.Company.organization_id == org_id,
                models.Company.id != company.id,
                models.Company.is_active == True,
            )
            .order_by(models.Company.name.asc())
            .all()
        )

    import main as app_main
    same_test_session = (
        database.get_db in app_main.app.dependency_overrides
        or get_tenant_db in app_main.app.dependency_overrides
    )

    companies_payload = []
    for c in siblings:
        t_db = None
        try:
            t_db = source_db if same_test_session else TenantDatabaseManager.get_company_session(c)
            bank_accounts = _get_target_company_bank_accounts(t_db, c.id)
        except Exception:
            bank_accounts = []
        finally:
            if t_db is not None and not same_test_session:
                t_db.close()

        companies_payload.append(
            {
                "id": c.id,
                "name": c.name,
                "code": getattr(c, "code", None),
                "is_current_company": False,
                "payment_accounts": bank_accounts,
            }
        )

    companies_payload.append(
        {
            "id": company.id,
            "name": company.name,
            "code": getattr(company, "code", None),
            "is_current_company": True,
            "payment_accounts": _get_target_company_bank_accounts(
                source_db, company.id, include_all_active=True
            ),
        }
    )

    return {
        "organization_id": org_id,
        "source_company_id": company.id,
        "source_company_name": company.name,
        "companies": companies_payload,
    }


@router.post("/intercompany/transfer")
def create_intercompany_transfer(
    payload: IntercompanyTransferRequest,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("ledger.intercompany", "transfer")),
    source_db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    """
    Transfers funds from an active Payment Account in the current company to either
    another active Payment Account in the SAME company OR a sibling active company
    within the SAME Organization, atomically updating Daily Ledger entries and balances
    while keeping sibling company account details/balances private.
    """
    cached = IdempotencyGuard.check_or_reserve(
        x_idempotency_key, current_user.id, payload.dict(), tenant_id=company.id
    )
    if cached:
        return cached[1]

    source_org_id = _get_company_org_id(company)
    is_same_company = payload.target_company_id == company.id

    if is_same_company:
        target_company = company
        target_org_id = source_org_id
    else:
        if not source_org_id:
            raise HTTPException(
                status_code=400,
                detail="Current company is not associated with an Organization.",
            )
        target_company = reg_db.query(models.Company).filter(
            models.Company.id == payload.target_company_id
        ).first()
        if not target_company or not getattr(target_company, "is_active", True):
            raise HTTPException(status_code=404, detail="Destination company not found or inactive.")

        target_org_id = _get_company_org_id(target_company)
        if not target_org_id or target_org_id != source_org_id:
            raise HTTPException(
                status_code=403,
                detail="Cross-organization inter-company transfers are not permitted.",
            )

    from services.multi_payment_service import (
        build_split_detail_json,
        normalize_and_validate_payment_splits,
        serialize_splits_public,
        summarize_split_accounts,
    )

    raw_src_splits = getattr(payload, "source_splits", None)
    if (payload.amount is None or float(payload.amount or 0.0) <= 0) and raw_src_splits:
        amount = round(sum(float(s.get("amount") or 0.0) for s in raw_src_splits if isinstance(s, dict)), 2)
    else:
        amount = round(float(payload.amount or 0.0), 2)
    if amount <= 0:
        raise HTTPException(status_code=400, detail="Transfer amount must be greater than zero.")

    source_splits = normalize_and_validate_payment_splits(
        source_db,
        company.id,
        expected_total=amount,
        payment_splits=raw_src_splits,
        fallback_account_id=payload.source_account_id,
        fallback_account_name=payload.source_account_name,
        fallback_payment_mode=payload.payment_mode or "Bank Transfer",
        fallback_reference_no=payload.reference,
    )
    source_acc = source_splits[0]["account"]

    import main as app_main
    same_test_session = (
        database.get_db in app_main.app.dependency_overrides
        or get_tenant_db in app_main.app.dependency_overrides
    )
    same_physical_db = is_same_company or same_test_session
    if not same_physical_db:
        try:
            same_physical_db = (
                TenantDatabaseManager.get_company_url(target_company)
                == TenantDatabaseManager.get_company_url(company)
            )
        except Exception:
            same_physical_db = False

    target_db = source_db if same_physical_db else TenantDatabaseManager.get_company_session(target_company)

    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    txn_date = (payload.txn_date or "").strip()[:10] or datetime.utcnow().strftime("%Y-%m-%d")
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(source_db, company.id, txn_date, action_label="record intercompany transfer")
    if target_company.id != company.id:
        ensure_period_open_for_date(target_db, target_company.id, txn_date, action_label="receive intercompany transfer")
    transfer_code = (
        (payload.reference or "").strip()
        or (payload.offline_id or "").strip()
        or f"ICT-{datetime.utcnow().strftime('%Y%m%d')}-{uuid.uuid4().hex[:6].upper()}"
    )
    notes_str = (payload.notes or "").strip()
    mode_str = (payload.payment_mode or "").strip()
    suffix_parts = [p for p in (mode_str, notes_str) if p]
    suffix = f" ({' - '.join(suffix_parts)})" if suffix_parts else ""

    source_committed = False
    src_txns = []
    tgt_txns = []
    src_txn = None
    tgt_txn = None
    try:
        from services.multi_payment_service import _to_paise, _from_paise

        raw_tgt_splits = getattr(payload, "target_splits", None)
        target_splits_norm = []
        if raw_tgt_splits:
            sum_tgt_p = 0
            for idx, row in enumerate(raw_tgt_splits):
                if not isinstance(row, dict):
                    continue
                t_amt_f = float(row.get("amount") or 0.0)
                t_amt_p = _to_paise(t_amt_f)
                if t_amt_p <= 0:
                    raise HTTPException(
                        status_code=400,
                        detail=f"Receiver payment split #{idx + 1} amount must be greater than zero.",
                    )
                t_acc_id = row.get("payment_account_id") if row.get("payment_account_id") is not None else row.get("account_id")
                t_acc_name = row.get("payment_account") or row.get("payment_account_name") or row.get("account_name")
                t_acc = _resolve_target_receiving_account(
                    target_db,
                    target_company.id,
                    target_account_id=int(t_acc_id) if t_acc_id is not None else None,
                    target_account_name=str(t_acc_name) if t_acc_name else None,
                )
                t_mode = str(
                    row.get("payment_mode")
                    or payload.target_payment_mode
                    or payload.payment_mode
                    or t_acc.type
                    or "Bank Transfer"
                ).strip() or "Bank Transfer"
                t_ref = str(row.get("reference_no") or row.get("reference") or transfer_code).strip() or None
                sum_tgt_p += t_amt_p
                target_splits_norm.append(
                    {
                        "account": t_acc,
                        "payment_account_id": t_acc.id,
                        "payment_account": t_acc.name,
                        "payment_mode": t_mode,
                        "amount": _from_paise(t_amt_p),
                        "amount_paise": t_amt_p,
                        "reference_no": t_ref,
                    }
                )
            if not target_splits_norm:
                raise HTTPException(status_code=400, detail="At least one receiver payment account is required.")
            exp_p = _to_paise(amount)
            if abs(sum_tgt_p - exp_p) > 1:
                raise HTTPException(
                    status_code=400,
                    detail=(
                        f"Total of receiver payment splits ({_from_paise(sum_tgt_p):.2f}) must match "
                        f"the transfer amount ({_from_paise(exp_p):.2f})."
                    ),
                )
        else:
            single_target_acc = _resolve_target_receiving_account(
                target_db,
                target_company.id,
                target_account_id=payload.target_account_id,
                target_account_name=payload.target_account_name,
            )
            single_tgt_mode = str(
                payload.target_payment_mode
                or payload.payment_mode
                or single_target_acc.type
                or "Bank Transfer"
            ).strip() or "Bank Transfer"
            target_splits_norm = [
                {
                    "account": single_target_acc,
                    "payment_account_id": single_target_acc.id,
                    "payment_account": single_target_acc.name,
                    "payment_mode": single_tgt_mode,
                    "amount": amount,
                    "amount_paise": _to_paise(amount),
                    "reference_no": (payload.reference or "").strip() or None,
                }
            ]

        target_acc = target_splits_norm[0]["account"]

        from services.common_account_service import get_common_account_key

        for sp in source_splits:
            s_acc = sp["account"]
            s_key = get_common_account_key(s_acc)
            for tp in target_splits_norm:
                t_acc = tp["account"]
                t_key = get_common_account_key(t_acc)
                if is_same_company and s_acc.id == t_acc.id:
                    raise HTTPException(
                        status_code=400,
                        detail="Source and receiver payment accounts cannot be the same.",
                    )
                if s_key and t_key and s_key == t_key:
                    raise HTTPException(
                        status_code=400,
                        detail="Source and receiver refer to the same Common Organization Payment Account.",
                    )

        src_acc_ids = [sp["payment_account_id"] for sp in source_splits]
        tgt_acc_ids = [tp["payment_account_id"] for tp in target_splits_norm]
        if same_physical_db:
            LockManager.acquire_level4_accounts_sorted(source_db, models.Account, src_acc_ids + tgt_acc_ids)
        else:
            LockManager.acquire_level4_accounts_sorted(source_db, models.Account, src_acc_ids)
            LockManager.acquire_level4_accounts_sorted(target_db, models.Account, tgt_acc_ids)

        tgt_summary_names = summarize_split_accounts(target_splits_norm)
        src_summary_names = summarize_split_accounts(source_splits)
        src_sub = f"{target_company.name} ({tgt_summary_names})" if is_same_company else target_company.name
        tgt_sub = f"{company.name} ({src_summary_names})" if is_same_company else company.name
        src_detail_note = notes_str or (
            f"Account transfer to {tgt_summary_names}" if is_same_company else f"Transfer to {target_company.name}"
        )
        tgt_detail_note = notes_str or (
            f"Account transfer from {src_summary_names}" if is_same_company else f"Transfer from {company.name}"
        )

        src_modes = list(dict.fromkeys([str(sp.get("payment_mode") or "").strip() for sp in source_splits if str(sp.get("payment_mode") or "").strip()]))
        tgt_modes = list(dict.fromkeys([str(tp.get("payment_mode") or "").strip() for tp in target_splits_norm if str(tp.get("payment_mode") or "").strip()]))

        for idx, sp in enumerate(source_splits):
            s_acc = sp["account"]
            sp_mode = str(sp.get("payment_mode") or mode_str or "").strip()
            sp_suffix_parts = [p for p in (sp_mode, notes_str) if p]
            sp_suffix = f" ({' - '.join(sp_suffix_parts)})" if sp_suffix_parts else ""
            s_desc = (
                f"Transfer to {tgt_summary_names}{sp_suffix}"
                if is_same_company
                else f"Transfer to {target_company.name}{sp_suffix}"
            )
            if len(source_splits) > 1:
                s_desc = f"{s_desc} [{idx + 1}/{len(source_splits)}: {s_acc.name}]"
            s_det = (
                build_split_detail_json(
                    source_splits,
                    base_detail={
                        "note": src_detail_note,
                        "transfer_ref": transfer_code,
                        **({"payment_mode": ", ".join(src_modes)} if src_modes else {}),
                    },
                    split_group=transfer_code,
                    split_index=idx,
                )
                if (len(source_splits) > 1 or sp_mode)
                else src_detail_note
            )
            tx = models.Transaction(
                company_id=company.id,
                offline_id=f"{transfer_code}-OUT" if len(source_splits) == 1 else f"{transfer_code}-OUT-{idx}",
                txn_date=txn_date,
                txn_type="Debit",
                module="Inter-Company Transfer",
                category="Transfer Out",
                subcategory=src_sub,
                detail=s_det,
                amount=sp["amount"],
                payment_account=s_acc.name,
                reference=sp.get("reference_no") or transfer_code,
                description=s_desc,
                source_module="INTERCOMPANY_TRANSFER",
                source_section="INTERCOMPANY_OUT",
                source_transaction_type="TRANSFER_OUT",
                created_at=now_str,
                updated_at=now_str,
            )
            source_db.add(tx)
            src_txns.append(tx)
        source_db.flush()
        for tx in src_txns:
            tx.source_record_id = tx.id
        src_txn = src_txns[0]

        for idx, tp in enumerate(target_splits_norm):
            t_acc = tp["account"]
            tp_mode = str(tp.get("payment_mode") or payload.target_payment_mode or mode_str or "").strip()
            tp_suffix_parts = [p for p in (tp_mode, notes_str) if p]
            tp_suffix = f" ({' - '.join(tp_suffix_parts)})" if tp_suffix_parts else ""
            tgt_desc = (
                f"Transfer from {src_summary_names}{tp_suffix}"
                if is_same_company
                else f"Transfer from {company.name}{tp_suffix}"
            )
            if len(target_splits_norm) > 1:
                tgt_desc = f"{tgt_desc} [{idx + 1}/{len(target_splits_norm)}: {t_acc.name}]"
            tgt_det = (
                build_split_detail_json(
                    target_splits_norm if not is_same_company else target_splits_norm,
                    base_detail={
                        "note": tgt_detail_note,
                        "transfer_ref": transfer_code,
                        **({"payment_mode": ", ".join(tgt_modes)} if tgt_modes else {}),
                    },
                    split_group=f"{transfer_code}-IN",
                    split_index=idx,
                )
                if (len(target_splits_norm) > 1 or tp_mode)
                else tgt_detail_note
            )
            t_tx = models.Transaction(
                company_id=target_company.id,
                offline_id=f"{transfer_code}-IN" if len(target_splits_norm) == 1 else f"{transfer_code}-IN-{idx}",
                txn_date=txn_date,
                txn_type="Credit",
                module="Inter-Company Transfer",
                category="Transfer In",
                subcategory=tgt_sub,
                detail=tgt_det,
                amount=tp["amount"],
                payment_account=t_acc.name,
                reference=tp.get("reference_no") or transfer_code,
                description=tgt_desc,
                source_module="INTERCOMPANY_TRANSFER",
                source_section="INTERCOMPANY_IN",
                source_transaction_type="TRANSFER_IN",
                related_record_id=src_txn.id,
                created_at=now_str,
                updated_at=now_str,
            )
            target_db.add(t_tx)
            tgt_txns.append(t_tx)
        target_db.flush()
        for t_tx in tgt_txns:
            t_tx.source_record_id = t_tx.id
        tgt_txn = tgt_txns[0]
        for tx in src_txns:
            tx.related_record_id = tgt_txn.id

        for sp in source_splits:
            s_acc = sp["account"]
            recalculate_account_balance(source_db, company.id, s_acc.name, s_acc.id, reg_db=reg_db)
        seen_tgt_ids = set()
        for tp in target_splits_norm:
            t_acc = tp["account"]
            if t_acc.id not in seen_tgt_ids:
                seen_tgt_ids.add(t_acc.id)
                recalculate_account_balance(target_db, target_company.id, t_acc.name, t_acc.id, reg_db=reg_db)

        for tx in src_txns:
            GovernanceAuditHook.record_audit(
                db=source_db,
                actor=current_user,
                action="INTERCOMPANY_TRANSFER_OUT",
                entity_type="transactions",
                entity_id=tx.id,
                company_id=company.id,
                organisation_id=source_org_id,
                after_state={
                    "transfer_ref": transfer_code,
                    "is_same_company": is_same_company,
                    "source_company_id": company.id,
                    "source_account": tx.payment_account,
                    "source_splits": serialize_splits_public(source_splits),
                    "target_company_id": target_company.id,
                    "target_company_name": target_company.name,
                    "target_account": tgt_summary_names,
                    "target_splits": serialize_splits_public(target_splits_norm),
                    "amount": tx.amount,
                    "total_amount": amount,
                    "txn_date": txn_date,
                },
            )
        for t_tx in tgt_txns:
            GovernanceAuditHook.record_audit(
                db=target_db,
                actor=current_user,
                action="INTERCOMPANY_TRANSFER_IN",
                entity_type="transactions",
                entity_id=t_tx.id,
                company_id=target_company.id,
                organisation_id=target_org_id,
                after_state={
                    "transfer_ref": transfer_code,
                    "is_same_company": is_same_company,
                    "source_company_id": company.id,
                    "source_company_name": company.name,
                    "source_account": source_acc.name if is_same_company else None,
                    "target_company_id": target_company.id,
                    "target_account": t_tx.payment_account,
                    "target_splits": serialize_splits_public(target_splits_norm),
                    "amount": t_tx.amount,
                    "total_amount": amount,
                    "txn_date": txn_date,
                },
            )

        if same_physical_db:
            source_db.commit()
        else:
            source_db.commit()
            source_committed = True
            target_db.commit()

        source_db.refresh(source_acc)
        response_payload = {
            "status": "completed",
            "is_same_company": is_same_company,
            "transfer_ref": transfer_code,
            "txn_date": txn_date,
            "amount": amount,
            "source_company_id": company.id,
            "source_company_name": company.name,
            "source_account_id": source_acc.id,
            "source_account_name": summarize_split_accounts(source_splits),
            "source_payment_mode": ", ".join(src_modes) if src_modes else mode_str,
            "source_splits": serialize_splits_public(source_splits),
            "source_new_balance": round(float(source_acc.current_balance or 0.0), 2),
            "source_transaction_id": src_txn.id,
            "source_transaction_ids": [t.id for t in src_txns],
            "target_company_id": target_company.id,
            "target_company_name": target_company.name,
            "target_account_id": target_acc.id,
            "target_account_name": tgt_summary_names,
            "target_payment_mode": ", ".join(tgt_modes) if tgt_modes else (payload.target_payment_mode or mode_str),
            "target_splits": serialize_splits_public(target_splits_norm),
            "target_transaction_ids": [t.id for t in tgt_txns],
        }
        if is_same_company:
            source_db.refresh(target_acc)
            response_payload["target_new_balance"] = round(float(target_acc.current_balance or 0.0), 2)
        if x_idempotency_key:
            IdempotencyGuard.record_completed(
                x_idempotency_key,
                current_user.id,
                200,
                response_payload,
                tenant_id=company.id,
            )
        return response_payload
    except HTTPException:
        IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company.id)
        source_db.rollback()
        if not same_physical_db:
            target_db.rollback()
        raise
    except Exception as exc:
        IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company.id)
        if not same_physical_db:
            target_db.rollback()
        if source_committed and src_txns:
            try:
                for tx in src_txns:
                    comp_tx = source_db.query(models.Transaction).filter(models.Transaction.id == tx.id).first()
                    if comp_tx:
                        source_db.delete(comp_tx)
                source_db.flush()
                for sp in source_splits:
                    s_acc = sp["account"]
                    recalculate_account_balance(source_db, company.id, s_acc.name, s_acc.id, reg_db=reg_db)
                source_db.commit()
            except Exception:
                source_db.rollback()
        else:
            source_db.rollback()
        raise HTTPException(status_code=500, detail=f"Inter-company transfer failed: {str(exc)}")
    finally:
        if not same_physical_db:
            target_db.close()
