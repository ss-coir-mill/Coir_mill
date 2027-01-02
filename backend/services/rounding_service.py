"""
Shared Global Round-Off Configuration & Deterministic Rounding Engine
===================================================================
Provides consistent 3-part configurable rounding across backend & frontend for:
  1. HR & Payroll -> Conversion Rate (`round_off_conversion_rate`)
  2. HR & Payroll -> Payroll -> Permission Deduction (`round_off_permission_deduction`)
  3. HR & Payroll -> Payroll -> Final Net Salary (`round_off_final_net_salary`)
  4. Billing & Operations -> Purchases -> Purchase Total (`round_off_purchase_total`)
  5. Billing & Operations -> Sales -> Sales Total (`round_off_sales_total`)

Each section is configured independently using three orthogonal fields:
  - mode: `none` | `round_off` | `editable` | `round_off_editable`
  - precision: `1` (Nearest ₹1) | `5` (Nearest ₹5) | `10` (Nearest ₹10) | `5_10` (Combined 5s & 10s, single-pass without sequential double rounding)
  - method: `up` (Always Round Up / Ceiling) | `down` (Always Round Down / Floor) | `normal` (Normal Half-Up)
"""

from __future__ import annotations

import copy
import json
import math
from decimal import Decimal, InvalidOperation, ROUND_CEILING, ROUND_FLOOR, ROUND_HALF_UP
from typing import Any, Dict, Optional

from sqlalchemy.orm import Session

import models

ALLOWED_ROUND_OFF_BEHAVIORS = (
    "none",
    "round_off",
    "editable",
    "round_off_editable",
)

ALLOWED_ROUND_OFF_PRECISIONS = (
    "1",
    "5",
    "10",
    "5_10",
)

ALLOWED_ROUND_OFF_METHODS = (
    "up",
    "down",
    "normal",
)

# Kept for backward compatibility with callers & legacy summary values
ALLOWED_ROUND_OFF_MODES = (
    "none",
    "round_off",
    "editable",
    "round_off_editable",
    "nearest_5",
    "nearest_10",
    "nearest_5_then_10",
    "5_10_normal",
    "5_10_up",
    "5_10_down",
    "1_up",
    "1_down",
    "5_up",
    "5_down",
    "10_up",
    "10_down",
    "ceiling",
    "floor",
    "normal",
)

ROUND_OFF_KEYS = (
    "round_off_conversion_rate",
    "round_off_permission_deduction",
    "round_off_final_net_salary",
    "round_off_purchase_total",
    "round_off_sales_total",
)

ROUND_OFF_RULE_DEFAULTS: Dict[str, Dict[str, str]] = {
    "round_off_conversion_rate": {"mode": "round_off", "precision": "1", "method": "normal"},
    "round_off_permission_deduction": {"mode": "none", "precision": "5_10", "method": "down"},
    "round_off_final_net_salary": {"mode": "editable", "precision": "10", "method": "up"},
    "round_off_purchase_total": {"mode": "round_off", "precision": "1", "method": "normal"},
    "round_off_sales_total": {"mode": "round_off", "precision": "1", "method": "normal"},
}

ROUND_OFF_DEFAULTS: Dict[str, str] = {
    "round_off_conversion_rate": "normal",
    "round_off_permission_deduction": "none",
    "round_off_final_net_salary": "editable",
    "round_off_purchase_total": "normal",
    "round_off_sales_total": "normal",
}

GLOBAL_FORMAT_CONFIG_CATEGORY = "__GLOBAL_FORMAT_SETTINGS__"
GLOBAL_FORMAT_CONFIG_NAME = "default"


def _norm_behavior(raw: Any, fallback: str = "none") -> str:
    val = str(raw or "").strip().lower()
    if val in ALLOWED_ROUND_OFF_BEHAVIORS:
        return val
    fb = str(fallback or "none").strip().lower()
    return fb if fb in ALLOWED_ROUND_OFF_BEHAVIORS else "none"


def _norm_precision(raw: Any, fallback: str = "1") -> str:
    val = str(raw or "").strip().lower()
    aliases = {
        "1s": "1",
        "nearest_1": "1",
        "5s": "5",
        "nearest_5": "5",
        "10s": "10",
        "nearest_10": "10",
        "5&10": "5_10",
        "5s_10s": "5_10",
        "both_5_10": "5_10",
        "both": "5_10",
    }
    val = aliases.get(val, val)
    if val in ALLOWED_ROUND_OFF_PRECISIONS:
        return val
    fb = str(fallback or "1").strip().lower()
    return fb if fb in ALLOWED_ROUND_OFF_PRECISIONS else "1"


