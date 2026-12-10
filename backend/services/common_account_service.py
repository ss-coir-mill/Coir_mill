"""
Service for managing Organization-wide Common Payment Accounts (`is_common_org = True`).
Propagates common accounts across all active companies in the same Organization and
synchronizes their authoritative `current_balance` whenever transactions are added,
updated, deleted, or account settings change in any company in the Organization.
"""

from contextlib import contextmanager
from datetime import datetime
import json
from typing import Iterable, Optional
import uuid

from sqlalchemy import func, inspect, or_, text
from sqlalchemy.orm import Session

import database
import models
from tenant_db_manager import TenantDatabaseManager, get_tenant_db


def parse_extra_json(raw_extra: Optional[str]) -> dict:
    if not raw_extra:
        return {}
    if isinstance(raw_extra, dict):
        return dict(raw_extra)
    try:
        parsed = json.loads(raw_extra)
        return parsed if isinstance(parsed, dict) else {}
    except Exception:
        return {}


def is_truthy(val) -> bool:
    return val is True or val == 1 or str(val).strip().lower() in ("true", "1")


def is_common_org_account(acc: Optional[models.Account]) -> bool:
    if acc is None:
        return False
    ed = parse_extra_json(getattr(acc, "extra_data", None))
    return is_truthy(ed.get("is_common_org"))


def get_common_account_key(acc: Optional[models.Account]) -> str:
    if acc is None:
        return ""
    ed = parse_extra_json(getattr(acc, "extra_data", None))
    return str(ed.get("common_account_key") or "").strip()


def get_company_org_id(company: Optional[models.Company]) -> Optional[int]:
    if company is None:
        return None
    return getattr(company, "organization_id", None) or getattr(company, "organisation_id", None)


def _is_same_test_session() -> bool:
    try:
        import main as app_main

        overrides = getattr(app_main.app, "dependency_overrides", {}) or {}
        return database.get_db in overrides or get_tenant_db in overrides
    except Exception:
        return False


def _account_has_fk_or_tx_history(db: Session, company_id: int, acc: models.Account) -> bool:
    try:
        tx_exists = (
            db.query(models.Transaction.id)
            .filter(
                models.Transaction.company_id == company_id,
                models.Transaction.payment_account == acc.name,
            )
            .first()
        )
        if tx_exists is not None:
            return True
    except Exception:
        pass

    try:
        insp = inspect(db.bind)
        if "daily_ledger_balances" in set(insp.get_table_names()):
            row = db.execute(
                text("SELECT 1 FROM `daily_ledger_balances` WHERE `account_id` = :aid LIMIT 1"),
                {"aid": int(acc.id)},
            ).fetchone()
            if row is not None:
                return True
    except Exception:
        pass
    return False


@contextmanager
def _open_org_company_sessions(
    source_db: Session,
    company_id: Optional[int],
    reg_db: Optional[Session] = None,
):
    """
    Yields `(org_id, source_company, [(comp, session, is_external), ...])`
    using `source_db` for any company sharing the same physical DB or test override
    and dedicated sessions only for separate tenant DBs.
    """
    owns_reg = False
    if reg_db is None:
        reg_db = database.SessionLocal()
        owns_reg = True

    external_sessions: list[Session] = []
    try:
        source_comp = (
            reg_db.query(models.Company).filter(models.Company.id == company_id).first()
            if company_id is not None
            else None
        )
        org_id = get_company_org_id(source_comp)
        if not org_id:
            yield (None, source_comp, [(source_comp, source_db, False)] if source_comp else [])
            return

        siblings = (
            reg_db.query(models.Company)
            .filter(
                models.Company.organization_id == org_id,
                models.Company.is_active == True,
            )
            .order_by(models.Company.id.asc())
            .all()
        )
        same_test = _is_same_test_session()
        source_url = None
        if not same_test and source_comp is not None:
            try:
                source_url = TenantDatabaseManager.get_company_url(source_comp)
            except Exception:
                source_url = None

        targets: list[tuple[models.Company, Session, bool]] = []
        opened_by_url: dict[str, Session] = {}
        for comp in siblings:
            if same_test or (source_comp is not None and comp.id == source_comp.id):
                targets.append((comp, source_db, False))
                continue

            comp_url = None
            try:
                comp_url = TenantDatabaseManager.get_company_url(comp)
            except Exception:
                comp_url = None

            if source_url and comp_url == source_url:
                targets.append((comp, source_db, False))
                continue

            if comp_url and comp_url in opened_by_url:
                targets.append((comp, opened_by_url[comp_url], False))
                continue

            try:
                t_db = TenantDatabaseManager.get_company_session(comp)
                if comp_url:
                    opened_by_url[comp_url] = t_db
                external_sessions.append(t_db)
                targets.append((comp, t_db, True))
            except Exception:
                continue

        yield (org_id, source_comp, targets)

        for ext_db in external_sessions:
            ext_db.commit()
    finally:
        for ext_db in external_sessions:
            try:
                ext_db.close()
            except Exception:
                pass
        if owns_reg:
            try:
                reg_db.close()
            except Exception:
                pass


