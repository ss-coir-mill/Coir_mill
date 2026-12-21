"""Shared multi-account / multi-method payment split validation & serialization helpers."""

from __future__ import annotations

import json
import math
from typing import Any, Dict, List, Optional, Sequence
from fastapi import HTTPException
from sqlalchemy import or_
from sqlalchemy.orm import Session

import models


def _to_paise(val: Any) -> int:
    try:
        v = float(val or 0.0)
        if not math.isfinite(v):
            return 0
        return int(round(v * 100))
    except (TypeError, ValueError):
        return 0


def _from_paise(p: int) -> float:
    return round(p / 100.0, 2)


def _resolve_company_account(
    db: Session,
    company_id: int,
    account_id: Optional[int] = None,
    account_name: Optional[str] = None,
) -> Optional[models.Account]:
    acc = None
    if account_id is not None:
        try:
            aid = int(account_id)
        except (TypeError, ValueError):
            raise HTTPException(status_code=400, detail="Invalid payment_account_id in payment split.")
        acc = (
            db.query(models.Account)
            .filter(
                models.Account.id == aid,
                or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)),
            )
            .first()
        )
        if not acc:
            other = db.query(models.Account).filter(models.Account.id == aid).first()
            if other:
                raise HTTPException(
                    status_code=403,
                    detail=f"Payment Account #{aid} does not belong to this company.",
                )
            raise HTTPException(status_code=404, detail=f"Payment Account #{aid} not found.")
    elif (account_name or "").strip():
        clean_name = account_name.strip()
        acc = (
            db.query(models.Account)
            .filter(
                models.Account.name == clean_name,
                or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)),
            )
            .order_by(models.Account.company_id.desc())
            .first()
        )
        if not acc:
            raise HTTPException(status_code=400, detail=f"Payment Account '{clean_name}' not found.")

    if acc is not None and (acc.active is not None and int(acc.active) == 0):
        raise HTTPException(status_code=400, detail=f"Payment Account '{acc.name}' is inactive.")
    return acc


def normalize_and_validate_payment_splits(
    db: Session,
    company_id: int,
    *,
    expected_total: Optional[float] = None,
    payment_splits: Optional[Sequence[Dict[str, Any]]] = None,
    fallback_account_id: Optional[int] = None,
    fallback_account_name: Optional[str] = None,
    fallback_payment_mode: Optional[str] = None,
    fallback_reference_no: Optional[str] = None,
    fallback_bank_details: Optional[str] = None,
    allow_zero_total: bool = False,
) -> List[Dict[str, Any]]:
    """
    Validates single or multi-account payment splits against active company Payment Accounts
    and ensures exact integer-paise equality with `expected_total` when supplied.
    """
    raw_splits = [dict(s) for s in (payment_splits or []) if isinstance(s, dict)]

    if not raw_splits:
        total_p = _to_paise(expected_total) if expected_total is not None else 0
        if total_p <= 0:
            if allow_zero_total:
                return []
            raise HTTPException(status_code=400, detail="Payment amount must be greater than zero.")
        acc = _resolve_company_account(
            db,
            company_id,
            account_id=fallback_account_id,
            account_name=fallback_account_name,
        )
        if not acc:
            raise HTTPException(status_code=400, detail="A valid active Payment Account is required.")
        mode_val = (fallback_payment_mode or acc.type or "Cash").strip() or "Cash"
        return [
            {
                "account": acc,
                "payment_account_id": acc.id,
                "payment_account": acc.name,
                "payment_mode": mode_val,
                "amount": _from_paise(total_p),
                "amount_paise": total_p,
                "reference_no": (fallback_reference_no or "").strip() or None,
                "bank_details": (fallback_bank_details or "").strip() or None,
            }
        ]

    normalized: List[Dict[str, Any]] = []
    sum_p = 0
    for idx, row in enumerate(raw_splits):
        amt_raw = row.get("amount")
        try:
            amt_f = float(amt_raw or 0.0)
        except (TypeError, ValueError):
            raise HTTPException(status_code=400, detail=f"Payment split #{idx + 1} has an invalid amount.")
        if not math.isfinite(amt_f) or amt_f <= 0:
            raise HTTPException(
                status_code=400,
                detail=f"Payment split #{idx + 1} amount must be greater than zero.",
            )
        amt_p = _to_paise(amt_f)
        if amt_p <= 0:
            raise HTTPException(
                status_code=400,
                detail=f"Payment split #{idx + 1} amount must be at least 0.01.",
            )
        acc_id = row.get("payment_account_id") if row.get("payment_account_id") is not None else row.get("account_id")
        acc_name = row.get("payment_account") or row.get("payment_account_name") or row.get("account_name")
        acc = _resolve_company_account(
            db,
            company_id,
            account_id=acc_id,
            account_name=acc_name,
        )
        if not acc:
            raise HTTPException(
                status_code=400,
                detail=f"Payment split #{idx + 1} requires a valid active Payment Account.",
            )
        mode_val = (
            row.get("payment_mode")
            or row.get("payment_account_type")
            or fallback_payment_mode
            or acc.type
            or "Cash"
        )
        ref_val = (row.get("reference_no") or row.get("reference") or fallback_reference_no or "").strip() or None
        bd_val = (row.get("bank_details") or fallback_bank_details or "").strip() or None
        sum_p += amt_p
        normalized.append(
            {
                "account": acc,
                "payment_account_id": acc.id,
                "payment_account": acc.name,
                "payment_mode": str(mode_val).strip() or "Cash",
                "amount": _from_paise(amt_p),
                "amount_paise": amt_p,
                "reference_no": ref_val,
                "bank_details": bd_val,
            }
        )

    if expected_total is not None:
        exp_p = _to_paise(expected_total)
        if abs(sum_p - exp_p) > 1:
            raise HTTPException(
                status_code=400,
                detail=(
                    f"Total of payment splits ({_from_paise(sum_p):.2f}) must match "
                    f"the transaction payment amount ({_from_paise(exp_p):.2f})."
                ),
            )

    return normalized


