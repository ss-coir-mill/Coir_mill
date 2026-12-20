"""
Shared Global Round-Off Configuration & Deterministic Rounding Engine
===================================================================
Provides consistent rounding across backend & frontend for:
  1. HR & Employees -> Conversion Rate (`round_off_conversion_rate`)
  2. HR & Employees -> Payroll -> Permission Deduction (`round_off_permission_deduction`)
  3. HR & Employees -> Payroll -> Final Net Salary (`round_off_final_net_salary`)
  4. Billing & Operations -> Purchases -> Purchase Total (`round_off_purchase_total`)
  5. Billing & Operations -> Sales -> Sales Total (`round_off_sales_total`)
"""

from __future__ import annotations

import json
import math
from decimal import Decimal, InvalidOperation, ROUND_CEILING, ROUND_FLOOR, ROUND_HALF_UP
from typing import Any, Dict, Optional

from sqlalchemy.orm import Session

import models

ALLOWED_ROUND_OFF_MODES = (
    "none",
    "nearest_5",
    "nearest_10",
    "nearest_5_then_10",
    "ceiling",
    "floor",
    "normal",
    "editable",
)

ROUND_OFF_KEYS = (
    "round_off_conversion_rate",
    "round_off_permission_deduction",
    "round_off_final_net_salary",
    "round_off_purchase_total",
    "round_off_sales_total",
)

ROUND_OFF_DEFAULTS: Dict[str, str] = {
    "round_off_conversion_rate": "normal",
    "round_off_permission_deduction": "none",
    "round_off_final_net_salary": "editable",
    "round_off_purchase_total": "normal",
    "round_off_sales_total": "normal",
}

GLOBAL_FORMAT_CONFIG_CATEGORY = "__GLOBAL_FORMAT_SETTINGS__"
GLOBAL_FORMAT_CONFIG_NAME = "default"


def normalize_round_off_mode(raw: Any, fallback: str = "none") -> str:
    val = str(raw or "").strip().lower()
    if val in ALLOWED_ROUND_OFF_MODES:
        return val
    fb = str(fallback or "none").strip().lower()
    return fb if fb in ALLOWED_ROUND_OFF_MODES else "none"


def _round_half_up_step(dec_val: Decimal, step: int) -> Decimal:
    step_dec = Decimal(str(step))
    if dec_val >= Decimal("0"):
        return (dec_val / step_dec).quantize(Decimal("1"), rounding=ROUND_HALF_UP) * step_dec
    return -((abs(dec_val) / step_dec).quantize(Decimal("1"), rounding=ROUND_HALF_UP) * step_dec)


def apply_round_off(value: float, mode: Any, *, unrounded_decimals: int = 2) -> float:
    """
    Applies a configured Round-Off mode deterministically using Decimal arithmetic:
      - none: Keep 2-decimal precision (`ROUND_HALF_UP`), no integer/slab rounding.
      - editable: Keep 2-decimal precision (`ROUND_HALF_UP`) as initial value; manual edit allowed.
      - nearest_5: Half-up to nearest multiple of ₹5.
      - nearest_10: Half-up to nearest multiple of ₹10.
      - nearest_5_then_10: Exact two-stage rule: clean to 2 decimals -> half-up to nearest ₹5 ->
        half-up to nearest ₹10 (₹5 midpoint rounds away from zero to ₹10).
      - ceiling: Round up toward +infinity to whole ₹1 (`ROUND_CEILING`).
      - floor: Round down toward -infinity to whole ₹1 (`ROUND_FLOOR`).
      - normal: Standard half-up rounding to nearest whole ₹1 (`ROUND_HALF_UP`).
    """
    raw = float(value or 0.0)
    if not math.isfinite(raw):
        return 0.0

    m = normalize_round_off_mode(mode, fallback="none")
    q_fmt = f"0.{'0' * max(0, unrounded_decimals)}" if unrounded_decimals > 0 else "1"
    try:
        d = Decimal(f"{raw:.6f}").quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP)
    except (InvalidOperation, ValueError):
        return 0.0

    if m in ("none", "editable"):
        out = float(d.quantize(Decimal(q_fmt), rounding=ROUND_HALF_UP))
        return 0.0 if out == 0.0 else out

    if m == "normal":
        if d >= Decimal("0"):
            res = d.quantize(Decimal("1"), rounding=ROUND_HALF_UP)
        else:
            res = -abs(d).quantize(Decimal("1"), rounding=ROUND_HALF_UP)
    elif m == "ceiling":
        res = d.quantize(Decimal("1"), rounding=ROUND_CEILING)
    elif m == "floor":
        res = d.quantize(Decimal("1"), rounding=ROUND_FLOOR)
    elif m == "nearest_5":
        res = _round_half_up_step(d, 5)
    elif m == "nearest_10":
        res = _round_half_up_step(d, 10)
    elif m == "nearest_5_then_10":
        cleaned = d.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        step5 = _round_half_up_step(cleaned, 5)
        res = _round_half_up_step(step5, 10)
    else:
        res = d.quantize(Decimal(q_fmt), rounding=ROUND_HALF_UP)

    out = float(res)
    return 0.0 if out == 0.0 else out


def _extract_prefs_dict(raw: Any) -> Dict[str, Any]:
    if isinstance(raw, dict):
        return dict(raw)
    if isinstance(raw, str) and raw.strip():
        try:
            parsed = json.loads(raw)
            if isinstance(parsed, dict):
                return parsed
        except Exception:
            pass
    return {}


def get_company_round_off_settings(
    reg_db: Optional[Session],
    company_id: Optional[int] = None,
    *,
    organisation_id: Optional[int] = None,
) -> Dict[str, str]:
    """
    Resolves effective Round-Off settings following Global Admin > Organisation > Default priority.
    """
    resolved = dict(ROUND_OFF_DEFAULTS)
    if reg_db is None:
        return resolved

    try:
        global_row = (
            reg_db.query(models.AppConfiguration)
            .filter(
                models.AppConfiguration.scope == "global",
                models.AppConfiguration.category == GLOBAL_FORMAT_CONFIG_CATEGORY,
                models.AppConfiguration.name == GLOBAL_FORMAT_CONFIG_NAME,
                models.AppConfiguration.status == "Active",
            )
            .order_by(models.AppConfiguration.id.desc())
            .first()
        )
        if global_row and global_row.extra_data:
            raw_g = _extract_prefs_dict(global_row.extra_data)
            if raw_g and raw_g.get("global_enforced") is not False:
                for k in ROUND_OFF_KEYS:
                    if k in raw_g:
                        resolved[k] = normalize_round_off_mode(raw_g[k], fallback=ROUND_OFF_DEFAULTS[k])
                return resolved
    except Exception:
        pass

    try:
        org_id = organisation_id
        if org_id is None and company_id is not None:
            comp = reg_db.query(models.Company).filter(models.Company.id == int(company_id)).first()
            if comp is not None:
                org_id = getattr(comp, "organization_id", None) or getattr(comp, "organisation_id", None)
        if org_id is not None:
            org = reg_db.query(models.Organisation).filter(models.Organisation.id == int(org_id)).first()
            if org is not None and getattr(org, "format_preferences_json", None):
                raw_o = _extract_prefs_dict(org.format_preferences_json)
                for k in ROUND_OFF_KEYS:
                    if k in raw_o:
                        resolved[k] = normalize_round_off_mode(raw_o[k], fallback=ROUND_OFF_DEFAULTS[k])
    except Exception:
        pass

    return resolved
