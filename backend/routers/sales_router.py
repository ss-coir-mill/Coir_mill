from fastapi import APIRouter, Body, Depends, HTTPException, Header, Query
from sqlalchemy.orm import Session, selectinload
from typing import Optional
import json
import models, schemas, crud, auth
from tenant_db_manager import get_tenant_db, get_registry_db
from rbac import require_permission, RBACService
from services.lock_manager import LockManager
from services.tenant_guard import TenantGuard
from services.governance_guard import (
    VerificationLockGuard,
    GovernanceAuditHook,
    IdempotencyGuard
)

router = APIRouter(prefix="/sales", tags=["sales"])

def _require_customer_permission(reg_db: Session, user: models.User, company_id: int, action: str):
    if RBACService.is_read_only_user(reg_db, user, company_id) and action not in ("read", "view"):
        raise HTTPException(status_code=403, detail="Read-only access: client modifications are not permitted.")
    checks = [
        ("sales.customers", action),
        ("sales.customers", "manage"),
        ("sales", action),
        ("sales", "manage"),
    ]
    if action == "update":
        checks.extend([("sales.customers", "edit"), ("sales", "edit")])
    for mod, act in checks:
        if RBACService.has_permission(reg_db, user, company_id, mod, act):
            return
    raise HTTPException(status_code=403, detail=f"Access Denied: Requires customer {action} permission.")


def require_customer_permission(action: str):
    """FastAPI dependency enforcing customer RBAC before request body validation."""
    def _dep(
        company_id: int = Depends(auth.get_current_company_id),
        current_user: models.User = Depends(auth.get_current_user),
        reg_db: Session = Depends(get_registry_db),
    ):
        _require_customer_permission(reg_db, current_user, company_id, action)
        return current_user

    return _dep


# --- Clients ---
@router.post("/clients", response_model=schemas.Client)
def create_client(
    client: schemas.ClientCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_customer_permission("create")),
    db: Session = Depends(get_tenant_db)
):
    db_client = models.Client(company_id=company_id, **client.dict())
    db.add(db_client)
    db.commit()
    db.refresh(db_client)
    return db_client

@router.get("/clients", response_model=list[schemas.Client])
def get_clients(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_customer_permission("read")),
    db: Session = Depends(get_tenant_db)
):
    return db.query(models.Client).filter(models.Client.company_id == company_id).all()

@router.put("/clients/{client_id}", response_model=schemas.Client)
def update_client(
    client_id: int,
    client: schemas.ClientCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_customer_permission("update")),
    db: Session = Depends(get_tenant_db)
):
    db_client = db.query(models.Client).filter(
        models.Client.company_id == company_id,
        models.Client.id == client_id
    ).first()
    if not db_client:
        raise HTTPException(status_code=404, detail="Client not found.")
    for key, value in client.dict().items():
        setattr(db_client, key, value)
    db.commit()
    db.refresh(db_client)
    return db_client

@router.delete("/clients/{client_id}")
def delete_client(
    client_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_customer_permission("delete")),
    db: Session = Depends(get_tenant_db)
):
    db_client = db.query(models.Client).filter(
        models.Client.company_id == company_id,
        models.Client.id == client_id
    ).first()
    if not db_client:
        raise HTTPException(status_code=404, detail="Client not found.")
    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="clients",
        entity_id=db_client.id,
        parent_record=db_client,
        actor=current_user,
        company_id=db_client.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted Client: {db_client.company_name}",
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="clients",
        entity_id=client_id,
        company_id=db_client.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state={"id": db_client.id, "company_name": db_client.company_name, "phone": db_client.phone, "gstin": db_client.gstin},
        metadata={"deleted": True},
    )
    db.delete(db_client)
    db.commit()
    return {"status": "deleted"}

