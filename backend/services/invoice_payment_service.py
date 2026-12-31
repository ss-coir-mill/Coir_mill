"""
Authoritative Purchase & Sales Invoice Payment Service
======================================================
Handles:
- Non-destructive schema ensures for `invoice_payments` and mode/order-date columns
- Oldest-first payment & discount allocation using Decimal / integer paise arithmetic
- Eligible unpaid / partially paid invoice queries by Vendor (Purchase) or Client (Sales)
- Individual invoice payments (Purchase Invoice, GST/Sales Invoice, Sales Order link)
- Bulk payment batches creating separate `InvoicePayment` rows + separate Daily Ledger `Transaction` rows
- Idempotency, tenant/company isolation, lock acquisition, verification checks, and audit logging
"""

from datetime import date, datetime
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import json
import uuid
from typing import Any, Dict, List, Optional, Tuple

from fastapi import HTTPException
from sqlalchemy import inspect, text
from sqlalchemy.orm import Session

import models
from services.common_account_service import recalculate_account_balance_common_aware
from services.governance_guard import (
    GovernanceAuditHook,
    IdempotencyGuard,
    VerificationLockGuard,
)
from services.lock_manager import LockManager
from services.remark_utils import append_remark
from services.tenant_guard import TenantGuard


EXCLUDED_STATUSES = {
    "cancelled",
    "void",
    "reversed",
    "deleted",
    "draft",
    "failed",
    "failed-save",
    "error",
    "invalid",
    "rejected",
    "pending",
}


def get_recorded_invoice_payment_totals(
    db: Session,
    *,
    is_purchase: bool,
    invoice_id: int,
    company_id: Optional[int] = None,
) -> Tuple[int, int, int]:
    """Returns (total_paid_paise, total_discount_paise, payment_count) recorded in `invoice_payments`."""
    try:
        bind = db.get_bind()
        if not inspect(bind).has_table("invoice_payments"):
            return 0, 0, 0
    except Exception:
        return 0, 0, 0
    inv_type = "purchase_invoice" if is_purchase else "gst_invoice"
    q = db.query(models.InvoicePayment.amount, models.InvoicePayment.discount_amount).filter(
        models.InvoicePayment.invoice_type == inv_type,
        models.InvoicePayment.invoice_id == invoice_id,
    )
    if company_id is not None:
        q = q.filter(
            (models.InvoicePayment.company_id == company_id)
            | (models.InvoicePayment.company_id.is_(None))
        )
    rows = q.all()
    paid_p = sum(max(0, to_paise(r[0])) for r in rows)
    disc_p = sum(max(0, to_paise(r[1])) for r in rows)
    return paid_p, disc_p, len(rows)


def validate_invoice_edit_against_payment_history(
    db: Session,
    *,
    is_purchase: bool,
    invoice_id: int,
    new_grand_total: float,
    new_paid_amount: float,
    new_discount: float,
    previous_paid: float = 0.0,
    company_id: Optional[int] = None,
) -> Tuple[int, int, int]:
    """
    Protects recorded `invoice_payments` history when editing an invoice.
    Prevents edits that would erase recorded payments/discounts or shrink grand_total below settled amounts.
    """
    rec_paid_p, rec_disc_p, pay_count = get_recorded_invoice_payment_totals(
        db, is_purchase=is_purchase, invoice_id=invoice_id, company_id=company_id
    )
    if pay_count == 0 and rec_paid_p == 0 and rec_disc_p == 0:
        return rec_paid_p, rec_disc_p, pay_count

    paid_p = to_paise(new_paid_amount)
    disc_p = to_paise(new_discount)
    grand_p = to_paise(new_grand_total)
    prev_p = to_paise(previous_paid) if is_purchase else 0

    if paid_p < rec_paid_p:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Cannot reduce Paid Amount (Rs.{from_paise(paid_p):.2f}) below recorded payment history "
                f"(Rs.{from_paise(rec_paid_p):.2f} across {pay_count} payment record(s))."
            ),
        )
    if disc_p < rec_disc_p:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Cannot reduce Discount (Rs.{from_paise(disc_p):.2f}) below recorded payment discount history "
                f"(Rs.{from_paise(rec_disc_p):.2f})."
            ),
        )
    min_required_grand = prev_p + rec_paid_p + rec_disc_p
    if grand_p + 1 < min_required_grand:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Cannot reduce Grand Total (Rs.{from_paise(grand_p):.2f}) below settled payment history "
                f"(Rs.{from_paise(min_required_grand):.2f})."
            ),
        )
    return rec_paid_p, rec_disc_p, pay_count


