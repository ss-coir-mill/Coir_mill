from fastapi import APIRouter, Depends, HTTPException, Header
from sqlalchemy.orm import Session
from typing import Optional
import models, schemas, crud, auth
from tenant_db_manager import get_tenant_db
from rbac import require_permission
from services.lock_manager import LockManager
from services.tenant_guard import TenantGuard
from services.governance_guard import (
    VerificationLockGuard,
    GovernanceAuditHook,
    IdempotencyGuard
)

router = APIRouter(prefix="/sales", tags=["sales"])

# --- Clients ---
@router.post("/clients", response_model=schemas.Client)
def create_client(
    client: schemas.ClientCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "create")),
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
    current_user: models.User = Depends(require_permission("sales", "read")),
    db: Session = Depends(get_tenant_db)
):
    return db.query(models.Client).filter(
        (models.Client.company_id == company_id) | (models.Client.company_id.is_(None))
    ).all()

@router.put("/clients/{client_id}", response_model=schemas.Client)
def update_client(
    client_id: int,
    client: schemas.ClientCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "update")),
    db: Session = Depends(get_tenant_db)
):
    return crud.update_client(db, client_id, client)

@router.delete("/clients/{client_id}")
def delete_client(
    client_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "delete")),
    db: Session = Depends(get_tenant_db)
):
    return crud.delete_client(db, client_id)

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

    created = crud.create_invoice(db, invoice)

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