def find_matching_common_account(
    db: Session,
    company_id: int,
    common_key: Optional[str] = None,
    candidate_names: Iterable[str] = (),
) -> Optional[models.Account]:
    clean_key = (common_key or "").strip()
    all_rows = (
        db.query(models.Account)
        .filter(models.Account.company_id == company_id)
        .order_by(models.Account.id.asc())
        .all()
    )
    if clean_key:
        for row in all_rows:
            ed = parse_extra_json(row.extra_data)
            if str(ed.get("common_account_key") or "").strip() == clean_key:
                return row

    lower_names = {str(n or "").strip().lower() for n in candidate_names if str(n or "").strip()}
    if lower_names:
        for row in all_rows:
            if (row.name or "").strip().lower() in lower_names and (row.active is None or row.active >= 0):
                return row
        for row in all_rows:
            if (row.name or "").strip().lower() in lower_names:
                return row
    return None


def _recalc_single_company_account(
    db: Session,
    company_id: Optional[int],
    acc: models.Account,
) -> None:
    txns = (
        db.query(models.Transaction)
        .filter(
            or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None))
            if company_id is not None
            else True,
            models.Transaction.payment_account == acc.name,
        )
        .all()
    )
    credits = sum(float(tx.amount or 0.0) for tx in txns if (tx.txn_type or "").strip().lower() == "credit")
    debits = sum(float(tx.amount or 0.0) for tx in txns if (tx.txn_type or "").strip().lower() == "debit")
    acc.current_balance = round(float(acc.opening_balance or 0.0) + credits - debits, 2)
    acc.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")


def recalculate_account_balance_common_aware(
    db: Session,
    company_id: Optional[int],
    account_name: Optional[str] = None,
    account_id: Optional[int] = None,
    *,
    reg_db: Optional[Session] = None,
    old_names: Iterable[str] = (),
) -> Optional[models.Account]:
    """
    Recalculates `current_balance` for an account. If the account is marked
    `is_common_org = True`, sums Credits - Debits across ALL active companies in the
    same Organization, mirrors the account across sibling companies if missing, and
    updates `current_balance` + shared metadata on every sibling company's row while
    preserving each company's own `is_default`.
    """
    acc = None
    if account_id is not None:
        acc = (
            db.query(models.Account)
            .filter(
                models.Account.id == account_id,
                or_(models.Account.company_id == company_id, models.Account.company_id.is_(None))
                if company_id is not None
                else True,
            )
            .first()
        )
    if acc is None and (account_name or "").strip():
        q = db.query(models.Account).filter(models.Account.name == account_name.strip())
        if company_id is not None:
            q = q.filter(or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)))
        acc = q.order_by(models.Account.company_id.desc()).first()

    if not acc:
        return None

    if not is_common_org_account(acc):
        _recalc_single_company_account(db, company_id, acc)
        return acc

    ed = parse_extra_json(acc.extra_data)
    common_key = str(ed.get("common_account_key") or "").strip()
    if not common_key:
        common_key = f"ORG-{uuid.uuid4().hex[:12].upper()}"
        ed["common_account_key"] = common_key

    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    eff_cid = acc.company_id if acc.company_id is not None else company_id

    with _open_org_company_sessions(db, eff_cid, reg_db=reg_db) as (org_id, _src_comp, company_sessions):
        if org_id is not None:
            ed["organization_id"] = org_id
        ed["is_common_org"] = True
        ed["account_type"] = ed.get("account_type") or (acc.type or "Cash")
        ed["opening_balance"] = float(acc.opening_balance or 0.0)
        acc.extra_data = json.dumps(ed)

        names_to_match = {acc.name}
        for n in old_names:
            clean_n = str(n or "").strip()
            if clean_n:
                names_to_match.add(clean_n)

        # Gather any prior names on existing mirrored rows too
        matched_rows: list[tuple[models.Company, Session, Optional[models.Account]]] = []
        for comp, c_db, _is_ext in company_sessions:
            if eff_cid is not None and comp.id == eff_cid:
                matched_rows.append((comp, c_db, acc))
                continue
            mirror = find_matching_common_account(
                c_db,
                comp.id,
                common_key=common_key,
                candidate_names=names_to_match,
            )
            if mirror is not None and (mirror.name or "").strip():
                names_to_match.add(mirror.name.strip())
            matched_rows.append((comp, c_db, mirror))

        # Rename linked transactions in sibling companies if the common account was renamed
        for comp, c_db, mirror in matched_rows:
            if mirror is not None and mirror.id != acc.id and mirror.name and mirror.name != acc.name:
                old_mirror_name = mirror.name
                c_db.query(models.Transaction).filter(
                    models.Transaction.company_id == comp.id,
                    models.Transaction.payment_account == old_mirror_name,
                ).update({"payment_account": acc.name}, synchronize_session=False)
                c_db.flush()

        # Sum Credits - Debits across all active companies in the organization, deduplicated
        seen_tx_keys: set[tuple[int, int]] = set()
        total_credits = 0.0
        total_debits = 0.0
        for comp, c_db, _mirror in matched_rows:
            db_ident = id(c_db.bind) if getattr(c_db, "bind", None) is not None else id(c_db)
            txns = (
                c_db.query(models.Transaction)
                .filter(
                    or_(models.Transaction.company_id == comp.id, models.Transaction.company_id.is_(None)),
                    models.Transaction.payment_account.in_(list(names_to_match)),
                )
                .all()
            )
            for tx in txns:
                key = (db_ident, int(tx.id))
                if key in seen_tx_keys:
                    continue
                seen_tx_keys.add(key)
                t_type = (tx.txn_type or "").strip().lower()
                amt = float(tx.amount or 0.0)
                if t_type == "credit":
                    total_credits += amt
                elif t_type == "debit":
                    total_debits += amt

        unified_balance = round(float(acc.opening_balance or 0.0) + total_credits - total_debits, 2)
        acc.current_balance = unified_balance
        acc.updated_at = now_str

        # Shared extra_data payload template (sibling preserves its own is_default flag)
        shared_extra = dict(ed)
        shared_extra.pop("is_default", None)

        for comp, c_db, mirror in matched_rows:
            if mirror is not None and mirror.id == acc.id:
                continue
            if mirror is None:
                sib_extra = dict(shared_extra)
                sib_extra["is_default"] = False
                mirror = models.Account(
                    company_id=comp.id,
                    name=acc.name,
                    type=acc.type,
                    opening_balance=float(acc.opening_balance or 0.0),
                    current_balance=unified_balance,
                    active=acc.active if acc.active is not None else 1,
                    extra_data=json.dumps(sib_extra),
                    created_at=now_str,
                    updated_at=now_str,
                )
                c_db.add(mirror)
            else:
                sib_extra_existing = parse_extra_json(mirror.extra_data)
                sib_is_default = is_truthy(sib_extra_existing.get("is_default")) if (acc.active or 0) > 0 else False
                sib_extra = dict(shared_extra)
                sib_extra["is_default"] = sib_is_default
                mirror.name = acc.name
                mirror.type = acc.type
                mirror.opening_balance = float(acc.opening_balance or 0.0)
                mirror.current_balance = unified_balance
                mirror.active = acc.active if acc.active is not None else 1
                mirror.extra_data = json.dumps(sib_extra)
                mirror.updated_at = now_str
            c_db.flush()

    db.flush()
    return acc