def to_paise(val: Any) -> int:
    if val is None or val == "":
        return 0
    try:
        dec = Decimal(str(val)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        return int(dec * 100)
    except (InvalidOperation, ValueError, TypeError):
        return 0


def from_paise(paise: int) -> float:
    return float((Decimal(int(paise)) / Decimal(100)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))


def parse_date_sort_key(raw: Optional[str]) -> Tuple[int, int, int]:
    """Parses DD/MM/YYYY or YYYY-MM-DD (or ISO) into (YYYY, MM, DD) for oldest-first sorting."""
    s = str(raw or "").strip()
    if not s:
        return (9999, 12, 31)
    if "T" in s:
        s = s.split("T", 1)[0]
    if " " in s:
        s = s.split(" ", 1)[0]
    if "/" in s:
        parts = s.split("/")
        if len(parts) == 3:
            try:
                d, m, y = int(parts[0]), int(parts[1]), int(parts[2])
                if y < 100:
                    y += 2000
                date(y, m, d)
                return (y, m, d)
            except ValueError:
                pass
    if "-" in s:
        parts = s.split("-")
        if len(parts) == 3:
            try:
                y, m, d = int(parts[0]), int(parts[1]), int(parts[2])
                date(y, m, d)
                return (y, m, d)
            except ValueError:
                pass
    return (9999, 12, 31)


def parse_ledger_date_str(raw: Optional[str]) -> str:
    s = str(raw or "").strip()
    if "/" in s:
        parts = s.split("/")
        if len(parts) == 3:
            return f"{parts[2]}-{parts[1].zfill(2)}-{parts[0].zfill(2)}"
    if "-" in s:
        return s.split("T")[0].split(" ")[0]
    return datetime.utcnow().strftime("%Y-%m-%d")


def format_display_date(raw: Optional[str]) -> str:
    s = str(raw or "").strip()
    if not s:
        return ""
    if "/" in s:
        parts = s.split("/")
        if len(parts) == 3:
            return f"{parts[0].zfill(2)}/{parts[1].zfill(2)}/{parts[2]}"
    if "-" in s:
        base = s.split("T")[0].split(" ")[0]
        parts = base.split("-")
        if len(parts) == 3 and len(parts[0]) == 4:
            return f"{parts[2].zfill(2)}/{parts[1].zfill(2)}/{parts[0]}"
    return s


def ensure_payment_management_schema(db: Session) -> None:
    """Non-destructively creates invoice_payments and adds new payment-mode / sale_order_date columns."""
    from services.schema_cache import is_guard_done, mark_guard_done, invalidate_schema_cache
    if is_guard_done(db, "payment_management_schema"):
        return
    try:
        bind = db.get_bind()
        insp = inspect(bind)
        tables = set(insp.get_table_names())
        if "purchase_invoices" not in tables:
            models.PurchaseInvoice.__table__.create(bind=bind, checkfirst=True)
        if "purchase_invoice_items" not in tables:
            models.PurchaseInvoiceItem.__table__.create(bind=bind, checkfirst=True)
        if "gst_invoices" not in tables:
            models.GstInvoice.__table__.create(bind=bind, checkfirst=True)
        if "gst_invoice_items" not in tables:
            models.GstInvoiceItem.__table__.create(bind=bind, checkfirst=True)
        if "invoice_payments" not in tables:
            models.InvoicePayment.__table__.create(bind=bind, checkfirst=True)

        tables = set(insp.get_table_names())
        if "gst_invoices" in tables:
            existing_gst_cols = {c["name"] for c in insp.get_columns("gst_invoices")}
            for col_name, col_ddl in (
                ("sale_order_date", "VARCHAR(50)"),
                ("upi_id", "VARCHAR(120)"),
                ("cheque_no", "VARCHAR(80)"),
                ("cheque_date", "VARCHAR(50)"),
                ("reference_no", "VARCHAR(120)"),
            ):
                if col_name not in existing_gst_cols:
                    db.execute(text(f"ALTER TABLE gst_invoices ADD COLUMN {col_name} {col_ddl}"))
            db.flush()

        if "purchase_invoices" in tables:
            existing_pinv_cols = {c["name"] for c in insp.get_columns("purchase_invoices")}
            for col_name, col_ddl in (
                ("vendor_upi_id", "VARCHAR(120)"),
                ("cheque_no", "VARCHAR(80)"),
                ("cheque_date", "VARCHAR(50)"),
                ("reference_no", "VARCHAR(120)"),
            ):
                if col_name not in existing_pinv_cols:
                    db.execute(text(f"ALTER TABLE purchase_invoices ADD COLUMN {col_name} {col_ddl}"))
            db.flush()

        if "product_sub_types" not in tables:
            models.ProductSubType.__table__.create(bind=bind, checkfirst=True)
        for tbl_name, cols_to_add in (
            ("products", (("sub_type_id", "INTEGER"),)),
            ("raw_material_purchases", (("sub_type_id", "INTEGER"), ("sub_type_name", "VARCHAR(120)"))),
            ("invoice_items", (("sub_type_id", "INTEGER"), ("sub_type_name", "VARCHAR(120)"))),
            ("purchase_invoice_items", (("sub_type_id", "INTEGER"), ("sub_type_name", "VARCHAR(120)"))),
            ("gst_invoice_items", (("sub_type_id", "INTEGER"), ("sub_type_name", "VARCHAR(120)"))),
            ("payrolls", (("remarks", "TEXT"),)),
            ("wage_records", (("remarks", "TEXT"),)),
            ("transactions", (("remarks", "TEXT"),)),
            ("gst_invoices", (("remarks", "TEXT"),)),
            ("purchase_invoices", (("remarks", "TEXT"),)),
        ):
            if tbl_name in tables:
                existing_cols = {c["name"] for c in insp.get_columns(tbl_name)}
                for col_name, col_ddl in cols_to_add:
                    if col_name not in existing_cols:
                        db.execute(text(f"ALTER TABLE {tbl_name} ADD COLUMN {col_name} {col_ddl}"))
                db.flush()
        if bind.dialect.name == "mysql" and "gst_invoices" in tables:
            try:
                col_meta = {c["name"]: c for c in insp.get_columns("gst_invoices")}
                rem_type = str(col_meta.get("remarks", {}).get("type", "")).lower()
                if "varchar" in rem_type:
                    db.execute(text("ALTER TABLE gst_invoices MODIFY COLUMN remarks TEXT NULL"))
                    db.flush()
            except Exception:
                pass
        invalidate_schema_cache(bind)
        mark_guard_done(db, "payment_management_schema")
    except Exception:
        # Never block a caller if dialect / permissions disallow DDL after already migrated
        pass


def resolve_payment_account(
    db: Session,
    company_id: int,
    account_id: Optional[int],
    account_name: Optional[str],
) -> Optional[models.Account]:
    if account_id:
        acc = (
            db.query(models.Account)
            .filter(
                models.Account.id == account_id,
                (models.Account.company_id == company_id) | (models.Account.company_id.is_(None)),
            )
            .first()
        )
        if acc:
            return acc
    clean = str(account_name or "").strip()
    if not clean:
        return None
    acc = (
        db.query(models.Account)
        .filter(
            models.Account.name == clean,
            (models.Account.company_id == company_id) | (models.Account.company_id.is_(None)),
        )
        .first()
    )
    if acc:
        return acc
    candidates = (
        db.query(models.Account)
        .filter((models.Account.company_id == company_id) | (models.Account.company_id.is_(None)))
        .all()
    )
    for cand in candidates:
        if (cand.name or "").strip().lower() == clean.lower():
            return cand
    return None


def compute_purchase_invoice_financials(inv: models.PurchaseInvoice) -> Dict[str, Any]:
    grand_p = to_paise(inv.grand_total)
    prev_p = to_paise(inv.previous_paid)
    paid_p = to_paise(inv.paid_amount)
    disc_p = to_paise(inv.discount)
    outstanding_p = max(0, grand_p - prev_p - paid_p - disc_p)
    cum_paid_p = prev_p + paid_p
    raw_status = str(inv.status or "").strip().lower()
    if raw_status in EXCLUDED_STATUSES:
        status = inv.status
    elif outstanding_p <= 1 and grand_p > 0:
        status = "Paid"
    elif cum_paid_p > 1:
        status = "Partial"
    elif disc_p > 0 and outstanding_p <= 1:
        status = "Paid"
    else:
        status = "Unpaid"
    return {
        "grand_total": from_paise(grand_p),
        "previous_paid": from_paise(prev_p),
        "paid_amount": from_paise(paid_p),
        "cumulative_paid": from_paise(cum_paid_p),
        "discount": from_paise(disc_p),
        "outstanding_balance": from_paise(outstanding_p),
        "outstanding_paise": outstanding_p,
        "status": status,
    }


def compute_gst_invoice_financials(inv: models.GstInvoice) -> Dict[str, Any]:
    grand_p = to_paise(inv.grand_total)
    paid_p = to_paise(inv.paid_amount)
    disc_p = to_paise(inv.discount)
    outstanding_p = max(0, grand_p - paid_p - disc_p)
    raw_status = str(inv.status or "").strip().lower()
    if raw_status in EXCLUDED_STATUSES:
        status = inv.status
    elif grand_p > 0 and paid_p > grand_p + 1:
        status = "Overpaid"
    elif outstanding_p <= 1 and grand_p > 0:
        status = "Paid"
    elif paid_p > 1:
        status = "Partial"
    elif disc_p > 0 and outstanding_p <= 1:
        status = "Paid"
    else:
        status = "Unpaid"
    return {
        "grand_total": from_paise(grand_p),
        "previous_paid": from_paise(paid_p),
        "paid_amount": from_paise(paid_p),
        "cumulative_paid": from_paise(paid_p),
        "discount": from_paise(disc_p),
        "outstanding_balance": from_paise(outstanding_p),
        "outstanding_paise": outstanding_p,
        "status": status,
    }


def allocate_oldest_first_paise(
    balances_paise: List[int],
    total_payment_paise: int,
    total_discount_paise: int,
) -> List[Tuple[int, int]]:
    """
    Decimal/paise-safe allocation:
    1) Allocates cash payment oldest-first across eligible invoices.
    2) Allocates total discount backwards starting from the last invoice that still
       has an outstanding balance after payment allocation.
    Never allocates discount to invoices already settled (0 remaining after payment).
    """
    if total_payment_paise < 0 or total_discount_paise < 0:
        raise HTTPException(status_code=400, detail="Payment and discount amounts cannot be negative.")
    total_available = sum(max(0, b) for b in balances_paise)
    if total_payment_paise > total_available:
        raise HTTPException(
            status_code=400,
            detail=f"Total payment (Rs.{from_paise(total_payment_paise):.2f}) exceeds combined outstanding balance (Rs.{from_paise(total_available):.2f}).",
        )

    rem_pay = total_payment_paise
    payments: List[int] = []
    rem_after_pay: List[int] = []
    for bal in balances_paise:
        safe_bal = max(0, bal)
        p = min(rem_pay, safe_bal)
        rem_pay -= p
        payments.append(p)
        rem_after_pay.append(safe_bal - p)

    total_after_pay = sum(rem_after_pay)
    if total_discount_paise > 0:
        if total_after_pay <= 0:
            raise HTTPException(
                status_code=400,
                detail="All selected invoices are already fully paid after payment allocation. Discount cannot be applied.",
            )
        if total_discount_paise > total_after_pay:
            raise HTTPException(
                status_code=400,
                detail=f"Total discount (Rs.{from_paise(total_discount_paise):.2f}) exceeds remaining balance after payment (Rs.{from_paise(total_after_pay):.2f}).",
            )

    rem_disc = total_discount_paise
    discounts: List[int] = [0] * len(balances_paise)
    for i in range(len(balances_paise) - 1, -1, -1):
        if rem_disc <= 0:
            break
        avail = rem_after_pay[i]
        if avail <= 0:
            continue
        d = min(rem_disc, avail)
        discounts[i] = d
        rem_disc -= d

    return [(payments[i], discounts[i]) for i in range(len(balances_paise))]


def serialize_invoice_payment(pay: models.InvoicePayment) -> dict:
    return {
        "id": pay.id,
        "company_id": pay.company_id,
        "invoice_type": pay.invoice_type,
        "invoice_id": pay.invoice_id,
        "source_order_id": pay.source_order_id,
        "party_type": pay.party_type,
        "party_id": pay.party_id,
        "party_name": pay.party_name,
        "invoice_no": pay.invoice_no,
        "bulk_payment_ref": pay.bulk_payment_ref,
        "payment_date": pay.payment_date,
        "amount": pay.amount,
        "discount_amount": pay.discount_amount,
        "payment_account_id": pay.payment_account_id,
        "payment_account": pay.payment_account,
        "payment_mode": pay.payment_mode,
        "reference_no": pay.reference_no,
        "upi_id": pay.upi_id,
        "cheque_no": pay.cheque_no,
        "cheque_date": pay.cheque_date,
        "bank_details": pay.bank_details,
        "remarks": pay.remarks,
        "target": "opening_balance" if str(pay.invoice_type or "").lower() == "opening_balance" else "invoice",
        "ledger_transaction_id": pay.ledger_transaction_id,
        "idempotency_key": pay.idempotency_key,
        "created_by": pay.created_by,
        "created_at": pay.created_at,
    }


def _sync_purchase_order_from_invoices(db: Session, purchase_id: Optional[int], company_id: int) -> None:
    if not purchase_id:
        return
    purchase = (
        db.query(models.RawMaterialPurchase)
        .filter(
            models.RawMaterialPurchase.id == purchase_id,
            (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)),
        )
        .first()
    )
    if not purchase:
        return

    linked = (
        db.query(models.PurchaseInvoice)
        .filter(
            models.PurchaseInvoice.purchase_id == purchase_id,
            (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
        )
        .order_by(models.PurchaseInvoice.id.asc())
        .all()
    )
    active = [
        inv for inv in linked
        if str(inv.status or "").strip().lower() not in EXCLUDED_STATUSES
    ]
    cum_paid_p = sum(to_paise(inv.paid_amount) for inv in active if to_paise(inv.paid_amount) > 0)
    sum_disc_p = sum(to_paise(inv.discount) for inv in active if to_paise(inv.discount) > 0)
    max_grand_p = max([to_paise(inv.grand_total) for inv in active] or [0])
    last_inv = active[-1] if active else None

    orig_total_p = max_grand_p if max_grand_p > 0 else to_paise(purchase.cost)
    rem_p = max(0, orig_total_p - cum_paid_p - sum_disc_p)
    if rem_p <= 1 and orig_total_p > 0:
        status = "Paid"
    elif cum_paid_p > 1:
        status = "Partial"
    else:
        status = "Unpaid"

    purchase.paid_amount = from_paise(cum_paid_p)
    purchase.discount = from_paise(sum_disc_p)
    purchase.payment_status = status
    if last_inv and last_inv.payment_account:
        purchase.payment_account = last_inv.payment_account
    if last_inv and last_inv.payment_date:
        purchase.payment_date = last_inv.payment_date


def _sync_sale_order_from_gst_invoices(db: Session, sale_id: Optional[int], company_id: int) -> None:
    if not sale_id:
        return
    sale = (
        db.query(models.Invoice)
        .filter(
            models.Invoice.id == sale_id,
            (models.Invoice.company_id == company_id) | (models.Invoice.company_id.is_(None)),
        )
        .first()
    )
    if not sale:
        return

    linked = (
        db.query(models.GstInvoice)
        .filter(
            models.GstInvoice.sale_id == sale_id,
            (models.GstInvoice.company_id == company_id) | (models.GstInvoice.company_id.is_(None)),
        )
        .order_by(models.GstInvoice.id.asc())
        .all()
    )
    active = [
        gi for gi in linked
        if str(gi.status or "").strip().lower() not in EXCLUDED_STATUSES
    ]
    cum_paid_p = sum(to_paise(gi.paid_amount) for gi in active if to_paise(gi.paid_amount) > 0)
    sum_disc_p = sum(to_paise(gi.discount) for gi in active if to_paise(gi.discount) > 0)
    max_grand_p = max([to_paise(gi.grand_total) for gi in active] or [0])
    last_gi = active[-1] if active else None

    orig_total_p = max_grand_p if max_grand_p > 0 else to_paise(sale.total_amount)
    rem_p = max(0, orig_total_p - cum_paid_p - sum_disc_p)
    if orig_total_p > 0 and cum_paid_p > orig_total_p + 1:
        status = "Overpaid"
    elif rem_p <= 1 and orig_total_p > 0:
        status = "Paid"
    elif cum_paid_p > 1:
        status = "Partial"
    else:
        status = "Unpaid"

    sale.paid_amount = from_paise(cum_paid_p)
    sale.discount = from_paise(sum_disc_p)
    sale.payment_status = status
    if last_gi and last_gi.payment_account:
        sale.payment_account = last_gi.payment_account


TERMINAL_EXCLUDED_INVOICE_STATUSES = {
    "cancelled",
    "void",
    "reversed",
    "deleted",
    "rejected",
}


def sync_gst_invoice_from_sales_order(
    db: Session,
    sale_order: models.Invoice,
    *,
    company_id: int,
    current_user: Optional[models.User] = None,
    reg_db: Optional[Session] = None,
) -> Optional[models.GstInvoice]:
    """
    Synchronizes an existing linked `GstInvoice` (+ `GstInvoiceItem`s) when its parent
    Sales Order (`models.Invoice`) is edited, inside the caller's database transaction.
    Preserves invoice identity/number, recorded payment history, payment references,
    GST rates, HSN codes, and freight/loading settings while updating line items and totals.
    """
    ensure_payment_management_schema(db)

    linked_all = (
        db.query(models.GstInvoice)
        .filter(
            models.GstInvoice.sale_id == sale_order.id,
            (models.GstInvoice.company_id == company_id) | (models.GstInvoice.company_id.is_(None)),
        )
        .order_by(models.GstInvoice.id.asc())
        .all()
    )
    active = [
        gi
        for gi in linked_all
        if str(gi.status or "").strip().lower() not in TERMINAL_EXCLUDED_INVOICE_STATUSES
    ]
    if not active:
        return None

    if len(active) > 1:
        raise HTTPException(
            status_code=409,
            detail=(
                "This Sales Order is linked to multiple Sales Invoices. "
                "Edit the individual Sales Invoices directly so split billing and payment allocations stay accurate."
            ),
        )

    gi = active[0]
    VerificationLockGuard.check_mutation_allowed(
        db=db, current_user=current_user, entity_type="gst_invoices", entity_id=gi.id
    ) if current_user is not None else None

    old_items = (
        db.query(models.GstInvoiceItem)
        .filter(models.GstInvoiceItem.invoice_id == gi.id)
        .order_by(models.GstInvoiceItem.s_no.asc())
        .all()
    )
    before_state = {
        "invoice_no": gi.invoice_no,
        "subtotal": float(gi.subtotal or 0.0),
        "taxable_amount": float(gi.taxable_amount or 0.0),
        "cgst_amount": float(gi.cgst_amount or 0.0),
        "sgst_amount": float(gi.sgst_amount or 0.0),
        "igst_amount": float(gi.igst_amount or 0.0),
        "round_off": float(gi.round_off or 0.0),
        "grand_total": float(gi.grand_total or 0.0),
        "paid_amount": float(gi.paid_amount or 0.0),
        "balance_amount": float(gi.balance_amount or 0.0),
        "status": gi.status,
    }

    if getattr(sale_order, "date", None) is not None:
        dt_val = sale_order.date
        gi.sale_order_date = (
            dt_val.strftime("%d/%m/%Y") if hasattr(dt_val, "strftime") else format_display_date(str(dt_val))
        )

    sale_items = list(getattr(sale_order, "items", None) or [])
    is_inter = bool(int(gi.is_inter_state or 0)) or any(
        float(it.igst_rate or 0.0) > 0 for it in old_items
    )

    total_item_subtotal = 0.0
    total_cgst = 0.0
    total_sgst = 0.0
    total_igst = 0.0
    sum_so_item_amounts = 0.0

    if sale_items:
        used_old_indices: set[int] = set()
        new_gst_items: List[models.GstInvoiceItem] = []

        for idx, so_it in enumerate(sale_items, start=1):
            prod = (
                db.query(models.Product)
                .filter(models.Product.id == so_it.product_id)
                .first()
                if getattr(so_it, "product_id", None)
                else None
            )
            desc = (prod.name if prod and prod.name else f"Item #{idx}").strip()
            sub_id = getattr(so_it, "sub_type_id", None)
            sub_name = getattr(so_it, "sub_type_name", None)
            if sub_id and not sub_name:
                sub_obj = db.query(models.ProductSubType).filter(models.ProductSubType.id == sub_id).first()
                if sub_obj:
                    sub_name = sub_obj.name

            # Match existing GST item metadata (HSN, GST rate, line discount)
            matched_old: Optional[models.GstInvoiceItem] = None
            for o_idx, old_it in enumerate(old_items):
                if o_idx in used_old_indices:
                    continue
                if sub_id is not None and getattr(old_it, "sub_type_id", None) == sub_id and (old_it.description or "").strip().lower() == desc.lower():
                    matched_old = old_it
                    used_old_indices.add(o_idx)
                    break
            if matched_old is None:
                for o_idx, old_it in enumerate(old_items):
                    if o_idx in used_old_indices:
                        continue
                    if (old_it.description or "").strip().lower() == desc.lower():
                        matched_old = old_it
                        used_old_indices.add(o_idx)
                        break
            if matched_old is None and len(sale_items) == 1 and len(old_items) == 1 and 0 not in used_old_indices:
                matched_old = old_items[0]
                used_old_indices.add(0)

            hsn_val = (
                (matched_old.hsn if matched_old and matched_old.hsn else "")
                or (getattr(prod, "hsn_code", None) if prod else "")
                or ""
            )
            item_disc = round(float(matched_old.discount or 0.0), 2) if matched_old else 0.0
            if matched_old is not None:
                item_gst_rate = round(
                    float(matched_old.cgst_rate or 0.0)
                    + float(matched_old.sgst_rate or 0.0)
                    + float(matched_old.igst_rate or 0.0),
                    4,
                )
            else:
                prod_gst = float(getattr(prod, "gst_rate", 0.0) or 0.0) if prod else 0.0
                item_gst_rate = prod_gst if prod_gst > 0 else float(gi.gst_rate or 0.0)

            line_amount = round(float(so_it.amount or 0.0), 2)
            sum_so_item_amounts += line_amount
            item_taxable = round(max(0.0, line_amount - item_disc), 2)
            tax_amt = item_taxable * (item_gst_rate / 100.0)
            if is_inter:
                cgst_r, sgst_r, igst_r = 0.0, 0.0, item_gst_rate
                cgst_a, sgst_a, igst_a = 0.0, 0.0, tax_amt
            else:
                cgst_r, sgst_r, igst_r = item_gst_rate / 2.0, item_gst_rate / 2.0, 0.0
                cgst_a, sgst_a, igst_a = tax_amt / 2.0, tax_amt / 2.0, 0.0

            item_total = round(item_taxable + cgst_a + sgst_a + igst_a, 2)
            total_item_subtotal += item_taxable
            total_cgst += cgst_a
            total_sgst += sgst_a
            total_igst += igst_a

            sec_qty_val = getattr(so_it, "secondary_quantity", None)
            new_gst_items.append(
                models.GstInvoiceItem(
                    company_id=gi.company_id or company_id,
                    invoice_id=gi.id,
                    s_no=idx,
                    description=desc,
                    hsn=hsn_val,
                    qty=float(so_it.quantity or 0.0),
                    rate=float(so_it.price_per_unit or 0.0),
                    amount=line_amount,
                    unit=so_it.unit_type or (prod.primary_unit if prod and prod.primary_unit else "") or "KG",
                    discount=item_disc,
                    taxable_amount=item_taxable,
                    cgst_rate=round(cgst_r, 4),
                    cgst_amount=round(cgst_a, 4),
                    sgst_rate=round(sgst_r, 4),
                    sgst_amount=round(sgst_a, 4),
                    igst_rate=round(igst_r, 4),
                    igst_amount=round(igst_a, 4),
                    item_total=item_total,
                    unit_type=so_it.unit_type or (prod.primary_unit if prod and prod.primary_unit else "") or "KG",
                    secondary_quantity=(
                        f"{sec_qty_val:g}" if isinstance(sec_qty_val, (int, float)) else (str(sec_qty_val) if sec_qty_val is not None else "")
                    ),
                    secondary_unit=getattr(so_it, "secondary_unit", None) or "",
                    sub_type_id=sub_id,
                    sub_type_name=sub_name,
                )
            )

        db.query(models.GstInvoiceItem).filter(models.GstInvoiceItem.invoice_id == gi.id).delete()
        for new_it in new_gst_items:
            db.add(new_it)
    elif len(old_items) == 1:
        # Order edited with total_amount only (no InvoiceItem rows): sync the single GST item proportionally
        only_it = old_items[0]
        new_sub = round(float(sale_order.total_amount or 0.0), 2)
        qty_v = float(only_it.qty or 0.0)
        only_it.amount = new_sub
        if qty_v > 0:
            only_it.rate = round(new_sub / qty_v, 4)
        item_disc = round(float(only_it.discount or 0.0), 2)
        item_taxable = round(max(0.0, new_sub - item_disc), 2)
        item_gst_rate = float(only_it.cgst_rate or 0.0) + float(only_it.sgst_rate or 0.0) + float(only_it.igst_rate or 0.0)
        tax_amt = item_taxable * (item_gst_rate / 100.0)
        if is_inter:
            cgst_a, sgst_a, igst_a = 0.0, 0.0, tax_amt
        else:
            cgst_a, sgst_a, igst_a = tax_amt / 2.0, tax_amt / 2.0, 0.0
        only_it.taxable_amount = item_taxable
        only_it.cgst_amount = round(cgst_a, 4)
        only_it.sgst_amount = round(sgst_a, 4)
        only_it.igst_amount = round(igst_a, 4)
        only_it.item_total = round(item_taxable + cgst_a + sgst_a + igst_a, 2)
        total_item_subtotal = item_taxable
        total_cgst = cgst_a
        total_sgst = sgst_a
        total_igst = igst_a
    else:
        total_item_subtotal = round(float(sale_order.total_amount or 0.0), 2)
        g_rate = float(gi.gst_rate or 0.0)
        tax_amt = total_item_subtotal * (g_rate / 100.0)
        if is_inter:
            total_igst = tax_amt
        else:
            total_cgst = tax_amt / 2.0
            total_sgst = tax_amt / 2.0

    fb_low = str(gi.freight_paid_by or "Buyer").strip().lower()
    charges_enabled = fb_low != "none"
    eff_load = round(float(gi.loading_charges or 0.0), 2) if charges_enabled else 0.0
    eff_freight = round(float(gi.freight_charges or 0.0), 2) if charges_enabled else 0.0
    transport = eff_load + eff_freight
    add_charges = fb_low == "seller"
    deduct_charges = fb_low == "buyer"

    taxable_amount = round(total_item_subtotal + (transport if add_charges else 0.0), 2)
    freight_gst_rate = float(gi.gst_rate or 0.0)
    if add_charges and transport > 0 and freight_gst_rate > 0:
        f_tax = transport * (freight_gst_rate / 100.0)
        if is_inter:
            total_igst += f_tax
        else:
            total_cgst += f_tax / 2.0
            total_sgst += f_tax / 2.0

    gst_sum = total_cgst + total_sgst + total_igst
    if add_charges:
        raw_total = total_item_subtotal + transport + gst_sum
    elif deduct_charges:
        raw_total = max(0.0, total_item_subtotal + gst_sum - transport)
    else:
        raw_total = total_item_subtotal + gst_sum

    from services.rounding_service import resolve_invoice_total_with_rule

    # Preserve manual Sales Order total override when there is no extra tax/freight adjustment
    so_total_val = round(float(sale_order.total_amount or 0.0), 2)
    auto_gt, auto_ro = resolve_invoice_total_with_rule(
        reg_db,
        gi.company_id or company_id,
        is_purchase=False,
        payload={"raw_total": raw_total, "apply_round_off": True},
        fallback_raw_total=raw_total,
    )
    if (
        sale_items
        and abs(sum_so_item_amounts - so_total_val) > 0.01
        and abs(raw_total - sum_so_item_amounts) < 0.01
        and gst_sum < 0.01
        and transport < 0.01
    ):
        resolved_gt = so_total_val
        resolved_ro = round(resolved_gt - raw_total, 2)
    else:
        resolved_gt, resolved_ro = auto_gt, auto_ro

    # Enforce existing payment-history guard BEFORE modifying balances
    rec_paid_p, _rec_disc_p, pay_cnt = validate_invoice_edit_against_payment_history(
        db,
        is_purchase=False,
        invoice_id=gi.id,
        new_grand_total=resolved_gt,
        new_paid_amount=float(gi.paid_amount or 0.0),
        new_discount=float(gi.discount or 0.0),
        company_id=gi.company_id or company_id,
    )

    gi.subtotal = round(total_item_subtotal, 2)
    gi.taxable_amount = round(taxable_amount, 2)
    gi.cgst_amount = round(total_cgst, 2)
    gi.sgst_amount = round(total_sgst, 2)
    gi.igst_amount = round(total_igst, 2)
    gi.round_off = round(resolved_ro, 2)
    gi.grand_total = round(resolved_gt, 2)

    fin = compute_gst_invoice_financials(gi)
    gi.balance_amount = fin["outstanding_balance"]
    if str(gi.status or "").strip().lower() != "draft":
        gi.status = fin["status"]

    db.flush()

    if current_user is not None:
        VerificationLockGuard.apply_post_mutation_transition("gst_invoices", gi.id)
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="UPDATE",
            entity_type="gst_invoices",
            entity_id=gi.id,
            company_id=gi.company_id or company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
            after_state={
                "invoice_no": gi.invoice_no,
                "synced_from_sale_order_id": sale_order.id,
                "subtotal": gi.subtotal,
                "taxable_amount": gi.taxable_amount,
                "cgst_amount": gi.cgst_amount,
                "sgst_amount": gi.sgst_amount,
                "igst_amount": gi.igst_amount,
                "round_off": gi.round_off,
                "grand_total": gi.grand_total,
                "paid_amount": gi.paid_amount,
                "balance_amount": gi.balance_amount,
                "status": gi.status,
                "recorded_payment_total": from_paise(rec_paid_p),
                "payment_history_count": pay_cnt,
            },
        )
    return gi