# --- Invoices ---
@router.post("/invoices", response_model=schemas.Invoice)
def construct_invoice(
    invoice: schemas.InvoiceCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "create")),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None)
):
    inv_data = invoice.dict()
    cached = IdempotencyGuard.check_or_reserve(x_idempotency_key, current_user.id, inv_data)
    if cached:
        return cached[1]

    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, company_id, inv_data.get("date"), action_label="create sales order")

    created = crud.create_invoice(db, invoice, company_id=company_id)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="CREATE",
        entity_type="invoices",
        entity_id=created.id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={"total_amount": float(created.total_amount) if created.total_amount else 0.0, "client_id": created.client_id}
    )
    db.commit()

    if x_idempotency_key:
        IdempotencyGuard.record_completed(x_idempotency_key, current_user.id, 200, created)

    return created

@router.get("/invoices", response_model=list[schemas.Invoice])
def get_invoices(
    skip: int = 0,
    limit: Optional[int] = Query(None, ge=1, le=1000),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "read")),
    db: Session = Depends(get_tenant_db)
):
    from sqlalchemy.orm import selectinload, joinedload
    q = (
        db.query(models.Invoice)
        .options(
            joinedload(models.Invoice.client),
            selectinload(models.Invoice.items).joinedload(models.InvoiceItem.product),
        )
        .filter((models.Invoice.company_id == company_id) | (models.Invoice.company_id.is_(None)))
        .order_by(models.Invoice.id.desc())
    )
    if skip and skip > 0:
        q = q.offset(skip)
    if limit is not None:
        q = q.limit(limit)
    return q.all()