def _norm_method(raw: Any, fallback: str = "normal") -> str:
    val = str(raw or "").strip().lower()
    aliases = {
        "ceiling": "up",
        "always_up": "up",
        "ceil": "up",
        "floor": "down",
        "always_down": "down",
        "half_up": "normal",
        "nearest": "normal",
    }
    val = aliases.get(val, val)
    if val in ALLOWED_ROUND_OFF_METHODS:
        return val
    fb = str(fallback or "normal").strip().lower()
    return fb if fb in ALLOWED_ROUND_OFF_METHODS else "normal"


def normalize_round_off_mode(raw: Any, fallback: str = "none") -> str:
    """Normalizes a legacy string or rule dict into a compact flat token."""
    if isinstance(raw, dict):
        return rule_to_legacy_mode(normalize_round_off_rule(raw))
    val = str(raw or "").strip().lower()
    if val in ALLOWED_ROUND_OFF_MODES:
        return val
    fb = str(fallback or "none").strip().lower()
    return fb if fb in ALLOWED_ROUND_OFF_MODES else "none"


def legacy_mode_to_rule(raw: Any, key: Optional[str] = None) -> Dict[str, str]:
    """Converts a flat mode token or structured dict into {mode, precision, method}."""
    base = copy.deepcopy(ROUND_OFF_RULE_DEFAULTS.get(key or "", {"mode": "none", "precision": "1", "method": "normal"}))
    if isinstance(raw, dict):
        return {
            "mode": _norm_behavior(raw.get("mode"), base["mode"]),
            "precision": _norm_precision(raw.get("precision"), base["precision"]),
            "method": _norm_method(raw.get("method"), base["method"]),
        }

    val = str(raw or "").strip().lower()
    if not val:
        return base
    if val.startswith("{"):
        try:
            parsed = json.loads(val)
            if isinstance(parsed, dict):
                return legacy_mode_to_rule(parsed, key=key)
        except Exception:
            pass

    legacy_map: Dict[str, Dict[str, str]] = {
        "none": {"mode": "none", "precision": base["precision"], "method": base["method"]},
        "editable": {"mode": "editable", "precision": base["precision"], "method": base["method"]},
        "round_off": {"mode": "round_off", "precision": base["precision"], "method": base["method"]},
        "round_off_editable": {"mode": "round_off_editable", "precision": base["precision"], "method": base["method"]},
        "normal": {"mode": "round_off", "precision": "1", "method": "normal"},
        "ceiling": {"mode": "round_off", "precision": "1", "method": "up"},
        "floor": {"mode": "round_off", "precision": "1", "method": "down"},
        "nearest_5": {"mode": "round_off", "precision": "5", "method": "normal"},
        "nearest_10": {"mode": "round_off", "precision": "10", "method": "normal"},
        # Single-pass combined 5/10 grid (never sequential double rounding)
        "nearest_5_then_10": {"mode": "round_off", "precision": "5_10", "method": "normal"},
        "5_10_normal": {"mode": "round_off", "precision": "5_10", "method": "normal"},
        "5_10_up": {"mode": "round_off", "precision": "5_10", "method": "up"},
        "5_10_down": {"mode": "round_off", "precision": "5_10", "method": "down"},
        "1_up": {"mode": "round_off", "precision": "1", "method": "up"},
        "1_down": {"mode": "round_off", "precision": "1", "method": "down"},
        "5_up": {"mode": "round_off", "precision": "5", "method": "up"},
        "5_down": {"mode": "round_off", "precision": "5", "method": "down"},
        "10_up": {"mode": "round_off", "precision": "10", "method": "up"},
        "10_down": {"mode": "round_off", "precision": "10", "method": "down"},
    }
    if val in legacy_map:
        return dict(legacy_map[val])
    return base


def normalize_round_off_rule(
    raw: Any,
    key: Optional[str] = None,
    fallback: Optional[Any] = None,
) -> Dict[str, str]:
    base = legacy_mode_to_rule(fallback, key=key) if fallback is not None else legacy_mode_to_rule(None, key=key)
    if raw is None:
        return base
    if isinstance(raw, dict):
        return {
            "mode": _norm_behavior(raw.get("mode"), base["mode"]),
            "precision": _norm_precision(raw.get("precision"), base["precision"]),
            "method": _norm_method(raw.get("method"), base["method"]),
        }
    return legacy_mode_to_rule(raw, key=key)