def resolve_eligible_purchase_invoices(
    db: Session,
    company_id: int,
    vendor_id: int,
) -> Dict[str, Any]:
    ensure_payment_management_schema(db)
    vendor = (
        db.query(models.Vendor)
        .filter(
            models.Vendor.id == vendor_id,
            (models.Vendor.company_id == company_id) | (models.Vendor.company_id.is_(None)),
        )
        .first()
    )
    if not vendor:
        raise HTTPException(status_code=404, detail="Vendor not found in this company.")

    invs = (
        db.query(models.PurchaseInvoice)
        .filter(
            models.PurchaseInvoice.vendor_id == vendor_id,
            (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
        )
        .all()
    )

    valid_purchase_ids = {
        int(r[0])
        for r in db.query(models.RawMaterialPurchase.id)
        .filter((models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)))
        .all()
    }

    eligible: List[Dict[str, Any]] = []
    for inv in invs:
        inv_no = str(inv.invoice_no or "").strip()
        if not inv_no:
            continue
        raw_status = str(inv.status or "").strip().lower()
        if raw_status in (EXCLUDED_STATUSES | {"paid"}):
            continue
        if inv.purchase_id is not None and int(inv.purchase_id) not in valid_purchase_ids:
            continue
        fin = compute_purchase_invoice_financials(inv)
        if str(fin["status"] or "").strip().lower() in (EXCLUDED_STATUSES | {"paid"}):
            continue
        if fin["grand_total"] <= 0.0 or fin["outstanding_paise"] <= 1:
            continue
        items = (
            db.query(models.PurchaseInvoiceItem)
            .filter(models.PurchaseInvoiceItem.purchase_invoice_id == inv.id)
            .order_by(models.PurchaseInvoiceItem.s_no.asc())
            .all()
        )
        if not items:
            continue
        eligible.append(
            {
                "id": inv.id,
                "invoice_type": "purchase_invoice",
                "invoice_no": inv_no,
                "invoice_date": inv.invoice_date or "",
                "order_date": inv.purchase_date or inv.invoice_date or "",
                "purchase_id": inv.purchase_id,
                "vendor_id": inv.vendor_id,
                "party_name": vendor.name,
                "grand_total": fin["grand_total"],
                "previous_paid": fin["cumulative_paid"],
                "paid_amount": fin["paid_amount"],
                "discount": fin["discount"],
                "existing_discount": fin["discount"],
                "outstanding_balance": fin["outstanding_balance"],
                "status": fin["status"],
                "sort_key": parse_date_sort_key(inv.invoice_date or inv.purchase_date),
                "items": [
                    {
                        "id": it.id,
                        "description": it.description or "Raw Material",
                        "sub_type_id": getattr(it, "sub_type_id", None),
                        "sub_type_name": getattr(it, "sub_type_name", None),
                        "amount": round(float(it.amount or 0.0), 2),
                        "qty": it.primary_qty,
                        "unit": it.primary_unit or "",
                    }
                    for it in items
                ],
            }
        )

    eligible.sort(key=lambda r: (r["sort_key"], r["id"]))
    for row in eligible:
        row.pop("sort_key", None)

    period_bal = None
    try:
        from services.financial_period_service import get_invoice_party_period_summary
        period_bal = get_invoice_party_period_summary(
            db,
            company_id=company_id,
            entity_type="vendor",
            entity_id=vendor.id,
            party_name=vendor.name,
            party_gstin=vendor.gstin,
            invoice_id=None,
            invoice_grand_total=0.0,
        )
    except Exception:
        period_bal = None

    return {
        "party_type": "vendor",
        "party_id": vendor.id,
        "party_name": vendor.name,
        "vendor": {
            "id": vendor.id,
            "name": vendor.name,
            "gstin": vendor.gstin or "",
            "state": vendor.state or "",
            "bank_accounts": vendor.bank_accounts,
            "upi_ids": vendor.upi_ids,
        },
        **({"period_balance": period_bal} if period_bal is not None else {}),
        "invoices": eligible,
    }