@router.put("/invoices/{invoice_id}", response_model=schemas.Invoice)
def update_invoice(
    invoice_id: int,
    invoice: schemas.InvoiceCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "update")),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    db_invoice = LockManager.acquire_level1_entity(db, models.Invoice, invoice_id)
    if not db_invoice:
        raise HTTPException(status_code=404, detail="Invoice not found")

    TenantGuard.validate_record_access(db, current_user, db_invoice)

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="invoices",
        entity_id=invoice_id
    )

    from services.financial_period_service import ensure_period_open_for_date
    eff_cid = db_invoice.company_id or company_id
    ensure_period_open_for_date(db, eff_cid, getattr(db_invoice, "date", None), action_label="edit sales order")
    if getattr(invoice, "date", None):
        ensure_period_open_for_date(db, eff_cid, invoice.date, action_label="move sales order")

    before_state = {
        "client_id": db_invoice.client_id,
        "total_amount": float(db_invoice.total_amount) if db_invoice.total_amount else 0.0,
        "paid_amount": float(db_invoice.paid_amount) if db_invoice.paid_amount else 0.0,
        "payment_status": db_invoice.payment_status,
    }

    try:
        from sqlalchemy import and_, or_
        from services.invoice_payment_service import (
            TERMINAL_EXCLUDED_INVOICE_STATUSES,
            _sync_sale_order_from_gst_invoices,
            sync_gst_invoice_from_sales_order,
        )
        from services.ledger_cascade_service import upsert_linked_ledger_transaction

        prev_paid = round(float(db_invoice.paid_amount or 0.0), 2)
        updated = crud.update_invoice(
            db,
            invoice_id,
            invoice,
            preserve_payments=True,
            commit=False,
        )

        # Preserve authoritative payments & ledger history AND propagate changes
        # atomically to any linked Sales / GST Invoice:
        # 1) Synchronise linked GstInvoice (+ items, subtotal, taxes, round-off, grand_total,
        #    balance_amount, status) without altering existing payments or duplicating ledger txns.
        synced_gi = sync_gst_invoice_from_sales_order(
            db,
            updated,
            company_id=eff_cid,
            current_user=current_user,
            reg_db=reg_db,
        )
        linked_gst = (
            [synced_gi]
            if synced_gi is not None
            else [
                gi
                for gi in db.query(models.GstInvoice)
                .filter(
                    models.GstInvoice.sale_id == invoice_id,
                    (models.GstInvoice.company_id == eff_cid) | (models.GstInvoice.company_id.is_(None)),
                )
                .all()
                if str(gi.status or "").strip().lower() not in TERMINAL_EXCLUDED_INVOICE_STATUSES
            ]
        )

        if linked_gst:
            _sync_sale_order_from_gst_invoices(db, invoice_id, eff_cid)
        else:
            existing_sales_txns = (
                db.query(models.Transaction)
                .filter(
                    or_(models.Transaction.company_id == eff_cid, models.Transaction.company_id.is_(None)),
                    or_(
                        and_(
                            models.Transaction.source_module == "SALES",
                            models.Transaction.source_record_id == invoice_id,
                        ),
                        and_(
                            models.Transaction.module == "Sales",
                            models.Transaction.related_record_id == invoice_id,
                        ),
                    ),
                )
                .order_by(models.Transaction.id.asc())
                .all()
            )
            ledger_paid = round(sum(float(t.amount or 0.0) for t in existing_sales_txns), 2)

            req_paid = getattr(invoice, "paid_amount", None)
            req_disc = getattr(invoice, "discount", None)
            req_acc = getattr(invoice, "payment_account", None)
            req_pay_date = getattr(invoice, "payment_date", None)

            if req_disc is not None:
                updated.discount = float(req_disc)
            if req_acc is not None and str(req_acc).strip():
                updated.payment_account = str(req_acc).strip()
            if req_pay_date is not None and str(req_pay_date).strip():
                updated.payment_date = str(req_pay_date).strip()

            # Explicit payment update (e.g. standalone Sales Order recording inline payment)
            # vs amount-only edit (req_paid is None or unchanged from stored paid_amount):
            paid_changed = (
                req_paid is not None
                and abs(round(float(req_paid), 2) - prev_paid) > 0.01
                and not (round(float(req_paid), 2) == 0.0 and ledger_paid > 0.01)
            )
            needs_initial_ledger = (
                req_paid is not None
                and round(float(req_paid), 2) > 0.01
                and not existing_sales_txns
            )

            if paid_changed or needs_initial_ledger:
                paid_amt = round(float(req_paid), 2)
                updated.paid_amount = paid_amt
                upsert_linked_ledger_transaction(
                    db,
                    eff_cid,
                    source_module="SALES",
                    source_record_id=invoice_id,
                    module="Sales",
                    related_record_id=invoice_id,
                    source_section="NEW_SALE",
                    source_txn_type="SALE_RECEIPT",
                    txn_type="Credit",
                    txn_date=updated.payment_date or updated.date,
                    category="Sale Payment",
                    amount=paid_amt,
                    payment_account=updated.payment_account or "Cash",
                    description=f"Sales Invoice #{invoice_id} Receipt",
                )
            else:
                paid_amt = round(max(float(updated.paid_amount or 0.0), ledger_paid), 2)
                updated.paid_amount = paid_amt

            net_tot = max(0.0, float(updated.total_amount or 0.0) - float(updated.discount or 0.0))
            if paid_amt > net_tot + 0.01 and net_tot > 0:
                updated.payment_status = "Overpaid"
            elif paid_amt >= net_tot - 0.01 and net_tot > 0:
                updated.payment_status = "Paid"
            elif paid_amt > 0.01:
                updated.payment_status = "Partial"
            else:
                updated.payment_status = "Unpaid"

        VerificationLockGuard.apply_post_mutation_transition("invoices", invoice_id)

        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="UPDATE",
            entity_type="invoices",
            entity_id=invoice_id,
            company_id=db_invoice.company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
            after_state={
                "client_id": invoice.client_id,
                "total_amount": float(updated.total_amount) if updated.total_amount else 0.0,
                "paid_amount": float(updated.paid_amount) if updated.paid_amount else 0.0,
                "payment_status": updated.payment_status,
            },
        )
        db.commit()
        db.refresh(updated)
        return updated
    except HTTPException:
        db.rollback()
        raise
    except Exception:
        db.rollback()
        raise

