"""Shared HR calculation helpers for working schedules, conversion rates, daily attendance pay, and date-range payroll."""

from __future__ import annotations

import calendar
import datetime as dt
import json
import math
from dataclasses import dataclass
from decimal import Decimal, ROUND_CEILING, ROUND_FLOOR, ROUND_HALF_UP
from typing import Any, Dict, Iterable, List, Optional, Sequence, Set, Tuple

import models
from sqlalchemy import inspect, text
from sqlalchemy.orm import Session
from services.rounding_service import apply_round_off, ROUND_OFF_RULE_DEFAULTS, normalize_round_off_rule


WEEKDAY_NAME_TO_INDEX: Dict[str, int] = {
    "mon": 0,
    "monday": 0,
    "tue": 1,
    "tues": 1,
    "tuesday": 1,
    "wed": 2,
    "wednesday": 2,
    "thu": 3,
    "thur": 3,
    "thurs": 3,
    "thursday": 3,
    "fri": 4,
    "friday": 4,
    "sat": 5,
    "saturday": 5,
    "sun": 6,
    "sunday": 6,
}


@dataclass(frozen=True)
class HrScheduleSettings:
    std_hours_per_day: float = 8.0
    working_days_per_week: float = 6.0
    fallback_days_per_month: float = 26.0
    weekly_off_days_str: str = "Sunday"
    paid_holiday_policy: str = "Paid"  # "Paid" (Weekly/Monthly), "Paid_All", "Unpaid"
    holiday_additional_pay_mode: str = "None"  # "None", "Multiplier", "Fixed"
    holiday_additional_pay_value: float = 0.0

    @property
    def off_weekdays(self) -> Set[int]:
        return get_weekly_off_weekdays(self.working_days_per_week, self.weekly_off_days_str)


def normalize_wage_type(wage_type: Optional[str]) -> str:
    raw = (wage_type or "").strip().lower()
    if raw == "hourly":
        return "Hourly"
    if raw == "daily":
        return "Daily"
    if raw == "weekly":
        return "Weekly"
    if raw == "monthly":
        return "Monthly"
    if raw in ("per unit", "per_unit", "unit", "piece", "piece rate", "piece-rate"):
        return "Per Unit"
    return (wage_type or "Daily").strip() or "Daily"


def parse_date_only(value: Any) -> Optional[dt.date]:
    if value is None:
        return None
    if isinstance(value, dt.datetime):
        return value.date()
    if isinstance(value, dt.date):
        return value
    raw = str(value).strip()
    if not raw:
        return None
    raw = raw.split("T")[0].split(" ")[0][:10]
    try:
        return dt.datetime.strptime(raw, "%Y-%m-%d").date()
    except ValueError:
        return None


def _parse_float(value: Any, default: float) -> float:
    try:
        if value is None or str(value).strip() == "":
            return default
        return float(value)
    except (TypeError, ValueError):
        return default


def load_hr_schedule_settings(db: Session, company_id: Optional[int]) -> HrScheduleSettings:
    """Loads company-level HR schedule and holiday policy settings from AppConfiguration."""
    q = db.query(models.AppConfiguration).filter(
        models.AppConfiguration.category == "System Settings"
    )
    if company_id is not None:
        q = q.filter(models.AppConfiguration.company_id == company_id)
    rows = q.all()
    by_name: Dict[str, str] = {}
    for r in rows:
        name = (r.name or "").strip().lower()
        if name and (r.status or "Active").lower() != "inactive":
            by_name[name] = (r.description or "").strip()

    std_hours = max(0.25, _parse_float(by_name.get("standard working hours/day"), 8.0))
    days_week = max(1.0, min(7.0, _parse_float(by_name.get("working days/week"), 6.0)))
    days_month = max(1.0, _parse_float(by_name.get("working days/month"), 26.0))
    default_off = "None" if days_week >= 7 else ("Sunday" if round(days_week) == 6 else ("Saturday,Sunday" if round(days_week) == 5 else ""))
    weekly_off_str = by_name.get("weekly off day", default_off) or default_off
    paid_hol_policy = by_name.get("paid holiday policy", "Paid") or "Paid"
    hol_add_mode = by_name.get("holiday additional pay mode", "None") or "None"
    hol_add_val = max(0.0, _parse_float(by_name.get("holiday additional pay value"), 0.0))

    return HrScheduleSettings(
        std_hours_per_day=std_hours,
        working_days_per_week=days_week,
        fallback_days_per_month=days_month,
        weekly_off_days_str=weekly_off_str,
        paid_holiday_policy=paid_hol_policy,
        holiday_additional_pay_mode=hol_add_mode,
        holiday_additional_pay_value=hol_add_val,
    )


def get_weekly_off_weekdays(
    working_days_per_week: float = 6.0,
    configured_off_days: Optional[str] = None,
) -> Set[int]:
    """Resolves weekday indices (Mon=0..Sun=6) treated as weekly off days."""
    if configured_off_days is not None:
        cleaned = configured_off_days.strip().lower()
        if cleaned in ("none", "0", "nil", "no off"):
            return set()
        if cleaned:
            parsed: Set[int] = set()
            for token in cleaned.replace(";", ",").split(","):
                tok = token.strip().lower()
                if tok in WEEKDAY_NAME_TO_INDEX:
                    parsed.add(WEEKDAY_NAME_TO_INDEX[tok])
                elif tok.isdigit() and 0 <= int(tok) <= 6:
                    parsed.add(int(tok))
            if parsed:
                return parsed

    days_active = max(1, min(7, int(round(working_days_per_week))))
    off_count = 7 - days_active
    if off_count <= 0:
        return set()
    # Default weekly offs start at Sunday (6), then Saturday (5), Friday (4), etc.
    return {6 - i for i in range(off_count)}


def get_month_working_days(
    year: int,
    month: int,
    working_days_per_week: float = 6.0,
    off_weekdays: Optional[Set[int]] = None,
) -> int:
    """Counts actual calendar working days in (year, month) considering 28/29/30/31 days and weekly off policy."""
    offs = off_weekdays if off_weekdays is not None else get_weekly_off_weekdays(working_days_per_week)
    total_days = calendar.monthrange(year, month)[1]
    working = sum(1 for day in range(1, total_days + 1) if dt.date(year, month, day).weekday() not in offs)
    return max(1, working)


def get_monthly_salary_divisor_days(
    year: int,
    month: int,
    working_days_per_week: float = 6.0,
    off_weekdays: Optional[Set[int]] = None,
    basis: str = "30_days",
) -> int:
    """Fixed 30-day divisor for all Monthly salary daily/hourly conversion rate calculations."""
    return 30


def resolve_employee_daily_hours(emp: Any, settings: Optional[HrScheduleSettings] = None) -> float:
    raw = getattr(emp, "daily_working_hours", None) if not isinstance(emp, dict) else emp.get("daily_working_hours")
    if raw is not None and str(raw).strip() != "":
        val = _parse_float(raw, -1.0)
        if val >= 0:
            return val
    return settings.std_hours_per_day if settings else 8.0


