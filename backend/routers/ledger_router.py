from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
from datetime import datetime
import models, schemas, auth, database
from tenant_db_manager import get_tenant_db
from rbac import require_permission

router = APIRouter(prefix="/ledger", tags=["ledger"])

@router.post("/transactions", response_model=list[schemas.Transaction])
def sync_transactions(
    transactions: list[schemas.TransactionBase],
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "create")),
    db: Session = Depends(get_tenant_db)
):
    synced_txns = []
    for tx_data in transactions:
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
            # Upsert logic - update existing if needed
            for key, value in tx_data.dict().items():
                if value is not None:
                    setattr(existing, key, value)
            existing.company_id = company_id
            existing.updated_at = datetime.utcnow()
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
def sync_accounts(
    accounts: list[schemas.AccountBase],
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "create")),
    db: Session = Depends(get_tenant_db)
):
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
def get_accounts(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("ledger", "read")),
    db: Session = Depends(get_tenant_db)
):
    accounts = db.query(models.Account).filter(
        models.Account.company_id == company_id
    ).all()
    return accounts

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