def _gst_invoice_matches_client(
    gi: models.GstInvoice,
    client_id: int,
    client_name_lower: str,
    client_gstin_lower: str,
    client_sale_ids: set[int],
    matching_gst_customer_ids: set[int],
    gst_customers_by_id: dict[int, models.GstCustomer],
) -> bool:
    if gi.sale_id is not None:
        if gi.sale_id in client_sale_ids:
            return True
        # When linked to a sale whose client_id is known and differs, do not cross-mix
        return False

    if gi.customer_id is not None and gi.customer_id in matching_gst_customer_ids:
        return True

    if gi.customer_snapshot:
        try:
            snap = json.loads(gi.customer_snapshot)
            if isinstance(snap, dict):
                snap_cid = snap.get("client_id")
                if snap_cid is not None and str(snap_cid).isdigit() and int(snap_cid) == client_id:
                    return True
                s_name = str(snap.get("name_board") or snap.get("company_name") or "").strip().lower()
                s_gst = str(snap.get("gstin") or "").strip().lower()
                if client_name_lower and s_name == client_name_lower:
                    return True
                if client_gstin_lower and s_gst and s_gst == client_gstin_lower:
                    return True
                if s_name or s_gst:
                    return False
        except Exception:
            pass

    if gi.customer_id is not None and gi.customer_id in gst_customers_by_id:
        gc = gst_customers_by_id[gi.customer_id]
        gc_name = str(gc.name_board or "").strip().lower()
        gc_gst = str(gc.gstin or "").strip().lower()
        if client_name_lower and gc_name == client_name_lower:
            return True
        if client_gstin_lower and gc_gst and gc_gst == client_gstin_lower:
            return True
    return False


def resolve_eligible_sales_invoices(
    db: Session,
    company_id: int,
    client_id: int,
) -> Dict[str, Any]:
    ensure_payment_management_schema(db)
    client_obj = (
        db.query(models.Client)
        .filter(
            models.Client.id == client_id,
            (models.Client.company_id == company_id) | (models.Client.company_id.is_(None)),
        )
        .first()
    )
    if not client_obj:
        raise HTTPException(status_code=404, detail="Client not found in this company.")

    c_name = str(client_obj.company_name or "").strip().lower()
    c_gst = str(client_obj.gstin or "").strip().lower()

    client_sales = (
        db.query(models.Invoice.id)
        .filter(
            models.Invoice.client_id == client_id,
            (models.Invoice.company_id == company_id) | (models.Invoice.company_id.is_(None)),
        )
        .all()
    )
    client_sale_ids = {int(row[0]) for row in client_sales}

    gst_customers = (
        db.query(models.GstCustomer)
        .filter((models.GstCustomer.company_id == company_id) | (models.GstCustomer.company_id.is_(None)))
        .all()
    )
    gst_customers_by_id = {gc.id: gc for gc in gst_customers}
    matching_gc_ids = {
        gc.id
        for gc in gst_customers
        if (c_name and str(gc.name_board or "").strip().lower() == c_name)
        or (c_gst and str(gc.gstin or "").strip().lower() == c_gst)
    }

    invs = (
        db.query(models.GstInvoice)
        .filter((models.GstInvoice.company_id == company_id) | (models.GstInvoice.company_id.is_(None)))
        .all()
    )

    eligible: List[Dict[str, Any]] = []
    for gi in invs:
        inv_no = str(gi.invoice_no or "").strip()
        if not inv_no:
            continue
        raw_status = str(gi.status or "").strip().lower()
        if raw_status in (EXCLUDED_STATUSES | {"paid"}):
            continue
        if not _gst_invoice_matches_client(
            gi, client_id, c_name, c_gst, client_sale_ids, matching_gc_ids, gst_customers_by_id
        ):
            continue
        fin = compute_gst_invoice_financials(gi)
        if str(fin["status"] or "").strip().lower() in (EXCLUDED_STATUSES | {"paid"}):
            continue
        if fin["grand_total"] <= 0.0 or fin["outstanding_paise"] <= 1:
            continue
        items = (
            db.query(models.GstInvoiceItem)
            .filter(models.GstInvoiceItem.invoice_id == gi.id)
            .order_by(models.GstInvoiceItem.s_no.asc())
            .all()
        )
        if not items:
            continue
        eligible.append(
            {
                "id": gi.id,
                "invoice_type": "gst_invoice",
                "invoice_no": inv_no,
                "invoice_date": gi.date or "",
                "order_date": gi.sale_order_date or gi.date or "",
                "sale_id": gi.sale_id,
                "client_id": client_id,
                "party_name": client_obj.company_name,
                "grand_total": fin["grand_total"],
                "previous_paid": fin["cumulative_paid"],
                "paid_amount": fin["paid_amount"],
                "discount": fin["discount"],
                "existing_discount": fin["discount"],
                "outstanding_balance": fin["outstanding_balance"],
                "status": fin["status"],
                "sort_key": parse_date_sort_key(gi.date or gi.sale_order_date),
                "items": [
                    {
                        "id": it.id,
                        "description": it.description or "Item",
                        "sub_type_id": getattr(it, "sub_type_id", None),
                        "sub_type_name": getattr(it, "sub_type_name", None),
                        "amount": round(float(it.amount or 0.0), 2),
                        "qty": it.qty,
                        "unit": it.unit or "",
                    }
                    for it in items
                ],
            }
        )

    eligible.sort(key=lambda r: (r["sort_key"], r["id"]))
    for row in eligible:
        row.pop("sort_key", None)

    period_bal = None
    try:
        from services.financial_period_service import get_invoice_party_period_summary
        period_bal = get_invoice_party_period_summary(
            db,
            company_id=company_id,
            entity_type="client",
            entity_id=client_obj.id,
            party_name=client_obj.company_name,
            party_gstin=client_obj.gstin,
            invoice_id=None,
            invoice_grand_total=0.0,
        )
    except Exception:
        period_bal = None

    return {
        "party_type": "client",
        "party_id": client_obj.id,
        "party_name": client_obj.company_name,
        "client": {
            "id": client_obj.id,
            "company_name": client_obj.company_name,
            "gstin": client_obj.gstin or "",
            "state": client_obj.state or "",
            "bank_accounts": client_obj.bank_accounts,
            "upi_ids": client_obj.upi_ids,
        },
        **({"period_balance": period_bal} if period_bal is not None else {}),
        "invoices": eligible,
    }