def round_half_up_rupee(value: float) -> float:
    """Rounds a currency amount to the nearest whole rupee (half-away-from-zero), matching UI roundToDouble()."""
    rounded = float(Decimal(f"{float(value or 0.0):.6f}").quantize(Decimal("1"), rounding=ROUND_HALF_UP))
    return 0.0 if rounded == 0.0 else rounded


def _round_to_step(value: float, step: int, rounding_mode: str) -> float:
    """Rounds finite currency amount toward -inf (ROUND_FLOOR) or +inf (ROUND_CEILING) to a multiple of `step`."""
    raw = float(value or 0.0)
    if not math.isfinite(raw):
        return 0.0
    d = Decimal(f"{raw:.4f}")
    step_dec = Decimal(str(step))
    rounded = (d / step_dec).to_integral_value(rounding=rounding_mode) * step_dec
    res = float(rounded)
    return 0.0 if res == 0.0 else res


def floor_to_5_and_10(value: float) -> float:
    """Rounds Permission Deduction down toward -infinity to the largest multiple of 5 <= x (ending in 5 or 0)."""
    return _round_to_step(value, 5, ROUND_FLOOR)


def ceil_to_5_and_10(value: float) -> float:
    """Rounds Final Net Salary up toward +infinity to the smallest multiple of 5 >= x (ending in 5 or 0)."""
    return _round_to_step(value, 5, ROUND_CEILING)


def ceil_to_10(value: float) -> float:
    """Rounds Final Net Salary up toward +infinity to the nearest ₹10 multiple (e.g. 12341 -> 12350)."""
    return _round_to_step(value, 10, ROUND_CEILING)


def resolve_payroll_payment_settlement(
    gross: float,
    perm_ded: float,
    is_final_att_sal: bool,
    adv_ded: float,
    paid_amt: float,
    net_salary_override: Optional[float] = None,
    final_net_round_mode: Optional[Any] = None,
) -> Tuple[float, float, float, str]:
    """
    Computes net salary, total deductions, balance, and status for payroll settlement.
    Respects an explicit editable `net_salary_override` when supplied, and treats paying
    either exact 2-decimal net, configured rounded net, UI whole-rupee net, or 5s/10s-ceiled net as Paid.
    """
    applied_perm = 0.0 if is_final_att_sal else float(perm_ded or 0.0)
    total_deductions = round(float(adv_ded or 0.0) + applied_perm, 2)

    if net_salary_override is not None:
        effective_net = round(float(net_salary_override), 2)
        raw_balance = round(effective_net - float(paid_amt or 0.0), 2)
        if abs(raw_balance) <= 0.01:
            return effective_net, total_deductions, 0.0, "Paid"
        status_val = "Overpaid" if raw_balance < -0.01 else ("Partial" if paid_amt > 0 else "Unpaid")
        return effective_net, total_deductions, raw_balance, status_val

    unrounded_net = round(float(gross or 0.0) - float(adv_ded or 0.0) - applied_perm, 2)
    configured_net = apply_round_off(unrounded_net, final_net_round_mode) if final_net_round_mode else unrounded_net
    ceiled_net = ceil_to_10(unrounded_net)
    ceiled_5_net = ceil_to_5_and_10(unrounded_net)
    rounded_net = round_half_up_rupee(unrounded_net)

    raw_balance = round(unrounded_net - float(paid_amt or 0.0), 2)
    configured_balance = round(configured_net - float(paid_amt or 0.0), 2)
    ceiled_balance = round(ceiled_net - float(paid_amt or 0.0), 2)
    ceiled_5_balance = round(ceiled_5_net - float(paid_amt or 0.0), 2)
    rounded_balance = round(rounded_net - float(paid_amt or 0.0), 2)
    if abs(raw_balance) <= 0.01:
        return unrounded_net, total_deductions, 0.0, "Paid"
    if final_net_round_mode and abs(configured_balance) <= 0.01:
        return configured_net, total_deductions, 0.0, "Paid"
    if abs(ceiled_balance) <= 0.01:
        return ceiled_net, total_deductions, 0.0, "Paid"
    if abs(ceiled_5_balance) <= 0.01:
        return ceiled_5_net, total_deductions, 0.0, "Paid"
    if abs(rounded_balance) <= 0.01:
        return rounded_net, total_deductions, 0.0, "Paid"

    status_val = "Overpaid" if raw_balance < -0.01 else ("Partial" if paid_amt > 0 else "Unpaid")
    return configured_net if final_net_round_mode else unrounded_net, total_deductions, configured_balance if final_net_round_mode else raw_balance, status_val


def compute_auto_conversion_rate(
    wage_type: str,
    wage_rate: float,
    daily_working_hours: float,
    working_days_per_week: float = 6.0,
    reference_date: Optional[dt.date] = None,
    off_weekdays: Optional[Set[int]] = None,
    round_off_mode: Any = "normal",
    monthly_salary_days_basis: str = "30_31_days",
) -> Tuple[float, Dict[str, Any]]:
    """
    Computes standard hourly Conversion Rate (Permission Rate):
      - Hourly: hourly wage
      - Daily: daily wage / daily_working_hours
      - Weekly: weekly wage / (weekly_working_days * daily_working_hours)
      - Monthly: monthly wage / (actual_month_working_days * daily_working_hours)
    """
    wt = normalize_wage_type(wage_type)
    rate = max(0.0, float(wage_rate or 0.0))
    hours = max(0.0, float(daily_working_hours if daily_working_hours is not None else 8.0))
    ref = reference_date or dt.date.today()
    w_days = max(1.0, min(7.0, float(working_days_per_week or 6.0)))
    offs = off_weekdays if off_weekdays is not None else get_weekly_off_weekdays(w_days)

    if wt == "Hourly":
        conv = rate
        app_days = 1.0
        period_days = 1
    elif hours <= 0:
        conv = 0.0
        if wt == "Weekly":
            app_days = w_days
            period_days = 7
        elif wt == "Monthly":
            app_days = float(
                get_monthly_salary_divisor_days(
                    ref.year, ref.month, w_days, offs, basis=monthly_salary_days_basis
                )
            )
            period_days = calendar.monthrange(ref.year, ref.month)[1]
        else:
            app_days = 1.0
            period_days = 1
    elif wt == "Daily":
        conv = rate / hours
        app_days = 1.0
        period_days = 1
    elif wt == "Weekly":
        conv = rate / (w_days * hours)
        app_days = w_days
        period_days = 7
    elif wt == "Monthly":
        m_days = get_monthly_salary_divisor_days(
            ref.year, ref.month, w_days, offs, basis=monthly_salary_days_basis
        )
        conv = rate / (m_days * hours)
        app_days = float(m_days)
        period_days = calendar.monthrange(ref.year, ref.month)[1]
    else:
        conv = rate / hours
        app_days = 1.0
        period_days = 1

    conv_rounded = apply_round_off(conv, round_off_mode)
    return conv_rounded, {
        "wage_type": wt,
        "daily_working_hours": hours,
        "applicable_working_days": app_days,
        "calendar_days_in_period": period_days,
        "reference_month": f"{ref.year:04d}-{ref.month:02d}",
        "auto_conversion_rate": conv_rounded,
        "monthly_salary_days_basis": str(monthly_salary_days_basis or "30_31_days"),
        "round_off_mode": normalize_round_off_rule(round_off_mode, key="round_off_conversion_rate"),
    }