def rule_to_legacy_mode(rule: Dict[str, str]) -> str:
    mode = _norm_behavior(rule.get("mode"), "none")
    prec = _norm_precision(rule.get("precision"), "1")
    meth = _norm_method(rule.get("method"), "normal")
    if mode in ("none", "editable", "round_off_editable"):
        return mode
    if prec == "1":
        return {"normal": "normal", "up": "ceiling", "down": "floor"}[meth]
    if prec == "5":
        return {"normal": "nearest_5", "up": "5_up", "down": "5_down"}[meth]
    if prec == "10":
        return {"normal": "nearest_10", "up": "10_up", "down": "10_down"}[meth]
    return {"normal": "5_10_normal", "up": "5_10_up", "down": "5_10_down"}[meth]


def is_round_off_enabled(rule_or_mode: Any) -> bool:
    rule = normalize_round_off_rule(rule_or_mode)
    return rule["mode"] in ("round_off", "round_off_editable")


def is_round_off_editable(rule_or_mode: Any) -> bool:
    rule = normalize_round_off_rule(rule_or_mode)
    return rule["mode"] in ("editable", "round_off_editable")


def _precision_step(precision: str) -> Decimal:
    """
    Maps precision code to its exact single-pass grid step:
      - '1': multiples of ₹1
      - '5': multiples of ₹5
      - '10': multiples of ₹10
      - '5_10': combined ₹5 & ₹10 cash milestones (0, 5, 10, 15, ...) in one single pass
                without sequential double rounding.
    """
    return {
        "1": Decimal("1"),
        "5": Decimal("5"),
        "10": Decimal("10"),
        "5_10": Decimal("5"),
    }.get(precision, Decimal("1"))


def apply_round_off(value: float, mode_or_rule: Any, *, unrounded_decimals: int = 2) -> float:
    """
    Applies a configured 3-part Round-Off rule (or legacy flat mode string) deterministically
    using Decimal arithmetic without sequential double rounding.
    """
    raw = float(value or 0.0)
    if not math.isfinite(raw):
        return 0.0

    rule = normalize_round_off_rule(mode_or_rule)
    behavior = rule["mode"]
    q_fmt = f"0.{'0' * max(0, unrounded_decimals)}" if unrounded_decimals > 0 else "1"

    try:
        d = Decimal(f"{raw:.6f}").quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP)
    except (InvalidOperation, ValueError):
        return 0.0

    if behavior in ("none", "editable"):
        out = float(d.quantize(Decimal(q_fmt), rounding=ROUND_HALF_UP))
        return 0.0 if out == 0.0 else out

    step_dec = _precision_step(rule["precision"])
    method = rule["method"]
    quotient = d / step_dec

    if method == "up":
        res = quotient.quantize(Decimal("1"), rounding=ROUND_CEILING) * step_dec
    elif method == "down":
        res = quotient.quantize(Decimal("1"), rounding=ROUND_FLOOR) * step_dec
    else:
        if quotient >= Decimal("0"):
            res = quotient.quantize(Decimal("1"), rounding=ROUND_HALF_UP) * step_dec
        else:
            res = -(abs(quotient).quantize(Decimal("1"), rounding=ROUND_HALF_UP) * step_dec)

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


def extract_rules_from_prefs(prefs: Any) -> Dict[str, Dict[str, str]]:
    """Extracts structured 3-part rules from a preferences dict (supports both round_off_rules & flat keys)."""
    raw_map = _extract_prefs_dict(prefs)
    raw_rules = raw_map.get("round_off_rules") if isinstance(raw_map.get("round_off_rules"), dict) else {}
    resolved: Dict[str, Dict[str, str]] = {}
    for k in ROUND_OFF_KEYS:
        if k in raw_rules and isinstance(raw_rules[k], dict):
            resolved[k] = normalize_round_off_rule(raw_rules[k], key=k)
        elif k in raw_map:
            resolved[k] = normalize_round_off_rule(raw_map[k], key=k)
        else:
            resolved[k] = copy.deepcopy(ROUND_OFF_RULE_DEFAULTS[k])
    return resolved


