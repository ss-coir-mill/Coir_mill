from fastapi import APIRouter, Depends, HTTPException, Header
from pydantic import BaseModel
from sqlalchemy import or_
from sqlalchemy.orm import Session
from datetime import datetime
from typing import Optional
import json
import uuid
import models, schemas, auth, database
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
    target_account_id: Optional[int] = None
    target_account_name: Optional[str] = None
    amount: float
    txn_date: Optional[str] = None
    payment_mode: Optional[str] = None
    reference: Optional[str] = None
    notes: Optional[str] = None
    offline_id: Optional[str] = None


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

    amount = round(float(payload.amount or 0.0), 2)
    if amount <= 0:
        raise HTTPException(status_code=400, detail="Transfer amount must be greater than zero.")

    source_q = source_db.query(models.Account).filter(
        models.Account.company_id == company.id,
        or_(models.Account.active >= 1, models.Account.active.is_(None)),
    )
    source_acc = None
    if payload.source_account_id is not None:
        source_acc = source_q.filter(models.Account.id == payload.source_account_id).first()
    if source_acc is None and (payload.source_account_name or "").strip():
        source_acc = source_q.filter(models.Account.name == payload.source_account_name.strip()).first()
    if not source_acc:
        raise HTTPException(status_code=404, detail="Source payment account not found or inactive.")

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
    src_txn = None
    tgt_txn = None
    try:
        target_acc = _resolve_target_receiving_account(
            target_db,
            target_company.id,
            target_account_id=payload.target_account_id,
            target_account_name=payload.target_account_name,
        )

        from services.common_account_service import get_common_account_key

        src_key = get_common_account_key(source_acc)
        tgt_key = get_common_account_key(target_acc)
        if is_same_company and source_acc.id == target_acc.id:
            raise HTTPException(
                status_code=400,
                detail="Source and receiver payment accounts cannot be the same.",
            )
        if src_key and tgt_key and src_key == tgt_key:
            raise HTTPException(
                status_code=400,
                detail="Source and receiver refer to the same Common Organization Payment Account.",
            )

        if same_physical_db:
            LockManager.acquire_level4_accounts_sorted(source_db, models.Account, [source_acc.id, target_acc.id])
        else:
            LockManager.acquire_level4_accounts_sorted(source_db, models.Account, [source_acc.id])
            LockManager.acquire_level4_accounts_sorted(target_db, models.Account, [target_acc.id])

        src_sub = f"{target_company.name} ({target_acc.name})" if is_same_company else target_company.name
        tgt_sub = f"{company.name} ({source_acc.name})" if is_same_company else company.name
        src_detail = notes_str or (
            f"Account transfer to {target_acc.name}" if is_same_company else f"Transfer to {target_company.name}"
        )
        tgt_detail = notes_str or (
            f"Account transfer from {source_acc.name}" if is_same_company else f"Transfer from {company.name}"
        )
        src_desc = (
            f"Transfer to {target_acc.name}{suffix}"
            if is_same_company
            else f"Transfer to {target_company.name}{suffix}"
        )
        tgt_desc = (
            f"Transfer from {source_acc.name}{suffix}"
            if is_same_company
            else f"Transfer from {company.name}{suffix}"
        )

        src_txn = models.Transaction(
            company_id=company.id,
            offline_id=f"{transfer_code}-OUT",
            txn_date=txn_date,
            txn_type="Debit",
            module="Inter-Company Transfer",
            category="Transfer Out",
            subcategory=src_sub,
            detail=src_detail,
            amount=amount,
            payment_account=source_acc.name,
            reference=transfer_code,
            description=src_desc,
            source_module="INTERCOMPANY_TRANSFER",
            source_section="INTERCOMPANY_OUT",
            source_transaction_type="TRANSFER_OUT",
            created_at=now_str,
            updated_at=now_str,
        )
        source_db.add(src_txn)
        source_db.flush()
        src_txn.source_record_id = src_txn.id

        tgt_txn = models.Transaction(
            company_id=target_company.id,
            offline_id=f"{transfer_code}-IN",
            txn_date=txn_date,
            txn_type="Credit",
            module="Inter-Company Transfer",
            category="Transfer In",
            subcategory=tgt_sub,
            detail=tgt_detail,
            amount=amount,
            payment_account=target_acc.name,
            reference=transfer_code,
            description=tgt_desc,
            source_module="INTERCOMPANY_TRANSFER",
            source_section="INTERCOMPANY_IN",
            source_transaction_type="TRANSFER_IN",
            related_record_id=src_txn.id,
            created_at=now_str,
            updated_at=now_str,
        )
        target_db.add(tgt_txn)
        target_db.flush()
        tgt_txn.source_record_id = tgt_txn.id
        src_txn.related_record_id = tgt_txn.id

        recalculate_account_balance(source_db, company.id, source_acc.name, source_acc.id, reg_db=reg_db)
        recalculate_account_balance(target_db, target_company.id, target_acc.name, target_acc.id, reg_db=reg_db)

        GovernanceAuditHook.record_audit(
            db=source_db,
            actor=current_user,
            action="INTERCOMPANY_TRANSFER_OUT",
            entity_type="transactions",
            entity_id=src_txn.id,
            company_id=company.id,
            organisation_id=source_org_id,
            after_state={
                "transfer_ref": transfer_code,
                "is_same_company": is_same_company,
                "source_company_id": company.id,
                "source_account": source_acc.name,
                "target_company_id": target_company.id,
                "target_company_name": target_company.name,
                "target_account": target_acc.name,
                "amount": amount,
                "txn_date": txn_date,
            },
        )
        GovernanceAuditHook.record_audit(
            db=target_db,
            actor=current_user,
            action="INTERCOMPANY_TRANSFER_IN",
            entity_type="transactions",
            entity_id=tgt_txn.id,
            company_id=target_company.id,
            organisation_id=target_org_id,
            after_state={
                "transfer_ref": transfer_code,
                "is_same_company": is_same_company,
                "source_company_id": company.id,
                "source_company_name": company.name,
                "source_account": source_acc.name if is_same_company else None,
                "target_company_id": target_company.id,
                "target_account": target_acc.name,
                "amount": amount,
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
            "source_account_name": source_acc.name,
            "source_new_balance": round(float(source_acc.current_balance or 0.0), 2),
            "source_transaction_id": src_txn.id,
            "target_company_id": target_company.id,
            "target_company_name": target_company.name,
            "target_account_id": target_acc.id,
            "target_account_name": target_acc.name,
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
        if source_committed and src_txn is not None:
            try:
                CompensationTx = source_db.query(models.Transaction).filter(models.Transaction.id == src_txn.id).first()
                if CompensationTx:
                    source_db.delete(CompensationTx)
                    source_db.flush()
                    recalculate_account_balance(source_db, company.id, source_acc.name, source_acc.id, reg_db=reg_db)
                    source_db.commit()
            except Exception:
                source_db.rollback()
        else:
            source_db.rollback()
        raise HTTPException(status_code=500, detail=f"Inter-company transfer failed: {str(exc)}")
    finally:
        if not same_physical_db:
            target_db.close()