def resolve_effective_conversion_rate(
    emp: Any,
    settings: HrScheduleSettings,
    reference_date: Optional[dt.date] = None,
    round_off_mode: str = "normal",
    monthly_salary_days_basis: str = "30_31_days",
) -> Tuple[float, float, str, Dict[str, Any]]:
    """
    Returns (effective_rate, auto_rate, mode, meta).
    Uses stored manual override when mode == 'manual' (or legacy explicit override),
    and uses dynamically calculated rate for mode == 'auto'.
    """
    wt = emp.get("wage_type") if isinstance(emp, dict) else getattr(emp, "wage_type", "Daily")
    wr = _parse_float(emp.get("wage_rate") if isinstance(emp, dict) else getattr(emp, "wage_rate", 0.0), 0.0)
    dh = resolve_employee_daily_hours(emp, settings)
    stored_pr = _parse_float(emp.get("permission_rate") if isinstance(emp, dict) else getattr(emp, "permission_rate", 0.0), 0.0)
    raw_mode = (emp.get("permission_rate_mode") if isinstance(emp, dict) else getattr(emp, "permission_rate_mode", None)) or ""
    mode = raw_mode.strip().lower()

    auto_rate, meta = compute_auto_conversion_rate(
        wage_type=wt,
        wage_rate=wr,
        daily_working_hours=dh,
        working_days_per_week=settings.working_days_per_week,
        reference_date=reference_date,
        off_weekdays=settings.off_weekdays,
        round_off_mode=round_off_mode,
        monthly_salary_days_basis=monthly_salary_days_basis,
    )

    if mode == "manual":
        effective = stored_pr if stored_pr >= 0 else auto_rate
        return round(effective, 4), auto_rate, "manual", meta

    if not mode and stored_pr > 0:
        # Preserve explicit custom conversion rates saved on legacy records before mode tracking existed.
        if abs(stored_pr - auto_rate) > 0.05:
            return round(stored_pr, 4), auto_rate, "manual", meta
        return auto_rate, auto_rate, "auto", meta

    return auto_rate, auto_rate, "auto", meta


def compute_holiday_additional_pay(
    daily_base_rate: float,
    worked_hours: float,
    emp_daily_hours: float,
    wage_type: str,
    hourly_rate: float,
    settings: HrScheduleSettings,
) -> float:
    """Computes extra pay when working on a holiday ONLY if explicitly configured (0 by default)."""
    mode = (settings.holiday_additional_pay_mode or "None").strip().lower()
    val = float(settings.holiday_additional_pay_value or 0.0)
    if val <= 0 or mode in ("none", ""):
        return 0.0
    if mode == "fixed":
        return round(val, 2)
    if mode == "multiplier":
        # Extra multiplier on earned day/hour amount (e.g., 1.0 = +100% extra)
        if normalize_wage_type(wage_type) == "Hourly":
            return round(worked_hours * hourly_rate * val, 2)
        ratio = min(1.0, worked_hours / emp_daily_hours) if emp_daily_hours > 0 else 1.0
        return round(daily_base_rate * ratio * val, 2)
    return 0.0


def _compute_worked_day_pay_and_perm(
    wt: str,
    wr: float,
    emp_dh: float,
    daily_base_unit: float,
    actual_hours: float,
    perm_hours: float,
    eff_conv_rate: float,
    norm_lower: str,
) -> Tuple[float, float]:
    """Computes (daily_earned, permission_deduction) from actual hours without double-deducting shortfalls."""
    if wt == "Hourly":
        daily_earned = actual_hours * wr
    elif emp_dh > 0:
        daily_earned = daily_base_unit * (actual_hours / emp_dh)
    else:
        daily_earned = (daily_base_unit * 0.5) if norm_lower == "half day" else daily_base_unit

    expected_shift_hours = (emp_dh * 0.5) if norm_lower == "half day" else emp_dh
    # Shortfall below expected shift hours is already uncompensated in daily_earned;
    # deduct only any additional permission hours beyond that shortfall to prevent double deduction.
    accounted_shortfall = max(0.0, expected_shift_hours - actual_hours)
    effective_perm_hours = max(0.0, perm_hours - accounted_shortfall)
    perm_deduction = effective_perm_hours * eff_conv_rate
    return daily_earned, perm_deduction


def get_eligible_working_hours(
    status: str,
    hours_worked: float,
    emp_daily_hours: float,
    allow_excess: bool = False,
) -> float:
    norm_status = (status or "Present").strip().lower()
    if norm_status in ("absent", "holiday / not worked", "holiday"):
        return 0.0
    if norm_status == "half day":
        shift_cap = emp_daily_hours * 0.5
        if hours_worked > 0 and not allow_excess:
            return max(min(hours_worked, emp_daily_hours), shift_cap)
        return max(hours_worked if hours_worked > 0 else shift_cap, shift_cap)
    return max(hours_worked if hours_worked > 0 else emp_daily_hours, emp_daily_hours)


