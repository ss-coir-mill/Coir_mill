from fastapi import APIRouter, Depends, HTTPException, Header
from sqlalchemy import or_
from sqlalchemy.orm import Session
from datetime import datetime
from typing import Optional
import models, schemas, auth, database
from tenant_db_manager import get_tenant_db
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
    for tx_data in transactions:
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
        models.Account.company_id == company_id,
        or_(models.Account.active >= 0, models.Account.active.is_(None)),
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
        if v is not None and hasattr(txn, k):
            setattr(txn, k, v)
    txn.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    db.flush()

    cascade_info = cascade_update_from_transaction(db, txn, eff_company_id, current_user)

    new_account = (txn.payment_account or "").strip()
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
