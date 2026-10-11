from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
from datetime import datetime
import models, schemas, auth, database

router = APIRouter(prefix="/ledger", tags=["ledger"])

@router.post("/transactions", response_model=list[schemas.Transaction])
def sync_transactions(transactions: list[schemas.TransactionBase], company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(database.get_db)):
    synced_txns = []
    for tx_data in transactions:
        # Check for existing by offline_id for idempotency
        existing = None
        if tx_data.offline_id:
            existing = db.query(models.Transaction).filter(
                models.Transaction.company_id == company_id,
                models.Transaction.offline_id == tx_data.offline_id
            ).first()
            
        if existing:
            # Upsert logic - update existing if needed
            for key, value in tx_data.dict().items():
                if value is not None:
                    setattr(existing, key, value)
            db.commit()
            db.refresh(existing)
            synced_txns.append(existing)
        else:
            new_tx = models.Transaction(
                company_id=company_id,
                **tx_data.dict()
            )
            db.add(new_tx)
            db.commit()
            db.refresh(new_tx)
            synced_txns.append(new_tx)
    return synced_txns

@router.post("/accounts", response_model=list[schemas.Account])
def sync_accounts(accounts: list[schemas.AccountBase], company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(database.get_db)):
    synced_accounts = []
    for acc_data in accounts:
        # Avoid duplicate names in same company (or use offline_id if passed)
        existing = db.query(models.Account).filter(
            models.Account.company_id == company_id, 
            models.Account.name == acc_data.name
        ).first()
        
        if existing:
            # Update balances safely
            existing.current_balance = acc_data.current_balance
            db.commit()
            db.refresh(existing)
            synced_accounts.append(existing)
        else:
            new_acc = models.Account(
                company_id=company_id,
                **acc_data.dict()
            )
            db.add(new_acc)
            db.commit()
            db.refresh(new_acc)
            synced_accounts.append(new_acc)
    return synced_accounts

@router.get("/accounts", response_model=list[schemas.Account])
def get_accounts(company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(database.get_db)):
    accounts = db.query(models.Account).filter(models.Account.company_id == company_id).all()
    return accounts

@router.get("/transactions", response_model=list[schemas.Transaction])
def get_transactions(company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(database.get_db)):
    txns = db.query(models.Transaction).filter(models.Transaction.company_id == company_id).order_by(models.Transaction.id.desc()).all()
    return txns