def calculate_daily_attendance_compensation(
    emp: Any,
    att_date: dt.date,
    status: str,
    hours_worked: float,
    permission_hours: float,
    salary_adjustment: float,
    is_holiday: bool,
    settings: HrScheduleSettings,
    conversion_round_mode: str = "normal",
    monthly_salary_days_basis: str = "30_31_days",
) -> Dict[str, Any]:
    """Calculates authoritative single-day earnings, permission deduction, holiday pay, and final payable salary."""
    wt = normalize_wage_type(emp.get("wage_type") if isinstance(emp, dict) else getattr(emp, "wage_type", "Daily"))
    wr = _parse_float(emp.get("wage_rate") if isinstance(emp, dict) else getattr(emp, "wage_rate", 0.0), 0.0)
    emp_dh = resolve_employee_daily_hours(emp, settings)
    offs = settings.off_weekdays
    is_weekly_off = att_date.weekday() in offs

    norm_status = (status or "Present").strip()
    norm_lower = norm_status.lower()
    perm_hrs = max(0.0, float(permission_hours or 0.0))
    adj = 0.0

    if norm_lower in ("absent", "holiday / not worked", "holiday"):
        actual_hours = 0.0
        perm_hrs = 0.0
    elif norm_lower == "half day":
        actual_hours = float(hours_worked or 0.0) if float(hours_worked or 0.0) > 0 else (emp_dh * 0.5)
    else:
        actual_hours = float(hours_worked or 0.0) if float(hours_worked or 0.0) > 0 else emp_dh

    eff_conv_rate, auto_conv_rate, rate_mode, conv_meta = resolve_effective_conversion_rate(
        emp,
        settings,
        att_date,
        round_off_mode=conversion_round_mode,
        monthly_salary_days_basis=monthly_salary_days_basis,
    )

    # Daily unit base pay
    month_working_days = get_monthly_salary_divisor_days(
        att_date.year,
        att_date.month,
        settings.working_days_per_week,
        offs,
        basis=monthly_salary_days_basis,
    )
    if wt == "Hourly":
        daily_base_unit = wr * emp_dh
    elif wt == "Daily":
        daily_base_unit = wr
    elif wt == "Weekly":
        daily_base_unit = wr / max(1.0, settings.working_days_per_week)
    elif wt == "Monthly":
        daily_base_unit = wr / max(1, month_working_days)
    else:
        daily_base_unit = wr

    hol_policy = (settings.paid_holiday_policy or "Paid").strip().lower()
    holiday_add_pay = 0.0

    if norm_lower == "absent":
        calc_daily_salary = 0.0
        perm_deduction = 0.0
    elif norm_lower in ("holiday / not worked", "holiday"):
        if is_holiday and (
            hol_policy == "paid_all" or (hol_policy == "paid" and wt in ("Weekly", "Monthly"))
        ):
            calc_daily_salary = round(daily_base_unit, 2)
        else:
            calc_daily_salary = 0.0
        perm_deduction = 0.0
    else:
        # Present or Half Day: prorate non-hourly daily earnings by actual working hours
        # and avoid double-deducting permission hours already reflected in reduced shift hours.
        earned_raw, perm_ded_raw = _compute_worked_day_pay_and_perm(
            wt=wt,
            wr=wr,
            emp_dh=emp_dh,
            daily_base_unit=daily_base_unit,
            actual_hours=actual_hours,
            perm_hours=perm_hrs,
            eff_conv_rate=eff_conv_rate,
            norm_lower=norm_lower,
        )
        calc_daily_salary = round(earned_raw, 2)
        perm_deduction = round(perm_ded_raw, 2)
        if is_holiday:
            holiday_add_pay = compute_holiday_additional_pay(
                daily_base_unit, actual_hours, emp_dh, wt, wr if wt == "Hourly" else eff_conv_rate, settings
            )

    final_payable = round(max(0.0, calc_daily_salary + holiday_add_pay - perm_deduction + adj), 2)

    # Full Day Salary before permission adjustment (counts permission hours even when logged as reduced worked_hours)
    full_day_before_perm = round(calc_daily_salary, 2)
    if norm_lower not in ("absent", "holiday / not worked", "holiday") and perm_hrs > 0:
        expected_shift = (emp_dh * 0.5) if norm_lower == "half day" else emp_dh
        if wt == "Hourly":
            credited_shortfall = min(perm_hrs, max(0.0, expected_shift - actual_hours))
            full_day_before_perm = round((actual_hours + credited_shortfall) * wr, 2)
        elif expected_shift > 0 and actual_hours < expected_shift - 0.01:
            base_for_status = (daily_base_unit * 0.5) if norm_lower == "half day" else daily_base_unit
            full_day_before_perm = round(max(calc_daily_salary, base_for_status), 2)

    return {
        "wage_type": wt,
        "daily_working_hours": emp_dh,
        "actual_working_hours": round(actual_hours, 2),
        "applicable_month_working_days": month_working_days if wt == "Monthly" else None,
        "effective_conversion_rate": eff_conv_rate,
        "auto_conversion_rate": auto_conv_rate,
        "conversion_rate_mode": rate_mode,
        "calculated_daily_salary": round(calc_daily_salary, 2),
        "daily_salary_before_permission": full_day_before_perm,
        "holiday_additional_pay": round(holiday_add_pay, 2),
        "permission_hours": round(perm_hrs, 2),
        "permission_deduction": perm_deduction,
        "salary_adjustment": round(adj, 2),
        "final_payable_salary": final_payable,
        "is_holiday": is_holiday,
        "is_weekly_off": is_weekly_off,
        "meta": conv_meta,
    }


def resolve_attendance_day_financials(
    emp: Any,
    att_date: dt.date,
    status: str,
    hours_worked: float,
    permission_hours: float,
    saved_calculated_daily_salary: Optional[float],
    saved_holiday_additional_pay: Optional[float],
    is_holiday: bool,
    settings: HrScheduleSettings,
    is_permission_rejected: bool = False,
    conversion_round_mode: str = "normal",
    monthly_salary_days_basis: str = "30_31_days",
) -> Dict[str, Any]:
    """
    Reconciles stored Attendance salary fields with authoritative calculation rules:
      - Rejected permission -> 0 permission deduction (no unauthorized deduction).
      - Legacy net-saved rows (calculated_daily_salary == computed_gross - perm_ded) -> restore pre-permission gross without double-deducting.
      - Stale un-prorated rows (hours_worked reduced alongside permission_hours while stored salary stayed full shift) -> use prorated earnings.
      - Historical wage-rate records -> preserve historical rate safely.
    """
    st = (status or "Present").strip()
    st_l = st.lower()
    raw_perm = max(0.0, float(permission_hours or 0.0))
    eff_perm_input = 0.0 if is_permission_rejected else raw_perm

    comp = calculate_daily_attendance_compensation(
        emp=emp,
        att_date=att_date,
        status=st,
        hours_worked=hours_worked,
        permission_hours=eff_perm_input,
        salary_adjustment=0.0,
        is_holiday=is_holiday,
        settings=settings,
        conversion_round_mode=conversion_round_mode,
        monthly_salary_days_basis=monthly_salary_days_basis,
    )

    hol_saved = round(float(saved_holiday_additional_pay or 0.0), 2)
    eff_hol_pay = hol_saved if hol_saved > 0 else round(float(comp["holiday_additional_pay"]), 2)
    comp_earned = round(float(comp["calculated_daily_salary"]), 2)
    comp_perm_ded = 0.0 if (st_l in ("absent", "holiday / not worked", "holiday") or is_permission_rejected) else round(float(comp["permission_deduction"]), 2)
    before_perm = round(float(comp.get("daily_salary_before_permission") or comp_earned), 2)

    wr = _parse_float(emp.get("wage_rate") if isinstance(emp, dict) else getattr(emp, "wage_rate", 0.0), 0.0)
    saved_val = round(float(saved_calculated_daily_salary), 2) if saved_calculated_daily_salary is not None else None

    if saved_val is not None and (saved_val > 0 or wr == 0):
        # 1. Legacy record stored NET after permission deduction inside calculated_daily_salary
        comp_with_perm = comp
        if is_permission_rejected and raw_perm > 0:
            comp_with_perm = calculate_daily_attendance_compensation(
                emp=emp,
                att_date=att_date,
                status=st,
                hours_worked=hours_worked,
                permission_hours=raw_perm,
                salary_adjustment=0.0,
                is_holiday=is_holiday,
                settings=settings,
                conversion_round_mode=conversion_round_mode,
                monthly_salary_days_basis=monthly_salary_days_basis,
            )
        legacy_net = round(max(0.0, float(comp_with_perm["calculated_daily_salary"]) - float(comp_with_perm["permission_deduction"])), 2)
        if float(comp_with_perm["permission_deduction"]) > 0 and saved_val < float(comp_with_perm["calculated_daily_salary"]) - 0.01 and abs(saved_val - legacy_net) <= 0.05:
            if is_permission_rejected:
                earned_daily = round(float(comp_with_perm["calculated_daily_salary"]), 2)
                perm_ded = 0.0
                final_payable = round(max(0.0, earned_daily + eff_hol_pay), 2)
            else:
                earned_daily = round(saved_val + comp_perm_ded, 2)
                perm_ded = comp_perm_ded
                final_payable = round(max(0.0, saved_val + eff_hol_pay), 2)
        # 2. Stale un-prorated full day salary saved while hours_worked < shift alongside permission shortfall
        elif st_l not in ("absent", "holiday / not worked", "holiday") and raw_perm > 0 and comp_earned < before_perm - 0.01 and saved_val > comp_earned + 0.01 and abs(saved_val - before_perm) <= 0.05:
            earned_daily = comp_earned
            perm_ded = comp_perm_ded
            final_payable = round(max(0.0, earned_daily + eff_hol_pay - perm_ded), 2)
        else:
            earned_daily = saved_val
            perm_ded = comp_perm_ded
            final_payable = round(max(0.0, earned_daily + eff_hol_pay - perm_ded), 2)
    else:
        earned_daily = comp_earned
        perm_ded = comp_perm_ded
        final_payable = round(max(0.0, earned_daily + eff_hol_pay - perm_ded), 2)

    day_before_perm = round(max(before_perm, earned_daily), 2)
    if st_l in ("absent", "holiday / not worked", "holiday"):
        applicable_ded = 0.0
        day_before_perm = earned_daily
    elif is_permission_rejected:
        applicable_ded = 0.0
    else:
        applicable_ded = round(max(0.0, (day_before_perm + eff_hol_pay) - final_payable), 2)

    return {
        **comp,
        "permission_hours": round(raw_perm, 2),
        "calculated_daily_salary": earned_daily,
        "daily_salary_before_permission": day_before_perm,
        "holiday_additional_pay": eff_hol_pay,
        "permission_deduction": perm_ded,
        "applicable_deduction": applicable_ded,
        "final_payable_salary": final_payable,
        "is_permission_rejected": is_permission_rejected,
    }