def _create_ledger_txn_for_payment(
    db: Session,
    *,
    company_id: int,
    inv_pay: models.InvoicePayment,
    is_purchase: bool,
    pay_acc: models.Account,
    current_user: models.User,
    reg_db: Optional[Session],
) -> models.Transaction:
    txn_date = parse_ledger_date_str(inv_pay.payment_date)
    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    offline_id = f"INVPAY_{inv_pay.id}"
    disc_note = (
        f" | Discount: Rs.{inv_pay.discount_amount:.2f}"
        if (inv_pay.discount_amount or 0) > 0
        else ""
    )
    ref_note = f" | Ref: {inv_pay.reference_no}" if inv_pay.reference_no else ""
    bulk_note = f" | Bulk: {inv_pay.bulk_payment_ref}" if inv_pay.bulk_payment_ref else ""
    rem_clean = str(getattr(inv_pay, "remarks", None) or "").strip()
    rem_note = f" | Remark: {rem_clean}" if rem_clean else ""

    if is_purchase:
        source_mod = "PURCHASE_INVOICE"
        source_sec = "PURCHASE_INVOICE"
        source_txn_type = "PURCHASE_INVOICE_PAYMENT"
        txn_type = "Debit"
        module = "Purchase"
        category = "Raw Material"
        subcat = inv_pay.payment_mode or "Purchase Invoice Payment"
        desc = f"Payment for Purchase Invoice {inv_pay.invoice_no or ''} - {inv_pay.party_name or ''}{disc_note}{bulk_note}{rem_note}".strip()
    else:
        source_mod = "GST_INVOICE"
        source_sec = "GST_INVOICE"
        source_txn_type = "GST_INVOICE_PAYMENT"
        txn_type = "Credit"
        module = "Sales"
        category = "Sale Payment" if inv_pay.source_order_id else "Invoice Payment"
        subcat = inv_pay.payment_mode or "Sales Invoice Payment"
        desc = f"Receipt for Sales Invoice {inv_pay.invoice_no or ''} - {inv_pay.party_name or ''}{disc_note}{bulk_note}{rem_note}".strip()

    detail = (
        f"Account: {pay_acc.name}"
        f"{f' ({inv_pay.payment_mode})' if inv_pay.payment_mode else ''}"
        f"{ref_note}{disc_note}{bulk_note}{rem_note}"
    ).strip()

    txn = models.Transaction(
        company_id=company_id,
        offline_id=offline_id,
        txn_date=txn_date,
        txn_type=txn_type,
        module=module,
        category=category,
        subcategory=subcat,
        payment_account=pay_acc.name,
        amount=round(float(inv_pay.amount or 0.0), 2),
        related_record_id=inv_pay.invoice_id,
        reference=inv_pay.reference_no or inv_pay.invoice_no,
        description=desc,
        detail=detail,
        remarks=rem_clean or None,
        source_module=source_mod,
        source_section=source_sec,
        source_record_id=inv_pay.invoice_id,
        source_transaction_type=source_txn_type,
        created_at=now_str,
        updated_at=now_str,
    )
    db.add(txn)
    db.flush()
    inv_pay.ledger_transaction_id = txn.id
    db.flush()

    recalculate_account_balance_common_aware(
        db,
        company_id,
        account_name=pay_acc.name,
        account_id=pay_acc.id,
        reg_db=reg_db,
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="CREATE",
        entity_type="transactions",
        entity_id=txn.id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={
            "txn_date": txn_date,
            "txn_type": txn_type,
            "payment_account": pay_acc.name,
            "amount": round(float(inv_pay.amount or 0.0), 2),
            "invoice_payment_id": inv_pay.id,
            "invoice_id": inv_pay.invoice_id,
            "bulk_payment_ref": inv_pay.bulk_payment_ref,
        },
    )
    return txn


def _slice_splits_across_targets(
    splits: List[Dict[str, Any]],
    targets: List[Dict[str, Any]],
) -> List[Dict[str, Any]]:
    """
    Distributes multi-account payment splits sequentially across ordered settlement targets
    (e.g. [opening_balance, invoice] or multiple invoices in Bulk Payment), attaching each
    target's discount to its first chunk so every split account and target sums identically.
    """
    if not splits:
        return [
            {
                **t,
                "chunk_pay_p": int(t.get("pay_p") or 0),
                "chunk_disc_p": int(t.get("disc_p") or 0),
                "split": None,
            }
            for t in targets
            if int(t.get("pay_p") or 0) > 0 or int(t.get("disc_p") or 0) > 0
        ]

    rem_splits = [int(s["amount_paise"]) for s in splits]
    split_idx = 0
    chunks: List[Dict[str, Any]] = []

    for t in targets:
        need_pay = int(t.get("pay_p") or 0)
        rem_disc = int(t.get("disc_p") or 0)
        if need_pay <= 0 and rem_disc <= 0:
            continue
        if need_pay <= 0 and rem_disc > 0:
            chunks.append({
                **t,
                "chunk_pay_p": 0,
                "chunk_disc_p": rem_disc,
                "split": None,
            })
            continue

        disc_attached = False
        while need_pay > 0 and split_idx < len(splits):
            avail = rem_splits[split_idx]
            if avail <= 0:
                split_idx += 1
                continue
            take = min(need_pay, avail)
            rem_splits[split_idx] -= take
            need_pay -= take
            c_disc = rem_disc if not disc_attached else 0
            disc_attached = True
            chunks.append({
                **t,
                "chunk_pay_p": take,
                "chunk_disc_p": c_disc,
                "split": splits[split_idx],
            })
            if rem_splits[split_idx] <= 0:
                split_idx += 1

        if need_pay > 0:
            raise HTTPException(
                status_code=400,
                detail="Insufficient payment split allocation for settlement targets.",
            )

    return chunks


def _check_db_idempotency(
    db: Session,
    company_id: int,
    idempotency_key: Optional[str],
    user_id: int,
    payload: dict,
) -> Optional[dict]:
    if not idempotency_key:
        return None
    cached = IdempotencyGuard.check_or_reserve(
        idempotency_key, user_id, payload, tenant_id=company_id
    )
    if cached:
        return cached[1] if isinstance(cached[1], dict) else {"status": "duplicate", "idempotency_key": idempotency_key}

    existing_rows = (
        db.query(models.InvoicePayment)
        .filter(
            (models.InvoicePayment.company_id == company_id) | (models.InvoicePayment.company_id.is_(None)),
            models.InvoicePayment.idempotency_key == idempotency_key,
        )
        .order_by(models.InvoicePayment.id.asc())
        .all()
    )
    if existing_rows:
        return {
            "status": "duplicate",
            "idempotent_replay": True,
            "idempotency_key": idempotency_key,
            "bulk_payment_ref": existing_rows[0].bulk_payment_ref,
            "payments": [serialize_invoice_payment(r) for r in existing_rows],
        }
    return None


def _apply_payment_to_invoice_record(
    db: Session,
    *,
    is_purchase: bool,
    inv: Any,
    pay_p: int,
    disc_p: int,
    party_id: Optional[int],
    party_name: str,
    payment_date: str,
    pay_acc: Optional[models.Account],
    payment_mode: Optional[str],
    reference_no: Optional[str],
    upi_id: Optional[str],
    cheque_no: Optional[str],
    cheque_date: Optional[str],
    bank_details: Optional[str],
    remarks: Optional[str],
    bulk_ref: Optional[str],
    idem_key: Optional[str],
    current_user: models.User,
    company_id: int,
    reg_db: Optional[Session],
) -> Tuple[models.InvoicePayment, Optional[models.Transaction]]:
    inv_type = "purchase_invoice" if is_purchase else "gst_invoice"
    entity_type = "purchase_invoices" if is_purchase else "gst_invoices"

    # Recompute inside lock
    fin = (
        compute_purchase_invoice_financials(inv)
        if is_purchase
        else compute_gst_invoice_financials(inv)
    )
    avail_p = fin["outstanding_paise"]
    if str(fin["status"] or "").strip().lower() in (EXCLUDED_STATUSES | {"paid"}) or avail_p <= 1:
        raise HTTPException(
            status_code=400,
            detail=f"Invoice {getattr(inv, 'invoice_no', inv.id)} is already paid or inactive.",
        )
    if pay_p + disc_p > avail_p:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Allocation Rs.{from_paise(pay_p + disc_p):.2f} exceeds remaining balance "
                f"Rs.{from_paise(avail_p):.2f} on invoice {getattr(inv, 'invoice_no', inv.id)}."
            ),
        )
    if pay_p > 0 and pay_acc is None:
        raise HTTPException(status_code=400, detail="Valid active Payment Account is required when payment amount > 0.")

    before_state = {
        "paid_amount": float(inv.paid_amount or 0.0),
        "discount": float(inv.discount or 0.0),
        "balance_amount": float(inv.balance_amount or 0.0),
        "status": inv.status,
    }

    now_iso = datetime.utcnow().isoformat()
    inv_no = getattr(inv, "invoice_no", None) or (f"PINV-{inv.id}" if is_purchase else f"INV-{inv.id}")
    order_id = getattr(inv, "purchase_id", None) if is_purchase else getattr(inv, "sale_id", None)

    inv_pay = models.InvoicePayment(
        company_id=company_id,
        invoice_type=inv_type,
        invoice_id=inv.id,
        source_order_id=order_id,
        party_type="vendor" if is_purchase else "client",
        party_id=party_id,
        party_name=party_name,
        invoice_no=inv_no,
        bulk_payment_ref=bulk_ref,
        payment_date=payment_date,
        amount=from_paise(pay_p),
        discount_amount=from_paise(disc_p),
        payment_account_id=pay_acc.id if pay_acc else None,
        payment_account=pay_acc.name if pay_acc else None,
        payment_mode=payment_mode,
        reference_no=reference_no,
        upi_id=upi_id,
        cheque_no=cheque_no,
        cheque_date=cheque_date,
        bank_details=bank_details,
        remarks=remarks,
        idempotency_key=idem_key,
        created_by=current_user.id,
        created_at=now_iso,
    )
    db.add(inv_pay)
    db.flush()

    # Update invoice cumulative balances
    inv.paid_amount = from_paise(to_paise(inv.paid_amount) + pay_p)
    inv.discount = from_paise(to_paise(inv.discount) + disc_p)
    if pay_acc is not None:
        inv.payment_account = pay_acc.name
        inv.payment_account_id = pay_acc.id
    if payment_mode:
        inv.payment_account_type = payment_mode
        inv.payment_method = payment_mode
    if is_purchase:
        inv.payment_date = payment_date
    if upi_id:
        if is_purchase:
            inv.vendor_upi_id = upi_id
        else:
            inv.upi_id = upi_id
    if cheque_no:
        inv.cheque_no = cheque_no
    if cheque_date:
        inv.cheque_date = cheque_date
    if reference_no:
        inv.reference_no = reference_no
    if bank_details:
        inv.bank_details = bank_details
    if remarks and str(remarks).strip():
        inv.remarks = append_remark(getattr(inv, "remarks", None), remarks)

    new_fin = (
        compute_purchase_invoice_financials(inv)
        if is_purchase
        else compute_gst_invoice_financials(inv)
    )
    inv.balance_amount = new_fin["outstanding_balance"]
    inv.status = new_fin["status"]
    db.flush()

    txn = None
    if pay_p > 0 and pay_acc is not None:
        txn = _create_ledger_txn_for_payment(
            db,
            company_id=company_id,
            inv_pay=inv_pay,
            is_purchase=is_purchase,
            pay_acc=pay_acc,
            current_user=current_user,
            reg_db=reg_db,
        )

    if is_purchase:
        _sync_purchase_order_from_invoices(db, getattr(inv, "purchase_id", None), company_id)
    else:
        _sync_sale_order_from_gst_invoices(db, getattr(inv, "sale_id", None), company_id)

    VerificationLockGuard.apply_post_mutation_transition(entity_type, inv.id)
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="PAYMENT",
        entity_type=entity_type,
        entity_id=inv.id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
        after_state={
            "paid_amount": inv.paid_amount,
            "discount": inv.discount,
            "balance_amount": inv.balance_amount,
            "status": inv.status,
            "payment_id": inv_pay.id,
            "bulk_payment_ref": bulk_ref,
        },
    )
    return inv_pay, txn