def unshare_common_org_account(
    db: Session,
    company_id: int,
    acc: models.Account,
    prev_common_key: str,
    *,
    reg_db: Optional[Session] = None,
) -> None:
    """Called when `is_common_org` is turned OFF on an existing common account."""
    clean_key = (prev_common_key or "").strip()
    ed = parse_extra_json(acc.extra_data)
    ed["is_common_org"] = False
    ed.pop("common_account_key", None)
    acc.extra_data = json.dumps(ed)
    _recalc_single_company_account(db, company_id, acc)

    if not clean_key:
        return

    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    with _open_org_company_sessions(db, company_id, reg_db=reg_db) as (_org_id, _src, company_sessions):
        for comp, c_db, _is_ext in company_sessions:
            if comp.id == company_id:
                continue
            mirror = find_matching_common_account(c_db, comp.id, common_key=clean_key)
            if mirror is None or mirror.id == acc.id:
                continue
            has_history = _account_has_fk_or_tx_history(c_db, comp.id, mirror)
            if has_history or abs(float(mirror.opening_balance or 0.0)) > 0.001:
                m_ed = parse_extra_json(mirror.extra_data)
                m_ed["is_common_org"] = False
                m_ed.pop("common_account_key", None)
                mirror.extra_data = json.dumps(m_ed)
                mirror.updated_at = now_str
                _recalc_single_company_account(c_db, comp.id, mirror)
            else:
                c_db.delete(mirror)
            c_db.flush()


def delete_or_archive_common_org_mirrors(
    db: Session,
    company_id: int,
    acc: models.Account,
    *,
    reg_db: Optional[Session] = None,
) -> None:
    """Safely deletes or archives sibling mirror rows when a common org account is deleted."""
    common_key = get_common_account_key(acc)
    if not common_key and not is_common_org_account(acc):
        return

    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
    with _open_org_company_sessions(db, company_id, reg_db=reg_db) as (_org_id, _src, company_sessions):
        for comp, c_db, _is_ext in company_sessions:
            if comp.id == company_id:
                continue
            mirror = find_matching_common_account(
                c_db,
                comp.id,
                common_key=common_key,
                candidate_names=[acc.name],
            )
            if mirror is None or mirror.id == acc.id:
                continue
            if _account_has_fk_or_tx_history(c_db, comp.id, mirror):
                mirror.active = -1
                mirror.updated_at = now_str
            else:
                c_db.delete(mirror)
            c_db.flush()
