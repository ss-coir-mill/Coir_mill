from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session
import models, schemas, crud, auth
from tenant_db_manager import get_tenant_db
from rbac import require_permission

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
    db: Session = Depends(get_tenant_db)
):
    return crud.create_invoice(db, invoice)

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
    return crud.update_invoice(db, invoice_id, invoice)

@router.delete("/invoices/{invoice_id}")
def delete_invoice(
    invoice_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("sales", "delete")),
    db: Session = Depends(get_tenant_db)
):
    return crud.delete_invoice(db, invoice_id)