def _apply_opening_balance_settlement(
    db: Session,
    *,
    is_purchase: bool,
    period_id: int,
    period_name: str,
    origin_inv_id: int,
    origin_inv_no: str,
    open_pay_p: int,
    open_disc_p: int,
    party_id: int,
    party_name: str,
    payment_date: str,
    pay_acc: Optional[models.Account],
    payment_mode: Optional[str],
    reference_no: Optional[str],
    upi_id: Optional[str],
    cheque_no: Optional[str],
    cheque_date: Optional[str],
    bank_details: Optional[str],
    remarks: Optional[str],
    idem_key: Optional[str],
    current_user: models.User,
    company_id: int,
    reg_db: Optional[Session],
) -> Tuple[models.InvoicePayment, Optional[models.Transaction]]:
    if open_pay_p > 0 and pay_acc is None:
        raise HTTPException(status_code=400, detail="Valid active Payment Account is required when payment amount > 0.")

    now_iso = datetime.utcnow().isoformat()
    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    open_label = f"OPEN-{period_name}"
    rem_base = str(remarks or "").strip()
    alloc_note = f"Opening balance settlement via invoice {origin_inv_no}"
    combined_remark = f"{rem_base} | {alloc_note}" if rem_base else alloc_note

    inv_pay = models.InvoicePayment(
        company_id=company_id,
        invoice_type="opening_balance",
        invoice_id=period_id,
        source_order_id=origin_inv_id,
        party_type="vendor" if is_purchase else "client",
        party_id=party_id,
        party_name=party_name,
        invoice_no=open_label,
        bulk_payment_ref=None,
        payment_date=payment_date,
        amount=from_paise(open_pay_p),
        discount_amount=from_paise(open_disc_p),
        payment_account_id=pay_acc.id if pay_acc else None,
        payment_account=pay_acc.name if pay_acc else None,
        payment_mode=payment_mode,
        reference_no=reference_no,
        upi_id=upi_id,
        cheque_no=cheque_no,
        cheque_date=cheque_date,
        bank_details=bank_details,
        remarks=combined_remark,
        idempotency_key=idem_key,
        created_by=current_user.id,
        created_at=now_iso,
    )
    db.add(inv_pay)
    db.flush()

    txn = None
    if open_pay_p > 0 and pay_acc is not None:
        txn_date = parse_ledger_date_str(payment_date)
        disc_note = f" | Discount: Rs.{from_paise(open_disc_p):.2f}" if open_disc_p > 0 else ""
        ref_note = f" | Ref: {reference_no}" if reference_no else ""
        txn = models.Transaction(
            company_id=company_id,
            offline_id=f"OPENPAY_{inv_pay.id}",
            txn_date=txn_date,
            txn_type="Debit" if is_purchase else "Credit",
            module="Purchase" if is_purchase else "Sales",
            category="Opening Balance Payment" if is_purchase else "Opening Balance Receipt",
            subcategory=payment_mode or "Opening Balance Settlement",
            payment_account=pay_acc.name,
            amount=from_paise(open_pay_p),
            related_record_id=origin_inv_id,
            reference=reference_no or open_label,
            description=(
                f"{'Opening Balance Payment' if is_purchase else 'Opening Balance Receipt'} "
                f"({period_name}) - {party_name} via {origin_inv_no}{disc_note}"
            ).strip(),
            detail=f"Account: {pay_acc.name}{f' ({payment_mode})' if payment_mode else ''}{ref_note}{disc_note} | {alloc_note}",
            remarks=combined_remark,
            source_module="OPENING_BALANCE_SETTLEMENT",
            source_section="PURCHASE_OPENING_BALANCE" if is_purchase else "SALES_OPENING_BALANCE",
            source_record_id=period_id,
            source_transaction_type="VENDOR_OPENING_PAYMENT" if is_purchase else "CLIENT_OPENING_RECEIPT",
            created_at=now_str,
            updated_at=now_str,
        )
        db.add(txn)
        db.flush()
        inv_pay.ledger_transaction_id = txn.id
        db.flush()

        recalculate_account_balance_common_aware(
            db,
            company_id,
            account_name=pay_acc.name,
            account_id=pay_acc.id,
            reg_db=reg_db,
        )
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="CREATE",
            entity_type="transactions",
            entity_id=txn.id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            after_state={
                "txn_date": txn_date,
                "txn_type": txn.txn_type,
                "payment_account": pay_acc.name,
                "amount": from_paise(open_pay_p),
                "opening_payment_id": inv_pay.id,
                "period_id": period_id,
                "origin_invoice_id": origin_inv_id,
            },
        )
    return inv_pay, txn


def process_individual_payment(
    db: Session,
    *,
    is_purchase: bool,
    invoice_id: int,
    payload: Dict[str, Any],
    company_id: int,
    current_user: models.User,
    reg_db: Optional[Session],
    idempotency_key: Optional[str] = None,
) -> Dict[str, Any]:
    ensure_payment_management_schema(db)
    eff_idem = idempotency_key or payload.get("idempotency_key")
    cached = _check_db_idempotency(db, company_id, eff_idem, current_user.id, {"invoice_id": invoice_id, **payload})
    if cached:
        return cached

    raw_splits = payload.get("payment_splits")
    pay_raw = payload.get("amount") if payload.get("amount") is not None else payload.get("paid_amount")
    if (pay_raw is None or to_paise(pay_raw) <= 0) and isinstance(raw_splits, list) and len(raw_splits) > 0:
        pay_p = sum(to_paise(s.get("amount")) for s in raw_splits if isinstance(s, dict))
    else:
        pay_p = to_paise(pay_raw)
    disc_p = to_paise(payload.get("discount_amount") if payload.get("discount_amount") is not None else payload.get("discount"))
    if pay_p < 0 or disc_p < 0:
        raise HTTPException(status_code=400, detail="Payment and discount amounts cannot be negative.")
    if pay_p == 0 and disc_p == 0:
        raise HTTPException(status_code=400, detail="Enter a payment amount or discount greater than 0.")

    from services.multi_payment_service import (
        normalize_and_validate_payment_splits,
        serialize_splits_public,
        summarize_split_accounts,
    )

    acc_id = payload.get("payment_account_id")
    acc_name = payload.get("payment_account")
    payment_mode = str(payload.get("payment_mode") or "").strip() or None
    normalized_splits = normalize_and_validate_payment_splits(
        db,
        company_id,
        expected_total=from_paise(pay_p),
        payment_splits=raw_splits if isinstance(raw_splits, list) and len(raw_splits) > 0 else None,
        fallback_account_id=acc_id,
        fallback_account_name=acc_name,
        fallback_payment_mode=payment_mode,
        fallback_reference_no=str(payload.get("reference_no") or "").strip() or None,
        fallback_bank_details=str(payload.get("bank_details") or "").strip() or None,
        allow_zero_total=True,
    )
    if normalized_splits:
        LockManager.acquire_level4_accounts_sorted(
            db, models.Account, [s["payment_account_id"] for s in normalized_splits]
        )
    pay_acc = normalized_splits[0]["account"] if normalized_splits else None
    payment_date = str(payload.get("payment_date") or datetime.utcnow().strftime("%Y-%m-%d")).strip()
    from services.financial_period_service import ensure_period_open_for_date, get_invoice_party_period_summary
    ensure_period_open_for_date(db, company_id, payment_date, action_label="record invoice payment")

    model_cls = models.PurchaseInvoice if is_purchase else models.GstInvoice
    entity_type = "purchase_invoices" if is_purchase else "gst_invoices"
    inv = LockManager.acquire_level1_entity(db, model_cls, invoice_id)
    if not inv:
        raise HTTPException(status_code=404, detail="Invoice not found.")
    TenantGuard.validate_record_access(db, current_user, inv)
    VerificationLockGuard.check_mutation_allowed(
        db=db, current_user=current_user, entity_type=entity_type, entity_id=invoice_id
    )

    party_id = getattr(inv, "vendor_id", None) if is_purchase else getattr(inv, "customer_id", None)
    party_name = ""
    party_gstin = ""
    if is_purchase and inv.vendor_id:
        v = db.query(models.Vendor).filter(models.Vendor.id == inv.vendor_id).first()
        party_name = v.name if v else ""
        party_gstin = (v.gstin or "") if v else ""
    elif not is_purchase:
        if inv.sale_id:
            s_obj = db.query(models.Invoice).filter(models.Invoice.id == inv.sale_id).first()
            if s_obj:
                party_id = s_obj.client_id
                c_obj = db.query(models.Client).filter(models.Client.id == s_obj.client_id).first()
                party_name = c_obj.company_name if c_obj else ""
                party_gstin = (c_obj.gstin or "") if c_obj else ""
        if not party_name and inv.customer_snapshot:
            try:
                snap = json.loads(inv.customer_snapshot)
                party_name = str(snap.get("name_board") or snap.get("company_name") or "")
                party_gstin = str(snap.get("gstin") or "")
            except Exception:
                pass
        if not party_name and inv.customer_id:
            gc = db.query(models.GstCustomer).filter(models.GstCustomer.id == inv.customer_id).first()
            if gc:
                party_name = gc.name_board or ""
                party_gstin = gc.gstin or ""

    include_opening = bool(payload.get("include_opening_balance"))
    alloc_order = str(payload.get("allocation_order") or "opening_first").strip().lower()
    period_summary = None
    try:
        period_summary = get_invoice_party_period_summary(
            db,
            company_id=inv.company_id or company_id,
            entity_type="vendor" if is_purchase else "client",
            entity_id=party_id,
            party_name=party_name,
            party_gstin=party_gstin,
            invoice_id=inv.id,
            linked_order_id=None if is_purchase else inv.sale_id,
            invoice_date=(inv.invoice_date if is_purchase else inv.date) or payment_date,
            invoice_grand_total=float(inv.grand_total or 0.0),
            reg_db=reg_db,
        )
    except Exception:
        period_summary = None

    resolved_party_id = (period_summary.get("entity_id") if period_summary else None) or party_id
    open_rem_p = to_paise(period_summary.get("opening_remaining") if period_summary else 0.0)
    active_period_id = period_summary.get("period_id") if period_summary else None
    active_period_name = (period_summary.get("period_name") or "") if period_summary else ""

    fin = (
        compute_purchase_invoice_financials(inv)
        if is_purchase
        else compute_gst_invoice_financials(inv)
    )
    inv_avail_p = (
        0
        if str(fin["status"] or "").strip().lower() in (EXCLUDED_STATUSES | {"paid"})
        else max(0, fin["outstanding_paise"])
    )

    open_pay_p = 0
    open_disc_p = 0
    inv_pay_p = pay_p
    inv_disc_p = disc_p

    if include_opening and active_period_id is not None and open_rem_p > 0:
        combined_avail_p = inv_avail_p + open_rem_p
        if combined_avail_p <= 1:
            raise HTTPException(
                status_code=400,
                detail="Both invoice and previous opening balance are already settled.",
            )
        if pay_p + disc_p > combined_avail_p:
            raise HTTPException(
                status_code=400,
                detail=(
                    f"Allocation Rs.{from_paise(pay_p + disc_p):.2f} exceeds combined balance "
                    f"Rs.{from_paise(combined_avail_p):.2f} (Opening Rs.{from_paise(open_rem_p):.2f} + "
                    f"Invoice Rs.{from_paise(inv_avail_p):.2f})."
                ),
            )
        if alloc_order == "invoice_first":
            inv_pay_p = min(pay_p, inv_avail_p)
            inv_disc_p = min(disc_p, max(0, inv_avail_p - inv_pay_p))
            open_pay_p = pay_p - inv_pay_p
            open_disc_p = disc_p - inv_disc_p
        else:
            open_pay_p = min(pay_p, open_rem_p)
            open_disc_p = min(disc_p, max(0, open_rem_p - open_pay_p))
            inv_pay_p = pay_p - open_pay_p
            inv_disc_p = disc_p - open_disc_p

    inv_no = getattr(inv, "invoice_no", None) or (f"PINV-{inv.id}" if is_purchase else f"INV-{inv.id}")
    ref_no = str(payload.get("reference_no") or "").strip() or None
    upi_id = str(payload.get("upi_id") or "").strip() or None
    cheque_no = str(payload.get("cheque_no") or "").strip() or None
    cheque_date = str(payload.get("cheque_date") or "").strip() or None
    bank_details = str(payload.get("bank_details") or "").strip() or None
    remarks = str(payload.get("remarks") or "").strip() or None

    open_pay_row = None
    open_txn = None
    inv_pay = None
    txn = None
    created_split_payments: List[models.InvoicePayment] = []
    created_txns: List[models.Transaction] = []
    split_ref = f"SPL-{uuid.uuid4().hex[:8].upper()}" if len(normalized_splits) > 1 else None
    try:
        targets: List[Dict[str, Any]] = []
        if (open_pay_p > 0 or open_disc_p > 0) and resolved_party_id is not None and active_period_id is not None:
            targets.append({"kind": "opening", "pay_p": open_pay_p, "disc_p": open_disc_p})
        if inv_pay_p > 0 or inv_disc_p > 0:
            targets.append({"kind": "invoice", "pay_p": inv_pay_p, "disc_p": inv_disc_p})

        chunks = _slice_splits_across_targets(normalized_splits, targets)
        for c_idx, ch in enumerate(chunks):
            sp = ch["split"]
            c_acc = sp["account"] if sp is not None else pay_acc
            c_mode = sp["payment_mode"] if sp is not None else payment_mode
            c_ref = (sp.get("reference_no") if sp is not None else None) or ref_no
            c_bd = (sp.get("bank_details") if sp is not None else None) or bank_details
            c_idem = f"{eff_idem}_s{c_idx}" if (eff_idem and len(chunks) > 1) else eff_idem
            c_remark = (
                f"{remarks + ' | ' if remarks else ''}Split {split_ref} ({c_idx + 1}/{len(chunks)})"
                if split_ref
                else remarks
            )
            if ch["kind"] == "opening":
                o_row, o_tx = _apply_opening_balance_settlement(
                    db,
                    is_purchase=is_purchase,
                    period_id=int(active_period_id),
                    period_name=active_period_name,
                    origin_inv_id=inv.id,
                    origin_inv_no=inv_no,
                    open_pay_p=ch["chunk_pay_p"],
                    open_disc_p=ch["chunk_disc_p"],
                    party_id=int(resolved_party_id),
                    party_name=party_name,
                    payment_date=payment_date,
                    pay_acc=c_acc,
                    payment_mode=c_mode,
                    reference_no=c_ref,
                    upi_id=upi_id,
                    cheque_no=cheque_no,
                    cheque_date=cheque_date,
                    bank_details=c_bd,
                    remarks=c_remark,
                    idem_key=c_idem,
                    current_user=current_user,
                    company_id=company_id,
                    reg_db=reg_db,
                )
                if open_pay_row is None:
                    open_pay_row = o_row
                if open_txn is None:
                    open_txn = o_tx
                created_split_payments.append(o_row)
                if o_tx is not None:
                    created_txns.append(o_tx)
            else:
                i_row, i_tx = _apply_payment_to_invoice_record(
                    db,
                    is_purchase=is_purchase,
                    inv=inv,
                    pay_p=ch["chunk_pay_p"],
                    disc_p=ch["chunk_disc_p"],
                    party_id=resolved_party_id,
                    party_name=party_name,
                    payment_date=payment_date,
                    pay_acc=c_acc,
                    payment_mode=c_mode,
                    reference_no=c_ref,
                    upi_id=upi_id,
                    cheque_no=cheque_no,
                    cheque_date=cheque_date,
                    bank_details=c_bd,
                    remarks=c_remark,
                    bulk_ref=split_ref,
                    idem_key=c_idem,
                    current_user=current_user,
                    company_id=company_id,
                    reg_db=reg_db,
                )
                if inv_pay is None:
                    inv_pay = i_row
                if txn is None:
                    txn = i_tx
                created_split_payments.append(i_row)
                if i_tx is not None:
                    created_txns.append(i_tx)

        if len(normalized_splits) > 1 and (inv_pay_p > 0 or inv_disc_p > 0):
            inv.payment_account = summarize_split_accounts(normalized_splits)
        db.commit()
    except HTTPException:
        db.rollback()
        if eff_idem:
            IdempotencyGuard.record_failed(eff_idem, current_user.id, tenant_id=company_id)
        raise
    except Exception as exc:
        db.rollback()
        if eff_idem:
            IdempotencyGuard.record_failed(eff_idem, current_user.id, tenant_id=company_id)
        raise HTTPException(status_code=400, detail=f"Failed to record payment: {str(exc)}")

    if inv_pay is not None:
        db.refresh(inv_pay)
    if open_pay_row is not None:
        db.refresh(open_pay_row)
    db.refresh(inv)
    refreshed_period_bal = None
    try:
        refreshed_period_bal = get_invoice_party_period_summary(
            db,
            company_id=inv.company_id or company_id,
            entity_type="vendor" if is_purchase else "client",
            entity_id=resolved_party_id,
            party_name=party_name,
            party_gstin=party_gstin,
            invoice_id=inv.id,
            linked_order_id=None if is_purchase else inv.sale_id,
            invoice_date=(inv.invoice_date if is_purchase else inv.date) or payment_date,
            invoice_grand_total=float(inv.grand_total or 0.0),
            reg_db=reg_db,
        )
    except Exception:
        refreshed_period_bal = None

    res = {
        "status": "success",
        "payment": serialize_invoice_payment(inv_pay or open_pay_row),
        **({"payments": [serialize_invoice_payment(p) for p in created_split_payments]} if len(created_split_payments) > 1 else {}),
        **({"payment_splits": serialize_splits_public(normalized_splits)} if normalized_splits else {}),
        **({"opening_payment": serialize_invoice_payment(open_pay_row)} if open_pay_row is not None else {}),
        "allocation": {
            "opening_paid": from_paise(open_pay_p),
            "opening_discount": from_paise(open_disc_p),
            "invoice_paid": from_paise(inv_pay_p),
            "invoice_discount": from_paise(inv_disc_p),
            "allocation_order": alloc_order if (include_opening and open_rem_p > 0) else "invoice_only",
        },
        "invoice": {
            "id": inv.id,
            "invoice_no": inv.invoice_no,
            "grand_total": inv.grand_total,
            "paid_amount": inv.paid_amount,
            "discount": inv.discount,
            "balance_amount": inv.balance_amount,
            "status": inv.status,
        },
        **({"period_balance": refreshed_period_bal} if refreshed_period_bal is not None else {}),
        "ledger_transaction_id": (txn.id if txn else (open_txn.id if open_txn else None)),
        **({"ledger_transaction_ids": [t.id for t in created_txns]} if len(created_txns) > 1 else {}),
    }
    if eff_idem:
        IdempotencyGuard.record_completed(eff_idem, current_user.id, 200, res, tenant_id=company_id)
    return res


