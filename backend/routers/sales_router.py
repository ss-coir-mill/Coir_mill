from fastapi import APIRouter, Body, Depends, HTTPException, Header
from sqlalchemy.orm import Session
from typing import Optional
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

# --- Clients ---
@router.post("/clients", response_model=schemas.Client)
def create_client(
    client: schemas.ClientCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_customer_permission(reg_db, current_user, company_id, "create")
    db_client = models.Client(company_id=company_id, **client.dict())
    db.add(db_client)
    db.commit()
    db.refresh(db_client)
    return db_client

@router.get("/clients", response_model=list[schemas.Client])
def get_clients(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_customer_permission(reg_db, current_user, company_id, "read")
    return db.query(models.Client).filter(
        (models.Client.company_id == company_id) | (models.Client.company_id.is_(None))
    ).all()

@router.put("/clients/{client_id}", response_model=schemas.Client)
def update_client(
    client_id: int,
    client: schemas.ClientCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_customer_permission(reg_db, current_user, company_id, "update")
    db_client = db.query(models.Client).filter(
        (models.Client.company_id == company_id) | (models.Client.company_id.is_(None)),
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
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_customer_permission(reg_db, current_user, company_id, "delete")
    db_client = db.query(models.Client).filter(
        (models.Client.company_id == company_id) | (models.Client.company_id.is_(None)),
        models.Client.id == client_id
    ).first()
    if not db_client:
        raise HTTPException(status_code=404, detail="Client not found.")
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
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "read")),
    db: Session = Depends(get_tenant_db)
):
    return db.query(models.Invoice).filter(
        (models.Invoice.company_id == company_id) | (models.Invoice.company_id.is_(None))
    ).all()

@router.put("/invoices/{invoice_id}", response_model=schemas.Invoice)
def update_invoice(
    invoice_id: int,
    invoice: schemas.InvoiceCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "update")),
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

    before_state = {
        "client_id": db_invoice.client_id,
        "total_amount": float(db_invoice.total_amount) if db_invoice.total_amount else 0.0
    }

    updated = crud.update_invoice(db, invoice_id, invoice)

    if any(
        getattr(invoice, k, None) is not None
        for k in ("paid_amount", "payment_account", "payment_date", "payment_status")
    ):
        from services.ledger_cascade_service import upsert_linked_ledger_transaction

        eff_cid = updated.company_id or company_id
        paid_amt = float(updated.paid_amount or 0.0)
        net_tot = max(0.0, float(updated.total_amount or 0.0) - float(updated.discount or 0.0))
        if not getattr(invoice, "payment_status", None):
            if paid_amt >= net_tot - 0.01 and net_tot > 0:
                updated.payment_status = "Paid"
            elif paid_amt > 0:
                updated.payment_status = "Partial"
            else:
                updated.payment_status = "Unpaid"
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
        after_state={"client_id": invoice.client_id, "total_amount": float(invoice.total_amount) if invoice.total_amount else 0.0}
    )
    db.commit()
    return updated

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

    before_state = {
        "client_id": db_invoice.client_id,
        "total_amount": float(db_invoice.total_amount) if db_invoice.total_amount else 0.0
    }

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
            (models.Invoice.company_id == company_id) | (models.Invoice.company_id.is_(None)),
        )
        .first()
    )
    if not sale:
        raise HTTPException(status_code=404, detail="Sales Order not found.")

    linked = (
        db.query(models.GstInvoice)
        .filter(
            models.GstInvoice.sale_id == sale_id,
            (models.GstInvoice.company_id == company_id) | (models.GstInvoice.company_id.is_(None)),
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