def calculate_employee_period_payroll(
    emp: Any,
    from_date: dt.date,
    to_date: dt.date,
    attendance_rows: Sequence[models.Attendance],
    holiday_dates: Set[dt.date],
    job_work_rows: Sequence[models.WageRecord],
    advance_rows: Sequence[models.EmployeeAccount],
    settings: HrScheduleSettings,
    previous_unpaid_balance: float = 0.0,
    advance_deduction_rows: Sequence[models.WageRecord] = (),
    payment_rows: Sequence[models.WageRecord] = (),
    rejected_attendance_ids: Iterable[int] = (),
    round_settings: Optional[Dict[str, Any]] = None,
    monthly_salary_days_basis: str = "30_31_days",
) -> Dict[str, Any]:
    """
    Calculates transparent, date-range-exact payroll for a single employee over [from_date .. to_date]:
      - Respects actual calendar months (28/29/30/31) & weekly off schedules across single or cross-month spans
      - Excludes already-closed (already payrolled) attendance rows to prevent double counting
      - Tracks daily adjustments, permission deductions (monthly rate per month or manual override), and holiday pay
      - Applies configured Global / Organisation 3-part Round-Off rules without modifying historical closed records
    """
    cfg = {k: normalize_round_off_rule(v, key=k) for k, v in {**ROUND_OFF_RULE_DEFAULTS, **(round_settings or {})}.items()}
    conv_round_mode = cfg["round_off_conversion_rate"]
    perm_round_mode = cfg["round_off_permission_deduction"]
    net_round_mode = cfg["round_off_final_net_salary"]

    wt = normalize_wage_type(getattr(emp, "wage_type", "Daily"))
    wr = float(getattr(emp, "wage_rate", 0.0) or 0.0)
    emp_dh = resolve_employee_daily_hours(emp, settings)
    offs = settings.off_weekdays
    join_date = parse_date_only(getattr(emp, "joining_date", None))
    hol_policy = (settings.paid_holiday_policy or "Paid").strip().lower()

    # Map attendance by date, consolidating multiple permissions on the same day without duplicate base salary/deductions
    grouped_atts: Dict[dt.date, List[models.Attendance]] = {}
    closed_dates: Set[dt.date] = set()
    open_attendance_ids: List[int] = []

    rejected_ids = {int(rid) for rid in (rejected_attendance_ids or ()) if rid is not None}
    sorted_atts = sorted(attendance_rows, key=lambda a: (getattr(a, "id", 0) or 0))
    for att in sorted_atts:
        d = parse_date_only(getattr(att, "date", None))
        if d is None or d < from_date or d > to_date:
            continue
        if (getattr(att, "is_closed", 0) or 0) == 1 or getattr(att, "payroll_id", None) is not None:
            closed_dates.add(d)
            continue
        grouped_atts.setdefault(d, []).append(att)

    att_by_date: Dict[dt.date, List[models.Attendance]] = {
        d: rows for d, rows in grouped_atts.items() if d not in closed_dates
    }
    for rows in att_by_date.values():
        for att in rows:
            if getattr(att, "id", None) is not None:
                open_attendance_ids.append(int(att.id))

    # Determine whether salaried employee was marked all-Absent with zero Present/Half-Day
    open_atts = [rows[-1] for rows in att_by_date.values() if rows]
    has_absent_only = (
        len(open_atts) > 0
        and all((a.status or "").strip().lower() == "absent" for a in open_atts)
    )

    total_eligible_days = 0.0
    actual_working_days = 0.0
    total_worked_hours = 0.0
    total_base_wage = 0.0
    total_perm_hours = 0.0
    total_perm_deduction = 0.0
    total_adjustments = 0.0
    total_attendance_final_payable = 0.0
    holiday_worked_days = 0.0
    holiday_worked_hours = 0.0
    holiday_add_pay = 0.0
    present_days = 0
    absent_days = 0
    half_days = 0
    paid_holiday_days = 0
    missing_attendance_dates: List[str] = []

    month_segments: Dict[str, Dict[str, Any]] = {}
    daily_breakdown: List[Dict[str, Any]] = []

    cur = from_date
    while cur <= to_date:
        is_hol = cur in holiday_dates
        is_off = cur.weekday() in offs
        att = att_by_date.get(cur)
        is_already_closed = cur in closed_dates
        before_joining = join_date is not None and cur < join_date

        m_key = f"{cur.year:04d}-{cur.month:02d}"
        m_work_days = get_monthly_salary_divisor_days(
            cur.year,
            cur.month,
            settings.working_days_per_week,
            offs,
            basis=monthly_salary_days_basis,
        )
        if m_key not in month_segments:
            month_segments[m_key] = {
                "month": m_key,
                "calendar_days": calendar.monthrange(cur.year, cur.month)[1],
                "month_working_days": m_work_days,
                "eligible_days": 0.0,
                "absent_days": 0.0,
                "days_in_range": 0,
                "base_wage": 0.0,
                "holiday_additional_pay": 0.0,
                "permission_hours": 0.0,
                "permission_deduction": 0.0,
                "salary_adjustment": 0.0,
            }

        eff_conv, _, _, _ = resolve_effective_conversion_rate(
            emp,
            settings,
            cur,
            round_off_mode=conv_round_mode,
            monthly_salary_days_basis=monthly_salary_days_basis,
        )
        if wt == "Monthly":
            day_unit = wr / max(1, m_work_days)
        elif wt == "Weekly":
            day_unit = wr / max(1.0, settings.working_days_per_week)
        elif wt == "Daily":
            day_unit = wr
        elif wt == "Hourly":
            day_unit = wr * emp_dh
        else:
            day_unit = wr

        day_earned = 0.0
        day_elig = 0.0
        day_actual_days = 0.0
        day_hours = 0.0
        day_perm_hrs = 0.0
        day_perm_ded = 0.0
        day_adj = 0.0
        day_hol_add = 0.0
        day_label = "Weekly Off" if is_off else "Missing Attendance"

        day_perm_reason = None
        if is_already_closed:
            day_label = "Already Payrolled"
        elif att is not None:
            day_rows = att
            primary_att = day_rows[-1]
            st = (primary_att.status or "Present").strip()
            st_lower = st.lower()
            day_adj = 0.0
            raw_hrs = float(getattr(primary_att, "hours_worked", 0.0) or 0.0)
            # Combine multiple same-day approved permission entries cleanly, bounded by eligible working hours
            any_raw_perm = False
            approved_perm_sum = 0.0
            perm_reason_parts = []
            for r in day_rows:
                r_perm = max(0.0, float(getattr(r, "permission_hours", 0.0) or 0.0))
                if r_perm > 0:
                    any_raw_perm = True
                r_id = getattr(r, "id", None)
                r_st_l = (getattr(r, "status", None) or "").strip().lower()
                if (r_id is not None and int(r_id) in rejected_ids) or "reject" in r_st_l:
                    continue
                approved_perm_sum += r_perm
                r_reason = str(getattr(r, "permission_reason", None) or "").strip()
                if r_reason and r_reason not in perm_reason_parts:
                    perm_reason_parts.append(r_reason)
            if perm_reason_parts:
                day_perm_reason = "; ".join(perm_reason_parts)
            elig_cap = get_eligible_working_hours(st, raw_hrs, emp_dh)
            raw_perm = min(approved_perm_sum, elig_cap) if elig_cap > 0 else 0.0
            is_day_perm_rejected = any_raw_perm and approved_perm_sum == 0.0
            saved_daily_sal = getattr(primary_att, "calculated_daily_salary", None)

            if st_lower == "absent":
                day_label = "Absent"
                absent_days += 1
                day_perm_hrs = 0.0
                day_earned = 0.0
                day_elig = 0.0
            elif st_lower in ("holiday / not worked", "holiday"):
                day_label = "Holiday (Not Worked)"
                if is_hol and (
                    hol_policy == "paid_all" or (hol_policy == "paid" and wt in ("Weekly", "Monthly"))
                ):
                    day_elig = 1.0
                    day_earned = float(saved_daily_sal) if (saved_daily_sal is not None and float(saved_daily_sal) > 0) else day_unit
                    paid_holiday_days += 1
            else:
                if st_lower == "half day":
                    day_label = "Half Day" + (" (Holiday)" if is_hol else "")
                    half_days += 1
                    day_hours = raw_hrs if raw_hrs > 0 else (emp_dh * 0.5)
                    day_actual_days = round(day_hours / emp_dh, 4) if emp_dh > 0 else 0.5
                else:
                    day_label = "Present" + (" (Holiday)" if is_hol else "")
                    present_days += 1
                    day_hours = raw_hrs if raw_hrs > 0 else emp_dh
                    day_actual_days = round(day_hours / emp_dh, 4) if emp_dh > 0 else 1.0
                if is_hol:
                    holiday_worked_days += 0.5 if st_lower == "half day" else 1.0
                    holiday_worked_hours += day_hours
                day_elig = day_actual_days
                resolved = resolve_attendance_day_financials(
                    emp=emp,
                    att_date=cur,
                    status=st,
                    hours_worked=day_hours,
                    permission_hours=raw_perm,
                    saved_calculated_daily_salary=saved_daily_sal,
                    saved_holiday_additional_pay=None,
                    is_holiday=is_hol,
                    settings=settings,
                    is_permission_rejected=is_day_perm_rejected,
                    conversion_round_mode=conv_round_mode,
                    monthly_salary_days_basis=monthly_salary_days_basis,
                )
                day_perm_hrs = 0.0 if is_day_perm_rejected else float(resolved["permission_hours"])
                day_perm_ded = float(resolved["permission_deduction"])
                day_earned = float(resolved["calculated_daily_salary"])
                day_hol_add = float(resolved["holiday_additional_pay"])
        else:
            # No explicit attendance record on this date
            if before_joining:
                day_label = "Pre-Joining"
            elif is_off:
                day_label = "Weekly Off"
            elif is_hol:
                if hol_policy == "paid_all" or (hol_policy == "paid" and wt in ("Weekly", "Monthly") and not has_absent_only):
                    day_label = "Paid Holiday"
                    day_elig = 1.0
                    day_earned = day_unit
                    paid_holiday_days += 1
                else:
                    day_label = "Unpaid Holiday"
            else:
                # Standard working day without saved attendance: NEVER invent a full payable day
                day_label = "Missing Attendance"
                missing_attendance_dates.append(cur.isoformat())

        day_final_payable = round(day_earned + day_hol_add - day_perm_ded + day_adj, 2)

        # Include worked, holiday, absent, adjustment, or missing-attendance dates in transparent breakdown
        if day_earned != 0 or day_perm_hrs != 0 or day_adj != 0 or att is not None or is_hol or day_label == "Missing Attendance":
            daily_breakdown.append({
                "date": cur.isoformat(),
                "status": day_label,
                "hours_worked": round(day_hours, 2),
                "daily_salary": round(day_earned, 2),
                "holiday_additional_pay": round(day_hol_add, 2),
                "permission_hours": round(day_perm_hrs, 2),
                "permission_reason": day_perm_reason,
                "conversion_rate": round(eff_conv, 4),
                "permission_deduction": round(day_perm_ded, 2),
                "salary_adjustment": round(day_adj, 2),
                "final_payable_salary": day_final_payable,
            })

        total_eligible_days += day_elig
        actual_working_days += day_actual_days
        total_worked_hours += day_hours
        total_base_wage += day_earned
        total_perm_hours += day_perm_hrs
        total_perm_deduction += day_perm_ded
        total_adjustments += day_adj
        holiday_add_pay += day_hol_add
        total_attendance_final_payable += day_final_payable

        seg = month_segments[m_key]
        seg["days_in_range"] = seg.get("days_in_range", 0) + 1
        if day_label == "Absent":
            seg["absent_days"] = round(seg["absent_days"] + 1.0, 2)
        elif day_label.startswith("Half Day"):
            seg["absent_days"] = round(seg["absent_days"] + 0.5, 2)
        seg["eligible_days"] = round(seg["eligible_days"] + day_elig, 2)
        seg["base_wage"] = round(seg["base_wage"] + day_earned, 2)
        seg["holiday_additional_pay"] = round(seg["holiday_additional_pay"] + day_hol_add, 2)
        seg["permission_hours"] = round(seg["permission_hours"] + day_perm_hrs, 2)
        seg["permission_deduction"] = round(seg["permission_deduction"] + day_perm_ded, 2)
        seg["salary_adjustment"] = round(seg["salary_adjustment"] + day_adj, 2)

        cur += dt.timedelta(days=1)

    # Option A for Monthly salaried employees:
    # For each full month segment (30-day fixed divisor), base wage = Monthly Salary - (Absent Days * (Monthly Salary / 30)),
    # capped at Monthly Salary so a 31-day month never overpays beyond the agreed monthly salary.
    if wt == "Monthly" and wr > 0:
        recomputed_base = 0.0
        for seg in month_segments.values():
            cal_days = int(seg.get("calendar_days") or 30)
            days_in_rng = int(seg.get("days_in_range") or 0)
            seg_abs = float(seg.get("absent_days") or 0.0)
            if days_in_rng >= cal_days:
                seg_daily_rate = wr / 30.0
                seg_base = round(max(0.0, wr - (seg_abs * seg_daily_rate)), 2)
                seg["base_wage"] = seg_base
            recomputed_base += float(seg.get("base_wage") or 0.0)
        total_base_wage = round(recomputed_base, 2)
        total_attendance_final_payable = round(
            total_base_wage + holiday_add_pay - total_perm_deduction + total_adjustments, 2
        )

    jobwork_salary = sum(float(getattr(w, "amount", 0.0) or 0.0) for w in job_work_rows)
    advance_received = sum(float(getattr(a, "amount", 0.0) or 0.0) for a in advance_rows)
    advance_deduction = sum(float(getattr(d, "amount", 0.0) or 0.0) for d in advance_deduction_rows)
    paid_amount = sum(float(getattr(p, "amount", 0.0) or 0.0) for p in payment_rows)

    base_wage_rounded = round(total_base_wage, 2)
    hol_add_rounded = round(holiday_add_pay, 2)
    raw_perm_ded_total = round(total_perm_deduction, 2)
    perm_ded_rounded = apply_round_off(total_perm_deduction, perm_round_mode)
    perm_round_delta = round(perm_ded_rounded - raw_perm_ded_total, 2)
    adj_rounded = round(total_adjustments, 2)
    # Attendance Salary = sum of saved daily Final Payable Salaries aligned with any configured permission deduction rounding
    attendance_salary = round(total_attendance_final_payable - perm_round_delta, 2)
    prev_bal_val = round(float(previous_unpaid_balance or 0.0), 2)
    current_period_payable = round(attendance_salary + jobwork_salary, 2)
    current_period_gross_salary = round(base_wage_rounded + hol_add_rounded + adj_rounded + jobwork_salary, 2)
    other_allowances = round(jobwork_salary + prev_bal_val, 2)
    other_deductions = 0.0
    gross_salary = round(attendance_salary + other_allowances, 2)
    raw_net_salary = round(attendance_salary + other_allowances - other_deductions - advance_deduction, 2)
    net_salary = apply_round_off(raw_net_salary, net_round_mode)
    net_round_off = round(net_salary - raw_net_salary, 2)
    balance_amount = round(net_salary - paid_amount, 2)
    prev_paid_alloc = round(min(max(0.0, prev_bal_val), paid_amount), 2) if prev_bal_val > 0 else 0.0
    rem_prev_bal = round(max(0.0, prev_bal_val - prev_paid_alloc), 2) if prev_bal_val > 0 else prev_bal_val

    eff_conv_ref, auto_conv_ref, conv_mode, _ = resolve_effective_conversion_rate(
        emp,
        settings,
        to_date,
        round_off_mode=conv_round_mode,
        monthly_salary_days_basis=monthly_salary_days_basis,
    )
    payable_hours = round(total_worked_hours, 2) if wt == "Hourly" else round(total_eligible_days * emp_dh, 2)
    hourly_based_salary = round(base_wage_rounded if wt == "Hourly" else 0.0, 2)

    breakdown_payload = {
        "from_date": from_date.isoformat(),
        "to_date": to_date.isoformat(),
        "wage_type": wt,
        "wage_rate": wr,
        "daily_working_hours": emp_dh,
        "effective_conversion_rate": eff_conv_ref,
        "auto_conversion_rate": auto_conv_ref,
        "conversion_rate_mode": conv_mode,
        "working_days_per_week": settings.working_days_per_week,
        "paid_holiday_policy": settings.paid_holiday_policy,
        "attendance_salary_is_final_payable": True,
        "present_days": present_days,
        "half_days": half_days,
        "absent_days": absent_days,
        "paid_holiday_days": paid_holiday_days,
        "holiday_worked_days": round(holiday_worked_days, 2),
        "holiday_worked_hours": round(holiday_worked_hours, 2),
        "holiday_additional_pay": hol_add_rounded,
        "eligible_working_days": round(total_eligible_days, 2),
        "actual_working_days": round(actual_working_days, 2),
        "actual_working_hours": round(total_worked_hours, 2),
        "base_wage": base_wage_rounded,
        "attendance_salary": attendance_salary,
        "jobwork_salary": round(jobwork_salary, 2),
        "current_period_gross_salary": current_period_gross_salary,
        "current_period_payable": current_period_payable,
        "previous_balance": prev_bal_val,
        "previous_balance_paid": prev_paid_alloc,
        "remaining_previous_balance": rem_prev_bal,
        "other_allowances": other_allowances,
        "other_deductions": other_deductions,
        "advance_recovery": round(advance_deduction, 2),
        "permission_hours": round(total_perm_hours, 2),
        "raw_permission_deduction": raw_perm_ded_total,
        "auto_permission_deduction": perm_ded_rounded,
        "permission_deduction": perm_ded_rounded,
        "daily_salary_adjustments": adj_rounded,
        "gross_salary": gross_salary,
        "raw_net_salary": raw_net_salary,
        "auto_net_salary": net_salary,
        "round_off": net_round_off,
        "net_salary": net_salary,
        "round_off_settings": cfg,
        "missing_attendance_dates": missing_attendance_dates,
        "has_missing_attendance": len(missing_attendance_dates) > 0,
        "month_segments": list(month_segments.values()),
        "daily_entries": daily_breakdown,
    }

    return {
        "employee_id": getattr(emp, "id", None),
        "employee_name": getattr(emp, "name", ""),
        "employee_type": (getattr(emp, "employee_type", None) or "").strip() or "Company Employee",
        "designation": getattr(emp, "designation", ""),
        "from_date": from_date.isoformat(),
        "to_date": to_date.isoformat(),
        "wage_type": wt,
        "wage_rate": wr,
        "daily_working_hours": emp_dh,
        "effective_conversion_rate": eff_conv_ref,
        "auto_conversion_rate": auto_conv_ref,
        "conversion_rate_mode": conv_mode,
        "eligible_working_days": round(total_eligible_days, 2),
        "actual_working_days": round(actual_working_days, 2),
        "actual_working_hours": round(total_worked_hours, 2),
        "payable_hours": payable_hours,
        "payable_days": round(total_eligible_days, 2),
        "base_wage": base_wage_rounded,
        "attendance_salary": attendance_salary,
        "hourly_based_salary": hourly_based_salary,
        "jobwork_salary": round(jobwork_salary, 2),
        "current_period_gross_salary": current_period_gross_salary,
        "current_period_payable": current_period_payable,
        "previous_balance": prev_bal_val,
        "other_allowances": other_allowances,
        "other_deductions": other_deductions,
        "gross_salary": gross_salary,
        "allowances": other_allowances,
        "deductions": round(advance_deduction + other_deductions, 2),
        "permission_hours": round(total_perm_hours, 2),
        "permission_deduction": perm_ded_rounded,
        "holiday_worked_days": round(holiday_worked_days, 2),
        "holiday_worked_hours": round(holiday_worked_hours, 2),
        "holiday_additional_pay": hol_add_rounded,
        "daily_salary_adjustments": adj_rounded,
        "advance_received": round(advance_received, 2),
        "advance_deduction": round(advance_deduction, 2),
        "paid_amount": round(paid_amount, 2),
        "balance": balance_amount,
        "net_salary": net_salary,
        "present_days": present_days,
        "half_days": half_days,
        "absent_days": absent_days,
        "paid_holiday_days": paid_holiday_days,
        "missing_attendance_dates": missing_attendance_dates,
        "has_missing_attendance": len(missing_attendance_dates) > 0,
        "month_segments": list(month_segments.values()),
        "open_attendance_ids": open_attendance_ids,
        "calculation_breakdown": json.dumps(breakdown_payload),
        "breakdown_obj": breakdown_payload,
    }