def process_bulk_payment(
    db: Session,
    *,
    is_purchase: bool,
    payload: Dict[str, Any],
    company_id: int,
    current_user: models.User,
    reg_db: Optional[Session],
    idempotency_key: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Executes an atomic Bulk Payment batch for a single Vendor (Purchase) or Client (Sales).
    Validates party isolation, recomputes server-side balances, allocates oldest-first or validates manual allocations,
    creates separate `InvoicePayment` + `Transaction` records sharing `bulk_payment_ref`, and rolls back on any failure.
    """
    ensure_payment_management_schema(db)
    eff_idem = idempotency_key or payload.get("idempotency_key")
    cached = _check_db_idempotency(db, company_id, eff_idem, current_user.id, payload)
    if cached:
        return cached

    party_id_raw = payload.get("vendor_id") if is_purchase else payload.get("client_id")
    try:
        party_id = int(party_id_raw)
    except (TypeError, ValueError):
        raise HTTPException(
            status_code=400,
            detail=f"{'Vendor' if is_purchase else 'Client'} selection is required for Bulk Payment.",
        )

    eligible_bundle = (
        resolve_eligible_purchase_invoices(db, company_id, party_id)
        if is_purchase
        else resolve_eligible_sales_invoices(db, company_id, party_id)
    )
    eligible_rows = eligible_bundle["invoices"]
    party_name = eligible_bundle["party_name"]
    if not eligible_rows:
        raise HTTPException(status_code=400, detail="No unpaid or partially paid invoices found for the selected party.")

    eligible_by_id = {row["id"]: row for row in eligible_rows}
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(
        db,
        company_id,
        str(payload.get("payment_date") or datetime.utcnow().strftime("%Y-%m-%d")).strip(),
        action_label="record bulk payment",
    )
    manual_allocs = payload.get("allocations")

    # Determine allocation pairs (invoice_id -> (pay_paise, discount_paise))
    alloc_plan: List[Tuple[int, int, int]] = []
    if isinstance(manual_allocs, list) and len(manual_allocs) > 0:
        seen_ids: set[int] = set()
        for entry in manual_allocs:
            try:
                inv_id = int(entry.get("invoice_id"))
            except (TypeError, ValueError):
                raise HTTPException(status_code=400, detail="Invalid invoice_id in bulk allocations.")
            if inv_id in seen_ids:
                raise HTTPException(status_code=400, detail=f"Duplicate allocation for invoice #{inv_id}.")
            seen_ids.add(inv_id)
            if inv_id not in eligible_by_id:
                raise HTTPException(
                    status_code=400,
                    detail=f"Invoice #{inv_id} is not eligible (wrong vendor/client, paid, or outside company).",
                )
            p_amt = to_paise(entry.get("amount") if entry.get("amount") is not None else entry.get("payment_amount"))
            d_amt = to_paise(entry.get("discount_amount") if entry.get("discount_amount") is not None else entry.get("discount"))
            if p_amt < 0 or d_amt < 0:
                raise HTTPException(status_code=400, detail="Allocated payment and discount cannot be negative.")
            avail = to_paise(eligible_by_id[inv_id]["outstanding_balance"])
            if p_amt + d_amt > avail:
                raise HTTPException(
                    status_code=400,
                    detail=f"Allocation exceeds outstanding balance for invoice {eligible_by_id[inv_id]['invoice_no']}.",
                )
            if p_amt > 0 or d_amt > 0:
                alloc_plan.append((inv_id, p_amt, d_amt))
    else:
        total_pay_p = to_paise(payload.get("total_payment_amount") if payload.get("total_payment_amount") is not None else payload.get("payment_amount"))
        total_disc_p = to_paise(payload.get("total_discount") if payload.get("total_discount") is not None else payload.get("discount"))
        balances = [to_paise(row["outstanding_balance"]) for row in eligible_rows]
        pairs = allocate_oldest_first_paise(balances, total_pay_p, total_disc_p)
        for idx, (p_amt, d_amt) in enumerate(pairs):
            if p_amt > 0 or d_amt > 0:
                alloc_plan.append((eligible_rows[idx]["id"], p_amt, d_amt))

    if not alloc_plan:
        raise HTTPException(status_code=400, detail="No invoice received a positive payment or discount allocation.")

    from services.multi_payment_service import (
        normalize_and_validate_payment_splits,
        serialize_splits_public,
        summarize_split_accounts,
    )

    total_cash_p = sum(p for _, p, _ in alloc_plan)
    acc_id = payload.get("payment_account_id")
    acc_name = payload.get("payment_account")
    payment_mode = str(payload.get("payment_mode") or "").strip() or None
    raw_splits = payload.get("payment_splits")
    normalized_splits = normalize_and_validate_payment_splits(
        db,
        company_id,
        expected_total=from_paise(total_cash_p),
        payment_splits=raw_splits if isinstance(raw_splits, list) and len(raw_splits) > 0 else None,
        fallback_account_id=acc_id,
        fallback_account_name=acc_name,
        fallback_payment_mode=payment_mode,
        fallback_reference_no=str(payload.get("reference_no") or "").strip() or None,
        fallback_bank_details=str(payload.get("bank_details") or "").strip() or None,
        allow_zero_total=True,
    )
    if normalized_splits:
        LockManager.acquire_level4_accounts_sorted(
            db, models.Account, [s["payment_account_id"] for s in normalized_splits]
        )
    pay_acc = normalized_splits[0]["account"] if normalized_splits else None

    payment_date = str(payload.get("payment_date") or datetime.utcnow().strftime("%Y-%m-%d")).strip()
    bulk_ref = f"BLK-{datetime.utcnow().strftime('%y%m%d')}-{uuid.uuid4().hex[:6].upper()}"

    model_cls = models.PurchaseInvoice if is_purchase else models.GstInvoice
    entity_type = "purchase_invoices" if is_purchase else "gst_invoices"

    created_payments: List[models.InvoicePayment] = []
    updated_invoices: List[dict] = []
    try:
        bulk_targets = []
        inv_objs_by_id = {}
        before_paid_by_id = {}
        for inv_id, p_amt, d_amt in alloc_plan:
            inv = LockManager.acquire_level1_entity(db, model_cls, inv_id)
            if not inv:
                raise HTTPException(status_code=404, detail=f"Invoice #{inv_id} no longer exists.")
            TenantGuard.validate_record_access(db, current_user, inv)
            VerificationLockGuard.check_mutation_allowed(
                db=db, current_user=current_user, entity_type=entity_type, entity_id=inv_id
            )
            inv_objs_by_id[inv_id] = inv
            before_paid_by_id[inv_id] = round(
                float(getattr(inv, "previous_paid", 0.0) or 0.0) + float(inv.paid_amount or 0.0)
                if is_purchase
                else float(inv.paid_amount or 0.0),
                2,
            )
            bulk_targets.append({"kind": "invoice", "invoice_id": inv_id, "pay_p": p_amt, "disc_p": d_amt})

        bulk_chunks = _slice_splits_across_targets(normalized_splits, bulk_targets)
        for ch_idx, ch in enumerate(bulk_chunks):
            inv_id = int(ch["invoice_id"])
            inv = inv_objs_by_id[inv_id]
            sp = ch["split"]
            c_acc = sp["account"] if sp is not None else pay_acc
            c_mode = sp["payment_mode"] if sp is not None else payment_mode
            c_ref = (sp.get("reference_no") if sp is not None else None) or (str(payload.get("reference_no") or "").strip() or None)
            c_bd = (sp.get("bank_details") if sp is not None else None) or (str(payload.get("bank_details") or "").strip() or None)
            c_idem = f"{eff_idem}_b{ch_idx}" if (eff_idem and len(bulk_chunks) > 1) else eff_idem
            inv_pay, _txn = _apply_payment_to_invoice_record(
                db,
                is_purchase=is_purchase,
                inv=inv,
                pay_p=ch["chunk_pay_p"],
                disc_p=ch["chunk_disc_p"],
                party_id=party_id,
                party_name=party_name,
                payment_date=payment_date,
                pay_acc=c_acc,
                payment_mode=c_mode,
                reference_no=c_ref,
                upi_id=str(payload.get("upi_id") or "").strip() or None,
                cheque_no=str(payload.get("cheque_no") or "").strip() or None,
                cheque_date=str(payload.get("cheque_date") or "").strip() or None,
                bank_details=c_bd,
                remarks=str(payload.get("remarks") or "").strip() or None,
                bulk_ref=bulk_ref,
                idem_key=c_idem,
                current_user=current_user,
                company_id=company_id,
                reg_db=reg_db,
            )
            created_payments.append(inv_pay)

        split_acc_summary = summarize_split_accounts(normalized_splits) if len(normalized_splits) > 1 else None
        for inv_id, p_amt, d_amt in alloc_plan:
            inv = inv_objs_by_id[inv_id]
            if split_acc_summary:
                inv.payment_account = split_acc_summary
            inv_date_val = (inv.invoice_date if is_purchase else inv.date) or ""
            inv_remark_val = getattr(inv, "remarks", None) or ""
            updated_invoices.append(
                {
                    "id": inv.id,
                    "invoice_no": inv.invoice_no,
                    "invoice_date": inv_date_val,
                    "grand_total": inv.grand_total,
                    "previous_payment": before_paid_by_id[inv_id],
                    "current_payment_deducted": from_paise(p_amt),
                    "discount_applied": from_paise(d_amt),
                    "paid_amount": inv.paid_amount,
                    "discount": inv.discount,
                    "balance_amount": inv.balance_amount,
                    "status": inv.status,
                    "invoice_remark": inv_remark_val,
                }
            )
        db.commit()
    except HTTPException:
        db.rollback()
        if eff_idem:
            IdempotencyGuard.record_failed(eff_idem, current_user.id, tenant_id=company_id)
        raise
    except Exception as exc:
        db.rollback()
        if eff_idem:
            IdempotencyGuard.record_failed(eff_idem, current_user.id, tenant_id=company_id)
        raise HTTPException(status_code=400, detail=f"Bulk payment failed and was rolled back: {str(exc)}")

    for p_row in created_payments:
        db.refresh(p_row)
    res = {
        "status": "success",
        "bulk_payment_ref": bulk_ref,
        "party_type": "vendor" if is_purchase else "client",
        "party_id": party_id,
        "party_name": party_name,
        "total_allocated_payment": from_paise(sum(p for _, p, _ in alloc_plan)),
        "total_allocated_discount": from_paise(sum(d for _, _, d in alloc_plan)),
        "payment_account": summarize_split_accounts(normalized_splits) if normalized_splits else None,
        "payment_mode": payment_mode,
        "payment_splits": serialize_splits_public(normalized_splits),
        "payment_date": payment_date,
        "payments": [serialize_invoice_payment(p) for p in created_payments],
        "invoices": updated_invoices,
    }
    if eff_idem:
        IdempotencyGuard.record_completed(eff_idem, current_user.id, 200, res, tenant_id=company_id)
    return res


def list_invoice_payments(
    db: Session,
    *,
    is_purchase: bool,
    invoice_id: int,
    company_id: int,
) -> List[dict]:
    ensure_payment_management_schema(db)
    inv_type = "purchase_invoice" if is_purchase else "gst_invoice"
    rows = (
        db.query(models.InvoicePayment)
        .filter(
            (
                (models.InvoicePayment.invoice_type == inv_type)
                & (models.InvoicePayment.invoice_id == invoice_id)
            )
            | (
                (models.InvoicePayment.invoice_type == "opening_balance")
                & (models.InvoicePayment.source_order_id == invoice_id)
                & (models.InvoicePayment.party_type == ("vendor" if is_purchase else "client"))
            ),
            (models.InvoicePayment.company_id == company_id) | (models.InvoicePayment.company_id.is_(None)),
        )
        .order_by(models.InvoicePayment.id.desc())
        .all()
    )
    return [serialize_invoice_payment(r) for r in rows]


def list_bulk_payments(
    db: Session,
    *,
    is_purchase: bool,
    company_id: int,
    party_id: Optional[int] = None,
) -> List[dict]:
    """
    Returns grouped Bulk Payment history with per-invoice details:
    Invoice Number, Invoice Date, Original Invoice Amount, Previous Payment,
    Current Payment Deducted, Discount Applied, Remaining Balance, Invoice Remark.
    """
    ensure_payment_management_schema(db)
    inv_type = "purchase_invoice" if is_purchase else "gst_invoice"
    q = db.query(models.InvoicePayment).filter(
        models.InvoicePayment.invoice_type == inv_type,
        models.InvoicePayment.bulk_payment_ref.isnot(None),
        (models.InvoicePayment.company_id == company_id) | (models.InvoicePayment.company_id.is_(None)),
    )
    if party_id is not None:
        q = q.filter(models.InvoicePayment.party_id == party_id)

    bulk_rows = q.order_by(models.InvoicePayment.id.desc()).all()
    if not bulk_rows:
        return []

    inv_ids = list({r.invoice_id for r in bulk_rows if r.invoice_id is not None})
    model_cls = models.PurchaseInvoice if is_purchase else models.GstInvoice
    inv_map = {}
    if inv_ids:
        for inv in db.query(model_cls).filter(model_cls.id.in_(inv_ids)).all():
            inv_map[inv.id] = inv

    all_inv_payments: Dict[int, List[models.InvoicePayment]] = {}
    if inv_ids:
        hist_rows = (
            db.query(models.InvoicePayment)
            .filter(
                models.InvoicePayment.invoice_type == inv_type,
                models.InvoicePayment.invoice_id.in_(inv_ids),
            )
            .order_by(models.InvoicePayment.id.asc())
            .all()
        )
        for hr in hist_rows:
            all_inv_payments.setdefault(hr.invoice_id, []).append(hr)

    grouped: Dict[str, Dict[str, Any]] = {}
    order_refs: List[str] = []
    for pay in bulk_rows:
        ref = str(pay.bulk_payment_ref or "").strip()
        if not ref:
            continue
        inv = inv_map.get(pay.invoice_id)
        grand_tot = round(float(inv.grand_total or 0.0), 2) if inv else 0.0
        inv_date = ((inv.invoice_date if is_purchase else inv.date) or "") if inv else ""
        inv_remark = str(getattr(inv, "remarks", None) or "").strip() if inv else ""
        pay_remark = str(pay.remarks or "").strip()
        combined_remark = (
            f"{inv_remark} | Pay: {pay_remark}"
            if (inv_remark and pay_remark and inv_remark != pay_remark)
            else (inv_remark or pay_remark)
        )

        # Calculate exact previous payment before THIS payment row and running remaining balance after it
        hist = all_inv_payments.get(pay.invoice_id, [])
        prior_paid_p = 0
        prior_disc_p = 0
        total_recorded_paid_p = sum(to_paise(h.amount) for h in hist)
        total_recorded_disc_p = sum(to_paise(h.discount_amount) for h in hist)
        base_prev_p = max(
            0,
            (to_paise(getattr(inv, "previous_paid", 0.0)) if (is_purchase and inv) else 0)
            + (to_paise(inv.paid_amount) - total_recorded_paid_p if inv else 0),
        )
        base_disc_p = max(0, (to_paise(inv.discount) - total_recorded_disc_p) if inv else 0)
        for h in hist:
            if h.id < pay.id:
                prior_paid_p += to_paise(h.amount)
                prior_disc_p += to_paise(h.discount_amount)

        prev_payment_val = from_paise(base_prev_p + prior_paid_p)
        curr_pay_p = to_paise(pay.amount)
        curr_disc_p = to_paise(pay.discount_amount)
        rem_bal_p = max(
            0,
            to_paise(grand_tot) - (base_prev_p + prior_paid_p + curr_pay_p) - (base_disc_p + prior_disc_p + curr_disc_p),
        )

        if ref not in grouped:
            order_refs.append(ref)
            grouped[ref] = {
                "bulk_payment_ref": ref,
                "payment_date": pay.payment_date or "",
                "party_id": pay.party_id,
                "party_name": pay.party_name or "",
                "payment_account": pay.payment_account,
                "payment_mode": pay.payment_mode,
                "remarks": pay_remark,
                "total_paid": 0.0,
                "total_discount": 0.0,
                "invoice_count": 0,
                "entries": [],
            }

        entry = {
            "payment_id": pay.id,
            "invoice_id": pay.invoice_id,
            "invoice_number": pay.invoice_no or (inv.invoice_no if inv else f"#{pay.invoice_id}"),
            "invoice_date": inv_date,
            "original_invoice_amount": grand_tot,
            "previous_payment": prev_payment_val,
            "current_payment_deducted": from_paise(curr_pay_p),
            "discount_applied": from_paise(curr_disc_p),
            "remaining_balance": from_paise(rem_bal_p),
            "invoice_remark": combined_remark,
            "raw_invoice_remark": inv_remark,
            "payment_remark": pay_remark,
            "status": inv.status if inv else "",
        }
        grp = grouped[ref]
        grp["entries"].append(entry)
        grp["total_paid"] = round(grp["total_paid"] + entry["current_payment_deducted"], 2)
        grp["total_discount"] = round(grp["total_discount"] + entry["discount_applied"], 2)
        grp["invoice_count"] = len(grp["entries"])

    out = [grouped[r] for r in order_refs]
    for grp in out:
        grp["entries"].sort(key=lambda e: (parse_date_sort_key(e["invoice_date"]), e["payment_id"]))
    return out