@router.delete("/invoices/{invoice_id}")
def delete_invoice(
    invoice_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "delete")),
    db: Session = Depends(get_tenant_db)
):
    db_invoice = LockManager.acquire_level1_entity(db, models.Invoice, invoice_id)
    if not db_invoice:
        raise HTTPException(status_code=404, detail="Invoice not found")

    TenantGuard.validate_record_access(db, current_user, db_invoice)

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="invoices",
        entity_id=invoice_id,
        is_delete=True
    )

    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, db_invoice.company_id or company_id, getattr(db_invoice, "date", None), action_label="delete sales order")

    before_state = {
        "client_id": db_invoice.client_id,
        "total_amount": float(db_invoice.total_amount) if db_invoice.total_amount else 0.0
    }
    from services.audit_recycle_service import archive_to_recycle_bin
    inv_items = db.query(models.InvoiceItem).filter(models.InvoiceItem.invoice_id == invoice_id).all()
    archive_to_recycle_bin(
        db,
        entity_type="invoices",
        entity_id=invoice_id,
        parent_record=db_invoice,
        children={"items": inv_items},
        actor=current_user,
        company_id=db_invoice.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted Sales Order #{invoice_id} (Total {float(db_invoice.total_amount or 0):.2f})",
    )

    result = crud.delete_invoice(db, invoice_id)

    VerificationLockGuard.apply_post_mutation_transition("invoices", invoice_id, is_delete=True)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="invoices",
        entity_id=invoice_id,
        company_id=db_invoice.company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
        metadata={"deleted": True}
    )
    db.commit()
    return result


def _require_sales_payment_perm(reg_db: Session, user: models.User, company_id: int, action: str = "collect"):
    if RBACService.is_read_only_user(reg_db, user, company_id) and action not in ("read", "view"):
        raise HTTPException(status_code=403, detail="Read-only access: sales receipt modifications are not permitted.")
    if action in ("read", "view"):
        checks = [
            ("sales.invoices", "view"),
            ("sales.invoices", "view_details"),
            ("sales.receipts", "view"),
            ("sales", "view"),
            ("sales", "read"),
        ]
    else:
        checks = [
            ("sales.receipts", "collect"),
            ("sales.receipts", "manage"),
            ("sales.invoices", "edit"),
            ("sales.invoices", "create"),
            ("sales", "update"),
            ("sales", "edit"),
            ("sales", "manage"),
        ]
    if not any(RBACService.has_permission(reg_db, user, company_id, mod, act) for mod, act in checks):
        raise HTTPException(status_code=403, detail="Access Denied: Requires sales receipt/payment permission.")