def cleanup_employee_fk_references(db: Session, employee_id: int) -> None:
    """
    Nullifies optional employee foreign keys and deletes dependent HR child records
    so removing an employee never fails with foreign key constraint errors.
    Dynamically inspects all foreign keys referencing `employees` as well as known tables.
    """
    insp = inspect(db.bind)
    existing_tables = set(insp.get_table_names())
    eid = int(employee_id)

    if "transactions" in existing_tables:
        from services.ledger_cascade_service import recalculate_account_balance

        emp_row = db.execute(
            text("SELECT company_id FROM `employees` WHERE id = :eid"),
            {"eid": eid},
        ).fetchone()
        emp_comp_id = int(emp_row[0]) if (emp_row and emp_row[0] is not None) else None

        pids = []
        if "payrolls" in existing_tables:
            p_rows = db.execute(
                text("SELECT id FROM `payrolls` WHERE employee_id = :eid"),
                {"eid": eid},
            ).fetchall()
            pids = [int(r[0]) for r in p_rows if r and r[0] is not None]

        wids = []
        if "wage_records" in existing_tables:
            w_rows = db.execute(
                text("SELECT id FROM `wage_records` WHERE employee_id = :eid"),
                {"eid": eid},
            ).fetchall()
            wids = [int(r[0]) for r in w_rows if r and r[0] is not None]

        txn_cols = {c["name"] for c in insp.get_columns("transactions")}
        has_mod_rel = "module" in txn_cols and "related_record_id" in txn_cols
        has_src = "source_module" in txn_cols and "source_record_id" in txn_cols
        has_pay_acc = "payment_account" in txn_cols
        affected_accounts: set[str] = set()

        def _delete_txns_for_ids(record_ids: list[int], src_module_val: str) -> None:
            for rid in record_ids:
                clauses = []
                if has_mod_rel:
                    clauses.append("(module IN ('HR', 'Payroll', 'HR & Payroll') AND related_record_id = :rid)")
                if has_src:
                    clauses.append(f"(source_module = '{src_module_val}' AND source_record_id = :rid)")
                if not clauses:
                    continue
                where_sql = " OR ".join(clauses)
                if has_pay_acc:
                    acc_rows = db.execute(
                        text(f"SELECT DISTINCT payment_account FROM `transactions` WHERE {where_sql}"),
                        {"rid": rid},
                    ).fetchall()
                    for ar in acc_rows:
                        if ar and ar[0]:
                            affected_accounts.add(str(ar[0]).strip())
                db.execute(text(f"DELETE FROM `transactions` WHERE {where_sql}"), {"rid": rid})

        _delete_txns_for_ids(pids, "HR_PAYROLL")
        _delete_txns_for_ids(wids, "HR_PAYROLL")

        for acc_name in affected_accounts:
            recalculate_account_balance(db, emp_comp_id, acc_name)

    hr_child_tables = ("wage_records", "attendances", "payrolls")
    for child_tbl in hr_child_tables:
        if child_tbl in existing_tables:
            cols = {c["name"] for c in insp.get_columns(child_tbl)}
            if "employee_id" in cols:
                db.execute(
                    text(f"DELETE FROM `{child_tbl}` WHERE employee_id = :eid"),
                    {"eid": eid},
                )

    handled_pairs: set[tuple[str, str]] = set()
    # Explicitly ensure known optional/non-HR references are cleared even if FKs weren't declared
    known_ref_pairs = [
        ("raw_material_purchases", "handled_by_employee_id"),
        ("product_entries", "handled_by_employee_id"),
        ("productions", "handled_by_employee_id"),
        ("universal_assets", "assigned_to_id"),
    ]

    # Dynamically discover every foreign key column referencing `employees` across all tables
    fk_non_null_cols: dict[tuple[str, str], bool] = {}
    for tbl in existing_tables:
        if tbl == "employees" or tbl in hr_child_tables:
            continue
        try:
            fks = insp.get_foreign_keys(tbl) or []
        except Exception:
            fks = []
        col_nullable = {}
        try:
            col_nullable = {c["name"]: bool(c.get("nullable", True)) for c in insp.get_columns(tbl)}
        except Exception:
            pass
        for fk in fks:
            if fk.get("referred_table") == "employees":
                for col in (fk.get("constrained_columns") or []):
                    known_ref_pairs.append((tbl, col))
                    fk_non_null_cols[(tbl, col)] = not col_nullable.get(col, True)

    for tbl, col in known_ref_pairs:
        if (tbl, col) in handled_pairs or tbl not in existing_tables:
            continue
        handled_pairs.add((tbl, col))
        cols = {c["name"] for c in insp.get_columns(tbl)}
        if col not in cols:
            continue
        if fk_non_null_cols.get((tbl, col), False):
            # If schema strictly forbids NULL on this FK, attempt nullify first or clean rows safely
            try:
                db.execute(
                    text(f"UPDATE `{tbl}` SET `{col}` = NULL WHERE `{col}` = :eid"),
                    {"eid": eid},
                )
            except Exception:
                db.execute(
                    text(f"DELETE FROM `{tbl}` WHERE `{col}` = :eid"),
                    {"eid": eid},
                )
        else:
            db.execute(
                text(f"UPDATE `{tbl}` SET `{col}` = NULL WHERE `{col}` = :eid"),
                {"eid": eid},
            )

    db.flush()
    db.expire_all()
