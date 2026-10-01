from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session
import models, schemas, database, crud

router = APIRouter(prefix="/sales", tags=["sales"])

# --- Clients ---
@router.post("/clients", response_model=schemas.Client)
def create_client(client: schemas.ClientCreate, db: Session = Depends(database.get_db)):
    db_client = models.Client(**client.dict())
    db.add(db_client)
    db.commit()
    db.refresh(db_client)
    return db_client

@router.get("/clients", response_model=list[schemas.Client])
def get_clients(db: Session = Depends(database.get_db)):
    return db.query(models.Client).all()

@router.put("/clients/{client_id}", response_model=schemas.Client)
def update_client(client_id: int, client: schemas.ClientCreate, db: Session = Depends(database.get_db)):
    return crud.update_client(db, client_id, client)

@router.delete("/clients/{client_id}")
def delete_client(client_id: int, db: Session = Depends(database.get_db)):
    return crud.delete_client(db, client_id)

# --- Invoices ---
@router.post("/invoices", response_model=schemas.Invoice)
def construct_invoice(invoice: schemas.InvoiceCreate, db: Session = Depends(database.get_db)):
    return crud.create_invoice(db, invoice)

@router.get("/invoices", response_model=list[schemas.Invoice])
def get_invoices(db: Session = Depends(database.get_db)):
    return db.query(models.Invoice).all()

@router.put("/invoices/{invoice_id}", response_model=schemas.Invoice)
def update_invoice(invoice_id: int, invoice: schemas.InvoiceCreate, db: Session = Depends(database.get_db)):
    return crud.update_invoice(db, invoice_id, invoice)

@router.delete("/invoices/{invoice_id}")
def delete_invoice(invoice_id: int, db: Session = Depends(database.get_db)):
    return crud.delete_invoice(db, invoice_id)