def get_company_round_off_rules(
    reg_db: Optional[Session],
    company_id: Optional[int] = None,
    *,
    organisation_id: Optional[int] = None,
) -> Dict[str, Dict[str, str]]:
    """
    Resolves structured 3-part Round-Off rules following Global Admin > Organisation > Default priority.
    """
    resolved = copy.deepcopy(ROUND_OFF_RULE_DEFAULTS)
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
                return extract_rules_from_prefs(raw_g)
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
                return extract_rules_from_prefs(org.format_preferences_json)
    except Exception:
        pass

    return resolved


DEFAULT_MONTHLY_SALARY_DAYS_BASIS = "30_31_days"
ALLOWED_MONTHLY_SALARY_DAYS_BASIS = (
    "30_31_days",
    "30_days",
    "31_days",
    "29_days",
    "28_days",
    "calendar_days",
)


def normalize_monthly_salary_days_basis(raw: Any, fallback: str = DEFAULT_MONTHLY_SALARY_DAYS_BASIS) -> str:
    val = str(raw or "").strip().lower()
    if val in ALLOWED_MONTHLY_SALARY_DAYS_BASIS:
        return val
    fb = str(fallback or DEFAULT_MONTHLY_SALARY_DAYS_BASIS).strip().lower()
    return fb if fb in ALLOWED_MONTHLY_SALARY_DAYS_BASIS else DEFAULT_MONTHLY_SALARY_DAYS_BASIS


def get_company_monthly_salary_days_basis(
    reg_db: Optional[Session],
    company_id: Optional[int] = None,
    *,
    organisation_id: Optional[int] = None,
) -> str:
    """
    Resolves Monthly Salary Days Basis following Global Admin > Organisation > Default priority.
    """
    if reg_db is None:
        return DEFAULT_MONTHLY_SALARY_DAYS_BASIS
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
            if raw_g and raw_g.get("global_enforced") is not False and raw_g.get("monthly_salary_days_basis"):
                return normalize_monthly_salary_days_basis(raw_g.get("monthly_salary_days_basis"))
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
                if raw_o.get("monthly_salary_days_basis"):
                    return normalize_monthly_salary_days_basis(raw_o.get("monthly_salary_days_basis"))
    except Exception:
        pass

    return DEFAULT_MONTHLY_SALARY_DAYS_BASIS


def get_company_round_off_settings(
    reg_db: Optional[Session],
    company_id: Optional[int] = None,
    *,
    organisation_id: Optional[int] = None,
) -> Dict[str, Dict[str, str]]:
    """
    Returns effective 3-part Round-Off rules per section.
    """
    return get_company_round_off_rules(
        reg_db,
        company_id=company_id,
        organisation_id=organisation_id,
    )


def resolve_invoice_total_with_rule(
    reg_db: Optional[Session],
    company_id: Optional[int],
    *,
    is_purchase: bool,
    payload: dict,
    fallback_raw_total: Optional[float] = None,
) -> tuple[float, float]:
    """
    Resolves (grand_total, round_off) for Purchase / Sales invoices using the company's
    configured Round-Off rule when grand_total is omitted or apply_round_off is explicitly requested.
    Explicit grand_total payloads (e.g., from editable manual overrides) are preserved cleanly.
    """
    rule_key = "round_off_purchase_total" if is_purchase else "round_off_sales_total"
    cfg = get_company_round_off_settings(reg_db, company_id)
    rule = cfg[rule_key]

    has_explicit_grand = payload.get("grand_total") is not None
    force_round = payload.get("apply_round_off") is True

    raw_tot = payload.get("raw_total")
    if raw_tot is None:
        if payload.get("taxable_amount") is not None:
            raw_tot = (
                float(payload.get("taxable_amount") or 0.0)
                + float(payload.get("cgst_amount") or 0.0)
                + float(payload.get("sgst_amount") or 0.0)
                + float(payload.get("igst_amount") or 0.0)
            )
        elif fallback_raw_total is not None:
            raw_tot = float(fallback_raw_total)
        elif has_explicit_grand:
            raw_tot = float(payload.get("grand_total") or 0.0) - float(payload.get("round_off") or 0.0)
        else:
            raw_tot = 0.0
    else:
        raw_tot = float(raw_tot)

    if force_round or (not has_explicit_grand and raw_tot > 0):
        rounded = apply_round_off(raw_tot, rule)
        return rounded, round(rounded - raw_tot, 2)

    grand = float(payload.get("grand_total") or 0.0)
    ro = float(payload.get("round_off") or 0.0)
    return grand, ro