def serialize_splits_public(splits: Sequence[Dict[str, Any]]) -> List[Dict[str, Any]]:
    return [
        {
            "payment_account_id": s.get("payment_account_id"),
            "payment_account": s.get("payment_account"),
            "payment_mode": s.get("payment_mode"),
            "amount": round(float(s.get("amount") or 0.0), 2),
            "reference_no": s.get("reference_no"),
        }
        for s in splits
    ]


def summarize_split_accounts(splits: Sequence[Dict[str, Any]], max_len: int = 240) -> str:
    if not splits:
        return ""
    if len(splits) == 1:
        return str(splits[0].get("payment_account") or "").strip()[:max_len]
    parts = [
        f"{s.get('payment_account')} ({float(s.get('amount') or 0.0):.2f})"
        for s in splits
        if (s.get("payment_account") or "").strip()
    ]
    joined = " + ".join(parts)
    if len(joined) <= max_len:
        return joined
    return joined[: max(0, max_len - 3)] + "..."


def parse_detail_dict(raw_detail: Any) -> Dict[str, Any]:
    if isinstance(raw_detail, dict):
        return dict(raw_detail)
    raw_str = str(raw_detail or "").strip()
    if raw_str.startswith("{"):
        try:
            dec = json.loads(raw_str)
            if isinstance(dec, dict):
                return dec
        except Exception:
            pass
    return {"note": raw_str} if raw_str else {}


def build_split_detail_json(
    splits: Sequence[Dict[str, Any]],
    *,
    base_detail: Any = None,
    split_group: Optional[str] = None,
    split_index: int = 0,
) -> str:
    base = parse_detail_dict(base_detail)
    pub = serialize_splits_public(splits)
    total_amt = round(sum(float(x["amount"] or 0.0) for x in pub), 2)
    base["payment_splits"] = pub
    base["split_count"] = len(pub)
    base["split_index"] = split_index
    base["total_amount"] = total_amt
    if split_group:
        base["split_group"] = split_group
    return json.dumps(base)


def extract_payment_splits_from_txns(txns: Sequence[models.Transaction]) -> List[Dict[str, Any]]:
    splits: List[Dict[str, Any]] = []
    for t in txns:
        splits.append(
            {
                "id": t.id,
                "payment_account": t.payment_account,
                "payment_mode": (t.subcategory or "").strip() or None,
                "amount": round(float(t.amount or 0.0), 2),
                "reference_no": t.reference,
            }
        )
    return splits