@router.get("/clients/{client_id}/eligible-gst-invoices")
def get_client_eligible_gst_invoices(
    client_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_sales_payment_perm(reg_db, current_user, company_id, "read")
    from services.invoice_payment_service import resolve_eligible_sales_invoices
    return resolve_eligible_sales_invoices(db, company_id, client_id)


@router.get("/gst-invoices/{invoice_id}/payments")
def get_gst_invoice_payments(
    invoice_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_sales_payment_perm(reg_db, current_user, company_id, "read")
    from services.invoice_payment_service import list_invoice_payments
    return list_invoice_payments(db, is_purchase=False, invoice_id=invoice_id, company_id=company_id)


@router.get("/gst-invoices/bulk-payments")
def list_sales_bulk_payments(
    client_id: Optional[int] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_gst_invoice_perm(reg_db, current_user, company_id, "read")
    from services.invoice_payment_service import list_bulk_payments
    return list_bulk_payments(
        db,
        is_purchase=False,
        company_id=company_id,
        party_id=client_id,
    )


@router.post("/gst-invoices/bulk-payment")
def create_sales_bulk_payment(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    _require_sales_payment_perm(reg_db, current_user, company_id, "collect")
    from services.invoice_payment_service import process_bulk_payment
    return process_bulk_payment(
        db,
        is_purchase=False,
        payload=payload,
        company_id=company_id,
        current_user=current_user,
        reg_db=reg_db,
        idempotency_key=x_idempotency_key,
    )


@router.post("/gst-invoices/{invoice_id}/payments")
def create_gst_invoice_payment(
    invoice_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    _require_sales_payment_perm(reg_db, current_user, company_id, "collect")
    from services.invoice_payment_service import process_individual_payment
    return process_individual_payment(
        db,
        is_purchase=False,
        invoice_id=invoice_id,
        payload=payload,
        company_id=company_id,
        current_user=current_user,
        reg_db=reg_db,
        idempotency_key=x_idempotency_key,
    )


@router.post("/orders/{sale_id}/payment")
def create_sales_order_payment(
    sale_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    """Associates a Sales Order payment with its active linked GST Invoice to avoid duplicate postings."""
    _require_sales_payment_perm(reg_db, current_user, company_id, "collect")
    from services.invoice_payment_service import EXCLUDED_STATUSES, process_individual_payment, ensure_payment_management_schema
    ensure_payment_management_schema(db)

    sale = (
        db.query(models.Invoice)
        .filter(
            models.Invoice.id == sale_id,
            models.Invoice.company_id == company_id,
        )
        .first()
    )
    if not sale:
        raise HTTPException(status_code=404, detail="Sales Order not found.")

    linked = (
        db.query(models.GstInvoice)
        .filter(
            models.GstInvoice.sale_id == sale_id,
            models.GstInvoice.company_id == company_id,
        )
        .order_by(models.GstInvoice.id.desc())
        .all()
    )
    target_gi = None
    for gi in linked:
        if str(gi.status or "").strip().lower() not in (EXCLUDED_STATUSES | {"paid"}):
            target_gi = gi
            break

    if not target_gi:
        raise HTTPException(
            status_code=400,
            detail="No unpaid/partial GST Invoice is linked to this Sales Order yet. Create the GST Invoice first.",
        )

    return process_individual_payment(
        db,
        is_purchase=False,
        invoice_id=target_gi.id,
        payload=payload,
        company_id=company_id,
        current_user=current_user,
        reg_db=reg_db,
        idempotency_key=x_idempotency_key,
    )


def _require_gst_invoice_perm(reg_db: Session, user: models.User, company_id: int, action: str):
    if RBACService.is_read_only_user(reg_db, user, company_id) and action not in ("read", "view"):
        raise HTTPException(status_code=403, detail="Read-only access: sales invoice modifications are not permitted.")
    if action in ("read", "view"):
        checks = [
            ("sales.invoices", "view"),
            ("sales.invoices", "view_details"),
            ("sales.invoices", "read"),
            ("sales", "view"),
            ("sales", "read"),
        ]
    else:
        checks = [
            ("sales.invoices", "edit"),
            ("sales.invoices", "update"),
            ("sales.invoices", "manage"),
            ("sales", "update"),
            ("sales", "edit"),
            ("sales", "manage"),
        ]
    if not any(RBACService.has_permission(reg_db, user, company_id, mod, act) for mod, act in checks):
        raise HTTPException(status_code=403, detail=f"Access Denied: Requires sales invoice {action} permission.")


def _serialize_gst_invoice(
    db: Session,
    gi: models.GstInvoice,
    items: list[models.GstInvoiceItem],
    *,
    include_period_balance: bool = False,
    reg_db: Optional[Session] = None,
) -> dict:
    from services.invoice_payment_service import (
        compute_gst_invoice_financials,
        from_paise,
        get_recorded_invoice_payment_totals,
    )

    cust = None
    if gi.customer_snapshot:
        try:
            parsed = json.loads(gi.customer_snapshot)
            if isinstance(parsed, dict):
                cust = parsed
        except Exception:
            cust = None
    if not cust and gi.customer_id:
        gc = db.query(models.GstCustomer).filter(models.GstCustomer.id == gi.customer_id).first()
        if gc:
            cust = {
                "id": gc.id,
                "name_board": gc.name_board,
                "company_name": gc.name_board,
                "gstin": gc.gstin or "",
                "state": gc.state or "",
                "address": gc.address or "",
                "contact_person": gc.contact_person or "",
                "phone": gc.phone or "",
            }

    sale_order_date = getattr(gi, "sale_order_date", None)
    if (not sale_order_date) and gi.sale_id:
        so = db.query(models.Invoice).filter(models.Invoice.id == gi.sale_id).first()
        if so and so.date is not None:
            sale_order_date = so.date.strftime("%d/%m/%Y") if hasattr(so.date, "strftime") else str(so.date)[:10]

    rec_p, rec_d, rec_cnt = get_recorded_invoice_payment_totals(
        db, is_purchase=False, invoice_id=gi.id, company_id=gi.company_id
    )
    fin = compute_gst_invoice_financials(gi)
    period_bal = None
    if include_period_balance:
        try:
            from services.financial_period_service import get_invoice_party_period_summary
            period_bal = get_invoice_party_period_summary(
                db,
                company_id=gi.company_id or 1,
                entity_type="client",
                entity_id=gi.customer_id,
                party_name=(cust or {}).get("name_board") or (cust or {}).get("company_name"),
                party_gstin=(cust or {}).get("gstin"),
                invoice_id=gi.id,
                linked_order_id=gi.sale_id,
                invoice_date=gi.date,
                invoice_grand_total=float(gi.grand_total or 0.0),
                reg_db=reg_db,
            )
        except Exception:
            period_bal = None

    out_items = []
    for it in items:
        item_gst = round(
            float(it.cgst_rate or 0.0) + float(it.sgst_rate or 0.0) + float(it.igst_rate or 0.0),
            2,
        )
        if item_gst <= 0 and (
            float(it.cgst_amount or 0.0) + float(it.sgst_amount or 0.0) + float(it.igst_amount or 0.0) > 0
        ):
            item_gst = float(gi.gst_rate or 0.0)
        out_items.append(
            {
                "id": it.id,
                "invoice_id": it.invoice_id,
                "s_no": it.s_no,
                "description": it.description,
                "sub_type_id": getattr(it, "sub_type_id", None),
                "sub_type_name": getattr(it, "sub_type_name", None),
                "hsn": it.hsn,
                "qty": it.qty,
                "rate": it.rate,
                "amount": it.amount,
                "unit": it.unit,
                "discount": it.discount,
                "taxable_amount": it.taxable_amount,
                "cgst_rate": it.cgst_rate,
                "cgst_amount": it.cgst_amount,
                "sgst_rate": it.sgst_rate,
                "sgst_amount": it.sgst_amount,
                "igst_rate": it.igst_rate,
                "igst_amount": it.igst_amount,
                "gst_rate": item_gst,
                "item_total": it.item_total,
                "unit_type": it.unit_type,
                "secondary_quantity": it.secondary_quantity,
                "secondary_unit": it.secondary_unit,
            }
        )

    return {
        "id": gi.id,
        "company_id": gi.company_id,
        "sale_id": gi.sale_id,
        "invoice_no": gi.invoice_no,
        "date": gi.date,
        "sale_order_date": sale_order_date,
        "customer_id": gi.customer_id,
        "customer": cust or {},
        "customer_name": (cust or {}).get("name_board") or (cust or {}).get("company_name") or "",
        "customer_snapshot": gi.customer_snapshot,
        "weight": gi.weight,
        "weight_adj": gi.weight_adj,
        "total_weight": gi.total_weight,
        "loading_charges": gi.loading_charges,
        "freight_charges": gi.freight_charges,
        "freight_paid_by": gi.freight_paid_by,
        "vehicle_no": gi.vehicle_no,
        "lr_no": gi.lr_no,
        "transporter": gi.transporter,
        "gst_rate": gi.gst_rate,
        "is_inter_state": gi.is_inter_state,
        "subtotal": gi.subtotal,
        "taxable_amount": gi.taxable_amount,
        "cgst_amount": gi.cgst_amount,
        "sgst_amount": gi.sgst_amount,
        "igst_amount": gi.igst_amount,
        "round_off": gi.round_off,
        "grand_total": gi.grand_total,
        "remarks": gi.remarks,
        "bank_details": gi.bank_details,
        "payment_account": gi.payment_account,
        "payment_account_type": gi.payment_account_type,
        "payment_account_id": gi.payment_account_id,
        "payment_method": gi.payment_method,
        "paid_amount": gi.paid_amount,
        "discount": gi.discount,
        "balance_amount": fin["outstanding_balance"] if gi.balance_amount is None else gi.balance_amount,
        "status": gi.status,
        "due_date": gi.due_date,
        "place_of_supply": gi.place_of_supply,
        "reverse_charge": gi.reverse_charge,
        "irn": gi.irn,
        "ack_no": gi.ack_no,
        "ack_date": gi.ack_date,
        "qr_code": gi.qr_code,
        "e_way_bill_no": gi.e_way_bill_no,
        "ship_name": gi.ship_name,
        "ship_address": gi.ship_address,
        "ship_gstin": gi.ship_gstin,
        "ship_state": gi.ship_state,
        "ship_state_code": gi.ship_state_code,
        "ship_contact": gi.ship_contact,
        "ship_phone": gi.ship_phone,
        "transport_mode": gi.transport_mode,
        "delivery_date": gi.delivery_date,
        "payment_terms": gi.payment_terms,
        "payment_due_date": gi.payment_due_date,
        "declaration": gi.declaration,
        "upi_id": getattr(gi, "upi_id", None),
        "cheque_no": getattr(gi, "cheque_no", None),
        "cheque_date": getattr(gi, "cheque_date", None),
        "reference_no": getattr(gi, "reference_no", None),
        "recorded_payment_total": from_paise(rec_p),
        "recorded_discount_total": from_paise(rec_d),
        "payment_history_count": rec_cnt,
        "created_at": gi.created_at,
        **({"period_balance": period_bal} if period_bal is not None else {}),
        "items": out_items,
    }


@router.get("/gst-invoices/{invoice_id}")
def get_gst_invoice_detail(
    invoice_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_gst_invoice_perm(reg_db, current_user, company_id, "read")
    from services.invoice_payment_service import ensure_payment_management_schema
    ensure_payment_management_schema(db)
    gi = (
        db.query(models.GstInvoice)
        .filter(
            models.GstInvoice.id == invoice_id,
            models.GstInvoice.company_id == company_id,
        )
        .first()
    )
    if not gi:
        raise HTTPException(status_code=404, detail="Sales / GST Invoice not found.")
    items = (
        db.query(models.GstInvoiceItem)
        .filter(models.GstInvoiceItem.invoice_id == gi.id)
        .order_by(models.GstInvoiceItem.s_no.asc())
        .all()
    )
    return _serialize_gst_invoice(db, gi, items, include_period_balance=True, reg_db=reg_db)


@router.put("/gst-invoices/{invoice_id}")
def update_gst_invoice_detail(
    invoice_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_gst_invoice_perm(reg_db, current_user, company_id, "update")
    from services.invoice_payment_service import (
        _sync_sale_order_from_gst_invoices,
        compute_gst_invoice_financials,
        ensure_payment_management_schema,
        validate_invoice_edit_against_payment_history,
    )
    ensure_payment_management_schema(db)
    gi = LockManager.acquire_level1_entity(db, models.GstInvoice, invoice_id)
    if not gi:
        raise HTTPException(status_code=404, detail="Sales / GST Invoice not found.")
    TenantGuard.validate_record_access(db, current_user, gi)
    VerificationLockGuard.check_mutation_allowed(
        db=db, current_user=current_user, entity_type="gst_invoices", entity_id=invoice_id
    )
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, company_id, gi.date, action_label="edit sales invoice")
    if payload.get("date"):
        ensure_period_open_for_date(db, company_id, payload.get("date"), action_label="move sales invoice")

    before_state = {
        "invoice_no": gi.invoice_no,
        "grand_total": gi.grand_total,
        "paid_amount": gi.paid_amount,
        "discount": gi.discount,
        "balance_amount": gi.balance_amount,
        "status": gi.status,
    }
    try:
        for k, v in payload.items():
            if k in ("items", "id", "company_id", "created_at"):
                continue
            if k == "invoice_no":
                clean_no = str(v or "").strip()
                if not clean_no:
                    raise HTTPException(status_code=400, detail="Invoice number cannot be empty.")
                dup = (
                    db.query(models.GstInvoice.id)
                    .filter(
                        models.GstInvoice.id != invoice_id,
                        models.GstInvoice.company_id == company_id,
                        models.GstInvoice.invoice_no == clean_no,
                    )
                    .first()
                )
                if dup:
                    raise HTTPException(status_code=400, detail=f"Sales Invoice number '{clean_no}' already exists.")
                gi.invoice_no = clean_no
                continue
            if hasattr(models.GstInvoice, k):
                setattr(gi, k, v)

        raw_freight_by = str(gi.freight_paid_by or "Buyer").strip().lower()
        if raw_freight_by == "none":
            gi.freight_paid_by = "None"
            gi.loading_charges = 0.0
            gi.freight_charges = 0.0
        elif raw_freight_by == "seller":
            gi.freight_paid_by = "Seller"
        elif raw_freight_by == "buyer":
            gi.freight_paid_by = "Buyer"

        if payload.get("apply_round_off") is True or ("grand_total" not in payload and ("taxable_amount" in payload or "raw_total" in payload)):
            from services.rounding_service import resolve_invoice_total_with_rule
            fallback_raw = (
                float(gi.taxable_amount or 0.0)
                + float(gi.cgst_amount or 0.0)
                + float(gi.sgst_amount or 0.0)
                + float(gi.igst_amount or 0.0)
            )
            resolved_gt, resolved_ro = resolve_invoice_total_with_rule(
                reg_db,
                gi.company_id or company_id,
                is_purchase=False,
                payload=payload,
                fallback_raw_total=fallback_raw,
            )
            gi.grand_total = resolved_gt
            gi.round_off = resolved_ro

        new_paid = float(gi.paid_amount or 0.0)
        new_disc = float(gi.discount or 0.0)
        new_grand = float(gi.grand_total or 0.0)
        if new_paid < 0 or new_disc < 0:
            raise HTTPException(status_code=400, detail="Paid amount and discount cannot be negative.")

        validate_invoice_edit_against_payment_history(
            db,
            is_purchase=False,
            invoice_id=invoice_id,
            new_grand_total=new_grand,
            new_paid_amount=new_paid,
            new_discount=new_disc,
            company_id=gi.company_id or company_id,
        )

        fin = compute_gst_invoice_financials(gi)
        gi.balance_amount = fin["outstanding_balance"]
        if str(gi.status or "").strip().lower() not in ("cancelled", "void", "reversed", "deleted"):
            gi.status = fin["status"]

        if "items" in payload:
            db.query(models.GstInvoiceItem).filter(models.GstInvoiceItem.invoice_id == invoice_id).delete()
            created_items = []
            for idx, it in enumerate(payload.get("items") or [], start=1):
                item_fields = {
                    k: v for k, v in it.items()
                    if k not in ("id", "company_id", "invoice_id") and hasattr(models.GstInvoiceItem, k)
                }
                if item_fields.get("sub_type_id") is not None:
                    sub_obj = db.query(models.ProductSubType).filter(
                        models.ProductSubType.id == item_fields["sub_type_id"]
                    ).first()
                    if sub_obj and not item_fields.get("sub_type_name"):
                        item_fields["sub_type_name"] = sub_obj.name
                item_fields["company_id"] = gi.company_id or company_id
                item_fields["invoice_id"] = gi.id
                item_fields.setdefault("s_no", idx)
                db_item = models.GstInvoiceItem(**item_fields)
                db.add(db_item)
                created_items.append(db_item)
        else:
            created_items = (
                db.query(models.GstInvoiceItem)
                .filter(models.GstInvoiceItem.invoice_id == invoice_id)
                .order_by(models.GstInvoiceItem.s_no.asc())
                .all()
            )

        _sync_sale_order_from_gst_invoices(db, gi.sale_id, company_id)
        VerificationLockGuard.apply_post_mutation_transition("gst_invoices", invoice_id)
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="UPDATE",
            entity_type="gst_invoices",
            entity_id=invoice_id,
            company_id=gi.company_id or company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
            after_state={
                "invoice_no": gi.invoice_no,
                "grand_total": gi.grand_total,
                "round_off": gi.round_off,
                "original_calculated_total": round(float(gi.grand_total or 0.0) - float(gi.round_off or 0.0), 2),
                "paid_amount": gi.paid_amount,
                "discount": gi.discount,
                "balance_amount": gi.balance_amount,
                "status": gi.status,
            },
        )
        db.commit()
    except HTTPException:
        db.rollback()
        raise
    except Exception as exc:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"Failed to update sales invoice: {str(exc)}")

    db.refresh(gi)
    for it in created_items:
        db.refresh(it)
    return _serialize_gst_invoice(db, gi, created_items, include_period_balance=True, reg_db=reg_db)
