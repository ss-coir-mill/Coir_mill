from fastapi import APIRouter, Body, Depends, File, Header, HTTPException, Query, Response, UploadFile, status
from sqlalchemy import and_, inspect, or_, text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session, joinedload
from services.media_storage_service import delete_media_blob, get_media_blob, upsert_media_blob
from services.schema_cache import (
    get_columns_cached,
    has_table_cached,
    invalidate_schema_cache,
    is_guard_done,
    mark_guard_done,
)
from datetime import datetime, timedelta, date
from typing import Optional
import json
import math
import os
import time
import models, schemas, database, auth
from tenant_db_manager import get_tenant_db, get_registry_db, get_current_company
from rbac import require_permission, RBACService
from services.lock_manager import LockManager
from services.tenant_guard import TenantGuard
from services.governance_guard import (
    IdempotencyGuard,
    VerificationLockGuard,
    GovernanceAuditHook,
    SoDGuard,
    governance_registry,
)
from services.governance_state import VerificationStatus
from services.hr_calculation_service import (
    calculate_daily_attendance_compensation,
    calculate_employee_period_payroll,
    cleanup_employee_fk_references,
    compute_auto_conversion_rate,
    get_eligible_working_hours,
    load_hr_schedule_settings,
    normalize_wage_type,
    parse_date_only,
    resolve_attendance_day_financials,
    resolve_effective_conversion_rate,
    resolve_employee_daily_hours,
    resolve_payroll_payment_settlement,
)
from services.rounding_service import (
    apply_round_off,
    get_company_monthly_salary_days_basis,
    get_company_round_off_settings,
    is_round_off_editable,
)

router = APIRouter(prefix="/hr", tags=["hr"])

EMPLOYEE_TYPES = (
    "Company Employee",
    "External Employee",
    "Intern / Trainee",
    "Temporary / Seasonal",
    "Consultant",
)


def normalize_employee_type(raw: Optional[str]) -> str:
    val = (raw or "").strip()
    if not val:
        return "Company Employee"
    low = val.lower()
    mapping = {
        "company employee": "Company Employee",
        "company": "Company Employee",
        "internal": "Company Employee",
        "internal payroll staff": "Company Employee",
        "external employee": "External Employee",
        "external": "External Employee",
        "contractor": "External Employee",
        "freelancer": "External Employee",
        "agency": "External Employee",
        "vendor worker": "External Employee",
        "intern / trainee": "Intern / Trainee",
        "intern": "Intern / Trainee",
        "trainee": "Intern / Trainee",
        "temporary / seasonal": "Temporary / Seasonal",
        "temporary": "Temporary / Seasonal",
        "seasonal": "Temporary / Seasonal",
        "consultant": "Consultant",
    }
    return mapping.get(low, val)


def _ensure_default_wage_types(db: Session, company_id: int):
    if is_guard_done(db, f"default_wage_types:{company_id}"):
        return
    existing = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, models.AppConfiguration.category == "Wage Type").all()
    existing_names = { (row.name or "").strip().lower() for row in existing }
    defaults = ["Hourly", "Daily", "Weekly", "Monthly"]
    added = False
    for d in defaults:
        if d.lower() not in existing_names:
            db.add(models.AppConfiguration(company_id=company_id, category="Wage Type", name=d, status="Active"))
            added = True
    if added:
        db.commit()
    mark_guard_done(db, f"default_wage_types:{company_id}")

def _ensure_default_working_hours(db: Session, company_id: int):
    guard_key = f"default_working_hours:{company_id}"
    if is_guard_done(db, guard_key):
        return
    defaults = [
        ("Standard Working Hours/Day", "8"),
        ("Working Days/Month", "26"),
        ("Working Days/Week", "6"),
        ("Weekly Off Day", "Sunday"),
        ("Paid Holiday Policy", "Paid"),
        ("Holiday Additional Pay Mode", "None"),
        ("Holiday Additional Pay Value", "0"),
    ]
    existing_rows = db.query(models.AppConfiguration).filter(
        models.AppConfiguration.company_id == company_id,
        models.AppConfiguration.category == "System Settings",
    ).all()
    existing_names = {(r.name or "").strip().lower() for r in existing_rows}
    added = False
    for name, desc in defaults:
        if name.lower() not in existing_names:
            db.add(models.AppConfiguration(
                company_id=company_id,
                category="System Settings",
                name=name,
                description=desc,
                status="Active",
            ))
            added = True
    if added:
        db.commit()
    mark_guard_done(db, guard_key)


@router.get("/settings")
def get_hr_schedule_settings(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr", "read", fallback="config.read")),
    db: Session = Depends(get_tenant_db),
):
    _ensure_employee_active_column(db)
    _ensure_default_working_hours(db, company_id)
    s = load_hr_schedule_settings(db, company_id)
    return {
        "std_hours_per_day": s.std_hours_per_day,
        "working_days_per_week": s.working_days_per_week,
        "fallback_days_per_month": s.fallback_days_per_month,
        "weekly_off_days_str": s.weekly_off_days_str,
        "paid_holiday_policy": s.paid_holiday_policy,
        "holiday_additional_pay_mode": s.holiday_additional_pay_mode,
        "holiday_additional_pay_value": s.holiday_additional_pay_value,
    }

# --- Wage-Based Pay Configuration ---
@router.get("/wage-types", response_model=list[schemas.AppConfiguration])
def get_wage_types(status: str = None, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read", fallback="config.read")), db: Session = Depends(get_tenant_db)):
    _ensure_default_wage_types(db, company_id)
    query = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, models.AppConfiguration.category == "Wage Type")
    if status:
        query = query.filter(models.AppConfiguration.status == status)
    return query.order_by(models.AppConfiguration.sort_order.asc(), models.AppConfiguration.name.asc()).all()

@router.post("/wage-types", response_model=schemas.AppConfiguration)
def create_wage_type(config: schemas.AppConfigurationCreate, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "create", fallback="config.manage")), db: Session = Depends(get_tenant_db)):
    data = config.dict()
    data["category"] = "Wage Type"
    db_config = models.AppConfiguration(company_id=company_id, **data)
    db.add(db_config)
    db.commit()
    db.refresh(db_config)
    return db_config

@router.put("/wage-types/{wage_type_id}", response_model=schemas.AppConfiguration)
def update_wage_type(wage_type_id: int, config_update: schemas.AppConfigurationCreate, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "update", fallback="config.manage")), db: Session = Depends(get_tenant_db)):
    db_config = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, 
        models.AppConfiguration.id == wage_type_id,
        models.AppConfiguration.category == "Wage Type"
    ).first()
    if not db_config:
        raise HTTPException(status_code=404, detail="Wage type not found")
    
    update_data = config_update.dict(exclude_unset=True)
    update_data["updated_at"] = datetime.utcnow()
    for key, value in update_data.items():
        if key != "category":
            setattr(db_config, key, value)
    db.commit()
    db.refresh(db_config)
    return db_config

@router.delete("/wage-types/{wage_type_id}")
def delete_wage_type(wage_type_id: int, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "delete", fallback="config.manage")), db: Session = Depends(get_tenant_db)):
    db_config = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, 
        models.AppConfiguration.id == wage_type_id,
        models.AppConfiguration.category == "Wage Type"
    ).first()
    if not db_config:
        raise HTTPException(status_code=404, detail="Wage type not found")
    db.delete(db_config)
    db.commit()
    return {"status": "deleted"}

# --- Employees ---
@router.get("/conversion-rate/preview")
def preview_conversion_rate(
    wage_type: str = Query(...),
    wage_rate: float = Query(...),
    daily_working_hours: float = Query(8.0),
    reference_date: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "view")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    if wage_rate < 0:
        raise HTTPException(status_code=400, detail="Wage Rate cannot be negative")
    if daily_working_hours < 0:
        raise HTTPException(status_code=400, detail="Daily Working Hours cannot be negative")
    _ensure_employee_active_column(db)
    _ensure_default_working_hours(db, company_id)
    settings = load_hr_schedule_settings(db, company_id)
    round_cfg = get_company_round_off_settings(reg_db, company_id)
    ref = parse_date_only(reference_date) or date.today()
    rate, meta = compute_auto_conversion_rate(
        wage_type=wage_type,
        wage_rate=wage_rate,
        daily_working_hours=daily_working_hours,
        working_days_per_week=settings.working_days_per_week,
        reference_date=ref,
        off_weekdays=settings.off_weekdays,
        round_off_mode=round_cfg["round_off_conversion_rate"],
        monthly_salary_days_basis=get_company_monthly_salary_days_basis(reg_db, company_id),
    )
    return {"conversion_rate": rate, **meta}


def _resolve_employee_conversion_rate_input(
    *,
    reg_db: Session,
    current_user: models.User,
    company_id: int,
    auto_rate: float,
    req_mode: str,
    pr_provided: bool,
    submitted_pr: Optional[float],
    current_mode: str = "auto",
    current_pr: float = 0.0,
    allow_editable_mode: bool = False,
) -> tuple[str, float]:
    """
    Resolves (permission_rate_mode, permission_rate) for create/update.
    All users with create/edit permission may set conversion rate to 0 Rs;
    non-zero manual overrides require `hr.employees.override_conversion_rate`
    unless global Round-Off for Conversion Rate is set to `editable`.
    """
    if submitted_pr is not None and submitted_pr < 0:
        raise HTTPException(status_code=400, detail="Conversion Rate cannot be negative")

    normalized_mode = req_mode if req_mode in ("auto", "manual") else (current_mode if current_mode in ("auto", "manual") else "auto")
    if normalized_mode == "auto" and not pr_provided:
        return "auto", auto_rate

    pr_val = float(submitted_pr) if (pr_provided and submitted_pr is not None) else current_pr
    is_explicit_zero = pr_provided and submitted_pr is not None and abs(pr_val) < 0.0001
    if is_explicit_zero and (normalized_mode == "manual" or abs(auto_rate) > 0.01):
        # Allow any authorized employee creator/editor to set 0 Rs conversion rate.
        return "manual", 0.0

    manual_requested = (
        (normalized_mode == "manual" and not is_explicit_zero)
        or (
            pr_provided
            and submitted_pr is not None
            and req_mode != "auto"
            and pr_val > 0
            and abs(pr_val - auto_rate) > 0.01
            and (current_mode != "manual" or abs(pr_val - current_pr) > 0.01)
        )
    )
    if manual_requested:
        # Check override RBAC only if user is newly setting or changing a non-zero manual override.
        needs_rbac = (
            current_mode != "manual"
            or (pr_provided and submitted_pr is not None and abs(pr_val - current_pr) > 0.01)
        )
        if (
            not allow_editable_mode
            and needs_rbac
            and not RBACService.has_permission(reg_db, current_user, company_id, "hr.employees", "override_conversion_rate")
        ):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: Requires 'hr.employees.override_conversion_rate' permission to manually override Conversion Rate.",
            )
        final_pr = pr_val if (pr_provided and submitted_pr is not None and pr_val > 0) else (current_pr if current_mode == "manual" and current_pr >= 0 else auto_rate)
        return "manual", float(final_pr)

    if normalized_mode == "manual":
        return "manual", float(pr_val if pr_provided else current_pr)

    return "auto", auto_rate


def _ensure_employee_active_column(db: Session):
    """Safely ensures `employees.is_active`, `employees.employee_type`, and `employees.profile_pic` exist without disturbing existing records."""
    if is_guard_done(db, "employee_columns_v3"):
        return
    try:
        bind = db.get_bind()
        if bind is None:
            return
        cols = get_columns_cached(db, "employees")
        changed = False
        if "is_active" not in cols:
            if bind.dialect.name == "sqlite":
                db.execute(text("ALTER TABLE employees ADD COLUMN is_active BOOLEAN DEFAULT 1"))
            else:
                db.execute(text("ALTER TABLE employees ADD COLUMN is_active TINYINT(1) DEFAULT 1"))
            db.commit()
            changed = True
        if "employee_type" not in cols:
            db.execute(text("ALTER TABLE employees ADD COLUMN employee_type VARCHAR(100) DEFAULT 'Company Employee'"))
            db.commit()
            changed = True
        if "profile_pic" not in cols:
            db.execute(text("ALTER TABLE employees ADD COLUMN profile_pic VARCHAR(255) NULL"))
            db.commit()
            changed = True
        # Safely default missing/empty values once when initializing schema guard
        null_count = db.execute(
            text("SELECT COUNT(*) FROM employees WHERE employee_type IS NULL OR TRIM(employee_type) = ''")
        ).scalar() or 0
        if null_count > 0:
            db.execute(
                text("UPDATE employees SET employee_type = 'Company Employee' WHERE employee_type IS NULL OR TRIM(employee_type) = ''")
            )
            db.commit()
        if changed:
            invalidate_schema_cache(bind, "employees")
        mark_guard_done(db, "employee_columns_v3")
    except Exception:
        try:
            db.rollback()
        except Exception:
            pass


@router.post("/employees", response_model=schemas.Employee)
def create_employee(
    emp: schemas.EmployeeCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "create")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    if not emp.wage_type or emp.wage_type.strip() == "":
        raise HTTPException(status_code=400, detail="Wage Type is required")
    if emp.wage_rate is None or emp.wage_rate < 0:
        raise HTTPException(status_code=400, detail="Wage Rate cannot be negative")

    _ensure_employee_active_column(db)
    _ensure_default_working_hours(db, company_id)
    settings = load_hr_schedule_settings(db, company_id)

    raw_dh = emp.daily_working_hours
    if raw_dh is None:
        raw_dh = settings.std_hours_per_day
    if raw_dh < 0:
        raise HTTPException(status_code=400, detail="Daily Working Hours cannot be negative")

    round_cfg = get_company_round_off_settings(reg_db, company_id)
    auto_rate, _ = compute_auto_conversion_rate(
        wage_type=emp.wage_type,
        wage_rate=emp.wage_rate,
        daily_working_hours=raw_dh,
        working_days_per_week=settings.working_days_per_week,
        reference_date=date.today(),
        off_weekdays=settings.off_weekdays,
        round_off_mode=round_cfg["round_off_conversion_rate"],
        monthly_salary_days_basis=get_company_monthly_salary_days_basis(reg_db, company_id),
    )

    payload = emp.model_dump()
    payload["wage_type"] = normalize_wage_type(emp.wage_type)
    payload["employee_type"] = normalize_employee_type(getattr(emp, "employee_type", None))
    payload["daily_working_hours"] = float(raw_dh)
    payload["calculated_permission_rate"] = auto_rate

    pr_provided = "permission_rate" in emp.model_fields_set
    req_mode = (emp.permission_rate_mode or "").strip().lower()
    mode_val, pr_val = _resolve_employee_conversion_rate_input(
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id,
        auto_rate=auto_rate,
        req_mode=req_mode if req_mode in ("auto", "manual") else "",
        pr_provided=pr_provided,
        submitted_pr=float(emp.permission_rate) if (pr_provided and emp.permission_rate is not None) else None,
        current_mode="auto",
        current_pr=auto_rate,
        allow_editable_mode=is_round_off_editable(round_cfg["round_off_conversion_rate"]),
    )
    payload["permission_rate_mode"] = mode_val
    payload["permission_rate"] = pr_val

    db_emp = models.Employee(company_id=company_id, **payload)
    db.add(db_emp)
    db.flush()
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="EMPLOYEE_CREATED",
        entity_type="employees",
        entity_id=db_emp.id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={
            "name": db_emp.name,
            "employee_type": db_emp.employee_type,
            "wage_type": db_emp.wage_type,
            "wage_rate": db_emp.wage_rate,
            "daily_working_hours": db_emp.daily_working_hours,
            "permission_rate": db_emp.permission_rate,
            "permission_rate_mode": db_emp.permission_rate_mode,
        },
    )
    db.commit()
    db.refresh(db_emp)
    return db_emp


def _apply_live_conversion_rate(db: Session, reg_db: Session, company_id: int, rows: list[models.Employee]) -> None:
    """Computes live auto Conversion Rate on read using current company HR & Round-Off settings."""
    if not rows:
        return
    _ensure_default_working_hours(db, company_id)
    settings = load_hr_schedule_settings(db, company_id)
    round_cfg = get_company_round_off_settings(reg_db, company_id)
    conv_rule = round_cfg["round_off_conversion_rate"]
    days_basis = get_company_monthly_salary_days_basis(reg_db, company_id)
    today = date.today()
    for e in rows:
        if e.is_active is None:
            e.is_active = True
        if getattr(e, "employee_type", None) is None or str(getattr(e, "employee_type", "")).strip() == "":
            e.employee_type = "Company Employee"
        db.expunge(e)
        eff_dh = resolve_employee_daily_hours(e, settings)
        auto_rate, _ = compute_auto_conversion_rate(
            wage_type=e.wage_type,
            wage_rate=float(e.wage_rate if e.wage_rate is not None else 0.0),
            daily_working_hours=eff_dh,
            working_days_per_week=settings.working_days_per_week,
            reference_date=today,
            off_weekdays=settings.off_weekdays,
            round_off_mode=conv_rule,
            monthly_salary_days_basis=days_basis,
        )
        e.calculated_permission_rate = auto_rate
        mode_l = (getattr(e, "permission_rate_mode", None) or "auto").strip().lower()
        if mode_l != "manual":
            e.permission_rate = auto_rate


@router.get("/employees", response_model=list[schemas.Employee])
def get_employees(
    active_only: Optional[bool] = Query(None),
    employee_type: Optional[str] = Query(None),
    wage_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "view")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    _ensure_employee_active_column(db)
    q = db.query(models.Employee).filter(models.Employee.company_id == company_id)
    if active_only is True:
        q = q.filter(or_(models.Employee.is_active == True, models.Employee.is_active.is_(None)))
    elif active_only is False:
        q = q.filter(models.Employee.is_active == False)
    if employee_type and employee_type.strip().lower() not in ("all", ""):
        norm_et = normalize_employee_type(employee_type)
        if norm_et == "Company Employee":
            q = q.filter(
                or_(
                    models.Employee.employee_type == "Company Employee",
                    models.Employee.employee_type.is_(None),
                    models.Employee.employee_type == "",
                )
            )
        else:
            q = q.filter(models.Employee.employee_type == norm_et)
    if wage_type and wage_type.strip().lower() not in ("all", ""):
        q = q.filter(models.Employee.wage_type == normalize_wage_type(wage_type))
    if search and search.strip():
        pat = f"%{search.strip()}%"
        q = q.filter(
            or_(
                models.Employee.name.ilike(pat),
                models.Employee.designation.ilike(pat),
                models.Employee.phone.ilike(pat),
            )
        )
    rows = q.all()
    _apply_live_conversion_rate(db, reg_db, company_id, rows)
    return rows


@router.get("/employees/{employee_id}/advance-ledger")
def get_employee_advance_ledger(
    employee_id: int,
    period_id: Optional[int] = Query(None),
    to_date: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.employees", "view")),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    from services.financial_period_service import get_employee_advance_period_ledger
    return get_employee_advance_period_ledger(
        db,
        company.id,
        employee_id,
        period_id=period_id,
        to_date=to_date,
        reg_db=reg_db,
    )


@router.get("/employees/{employee_id}", response_model=schemas.Employee)
def get_employee(
    employee_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "view")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    _ensure_employee_active_column(db)
    emp = db.query(models.Employee).filter(models.Employee.company_id == company_id, models.Employee.id == employee_id).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")
    _apply_live_conversion_rate(db, reg_db, company_id, [emp])
    return emp


def _get_rejected_attendance_ids(db: Session, att_ids: list[int]) -> set[int]:
    """Identifies attendance records whose permission/entry was rejected in governance verification."""
    rejected: set[int] = set()
    clean_ids = [int(aid) for aid in att_ids if aid is not None]
    if not clean_ids:
        return rejected
    for aid in clean_ids:
        try:
            st = governance_registry._states.get(("attendances", aid))
            if st is not None and st.verification_status == VerificationStatus.REJECTED:
                rejected.add(aid)
        except Exception:
            pass
    try:
        if hasattr(models.RecordVerification, "target_table"):
            rvs = db.query(models.RecordVerification).filter(
                models.RecordVerification.target_table == "attendances",
                models.RecordVerification.target_record_id.in_(clean_ids),
            ).all()
            for rv in rvs:
                meta = getattr(rv, "verification_metadata", None) or {}
                if isinstance(meta, dict) and str(meta.get("status", "")).upper() == "REJECTED":
                    rejected.add(int(rv.target_record_id))
    except Exception:
        pass
    return rejected


@router.get("/employees/{employee_id}/report")
def get_employee_full_report(
    employee_id: int,
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.employees.reports", "view", fallback="hr.employees.view")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    """
    Returns a consolidated employee report covering Attendance, Salary & Wage items,
    Advances & Deductions, Job Work entries, and Payroll history (with optional date filter).
    """
    _ensure_employee_active_column(db)
    company_id = company.id
    emp = db.query(models.Employee).filter(
        models.Employee.company_id == company_id,
        models.Employee.id == employee_id,
    ).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")

    from_str = (from_date or "").strip()[:10] or None
    to_str = (to_date or "").strip()[:10] or None
    d_from = parse_date_only(from_str) if from_str else None
    d_to = parse_date_only(to_str) if to_str else None
    if from_str and d_from is None:
        raise HTTPException(status_code=400, detail="Invalid from_date format. Expected YYYY-MM-DD.")
    if to_str and d_to is None:
        raise HTTPException(status_code=400, detail="Invalid to_date format. Expected YYYY-MM-DD.")
    if d_from and d_to and d_to < d_from:
        raise HTTPException(status_code=400, detail="to_date cannot be earlier than from_date.")

    def _to_date_str(val) -> str:
        if val is None:
            return ""
        if hasattr(val, "strftime"):
            return val.strftime("%Y-%m-%d")
        return str(val).strip().split("T")[0].split(" ")[0][:10]

    def _in_range(date_str: str) -> bool:
        if not from_str and not to_str:
            return True
        if not date_str:
            return False
        if from_str and date_str < from_str:
            return False
        if to_str and date_str > to_str:
            return False
        return True

    # 1. Attendance & Permissions
    settings = load_hr_schedule_settings(db, company_id)
    raw_att = db.query(models.Attendance).filter(
        or_(models.Attendance.company_id == company_id, models.Attendance.company_id.is_(None)),
        models.Attendance.employee_id == employee_id,
    ).all()

    filtered_att_pairs = []
    for a in raw_att:
        ds = _to_date_str(a.date)
        if _in_range(ds):
            filtered_att_pairs.append((a, ds))

    filtered_att_pairs.sort(key=lambda pair: (pair[1], getattr(pair[0], "id", 0) or 0))
    att_ids = [int(a.id) for a, _ in filtered_att_pairs if getattr(a, "id", None) is not None]
    rejected_att_ids = _get_rejected_attendance_ids(db, att_ids)

    hol_dates: set[date] = set()
    if filtered_att_pairs:
        date_objs = [
            a.date.date() if hasattr(a.date, "date") else parse_date_only(ds)
            for a, ds in filtered_att_pairs
        ]
        valid_dates = [d for d in date_objs if d is not None]
        if valid_dates:
            _, hol_dates = _get_holiday_dates_for_company(
                reg_db,
                company,
                current_user,
                min(valid_dates).isoformat(),
                max(valid_dates).isoformat(),
            )

    # Group attendance records by date so multiple permissions on the same day never double-count base pay or deductions
    grouped_att_by_date: dict[str, list[models.Attendance]] = {}
    for a, ds in filtered_att_pairs:
        grouped_att_by_date.setdefault(ds, []).append(a)

    attendances = []
    present_count = 0
    half_day_count = 0
    absent_count = 0
    holiday_count = 0
    total_hours = 0.0
    total_perm_hours = 0.0
    total_perm_deduction = 0.0
    total_applicable_deduction = 0.0
    total_gross_att_salary = 0.0
    total_att_salary = 0.0
    total_hol_pay = 0.0
    emp_dh = resolve_employee_daily_hours(emp, settings)

    for ds, day_rows in grouped_att_by_date.items():
        # Primary attendance row for the date: prefer closed/non-absent or latest record
        non_rejected_primary = [
            r for r in day_rows
            if not (getattr(r, "id", None) is not None and int(r.id) in rejected_att_ids)
        ]
        primary_a = (non_rejected_primary[-1] if non_rejected_primary else day_rows[-1])
        st = (primary_a.status or "Present").strip()
        st_l = st.lower()
        if st_l == "absent":
            absent_count += 1
        elif st_l == "half day":
            half_day_count += 1
        elif "holiday" in st_l:
            holiday_count += 1
        else:
            present_count += 1

        hrs = round(float(primary_a.hours_worked or 0.0), 2)
        hol_pay = round(float(getattr(primary_a, "holiday_additional_pay", 0.0) or 0.0), 2)
        att_d = primary_a.date.date() if hasattr(primary_a.date, "date") else (parse_date_only(ds) or date.today())
        is_hol = att_d in hol_dates

        # Consolidate permissions on this day cleanly across same-day records
        raw_perm_total = 0.0
        approved_perm_total = 0.0
        rejected_perm_total = 0.0
        reasons: list[str] = []
        notes_list: list[str] = []
        for r in day_rows:
            rp = round(max(0.0, float(getattr(r, "permission_hours", 0.0) or 0.0)), 2)
            r_id = getattr(r, "id", None)
            r_st_l = (getattr(r, "status", None) or "").strip().lower()
            is_rej = (r_id is not None and int(r_id) in rejected_att_ids) or ("reject" in r_st_l)
            if rp > 0:
                raw_perm_total += rp
                if is_rej:
                    rejected_perm_total += rp
                else:
                    approved_perm_total += rp
            rr = (getattr(r, "permission_reason", None) or "").strip()
            if rr and rr not in reasons:
                reasons.append(rr)
            rn = (getattr(r, "notes", None) or "").strip()
            if rn and rn not in notes_list:
                notes_list.append(rn)

        elig_cap = get_eligible_working_hours(st, hrs, emp_dh)
        eff_approved_perm = round(min(approved_perm_total, elig_cap) if elig_cap > 0 else 0.0, 2)
        is_perm_rejected = raw_perm_total > 0 and approved_perm_total <= 0.001
        display_perm_hrs = round(min(raw_perm_total, elig_cap) if (is_perm_rejected and elig_cap > 0) else (rejected_perm_total if is_perm_rejected else eff_approved_perm), 2)

        round_cfg_rep = get_company_round_off_settings(reg_db, company_id)
        days_basis_rep = get_company_monthly_salary_days_basis(reg_db, company_id)
        resolved = resolve_attendance_day_financials(
            emp=emp,
            att_date=att_d,
            status=st,
            hours_worked=hrs,
            permission_hours=display_perm_hrs if is_perm_rejected else eff_approved_perm,
            saved_calculated_daily_salary=getattr(primary_a, "calculated_daily_salary", None),
            saved_holiday_additional_pay=hol_pay,
            is_holiday=is_hol,
            settings=settings,
            is_permission_rejected=is_perm_rejected,
            conversion_round_mode=round_cfg_rep["round_off_conversion_rate"],
            monthly_salary_days_basis=days_basis_rep,
        )

        gross_daily_sal = round(float(resolved["calculated_daily_salary"]), 2)
        before_perm_sal = round(float(resolved["daily_salary_before_permission"]), 2)
        eff_hol_pay = round(float(resolved["holiday_additional_pay"]), 2)
        perm_ded = round(float(resolved["permission_deduction"]), 2)
        applicable_ded = round(float(resolved["applicable_deduction"]), 2)
        final_payable_sal = round(float(resolved["final_payable_salary"]), 2)

        exp_hrs = float(resolved.get("daily_working_hours") or 0.0)
        perm_status = None
        perm_type = None
        if display_perm_hrs > 0:
            if is_perm_rejected:
                perm_status = "Rejected"
                perm_type = "Rejected (No Deduction)"
            else:
                perm_status = "Approved"
                if perm_ded > 0:
                    perm_type = "Salary Deductible"
                elif hrs > 0 and exp_hrs > 0 and hrs < exp_hrs - 0.01:
                    perm_type = "Adjusted in Worked Hours"
                else:
                    perm_type = "No Salary Deduction"

        perm_reason = "; ".join(reasons) or None
        combined_notes = "; ".join(notes_list) or primary_a.notes
        total_hours += hrs
        total_perm_hours += display_perm_hrs
        total_perm_deduction += perm_ded
        total_applicable_deduction += applicable_ded
        total_gross_att_salary += gross_daily_sal
        total_att_salary += final_payable_sal
        total_hol_pay += eff_hol_pay
        attendances.append({
            "id": primary_a.id,
            "date": ds,
            "status": st,
            "hours_worked": hrs,
            "expected_hours": exp_hrs,
            "permission_hours": display_perm_hrs,
            "permission_status": perm_status,
            "permission_reason": perm_reason,
            "permission_type": perm_type,
            "permission_deduction": perm_ded,
            "applicable_deduction": applicable_ded,
            "daily_salary_before_permission": before_perm_sal,
            "calculated_daily_salary": gross_daily_sal,
            "final_payable_salary": final_payable_sal,
            "holiday_additional_pay": eff_hol_pay,
            "notes": combined_notes,
            "payroll_id": primary_a.payroll_id,
            "is_closed": any(bool((getattr(r, "is_closed", 0) or 0) == 1 or (getattr(r, "payroll_id", 0) or 0) > 0) for r in day_rows),
            "permission_entries_count": sum(1 for r in day_rows if (getattr(r, "permission_hours", 0.0) or 0.0) > 0),
        })
    attendances.sort(key=lambda r: (r["date"], r["id"]), reverse=True)

    # 2. Wage Records (Advances + Salary / Wage Items)
    raw_wages = db.query(models.WageRecord).filter(
        or_(models.WageRecord.company_id == company_id, models.WageRecord.company_id.is_(None)),
        models.WageRecord.employee_id == employee_id,
    ).all()

    adv_wage_ids = [
        int(w.id) for w in raw_wages
        if (w.description or "").strip() == "Advance"
    ]
    tx_acc_by_wage_id: dict[int, str] = {}
    tx_rem_by_wage_id: dict[int, str] = {}
    tx_ref_by_wage_id: dict[int, str] = {}
    excess_wage_ids: set[int] = set()
    if adv_wage_ids:
        linked_txs = db.query(models.Transaction).filter(
            or_(models.Transaction.company_id == company_id, models.Transaction.company_id.is_(None)),
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id.in_(adv_wage_ids),
        ).all()
        for t in linked_txs:
            if t.source_record_id:
                sid = int(t.source_record_id)
                if (t.payment_account or "").strip():
                    tx_acc_by_wage_id[sid] = t.payment_account.strip()
                if (t.reference or "").strip():
                    tx_ref_by_wage_id[sid] = t.reference.strip()
                if "_EXCESS_ADV" in (getattr(t, "offline_id", None) or ""):
                    excess_wage_ids.add(sid)
                tx_rem = (getattr(t, "remarks", None) or "").strip()
                if tx_rem:
                    tx_rem_by_wage_id[sid] = tx_rem
                elif (t.description or "").strip():
                    desc_s = t.description.strip()
                    if desc_s.startswith("Employee Advance -") and ": " in desc_s:
                        tx_rem_by_wage_id[sid] = desc_s.split(": ", 1)[1].strip()

    all_time_adv_taken = 0.0
    all_time_adv_ded = 0.0
    period_adv_taken = 0.0
    period_adv_ded = 0.0
    advances = []
    salary_wages = []
    total_salary_wages = 0.0

    for w in raw_wages:
        desc = (w.description or "").strip()
        amt = round(float(w.amount or 0.0), 2)
        ds = _to_date_str(w.date)
        pid = int(w.payroll_id or 0) if w.payroll_id else 0

        if desc == "Advance":
            all_time_adv_taken += amt
            if _in_range(ds):
                period_adv_taken += amt
                is_excess_adv = int(w.id) in excess_wage_ids
                advances.append({
                    "id": w.id,
                    "date": ds,
                    "type": "Advance Given (Excess Payroll)" if is_excess_adv else "Advance Given",
                    "description": desc,
                    "amount": amt,
                    "payroll_id": pid if pid > 0 else None,
                    "is_excess_salary_advance": is_excess_adv,
                    "reference": tx_ref_by_wage_id.get(int(w.id)) or (f"ADV-PR-{pid}" if is_excess_adv and pid > 0 else f"ADV-{w.id}"),
                    "payment_account": tx_acc_by_wage_id.get(int(w.id), "Cash"),
                    "is_paid": bool(w.is_paid),
                    "remarks": (getattr(w, "remarks", None) or tx_rem_by_wage_id.get(int(w.id)) or "").strip() or None,
                })
        elif desc == "Advance Deduction":
            all_time_adv_ded += amt
            if _in_range(ds):
                period_adv_ded += amt
                advances.append({
                    "id": w.id,
                    "date": ds,
                    "type": "Advance Deducted",
                    "description": desc,
                    "amount": amt,
                    "payroll_id": pid if pid > 0 else None,
                    "reference": f"PR-{pid}" if pid > 0 else f"RECV-{w.id}",
                    "payment_account": "Payroll Settlement",
                    "is_paid": bool(w.is_paid),
                    "remarks": (getattr(w, "remarks", None) or "").strip() or None,
                })
        elif desc == "Payment":
            # Payroll disbursement mirror inside account ledger; covered under payrolls
            continue
        else:
            if _in_range(ds):
                total_salary_wages += amt
                salary_wages.append({
                    "id": w.id,
                    "date": ds,
                    "description": desc,
                    "amount": amt,
                    "is_paid": bool(w.is_paid),
                    "payroll_id": pid if pid > 0 else None,
                    "remarks": (getattr(w, "remarks", None) or "").strip() or None,
                })

    advances.sort(key=lambda r: (r["date"], r["id"]), reverse=True)
    salary_wages.sort(key=lambda r: (r["date"], r["id"]), reverse=True)

    # 3. Job Work Entries involving this employee
    raw_jw = db.query(models.JobWorkEntrie).filter(
        or_(models.JobWorkEntrie.company_id == company_id, models.JobWorkEntrie.company_id.is_(None)),
    ).all()
    emp_id_str = str(employee_id)
    job_works = []
    total_jw_share = 0.0
    for jw in raw_jw:
        toks = [tok.strip() for tok in str(jw.employee_ids or "").split(",") if tok.strip()]
        if emp_id_str not in toks:
            continue
        ds = _to_date_str(jw.date)
        if not _in_range(ds):
            continue
        worker_cnt = max(1, len(toks))
        total_amt = round(float(jw.total_amount or 0.0), 2)
        share_amt = round(float(jw.share_per_employee or (total_amt / worker_cnt)), 2)
        total_jw_share += share_amt
        job_works.append({
            "id": jw.id,
            "date": ds,
            "job_type": jw.job_type or "",
            "quantity": round(float(jw.quantity or 0.0), 2),
            "price_per_unit": round(float(jw.price_per_unit or 0.0), 2),
            "total_amount": total_amt,
            "worker_count": worker_cnt,
            "share_per_employee": share_amt,
            "employee_names": jw.employee_names or "",
            "remarks": (getattr(jw, "remarks", None) or "").strip() or None,
        })
    job_works.sort(key=lambda r: (r["date"], r["id"]), reverse=True)

    # 4. Payroll History
    _ensure_payroll_payment_columns(db)
    raw_payrolls = db.query(models.Payroll).filter(
        models.Payroll.company_id == company_id,
        models.Payroll.employee_id == employee_id,
    ).order_by(models.Payroll.create_date.desc(), models.Payroll.id.desc()).all()

    payrolls = []
    tot_p_att = 0.0
    tot_p_jw = 0.0
    tot_p_gross = 0.0
    tot_p_adv_ded = 0.0
    tot_p_perm_ded = 0.0
    tot_p_net = 0.0
    tot_p_paid = 0.0
    tot_p_bal = 0.0
    for p in raw_payrolls:
        p_from = _to_date_str(p.from_date)
        p_to = _to_date_str(p.to_date)
        if from_str and p_to and p_to < from_str:
            continue
        if to_str and p_from and p_from > to_str:
            continue
        att_s = round(float(p.attendance_salary or 0.0), 2)
        jw_s = round(float(p.jobwork_salary or 0.0), 2)
        gr = round(float(p.gross_salary or 0.0), 2)
        ad = round(float(p.advance_deduction or 0.0), 2)
        pd_amt = round(float(getattr(p, "permission_deduction", 0.0) or 0.0), 2)
        net = round(float(p.net_salary or 0.0), 2)
        paid = round(float(p.paid_amount or 0.0), 2)
        bal = round(float(p.balance or 0.0), 2)

        tot_p_att += att_s
        tot_p_jw += jw_s
        tot_p_gross += gr
        tot_p_adv_ded += ad
        tot_p_perm_ded += pd_amt
        tot_p_net += net
        tot_p_paid += paid
        tot_p_bal += bal

        payrolls.append({
            "id": p.id,
            "from_date": p.from_date,
            "to_date": p.to_date,
            "create_date": p.create_date,
            "payment_date": getattr(p, "payment_date", None),
            "wage_type": p.wage_type,
            "wage_rate": round(float(p.wage_rate or 0.0), 2),
            "payable_days": round(float(p.payable_days or 0.0), 2),
            "payable_hours": round(float(p.payable_hours or 0.0), 2),
            "attendance_salary": att_s,
            "jobwork_salary": jw_s,
            "gross_salary": gr,
            "advance_deduction": ad,
            "permission_hours": round(float(getattr(p, "permission_hours", 0.0) or 0.0), 2),
            "permission_deduction": pd_amt,
            "net_salary": net,
            "paid_amount": paid,
            "balance": bal,
            "status": p.status or "Unpaid",
            "payment_account": getattr(p, "payment_account", None),
            "remarks": (getattr(p, "remarks", None) or "").strip() or None,
        })

    adv_opening_bal = 0.0
    adv_period_name = None
    adv_period_id = None
    adv_opening_dir = "debit"
    current_adv_bal = round(all_time_adv_taken - all_time_adv_ded, 2)
    try:
        from services.financial_period_service import get_employee_advance_period_ledger
        adv_ledger = get_employee_advance_period_ledger(db, company_id, employee_id, reg_db=reg_db)
        if adv_ledger.get("has_period"):
            adv_opening_bal = round(float(adv_ledger.get("opening_signed") or 0.0), 2)
            adv_period_name = adv_ledger.get("period_name")
            adv_period_id = adv_ledger.get("period_id")
            adv_opening_dir = adv_ledger.get("opening_direction") or "debit"
            current_adv_bal = round(float(adv_ledger.get("current_advance_balance") or 0.0), 2)
    except Exception:
        pass

    return {
        "employee": {
            "id": emp.id,
            "name": emp.name,
            "designation": emp.designation,
            "phone": emp.phone,
            "employee_type": normalize_employee_type(getattr(emp, "employee_type", None)),
            "wage_type": emp.wage_type,
            "wage_rate": round(float(emp.wage_rate or 0.0), 2),
            "daily_working_hours": round(float(emp.daily_working_hours if emp.daily_working_hours is not None else 8.0), 2),
            "permission_rate": round(float(emp.permission_rate or 0.0), 2),
            "joining_date": emp.joining_date,
            "is_active": True if getattr(emp, "is_active", None) is None else bool(emp.is_active),
        },
        "filters": {
            "from_date": from_str,
            "to_date": to_str,
        },
        "summary": {
            "attendance_records": len(attendances),
            "present_days": present_count,
            "half_days": half_day_count,
            "absent_days": absent_count,
            "holiday_days": holiday_count,
            "total_hours_worked": round(total_hours, 2),
            "total_permission_hours": round(total_perm_hours, 2),
            "total_permission_deduction": round(total_perm_deduction, 2),
            "total_applicable_deduction": round(total_applicable_deduction, 2),
            "total_gross_attendance_salary": round(total_gross_att_salary, 2),
            "total_attendance_salary": round(total_att_salary, 2),
            "total_holiday_pay": round(total_hol_pay, 2),
            "salary_wages_count": len(salary_wages),
            "salary_wages_total": round(total_salary_wages, 2),
            "job_work_count": len(job_works),
            "job_work_total": round(total_jw_share, 2),
            "opening_advance_balance": adv_opening_bal,
            "opening_advance_direction": adv_opening_dir,
            "advance_period_id": adv_period_id,
            "advance_period_name": adv_period_name,
            "period_advance_taken": round(period_adv_taken, 2),
            "period_advance_deducted": round(period_adv_ded, 2),
            "current_advance_balance": current_adv_bal,
            "payroll_count": len(payrolls),
            "payroll_attendance_salary": round(tot_p_att, 2),
            "payroll_jobwork_salary": round(tot_p_jw, 2),
            "payroll_gross_salary": round(tot_p_gross, 2),
            "payroll_advance_deduction": round(tot_p_adv_ded, 2),
            "payroll_permission_deduction": round(tot_p_perm_ded, 2),
            "payroll_net_salary": round(tot_p_net, 2),
            "payroll_paid_amount": round(tot_p_paid, 2),
            "payroll_balance_due": round(tot_p_bal, 2),
        },
        "attendances": attendances,
        "salary_wages": salary_wages,
        "advances": advances,
        "job_works": job_works,
        "payrolls": payrolls,
    }


@router.put("/employees/{employee_id}", response_model=schemas.Employee)
def update_employee(
    employee_id: int,
    emp_update: schemas.EmployeeUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "edit")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    _ensure_employee_active_column(db)
    emp = db.query(models.Employee).filter(models.Employee.company_id == company_id, models.Employee.id == employee_id).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")

    update_data = emp_update.model_dump(exclude_unset=True)
    if "employee_type" in update_data:
        update_data["employee_type"] = normalize_employee_type(update_data["employee_type"])
    if "wage_type" in update_data:
        if not update_data["wage_type"] or update_data["wage_type"].strip() == "":
            raise HTTPException(status_code=400, detail="Wage Type is required")
        update_data["wage_type"] = normalize_wage_type(update_data["wage_type"])
    if "wage_rate" in update_data:
        if update_data["wage_rate"] is None or update_data["wage_rate"] < 0:
            raise HTTPException(status_code=400, detail="Wage Rate cannot be negative")
    if "daily_working_hours" in update_data:
        if update_data["daily_working_hours"] is None or update_data["daily_working_hours"] < 0:
            raise HTTPException(status_code=400, detail="Daily Working Hours cannot be negative")
    if "permission_rate" in update_data and update_data["permission_rate"] is not None and update_data["permission_rate"] < 0:
        raise HTTPException(status_code=400, detail="Conversion Rate cannot be negative")

    # Compensation & Working Hours RBAC check
    existing_dh = float(emp.daily_working_hours if emp.daily_working_hours is not None else 8.0)
    comp_changed = (
        ("wage_type" in update_data and update_data["wage_type"] != emp.wage_type)
        or ("wage_rate" in update_data and abs(float(update_data["wage_rate"]) - float(emp.wage_rate if emp.wage_rate is not None else 0.0)) > 0.001)
        or (
            "daily_working_hours" in update_data
            and abs(float(update_data["daily_working_hours"]) - existing_dh) > 0.001
        )
    )
    if comp_changed:
        if not RBACService.has_permission(reg_db, current_user, company_id, "hr.employees", "configure_compensation"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: Requires 'hr.employees.configure_compensation' permission to modify Working Hours or Salary settings.",
            )

    _ensure_employee_active_column(db)
    _ensure_default_working_hours(db, company_id)
    settings = load_hr_schedule_settings(db, company_id)

    before_state = {
        "employee_type": normalize_employee_type(getattr(emp, "employee_type", None)),
        "wage_type": emp.wage_type,
        "wage_rate": emp.wage_rate,
        "daily_working_hours": emp.daily_working_hours,
        "permission_rate": emp.permission_rate,
        "permission_rate_mode": emp.permission_rate_mode,
        "is_active": True if getattr(emp, "is_active", None) is None else bool(emp.is_active),
    }

    eff_wt = update_data.get("wage_type", emp.wage_type)
    eff_wr = float(update_data["wage_rate"] if "wage_rate" in update_data else (emp.wage_rate if emp.wage_rate is not None else 0.0))
    eff_dh = float(
        update_data["daily_working_hours"]
        if "daily_working_hours" in update_data
        else (emp.daily_working_hours if emp.daily_working_hours is not None else settings.std_hours_per_day)
    )
    round_cfg = get_company_round_off_settings(reg_db, company_id)
    auto_rate, _ = compute_auto_conversion_rate(
        wage_type=eff_wt,
        wage_rate=eff_wr,
        daily_working_hours=eff_dh,
        working_days_per_week=settings.working_days_per_week,
        reference_date=date.today(),
        off_weekdays=settings.off_weekdays,
        round_off_mode=round_cfg["round_off_conversion_rate"],
        monthly_salary_days_basis=get_company_monthly_salary_days_basis(reg_db, company_id),
    )

    old_mode = (emp.permission_rate_mode or "auto").strip().lower()
    if old_mode not in ("auto", "manual"):
        old_mode = "auto"
    old_pr = float(emp.permission_rate if emp.permission_rate is not None else 0.0)
    raw_req_mode = (update_data.get("permission_rate_mode") or "").strip().lower() if "permission_rate_mode" in update_data else ""
    pr_provided = "permission_rate" in update_data and update_data["permission_rate"] is not None
    submitted_pr = float(update_data["permission_rate"]) if pr_provided else None

    mode_val, pr_val = _resolve_employee_conversion_rate_input(
        reg_db=reg_db,
        current_user=current_user,
        company_id=company_id,
        auto_rate=auto_rate,
        req_mode=raw_req_mode,
        pr_provided=pr_provided,
        submitted_pr=submitted_pr,
        current_mode=old_mode,
        current_pr=old_pr,
        allow_editable_mode=is_round_off_editable(round_cfg["round_off_conversion_rate"]),
    )

    for key, value in update_data.items():
        setattr(emp, key, value)

    emp.calculated_permission_rate = auto_rate
    emp.permission_rate_mode = mode_val
    emp.permission_rate = pr_val

    after_state = {
        "employee_type": normalize_employee_type(getattr(emp, "employee_type", None)),
        "wage_type": emp.wage_type,
        "wage_rate": emp.wage_rate,
        "daily_working_hours": emp.daily_working_hours,
        "permission_rate": emp.permission_rate,
        "permission_rate_mode": emp.permission_rate_mode,
        "is_active": True if getattr(emp, "is_active", None) is None else bool(emp.is_active),
    }
    if before_state != after_state:
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="EMPLOYEE_COMPENSATION_UPDATED",
            entity_type="employees",
            entity_id=emp.id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
            after_state=after_state,
        )
    elif update_data:
        try:
            from services.inapp_notification_service import InAppNotificationService
            InAppNotificationService.emit_record_activity(
                db,
                actor=current_user,
                module="HR & Payroll",
                section="Employees",
                action="Updated",
                entity_type="employees",
                entity_id=emp.id,
                entity_name=emp.name or f"Employee #{emp.id}",
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                after_state={"name": emp.name, "designation": emp.designation, "phone": emp.phone},
                target_route="hr.employees",
                target_params={"employee_id": emp.id, "company_id": company_id},
                required_permission="hr.view",
                commit=False,
            )
        except Exception:
            pass

    db.commit()
    db.refresh(emp)
    return emp


def _remove_employee_avatar_blob(db: Session, emp: models.Employee) -> None:
    old_pic = (getattr(emp, "profile_pic", None) or "").strip()
    if old_pic:
        old_key = os.path.basename(old_pic.split("?")[0])
        if old_key:
            delete_media_blob(db, storage_key=old_key, media_category="employee_avatar")
        disk_candidate = os.path.join("uploads", "employee_avatars", old_key) if old_key else ""
        if disk_candidate and os.path.isfile(disk_candidate):
            try:
                os.remove(disk_candidate)
            except Exception:
                pass
    emp.profile_pic = None


@router.post("/employees/{employee_id}/profile-picture")
async def upload_employee_profile_picture(
    employee_id: int,
    file: UploadFile = File(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "edit", fallback="hr.update")),
    db: Session = Depends(get_tenant_db),
):
    _ensure_employee_active_column(db)
    emp = db.query(models.Employee).filter(
        models.Employee.company_id == company_id,
        models.Employee.id == employee_id,
    ).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db, current_user=current_user, entity_type="employees", entity_id=emp.id
    )

    allowed_exts = {".jpg", ".jpeg", ".png", ".webp", ".gif"}
    orig_name = os.path.basename(file.filename or "employee.jpg")
    _, ext = os.path.splitext(orig_name)
    ext = ext.lower()
    content_type = (file.content_type or "").lower()
    if ext not in allowed_exts and not content_type.startswith("image/"):
        raise HTTPException(status_code=400, detail="Unsupported image format. Use JPG, PNG, or WEBP.")
    if ext not in allowed_exts:
        ext = ".jpg"

    raw_bytes = await file.read()
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded employee picture is empty.")
    if len(raw_bytes) > 5 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Employee picture exceeds 5 MB limit.")

    filename = f"emp_{company_id}_{employee_id}_{int(time.time())}{ext}"
    _remove_employee_avatar_blob(db, emp)

    upsert_media_blob(
        db,
        media_category="employee_avatar",
        storage_key=filename,
        original_filename=orig_name,
        content_type=file.content_type or "image/jpeg",
        blob_data=raw_bytes,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        user_id=getattr(current_user, "id", None),
    )
    try:
        os.makedirs(os.path.join("uploads", "employee_avatars"), exist_ok=True)
        with open(os.path.join("uploads", "employee_avatars", filename), "wb+") as buf:
            buf.write(raw_bytes)
    except Exception:
        pass

    relative_url = f"/hr/employees/{employee_id}/profile-picture/{filename}"
    emp.profile_pic = relative_url
    try:
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            module="HR & Payroll",
            section="Employees",
            action="Updated",
            entity_type="employees",
            entity_id=emp.id,
            entity_name=emp.name or f"Employee #{emp.id}",
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            after_state={"profile_pic": relative_url},
            target_route="hr.employees",
            target_params={"employee_id": emp.id, "company_id": company_id},
            required_permission="hr.view",
            commit=False,
        )
    except Exception:
        pass
    db.commit()
    db.refresh(emp)
    return {
        "status": "success",
        "employee_id": emp.id,
        "profile_pic": relative_url,
        "message": "Employee profile picture updated successfully",
    }


@router.get("/employees/{employee_id}/profile-picture/{filename}")
def get_employee_profile_picture(
    employee_id: int,
    filename: str,
    download: int = Query(0),
    reg_db: Session = Depends(get_registry_db),
):
    safe_name = os.path.basename(filename)
    if f"_{employee_id}_" not in safe_name:
        raise HTTPException(status_code=404, detail="Employee profile picture not found")

    found = get_media_blob(reg_db, storage_key=safe_name, media_category="employee_avatar")
    if not found:
        # Check separate tenant company database if filename encodes emp_{company_id}_{employee_id}_...
        parts = safe_name.split("_")
        if len(parts) >= 3 and parts[0] == "emp" and parts[1].isdigit():
            try:
                from tenant_db_manager import TenantDatabaseManager
                comp = reg_db.query(models.Company).filter(models.Company.id == int(parts[1])).first()
                if comp and not TenantDatabaseManager.uses_shared_central_db(comp):
                    t_sess = TenantDatabaseManager.get_company_session(comp)
                    try:
                        found = get_media_blob(t_sess, storage_key=safe_name, media_category="employee_avatar")
                    finally:
                        t_sess.close()
            except Exception:
                pass

    headers = {
        "Cache-Control": "public, max-age=3600",
        "Vary": "Origin",
    }
    if found:
        data_bytes, media_type, orig_name = found
        if download:
            dl_name = orig_name or safe_name
            headers["Content-Disposition"] = f'attachment; filename="{dl_name}"'
        return Response(
            content=data_bytes,
            media_type=media_type or "image/jpeg",
            headers=headers,
        )
    disk_path = os.path.join("uploads", "employee_avatars", safe_name)
    if os.path.isfile(disk_path):
        try:
            with open(disk_path, "rb") as fh:
                raw_bytes = fh.read()
            if raw_bytes:
                upsert_media_blob(
                    reg_db,
                    media_category="employee_avatar",
                    storage_key=safe_name,
                    original_filename=safe_name,
                    content_type="image/jpeg",
                    blob_data=raw_bytes,
                )
                reg_db.commit()
        except Exception:
            pass
        from fastapi.responses import FileResponse
        return FileResponse(
            disk_path,
            filename=safe_name if download else None,
            headers=headers,
        )
    raise HTTPException(status_code=404, detail="Employee profile picture not found")


@router.delete("/employees/{employee_id}/profile-picture")
def delete_employee_profile_picture(
    employee_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "edit", fallback="hr.update")),
    db: Session = Depends(get_tenant_db),
):
    _ensure_employee_active_column(db)
    emp = db.query(models.Employee).filter(
        models.Employee.company_id == company_id,
        models.Employee.id == employee_id,
    ).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")
    VerificationLockGuard.check_mutation_allowed(
        db=db, current_user=current_user, entity_type="employees", entity_id=emp.id
    )
    _remove_employee_avatar_blob(db, emp)
    db.commit()
    db.refresh(emp)
    return {
        "status": "success",
        "employee_id": emp.id,
        "profile_pic": None,
        "message": "Employee profile picture removed successfully",
    }

@router.delete("/employees/{employee_id}")
def delete_employee(
    employee_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.employees", "delete", fallback="hr.delete")),
    db: Session = Depends(get_tenant_db),
):
    emp = db.query(models.Employee).filter(
        or_(models.Employee.company_id == company_id, models.Employee.company_id.is_(None)),
        models.Employee.id == employee_id,
    ).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="employees",
        entity_id=employee_id,
        is_delete=True,
    )

    before_state = {
        "name": emp.name,
        "designation": emp.designation,
        "phone": emp.phone,
        "wage_type": emp.wage_type,
        "wage_rate": emp.wage_rate,
    }
    try:
        from services.audit_recycle_service import archive_to_recycle_bin
        archive_to_recycle_bin(
            db,
            entity_type="employees",
            entity_id=employee_id,
            parent_record=emp,
            actor=current_user,
            company_id=emp.company_id or company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            action="EMPLOYEE_DELETED",
            summary=f"Deleted Employee: {emp.name}",
        )
        cleanup_employee_fk_references(db, employee_id)
        emp_to_delete = db.query(models.Employee).filter(models.Employee.id == employee_id).first()
        if not emp_to_delete:
            raise HTTPException(status_code=404, detail="Employee not found")
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="EMPLOYEE_DELETED",
            entity_type="employees",
            entity_id=employee_id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
        )
        db.delete(emp_to_delete)
        db.commit()
        return {"status": "deleted"}
    except HTTPException:
        db.rollback()
        raise
    except SQLAlchemyError as e:
        db.rollback()
        detail_msg = getattr(e, "orig", e)
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Cannot delete employee due to database constraint: {detail_msg}",
        ) from e

# --- Wages ---
@router.get("/wages", response_model=list[schemas.WageRecord])
def get_wages(company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read")), db: Session = Depends(get_tenant_db)):
    return db.query(models.WageRecord).filter(models.WageRecord.company_id == company_id).all()

@router.post("/wages/pay/{wage_id}")
def pay_wage(wage_id: int, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "update")), db: Session = Depends(get_tenant_db)):
    wage = LockManager.acquire_level1_entity(db, models.WageRecord, wage_id)
    if not wage:
        return {"error": "Not found"}

    TenantGuard.validate_record_access(db, current_user, wage)

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="wage_records",
        entity_id=wage_id
    )

    wage.is_paid = True

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="WAGE_PAID",
        entity_type="wage_records",
        entity_id=wage_id,
        company_id=wage.company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={"is_paid": True, "amount": float(wage.amount) if wage.amount else 0.0}
    )

    db.commit()
    return {"status": "paid"}

# --- Attendance ---
def _get_holiday_dates_for_company(
    reg_db: Session,
    company: models.Company,
    current_user: models.User,
    from_date_str: str,
    to_date_str: str,
) -> tuple[list[dict], set[date]]:
    org_id = company.organization_id or getattr(company, "organisation_id", None) or getattr(current_user, "organization_id", None)
    if not org_id:
        return [], set()
    rows = _query_holidays_for_context(reg_db, int(org_id), company.id, from_date=from_date_str, to_date=to_date_str)
    dates_set: set[date] = set()
    for r in rows:
        d = parse_date_only(r.get("holiday_date"))
        if d is not None:
            dates_set.add(d)
    return rows, dates_set


@router.get("/attendance", response_model=list[schemas.Attendance])
def get_attendance(
    date_str: Optional[str] = None,
    employee_type: Optional[str] = Query(None),
    wage_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    limit: Optional[int] = Query(None, ge=1, le=5000),
    offset: int = Query(0, ge=0),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr.attendance", "view")),
    db: Session = Depends(get_tenant_db),
):
    _ensure_employee_active_column(db)
    query = (
        db.query(models.Attendance)
        .options(joinedload(models.Attendance.employee))
        .filter(
            or_(models.Attendance.company_id == company_id, models.Attendance.company_id.is_(None))
        )
    )
    if (
        (employee_type and employee_type.strip().lower() not in ("all", ""))
        or (wage_type and wage_type.strip().lower() not in ("all", ""))
        or (search and search.strip())
    ):
        query = query.join(models.Attendance.employee)
        if employee_type and employee_type.strip().lower() not in ("all", ""):
            norm_et = normalize_employee_type(employee_type)
            if norm_et == "Company Employee":
                query = query.filter(
                    or_(
                        models.Employee.employee_type == "Company Employee",
                        models.Employee.employee_type.is_(None),
                        models.Employee.employee_type == "",
                    )
                )
            else:
                query = query.filter(models.Employee.employee_type == norm_et)
        if wage_type and wage_type.strip().lower() not in ("all", ""):
            query = query.filter(models.Employee.wage_type == normalize_wage_type(wage_type))
        if search and search.strip():
            pat = f"%{search.strip()}%"
            query = query.filter(
                or_(
                    models.Employee.name.ilike(pat),
                    models.Employee.designation.ilike(pat),
                    models.Employee.phone.ilike(pat),
                )
            )
    if date_str:
        clean = date_str.strip()
        try:
            if len(clean) == 7:  # YYYY-MM
                start_dt = datetime.strptime(f"{clean}-01", "%Y-%m-%d")
                if start_dt.month == 12:
                    end_dt = start_dt.replace(year=start_dt.year + 1, month=1, day=1)
                else:
                    end_dt = start_dt.replace(month=start_dt.month + 1, day=1)
                query = query.filter(models.Attendance.date >= start_dt, models.Attendance.date < end_dt)
            else:
                target_date = datetime.strptime(clean[:10], "%Y-%m-%d")
                next_day = target_date + timedelta(days=1)
                query = query.filter(models.Attendance.date >= target_date, models.Attendance.date < next_day)
        except Exception:
            pass
    if offset > 0:
        query = query.offset(offset)
    if limit is not None:
        query = query.limit(limit)
    rows = query.all()
    for row in rows:
        emp = getattr(row, "employee", None)
        if emp is not None and not (getattr(emp, "employee_type", None) or "").strip():
            emp.employee_type = "Company Employee"
    return rows


@router.get("/attendance/daily-summary")
def get_daily_attendance_summary(
    date_str: str = Query(...),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.attendance", "view")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    target_d = parse_date_only(date_str)
    if target_d is None:
        raise HTTPException(status_code=400, detail="Invalid date_str. Expected YYYY-MM-DD.")
    _ensure_default_working_hours(db, company.id)
    settings = load_hr_schedule_settings(db, company.id)
    day_hols, hol_dates = _get_holiday_dates_for_company(reg_db, company, current_user, target_d.isoformat(), target_d.isoformat())
    is_hol = target_d in hol_dates
    holiday_names = ", ".join([h["name"] for h in day_hols if h.get("name")])

    start_dt = datetime.combine(target_d, datetime.min.time())
    end_dt = start_dt + timedelta(days=1)
    emps = db.query(models.Employee).filter(models.Employee.company_id == company.id).order_by(models.Employee.name.asc()).all()
    att_rows = db.query(models.Attendance).filter(
        or_(models.Attendance.company_id == company.id, models.Attendance.company_id.is_(None)),
        models.Attendance.date >= start_dt,
        models.Attendance.date < end_dt,
    ).all()
    att_by_emp = {a.employee_id: a for a in att_rows}
    adj_user_ids = {a.adjusted_by for a in att_rows if getattr(a, "adjusted_by", None)}
    user_names = {}
    if adj_user_ids:
        for u in reg_db.query(models.User).filter(models.User.id.in_(adj_user_ids)).all():
            user_names[u.id] = u.username

    round_cfg_att = get_company_round_off_settings(reg_db, company.id)
    results = []
    for emp in emps:
        att = att_by_emp.get(emp.id)
        default_status = "Holiday / Not Worked" if (is_hol and att is None) else (att.status if att else "Present")
        default_dh = resolve_employee_daily_hours(emp, settings)
        raw_hrs = float(att.hours_worked or 0.0) if att else (0.0 if default_status == "Holiday / Not Worked" else default_dh)
        perm_hrs = float(att.permission_hours or 0.0) if att else 0.0
        adj = 0.0
        comp = calculate_daily_attendance_compensation(
            emp=emp,
            att_date=target_d,
            status=default_status,
            hours_worked=raw_hrs,
            permission_hours=perm_hrs,
            salary_adjustment=adj,
            is_holiday=is_hol,
            settings=settings,
            conversion_round_mode=round_cfg_att["round_off_conversion_rate"],
            monthly_salary_days_basis=get_company_monthly_salary_days_basis(reg_db, company.id),
        )
        results.append({
            "attendance_id": att.id if att else None,
            "employee_id": emp.id,
            "employee_name": emp.name,
            "designation": emp.designation,
            "date": target_d.isoformat(),
            "status": default_status,
            "has_record": att is not None,
            "is_closed": bool(att and ((att.is_closed or 0) == 1 or (att.payroll_id or 0) > 0)),
            "is_holiday": is_hol,
            "holiday_names": holiday_names,
            "permission_reason": att.permission_reason if att else None,
            "adjustment_reason": None,
            "adjusted_by": None,
            "adjusted_by_name": None,
            "adjusted_at": None,
            "notes": att.notes if att else None,
            **comp,
        })
    return results


@router.post("/attendance", response_model=schemas.Attendance)
def create_attendance(
    att: schemas.AttendanceCreate,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.attendance", "mark")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    company_id = company.id
    emp = db.query(models.Employee).filter(
        models.Employee.company_id == company_id,
        models.Employee.id == att.employee_id,
    ).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found in this company")

    _ensure_employee_active_column(db)
    _ensure_default_working_hours(db, company_id)
    settings = load_hr_schedule_settings(db, company_id)
    emp_dh = resolve_employee_daily_hours(emp, settings)

    att_dt = att.date or datetime.utcnow()
    target_d = att_dt.date()
    day_start = datetime.combine(target_d, datetime.min.time())
    day_end = day_start + timedelta(days=1)

    existing = db.query(models.Attendance).filter(
        or_(models.Attendance.company_id == company_id, models.Attendance.company_id.is_(None)),
        models.Attendance.employee_id == emp.id,
        models.Attendance.date >= day_start,
        models.Attendance.date < day_end,
    ).order_by(models.Attendance.id.desc()).first()

    if existing:
        if (existing.is_closed or 0) == 1 or (existing.payroll_id or 0) > 0:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Attendance for {emp.name} on {target_d.isoformat()} is already locked inside a saved payroll batch.",
            )
        VerificationLockGuard.check_mutation_allowed(
            db=db,
            current_user=current_user,
            entity_type="attendances",
            entity_id=existing.id,
        )

    norm_status = (att.status or "Present").strip()
    norm_lower = norm_status.lower()
    raw_perm_hrs = float(att.permission_hours or 0.0)
    raw_adj = 0.0
    raw_adj_reason = None
    raw_perm_reason = (att.permission_reason or "").strip() or None

    if raw_perm_hrs < 0:
        raise HTTPException(status_code=400, detail="Permission hours cannot be negative.")

    is_unworked = norm_lower in ("absent", "holiday / not worked", "holiday")

    if is_unworked:
        hours_worked = 0.0
        raw_perm_hrs = 0.0
        raw_perm_reason = None
    elif norm_lower == "half day":
        hours_worked = float(att.hours_worked or 0.0) if float(att.hours_worked or 0.0) > 0 else round(emp_dh * 0.5, 2)
    else:
        hours_worked = float(att.hours_worked or 0.0) if float(att.hours_worked or 0.0) > 0 else emp_dh

    # Granular permission checks for Permission Hours (skip blocking when clearing permission due to Absent/Holiday)
    old_perm_hrs = float(existing.permission_hours or 0.0) if existing else 0.0
    old_perm_reason = (existing.permission_reason or "").strip() or None if existing else None
    perm_changed = bool(
        existing
        and not is_unworked
        and (
            abs(raw_perm_hrs - old_perm_hrs) > 0.001
            or (raw_perm_reason is not None and raw_perm_reason != old_perm_reason)
        )
    )
    if (not existing and not is_unworked and (raw_perm_hrs > 0 or raw_perm_reason)) or perm_changed:
        if not RBACService.has_permission(reg_db, current_user, company_id, "hr.attendance", "permission_entry"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: Requires 'hr.attendance.permission_entry' permission to enter or edit Permission Hours.",
            )

    eligible_hours = get_eligible_working_hours(norm_status, hours_worked, emp_dh)
    if raw_perm_hrs > eligible_hours:
        can_override_excess = bool(att.allow_excess_permission) and (
            RBACService.has_permission(reg_db, current_user, company_id, "hr.attendance", "adjust_salary")
            or RBACService.is_system_admin_user(reg_db, current_user)
        )
        if not can_override_excess:
            raise HTTPException(
                status_code=400,
                detail=f"Permission hours ({raw_perm_hrs}) cannot exceed eligible working hours ({eligible_hours}).",
            )

    _, hol_dates = _get_holiday_dates_for_company(reg_db, company, current_user, target_d.isoformat(), target_d.isoformat())
    is_hol = target_d in hol_dates
    round_cfg_rec = get_company_round_off_settings(reg_db, company_id)
    comp = calculate_daily_attendance_compensation(
        emp=emp,
        att_date=target_d,
        status=norm_status,
        hours_worked=hours_worked,
        permission_hours=raw_perm_hrs,
        salary_adjustment=raw_adj,
        is_holiday=is_hol,
        settings=settings,
        conversion_round_mode=round_cfg_rec["round_off_conversion_rate"],
        monthly_salary_days_basis=get_company_monthly_salary_days_basis(reg_db, company_id),
    )

    if existing:
        before_state = {
            "status": existing.status,
            "hours_worked": existing.hours_worked,
            "permission_hours": existing.permission_hours,
        }
        existing.company_id = company_id
        existing.status = norm_status
        existing.hours_worked = hours_worked
        existing.notes = att.notes
        existing.permission_hours = raw_perm_hrs
        existing.permission_reason = raw_perm_reason
        existing.salary_adjustment = 0.0
        existing.adjustment_reason = None
        existing.calculated_daily_salary = comp["calculated_daily_salary"]
        existing.holiday_additional_pay = comp["holiday_additional_pay"]
        db_att = existing
    else:
        before_state = None
        db_att = models.Attendance(
            company_id=company_id,
            employee_id=emp.id,
            date=att_dt,
            status=norm_status,
            hours_worked=hours_worked,
            notes=att.notes,
            permission_hours=raw_perm_hrs,
            permission_reason=raw_perm_reason,
            salary_adjustment=0.0,
            adjustment_reason=None,
            adjusted_by=None,
            adjusted_at=None,
            calculated_daily_salary=comp["calculated_daily_salary"],
            holiday_additional_pay=comp["holiday_additional_pay"],
        )
        db.add(db_att)
    db.flush()

    # Maintain single open attendance wage record for Hourly/Daily workers on this day
    wt_norm = normalize_wage_type(emp.wage_type)
    if wt_norm in ("Hourly", "Daily"):
        date_fmt = target_d.strftime("%Y-%m-%d")
        existing_wr = db.query(models.WageRecord).filter(
            or_(models.WageRecord.company_id == company_id, models.WageRecord.company_id.is_(None)),
            models.WageRecord.employee_id == emp.id,
            (models.WageRecord.is_paid == False) | (models.WageRecord.is_paid.is_(None)),
            (models.WageRecord.payroll_id.is_(None)) | (models.WageRecord.payroll_id == 0),
            or_(
                models.WageRecord.description.like("Hourly Wage:%"),
                models.WageRecord.description.like("Daily Wage%"),
            ),
            models.WageRecord.date >= day_start,
            models.WageRecord.date < day_end,
        ).first()
        wage_amt = round(max(0.0, float(comp["final_payable_salary"])), 2)
        if wage_amt > 0:
            desc = (
                f"Hourly Wage: {hours_worked:.1f} hrs @ ₹{emp.wage_rate}/hr ({date_fmt})"
                if wt_norm == "Hourly"
                else f"Daily Wage ({norm_status}) @ ₹{emp.wage_rate} ({date_fmt})"
            )
            if existing_wr:
                existing_wr.amount = wage_amt
                existing_wr.description = desc
            else:
                db.add(models.WageRecord(
                    company_id=company_id,
                    employee_id=emp.id,
                    date=att_dt,
                    description=desc,
                    amount=wage_amt,
                    is_paid=False,
                ))
        elif existing_wr:
            db.delete(existing_wr)

    if raw_perm_hrs > 0:
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="ATTENDANCE_PERMISSION_RECORDED",
            entity_type="attendances",
            entity_id=db_att.id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
            after_state={
                "status": db_att.status,
                "hours_worked": db_att.hours_worked,
                "permission_hours": db_att.permission_hours,
                "permission_deduction": comp["permission_deduction"],
                "calculated_daily_salary": comp["calculated_daily_salary"],
                "final_payable_salary": comp["final_payable_salary"],
            },
        )

    else:
        try:
            from services.inapp_notification_service import InAppNotificationService
            from routers.dashboard_router import invalidate_dashboard_cache
            InAppNotificationService.emit_record_activity(
                db,
                actor=current_user,
                module="HR & Payroll",
                section="Attendance",
                action="Updated" if before_state is not None else "Created",
                entity_type="attendances",
                entity_id=db_att.id,
                entity_name=f"{emp.name} ({target_d.isoformat()})",
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                before_state=before_state,
                after_state={"status": db_att.status, "hours_worked": db_att.hours_worked},
                target_route="hr.attendance",
                target_params={"employee_id": emp.id, "date": target_d.isoformat(), "company_id": company_id},
                required_permission="hr.attendance.view",
                commit=False,
            )
            invalidate_dashboard_cache(company_id)
        except Exception:
            pass

    db.commit()
    db.refresh(db_att)
    return db_att

# --- Payroll Processing Logic ---

def _compute_standard_hourly_rate(
    wage_type: str,
    wage_rate: float,
    std_hours: float,
    std_days: float,
    std_week_days: float,
) -> float:
    """Derives regular hourly pay rate for Hourly, Daily, Weekly, and Monthly wage types."""
    wt = (wage_type or "").strip()
    if wt == "Hourly":
        return wage_rate
    if wt == "Daily":
        return (wage_rate / std_hours) if std_hours > 0 else 0.0
    if wt == "Weekly":
        return ((wage_rate / std_week_days) / std_hours) if (std_week_days > 0 and std_hours > 0) else 0.0
    if wt == "Monthly":
        return ((wage_rate / std_days) / std_hours) if (std_days > 0 and std_hours > 0) else 0.0
    return 0.0


def _ensure_payroll_payment_columns(db: Session):
    """Non-destructively ensures payment_account_id, payment_account, and remarks exist on HR/ledger tables."""
    if is_guard_done(db, "payroll_payment_columns"):
        return
    try:
        insp = inspect(db.bind)
        tables = set(insp.get_table_names())
        if "payrolls" not in tables:
            return
        cols = get_columns_cached(db, "payrolls")
        changed = False
        if "payment_account_id" not in cols:
            db.execute(text("ALTER TABLE payrolls ADD COLUMN payment_account_id INTEGER"))
            db.commit()
            changed = True
        if "payment_account" not in cols:
            db.execute(text("ALTER TABLE payrolls ADD COLUMN payment_account VARCHAR(255)"))
            db.commit()
            changed = True
        if "payment_date" not in cols:
            db.execute(text("ALTER TABLE payrolls ADD COLUMN payment_date VARCHAR(255)"))
            db.commit()
            changed = True
        for tbl_name in ("payrolls", "wage_records", "transactions", "job_types", "job_work_entries"):
            if tbl_name in tables:
                tcols = get_columns_cached(db, tbl_name)
                if "remarks" not in tcols:
                    db.execute(text(f"ALTER TABLE {tbl_name} ADD COLUMN remarks TEXT"))
                    db.commit()
                    changed = True
        if changed:
            invalidate_schema_cache(db.bind)
        mark_guard_done(db, "payroll_payment_columns")
    except Exception:
        db.rollback()


def _recalculate_account_balance(db: Session, company_id: int, account_name: str, account_id: Optional[int] = None):
    from services.ledger_cascade_service import recalculate_account_balance
    recalculate_account_balance(db, company_id, account_name, account_id)


def _build_company_payroll_previews(
    db: Session,
    reg_db: Session,
    company: models.Company,
    current_user: models.User,
    req: schemas.PayrollCreate,
):
    from_date_str = (req.from_date or "").strip()[:10]
    to_date_str = (req.to_date or "").strip()[:10]
    d_from = parse_date_only(from_date_str)
    d_to = parse_date_only(to_date_str)
    if d_from is None or d_to is None:
        raise HTTPException(status_code=400, detail="Valid from_date and to_date (YYYY-MM-DD) are required.")
    if d_to < d_from:
        raise HTTPException(status_code=400, detail="to_date cannot be earlier than from_date.")

    company_id = company.id
    _ensure_payroll_payment_columns(db)
    _ensure_employee_active_column(db)
    _ensure_default_working_hours(db, company_id)
    settings = load_hr_schedule_settings(db, company_id)

    if req.employee_ids is not None:
        req_ids = [int(eid) for eid in dict.fromkeys(req.employee_ids)]
        if len(req_ids) == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Please select at least one employee to generate payroll.",
            )
        employees = (
            db.query(models.Employee)
            .filter(
                models.Employee.company_id == company_id,
                models.Employee.id.in_(req_ids),
            )
            .order_by(models.Employee.name.asc())
            .all()
        )
        found_ids = {int(e.id) for e in employees}
        missing_ids = [eid for eid in req_ids if eid not in found_ids]
        if missing_ids:
            cross_tenant = (
                db.query(models.Employee.id)
                .filter(models.Employee.id.in_(missing_ids))
                .all()
            )
            if cross_tenant:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Access Denied: Selected employee ID(s) do not belong to your company/organisation.",
                )
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Selected employee ID(s) not found in this company: {missing_ids}",
            )
    else:
        _ensure_employee_active_column(db)
        employees = (
            db.query(models.Employee)
            .filter(
                models.Employee.company_id == company_id,
                or_(models.Employee.is_active == True, models.Employee.is_active.is_(None)),
            )
            .order_by(models.Employee.name.asc())
            .all()
        )
        if req.wage_types:
            allowed_wt = {normalize_wage_type(w).lower() for w in req.wage_types}
            employees = [e for e in employees if normalize_wage_type(e.wage_type).lower() in allowed_wt]

    _, holiday_dates = _get_holiday_dates_for_company(reg_db, company, current_user, from_date_str, to_date_str)

    dt_start = datetime.combine(d_from, datetime.min.time())
    dt_end = datetime.combine(d_to, datetime.max.time())

    # Check overlapping saved payrolls + prefetch Attendance, WageRecords, Payrolls in bulk (eliminates N+1 queries)
    emp_ids = [e.id for e in employees if e.id is not None]
    existing_payrolls = db.query(models.Payroll).filter(
        models.Payroll.company_id == company_id,
        models.Payroll.from_date <= to_date_str,
        models.Payroll.to_date >= from_date_str,
    ).all()
    overlapping_by_emp: dict[int, list[models.Payroll]] = {}
    for ep in existing_payrolls:
        overlapping_by_emp.setdefault(ep.employee_id, []).append(ep)

    att_by_emp: dict[int, list[models.Attendance]] = {}
    wages_by_emp: dict[int, list[models.WageRecord]] = {}
    all_emp_payrolls_map: dict[int, list[models.Payroll]] = {}
    if emp_ids:
        for att in (
            db.query(models.Attendance)
            .filter(
                models.Attendance.company_id == company_id,
                models.Attendance.employee_id.in_(emp_ids),
                models.Attendance.date >= dt_start,
                models.Attendance.date <= dt_end,
            )
            .all()
        ):
            att_by_emp.setdefault(att.employee_id, []).append(att)

        for wr in (
            db.query(models.WageRecord)
            .filter(
                models.WageRecord.company_id == company_id,
                models.WageRecord.employee_id.in_(emp_ids),
                (models.WageRecord.payroll_id.is_(None)) | (models.WageRecord.payroll_id == 0),
                models.WageRecord.date >= dt_start,
                models.WageRecord.date <= dt_end,
            )
            .all()
        ):
            wages_by_emp.setdefault(wr.employee_id, []).append(wr)

        for pr in (
            db.query(models.Payroll)
            .filter(
                models.Payroll.company_id == company_id,
                models.Payroll.employee_id.in_(emp_ids),
            )
            .order_by(models.Payroll.from_date.asc(), models.Payroll.id.asc())
            .all()
        ):
            all_emp_payrolls_map.setdefault(pr.employee_id, []).append(pr)

    round_cfg = get_company_round_off_settings(reg_db, company_id)

    previews = []
    for emp in employees:
        attendances = att_by_emp.get(emp.id, [])

        open_wage_rows = wages_by_emp.get(emp.id, [])
        job_work_rows = [
            w for w in open_wage_rows
            if not w.is_paid and (w.description or "").startswith("Job Work:")
        ]
        advance_rows = [w for w in open_wage_rows if (w.description or "") == "Advance"]
        deduction_rows = [w for w in open_wage_rows if (w.description or "") == "Advance Deduction"]
        payment_rows = [w for w in open_wage_rows if (w.description or "") == "Payment"]

        emp_all_payrolls = all_emp_payrolls_map.get(emp.id, [])
        prev_candidates = [
            p for p in emp_all_payrolls
            if (p.to_date or "") < from_date_str
            and (p.status or "") in ("Unpaid", "Partial", "Overpaid", "Carried Forward")
        ]

        # Guard: exclude any payroll ID already referenced by an existing live payroll's carried_from_payrolls / carried_to_payroll_id
        already_carried_ids: set[int] = set()
        live_emp_payroll_ids: set[int] = set()
        for other_p in emp_all_payrolls:
            other_pid = other_p.id
            raw_other_bd = other_p.calculation_breakdown
            if other_pid is not None:
                live_emp_payroll_ids.add(int(other_pid))
            if not raw_other_bd:
                continue
            try:
                dec_other = json.loads(raw_other_bd) if isinstance(raw_other_bd, str) else raw_other_bd
                if isinstance(dec_other, dict):
                    for cf in (dec_other.get("carried_from_payrolls") or []):
                        if isinstance(cf, dict) and cf.get("id") is not None:
                            already_carried_ids.add(int(cf["id"]))
            except Exception:
                pass

        carried_source_payrolls = []
        for op in prev_candidates:
            if op.id in already_carried_ids:
                continue
            op_status = (op.status or "Unpaid").strip()
            if op_status == "Carried Forward":
                op_bd = {}
                if op.calculation_breakdown:
                    try:
                        dec_op = json.loads(op.calculation_breakdown) if isinstance(op.calculation_breakdown, str) else op.calculation_breakdown
                        if isinstance(dec_op, dict):
                            op_bd = dec_op
                    except Exception:
                        op_bd = {}
                carried_to_id = op_bd.get("carried_to_payroll_id")
                try:
                    if carried_to_id is not None and int(carried_to_id) in live_emp_payroll_ids:
                        continue
                except (TypeError, ValueError):
                    pass
                # Orphaned Carried Forward row (target payroll no longer exists): recover its uncollected balance
                if op_bd.get("carried_original_balance") is not None:
                    op_bal = round(float(op_bd.get("carried_original_balance") or 0.0), 2)
                else:
                    op_bal = round(float(op.net_salary or 0.0) - float(op.paid_amount or 0.0), 2)
                orig_st = (op_bd.get("carried_original_status") or "").strip()
                if not orig_st or orig_st == "Carried Forward":
                    orig_st = "Overpaid" if op_bal < -0.01 else ("Partial" if float(op.paid_amount or 0.0) > 0 else "Unpaid")
            else:
                op_bal = round(float(op.balance if op.balance is not None else (float(op.net_salary or 0.0) - float(op.paid_amount or 0.0))), 2)
                orig_st = op_status
            if abs(op_bal) > 0.01:
                carried_source_payrolls.append({
                    "id": op.id,
                    "from_date": op.from_date,
                    "to_date": op.to_date,
                    "balance": op_bal,
                    "status": orig_st,
                })

        prev_unpaid = round(sum(float(item["balance"]) for item in carried_source_payrolls), 2)

        rejected_att_ids = _get_rejected_attendance_ids(db, [a.id for a in attendances if a.id is not None])
        calc = calculate_employee_period_payroll(
            emp=emp,
            from_date=d_from,
            to_date=d_to,
            attendance_rows=attendances,
            holiday_dates=holiday_dates,
            job_work_rows=job_work_rows,
            advance_rows=advance_rows,
            settings=settings,
            previous_unpaid_balance=prev_unpaid,
            advance_deduction_rows=deduction_rows,
            payment_rows=payment_rows,
            rejected_attendance_ids=rejected_att_ids,
            round_settings=round_cfg,
            monthly_salary_days_basis=get_company_monthly_salary_days_basis(reg_db, company_id),
        )
        if carried_source_payrolls and isinstance(calc.get("breakdown_obj"), dict):
            calc["breakdown_obj"]["carried_from_payrolls"] = carried_source_payrolls
            calc["calculation_breakdown"] = json.dumps(calc["breakdown_obj"])
        calc["carried_from_payrolls"] = carried_source_payrolls
        calc["link_wage_record_ids"] = [
            w.id for w in (job_work_rows + advance_rows + deduction_rows + payment_rows) if w.id is not None
        ]
        calc["employee_type"] = normalize_employee_type(getattr(emp, "employee_type", None))
        calc["has_previous_arrears"] = len(carried_source_payrolls) > 0
        overlaps = overlapping_by_emp.get(emp.id, [])
        calc["has_overlapping_payroll"] = len(overlaps) > 0
        calc["overlapping_periods"] = [f"{p.from_date} to {p.to_date}" for p in overlaps]
        calc["already_closed_attendance_count"] = sum(
            1 for a in attendances if (a.is_closed or 0) == 1 or (a.payroll_id or 0) > 0
        )
        previews.append(calc)

    return previews, settings, from_date_str, to_date_str


@router.post("/payroll/preview")
def preview_payroll(
    req: schemas.PayrollCreate,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    can_view = RBACService.has_permission(reg_db, current_user, company.id, "hr.payroll", "view")
    can_calc = RBACService.has_permission(reg_db, current_user, company.id, "hr.payroll", "calculate")
    if not (can_view or can_calc):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access Denied: Requires 'hr.payroll.view' or 'hr.payroll.calculate' permission.",
        )

    previews, settings, from_date_str, to_date_str = _build_company_payroll_previews(
        db, reg_db, company, current_user, req
    )
    if req.employee_ids is not None:
        active_items = list(previews)
    else:
        active_items = [
            p for p in previews
            if not (
                p["gross_salary"] <= 0
                and p["wage_rate"] <= 0
                and p["net_salary"] == 0
                and abs(float(p.get("previous_balance", 0.0) or 0.0)) <= 0.01
            )
        ]

    missing_attendance = [
        {
            "employee_id": p["employee_id"],
            "employee_name": p["employee_name"],
            "dates": p.get("missing_attendance_dates", []),
        }
        for p in active_items
        if p.get("missing_attendance_dates")
    ]
    return {
        "from_date": from_date_str,
        "to_date": to_date_str,
        "schedule_settings": {
            "std_hours_per_day": settings.std_hours_per_day,
            "working_days_per_week": settings.working_days_per_week,
            "weekly_off_days_str": settings.weekly_off_days_str,
            "paid_holiday_policy": settings.paid_holiday_policy,
        },
        "total_employees": len(active_items),
        "total_attendance_salary": round(sum(p["attendance_salary"] for p in active_items), 2),
        "total_gross_salary": round(sum(p["gross_salary"] for p in active_items), 2),
        "total_permission_deduction": round(sum(p["permission_deduction"] for p in active_items), 2),
        "total_salary_adjustments": round(sum(p["daily_salary_adjustments"] for p in active_items), 2),
        "total_net_salary": round(sum(p["net_salary"] for p in active_items), 2),
        "has_missing_attendance": len(missing_attendance) > 0,
        "missing_attendance": missing_attendance,
        "employees": active_items,
    }


@router.post("/payroll/calculate", response_model=list[schemas.Payroll])
def calculate_payroll(
    req: schemas.PayrollCreate,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.payroll", "calculate")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    previews, settings, from_date, to_date = _build_company_payroll_previews(
        db, reg_db, company, current_user, req
    )
    company_id = company.id
    create_date = datetime.utcnow().strftime("%Y-%m-%d")
    created_payrolls = []

    if req.employee_ids is not None:
        active_previews = list(previews)
    else:
        active_previews = [
            p for p in previews
            if not (
                p["gross_salary"] <= 0
                and p["wage_rate"] <= 0
                and p["net_salary"] == 0
                and abs(float(p.get("previous_balance", 0.0) or 0.0)) <= 0.01
            )
        ]

    if not req.allow_duplicate_period:
        dup_names = [
            f"{p['employee_name']} ({', '.join(p['overlapping_periods'])})"
            for p in active_previews
            if p.get("has_overlapping_payroll")
        ]
        if dup_names:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Duplicate payroll prevented: overlapping payroll already exists for {', '.join(dup_names[:5])}.",
            )

    for p in active_previews:
        emp_id = p["employee_id"]
        payroll = models.Payroll(
            company_id=company_id,
            employee_id=emp_id,
            from_date=from_date,
            to_date=to_date,
            create_date=create_date,
            wage_type=p["wage_type"],
            wage_rate=p["wage_rate"],
            payable_hours=p["payable_hours"],
            payable_days=p["payable_days"],
            base_wage=p["base_wage"],
            attendance_salary=p["attendance_salary"],
            jobwork_salary=p["jobwork_salary"],
            gross_salary=p["gross_salary"],
            allowances=p["allowances"],
            deductions=p["deductions"],
            advance_received=p["advance_received"],
            advance_deduction=p["advance_deduction"],
            net_salary=p["net_salary"],
            paid_amount=p["paid_amount"],
            balance=p["balance"],
            status=(
                "Paid"
                if abs(float(p["balance"] or 0.0)) <= 0.01
                else ("Overpaid" if p["balance"] < -0.01 else ("Partial" if p["paid_amount"] > 0 else "Unpaid"))
            ),
            permission_hours=p["permission_hours"],
            hourly_based_salary=p["effective_conversion_rate"],
            permission_deduction=p["permission_deduction"],
            daily_working_hours=p["daily_working_hours"],
            effective_conversion_rate=p["effective_conversion_rate"],
            eligible_working_days=p["eligible_working_days"],
            actual_working_hours=p["actual_working_hours"],
            holiday_worked_days=p["holiday_worked_days"],
            holiday_worked_hours=p["holiday_worked_hours"],
            holiday_additional_pay=p["holiday_additional_pay"],
            daily_salary_adjustments=p["daily_salary_adjustments"],
            calculation_breakdown=p["calculation_breakdown"],
            remarks=(getattr(req, "remarks", None) or "").strip() or None,
        )
        db.add(payroll)
        db.flush()

        # Carry forward old unpaid/overpaid/orphaned payrolls cleanly once, preserving original metadata for reversible deletion
        carried_items = p.get("carried_from_payrolls") or []
        carried_items_by_id = {
            int(item["id"]): item
            for item in carried_items
            if isinstance(item, dict) and item.get("id") is not None
        }
        carried_ids = list(carried_items_by_id.keys())
        if p.get("has_previous_arrears") and carried_ids:
            src_payrolls = db.query(models.Payroll).filter(
                models.Payroll.company_id == company_id,
                models.Payroll.employee_id == emp_id,
                models.Payroll.id != payroll.id,
                models.Payroll.id.in_(carried_ids),
                models.Payroll.status != "Paid",
            ).all()
            for sp in src_payrolls:
                meta_item = carried_items_by_id.get(sp.id, {})
                try:
                    sp_bd = json.loads(sp.calculation_breakdown) if isinstance(sp.calculation_breakdown, str) else (sp.calculation_breakdown or {})
                    if not isinstance(sp_bd, dict):
                        sp_bd = {}
                except Exception:
                    sp_bd = {}
                if (sp.status or "").strip() == "Carried Forward":
                    orig_bal = round(float(meta_item.get("balance") or sp_bd.get("carried_original_balance") or (float(sp.net_salary or 0.0) - float(sp.paid_amount or 0.0))), 2)
                    orig_status = (meta_item.get("status") or sp_bd.get("carried_original_status") or "").strip()
                    if not orig_status or orig_status == "Carried Forward":
                        orig_status = "Overpaid" if orig_bal < -0.01 else ("Partial" if float(sp.paid_amount or 0.0) > 0 else "Unpaid")
                else:
                    orig_bal = round(float(sp.balance or 0.0), 2)
                    orig_status = sp.status or ("Overpaid" if orig_bal < -0.01 else ("Partial" if float(sp.paid_amount or 0.0) > 0 else "Unpaid"))
                sp_bd["carried_original_balance"] = orig_bal
                sp_bd["carried_original_status"] = orig_status
                sp_bd["carried_to_payroll_id"] = payroll.id
                sp.calculation_breakdown = json.dumps(sp_bd)
                sp.balance = 0.0
                sp.status = "Carried Forward"

        link_ids = p.get("link_wage_record_ids") or []
        if link_ids:
            db.query(models.WageRecord).filter(
                models.WageRecord.company_id == company_id,
                models.WageRecord.id.in_(link_ids),
            ).update({"payroll_id": payroll.id}, synchronize_session=False)

        # Mark open attendance rows in this range as closed and linked to this payroll to prevent duplicate counting
        att_ids = p.get("open_attendance_ids") or []
        if att_ids:
            db.query(models.Attendance).filter(
                models.Attendance.company_id == company_id,
                models.Attendance.id.in_(att_ids),
            ).update(
                {"is_closed": 1, "payroll_id": payroll.id},
                synchronize_session=False,
            )

        wage_type = p["wage_type"]
        wage_rate = p["wage_rate"]
        base_wage = p["base_wage"]
        if wage_type == "Hourly":
            desc = f"Hourly Wage: {p['payable_hours']:.1f} hrs @ ₹{wage_rate:.0f}/hr ({from_date} to {to_date})"
        elif wage_type == "Daily":
            desc = f"Daily Wage: {p['payable_days']:.1f} days @ ₹{wage_rate:.0f}/day ({from_date} to {to_date})"
        elif wage_type == "Weekly":
            desc = f"Weekly Wage: {p['eligible_working_days']:.1f} days @ ₹{wage_rate:.0f}/week ({from_date} to {to_date})"
        elif wage_type == "Monthly":
            desc = f"Monthly Wage: {p['eligible_working_days']:.1f} days @ ₹{wage_rate:.0f}/month ({from_date} to {to_date})"
        else:
            desc = f"Wage ({wage_type}): ₹{base_wage:.0f} ({from_date} to {to_date})"

        wage_rec = models.WageRecord(
            company_id=company_id,
            employee_id=emp_id,
            date=datetime.utcnow(),
            description=desc,
            amount=base_wage,
            is_paid=False,
            payroll_id=payroll.id,
        )
        db.add(wage_rec)

        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="PAYROLL_CALCULATED",
            entity_type="payrolls",
            entity_id=payroll.id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            after_state={
                "employee_id": emp_id,
                "from_date": from_date,
                "to_date": to_date,
                "base_wage": base_wage,
                "permission_deduction": p["permission_deduction"],
                "daily_salary_adjustments": p["daily_salary_adjustments"],
                "net_salary": p["net_salary"],
            },
        )
        created_payrolls.append(payroll)

    db.commit()
    for p in created_payrolls:
        db.refresh(p)
    return created_payrolls


def _delete_payroll_rows(
    db: Session,
    company_id: int,
    payrolls: list,
    current_user: models.User,
) -> list[int]:
    """Safely verifies lock status, archives snapshots to Recycle Bin, reopens attendance, unlinks source wage records, removes ledger links, and deletes payroll rows."""
    from services.audit_recycle_service import archive_to_recycle_bin
    from services.ledger_cascade_service import delete_hr_payroll_and_sync_ledger

    for p in (payrolls or []):
        if getattr(p, "id", None) is None:
            continue
        child_wages = (
            db.query(models.WageRecord)
            .filter(models.WageRecord.company_id == company_id, models.WageRecord.payroll_id == p.id)
            .all()
        )
        emp = db.query(models.Employee).filter(models.Employee.id == getattr(p, "employee_id", None)).first()
        emp_lbl = emp.name if emp else f"Emp #{getattr(p, 'employee_id', '')}"
        archive_to_recycle_bin(
            db,
            entity_type="payrolls",
            entity_id=p.id,
            parent_record=p,
            children={"wage_records": child_wages},
            actor=current_user,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            action="PAYROLL_DELETED",
            summary=f"Deleted Payroll #{p.id} for {emp_lbl} ({getattr(p, 'from_date', '')} to {getattr(p, 'to_date', '')})",
        )
    return delete_hr_payroll_and_sync_ledger(db, company_id, payrolls, current_user)


@router.delete("/payroll-batch")
def delete_payroll_batch(
    from_date: str = Query(...),
    to_date: str = Query(...),
    create_date: str = Query(""),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.payroll", "delete", fallback="hr.payroll.calculate")),
    db: Session = Depends(get_tenant_db),
):
    q = db.query(models.Payroll).filter(
        or_(models.Payroll.company_id == company.id, models.Payroll.company_id.is_(None)),
        models.Payroll.from_date == from_date.strip()[:10],
        models.Payroll.to_date == to_date.strip()[:10],
    )
    clean_create = (create_date or "").strip()
    if clean_create:
        q = q.filter(models.Payroll.create_date == clean_create)
    else:
        q = q.filter(or_(models.Payroll.create_date == None, models.Payroll.create_date == ""))

    payrolls = q.all()
    if not payrolls:
        raise HTTPException(status_code=404, detail="Payroll batch not found")

    deleted_ids = _delete_payroll_rows(db, company.id, payrolls, current_user)
    return {"status": "deleted", "deleted_count": len(deleted_ids), "deleted_ids": deleted_ids}


@router.delete("/payroll-clear")
def clear_company_payrolls(
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.payroll", "delete", fallback="hr.payroll.calculate")),
    db: Session = Depends(get_tenant_db),
):
    payrolls = db.query(models.Payroll).filter(
        or_(models.Payroll.company_id == company.id, models.Payroll.company_id.is_(None)),
    ).all()
    if not payrolls:
        return {"status": "cleared", "deleted_count": 0, "deleted_ids": []}

    deleted_ids = _delete_payroll_rows(db, company.id, payrolls, current_user)
    return {"status": "cleared", "deleted_count": len(deleted_ids), "deleted_ids": deleted_ids}


@router.delete("/payroll/{payroll_id}")
def delete_payroll(
    payroll_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.payroll", "delete", fallback="hr.payroll.calculate")),
    db: Session = Depends(get_tenant_db),
):
    p = db.query(models.Payroll).filter(
        or_(models.Payroll.company_id == company.id, models.Payroll.company_id.is_(None)),
        models.Payroll.id == payroll_id,
    ).first()
    if not p:
        raise HTTPException(status_code=404, detail="Payroll not found")
    _delete_payroll_rows(db, company.id, [p], current_user)
    return {"status": "deleted", "id": payroll_id}

@router.get("/payroll", response_model=list[schemas.Payroll])
def get_payrolls(
    employee_type: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr", "read")),
    db: Session = Depends(get_tenant_db),
):
    _ensure_employee_active_column(db)
    _ensure_payroll_payment_columns(db)
    q = (
        db.query(models.Payroll)
        .options(joinedload(models.Payroll.employee))
        .filter(models.Payroll.company_id == company_id)
    )
    if employee_type and employee_type.strip().lower() not in ("all", ""):
        norm_et = normalize_employee_type(employee_type)
        q = q.join(models.Payroll.employee)
        if norm_et == "Company Employee":
            q = q.filter(
                or_(
                    models.Employee.employee_type == "Company Employee",
                    models.Employee.employee_type.is_(None),
                    models.Employee.employee_type == "",
                )
            )
        else:
            q = q.filter(models.Employee.employee_type == norm_et)
    rows = q.order_by(models.Payroll.create_date.desc(), models.Payroll.id.desc()).all()
    for r in rows:
        emp = getattr(r, "employee", None)
        if emp is not None and not (getattr(emp, "employee_type", None) or "").strip():
            emp.employee_type = "Company Employee"
    return rows

@router.get("/payroll/{payroll_id}", response_model=schemas.Payroll)
def get_payroll(payroll_id: int, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read")), db: Session = Depends(get_tenant_db)):
    _ensure_payroll_payment_columns(db)
    p = db.query(models.Payroll).filter(models.Payroll.company_id == company_id, models.Payroll.id == payroll_id).first()
    if not p:
        raise HTTPException(status_code=404, detail="Payroll not found")
    return p


@router.get("/payroll/{payroll_id}/deduction-breakdown")
def get_payroll_deduction_breakdown(
    payroll_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("hr", "read")),
    db: Session = Depends(get_tenant_db),
):
    """Returns detailed permission deduction entries and advance/recovery entries for a payroll."""
    _ensure_payroll_payment_columns(db)
    p = db.query(models.Payroll).filter(
        models.Payroll.company_id == company_id,
        models.Payroll.id == payroll_id,
    ).first()
    if not p:
        raise HTTPException(status_code=404, detail="Payroll not found")

    from_str = str(getattr(p, "from_date", "") or "")[:10]
    to_str = str(getattr(p, "to_date", "") or "")[:10]

    # 1. Merge stored breakdown daily_entries with live Attendance reasons/records for the period
    bd_daily: dict[str, dict] = {}
    raw_bd = getattr(p, "calculation_breakdown", None)
    if raw_bd:
        try:
            bd_obj = json.loads(raw_bd) if isinstance(raw_bd, str) else raw_bd
            if isinstance(bd_obj, dict):
                for entry in bd_obj.get("daily_entries") or []:
                    if not isinstance(entry, dict):
                        continue
                    d_iso = str(entry.get("date") or "")[:10]
                    if d_iso:
                        bd_daily[d_iso] = entry
        except Exception:
            pass

    att_q = db.query(models.Attendance).filter(
        models.Attendance.employee_id == p.employee_id,
        (models.Attendance.company_id == company_id) | (models.Attendance.company_id.is_(None)),
    )
    if from_str:
        att_q = att_q.filter(models.Attendance.date >= f"{from_str} 00:00:00")
    if to_str:
        att_q = att_q.filter(models.Attendance.date <= f"{to_str} 23:59:59")
    atts = att_q.order_by(models.Attendance.date.asc(), models.Attendance.id.asc()).all()

    att_by_date: dict[str, list[models.Attendance]] = {}
    for a in atts:
        d_raw = a.date.strftime("%Y-%m-%d") if hasattr(a.date, "strftime") else str(a.date or "")[:10]
        if d_raw:
            att_by_date.setdefault(d_raw, []).append(a)

    permission_entries: list[dict] = []
    all_dates = sorted(set(bd_daily.keys()) | set(att_by_date.keys()))
    conv_rate = float(getattr(p, "effective_conversion_rate", 0.0) or getattr(p, "hourly_based_salary", 0.0) or 0.0)
    for d_iso in all_dates:
        bd_row = bd_daily.get(d_iso, {})
        att_rows = att_by_date.get(d_iso, [])
        perm_hrs = float(bd_row.get("permission_hours") or 0.0)
        if perm_hrs <= 0 and att_rows:
            perm_hrs = sum(max(0.0, float(getattr(r, "permission_hours", 0.0) or 0.0)) for r in att_rows)
        perm_ded = float(bd_row.get("permission_deduction") or 0.0)
        if perm_ded <= 0 and perm_hrs > 0 and conv_rate > 0:
            perm_ded = round(perm_hrs * conv_rate, 2)
        reason_parts = []
        bd_reason = str(bd_row.get("permission_reason") or "").strip()
        if bd_reason:
            reason_parts.append(bd_reason)
        for r in att_rows:
            rr = str(getattr(r, "permission_reason", None) or "").strip()
            if rr and rr not in reason_parts:
                reason_parts.append(rr)
        reason_str = "; ".join(reason_parts)
        status_str = str(bd_row.get("status") or (att_rows[-1].status if att_rows else "") or "")
        if perm_hrs > 0 or perm_ded > 0 or reason_str:
            permission_entries.append({
                "date": d_iso,
                "status": status_str,
                "permission_hours": round(perm_hrs, 2),
                "permission_reason": reason_str or None,
                "permission_deduction": round(perm_ded, 2),
            })

    # 2. Advance & Advance Deduction entries for this employee/payroll
    wr_q = db.query(models.WageRecord).filter(
        models.WageRecord.employee_id == p.employee_id,
        (models.WageRecord.company_id == company_id) | (models.WageRecord.company_id.is_(None)),
        models.WageRecord.description.in_(("Advance", "Advance Deduction")),
    ).order_by(models.WageRecord.date.asc(), models.WageRecord.id.asc()).all()

    advance_entries: list[dict] = []
    for wr in wr_q:
        d_raw = wr.date.strftime("%Y-%m-%d") if hasattr(wr.date, "strftime") else str(wr.date or "")[:10]
        is_for_this_payroll = getattr(wr, "payroll_id", None) == p.id
        within_cutoff = (not to_str) or (not d_raw) or (d_raw <= to_str)
        if wr.description == "Advance Deduction" and not is_for_this_payroll:
            continue
        if wr.description == "Advance" and not (is_for_this_payroll or within_cutoff):
            continue
        advance_entries.append({
            "id": wr.id,
            "date": d_raw,
            "description": wr.description,
            "remarks": getattr(wr, "remarks", None),
            "amount": round(float(wr.amount or 0.0), 2),
            "payroll_id": getattr(wr, "payroll_id", None),
        })

    return {
        "payroll_id": p.id,
        "permission_entries": permission_entries,
        "advance_entries": advance_entries,
    }


@router.put("/payroll/{payroll_id}/remarks", response_model=schemas.Payroll)
def update_payroll_remarks(
    payroll_id: int,
    payload: dict = Body(...),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.payroll", "update", fallback="hr.payroll.disburse")),
    db: Session = Depends(get_tenant_db),
):
    """Updates or appends remarks on a Payroll record and mirrors them to its linked Daily Ledger entry."""
    _ensure_payroll_payment_columns(db)
    p = db.query(models.Payroll).filter(
        models.Payroll.company_id == company.id,
        models.Payroll.id == payroll_id,
    ).first()
    if not p:
        raise HTTPException(status_code=404, detail="Payroll not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="payrolls",
        entity_id=payroll_id,
    )
    from services.remark_utils import append_remark
    raw_rem = (payload.get("remarks") or "").strip()
    append_mode = bool(payload.get("append", False))
    old_rem = getattr(p, "remarks", None)
    new_rem = append_remark(old_rem, raw_rem) if append_mode else (raw_rem or None)
    p.remarks = new_rem

    linked_txn = db.query(models.Transaction).filter(
        models.Transaction.company_id == company.id,
        or_(
            and_(
                models.Transaction.source_module == "HR_PAYROLL",
                models.Transaction.source_record_id == payroll_id,
                models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
            ),
            and_(
                models.Transaction.module == "HR",
                models.Transaction.related_record_id == payroll_id,
                or_(
                    models.Transaction.source_transaction_type.is_(None),
                    models.Transaction.source_transaction_type != "EMPLOYEE_ADVANCE",
                ),
            ),
        ),
    ).first()
    if linked_txn is not None:
        linked_txn.remarks = new_rem
        linked_txn.updated_at = datetime.utcnow().isoformat()

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="PAYROLL_REMARKS_UPDATED",
        entity_type="payrolls",
        entity_id=payroll_id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state={"remarks": old_rem},
        after_state={"remarks": new_rem},
    )
    db.commit()
    db.refresh(p)
    return p


@router.delete("/payroll/{payroll_id}/payment", response_model=schemas.Payroll)
def delete_payroll_settlement(
    payroll_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.payroll", "delete", fallback="hr.payroll.disburse")),
    db: Session = Depends(get_tenant_db),
):
    """
    Deletes a Payroll payment / advance-deduction settlement from Employee Account Ledger
    and Daily Ledger without deleting the underlying Payroll batch record, enforcing verification locks
    and recalculating payment account balances.
    """
    _ensure_payroll_payment_columns(db)
    p = db.query(models.Payroll).filter(
        or_(models.Payroll.company_id == company.id, models.Payroll.company_id.is_(None)),
        models.Payroll.id == payroll_id,
    ).first()
    if not p:
        raise HTTPException(status_code=404, detail="Payroll record not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="payrolls",
        entity_id=payroll_id,
    )

    from services.ledger_cascade_service import delete_linked_ledger_transactions

    is_final_att_sal = False
    bd_obj = {}
    if p.calculation_breakdown:
        try:
            bd_obj = json.loads(p.calculation_breakdown)
            if isinstance(bd_obj, dict):
                is_final_att_sal = bool(bd_obj.get("attendance_salary_is_final_payable"))
            else:
                bd_obj = {}
        except Exception:
            is_final_att_sal = False
            bd_obj = {}

    settlement_rows = db.query(models.WageRecord).filter(
        or_(models.WageRecord.company_id == company.id, models.WageRecord.company_id.is_(None)),
        models.WageRecord.payroll_id == payroll_id,
        models.WageRecord.description.in_(["Payment", "Advance Deduction"]),
    ).all()
    for sr in settlement_rows:
        db.delete(sr)

    # Also remove any excess-payment Employee Advance created specifically by this payroll settlement,
    # while leaving pre-existing standalone / mid-period Advance rows untouched.
    excess_adv_txns = db.query(models.Transaction).filter(
        models.Transaction.company_id == company.id,
        models.Transaction.source_module == "HR_PAYROLL",
        models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
        models.Transaction.related_record_id == payroll_id,
        models.Transaction.offline_id.like(f"HR_PAYROLL_{payroll_id}_EXCESS_ADV%"),
    ).all()
    excess_wage_ids: set[int] = set()
    tracked_excess_wid = bd_obj.get("excess_advance_wage_id") if isinstance(bd_obj, dict) else None
    if tracked_excess_wid is not None:
        try:
            excess_wage_ids.add(int(tracked_excess_wid))
        except (TypeError, ValueError):
            pass
    excess_affected_accounts: set[str] = set()
    for etx in excess_adv_txns:
        if etx.source_record_id is not None:
            excess_wage_ids.add(int(etx.source_record_id))
        if (etx.payment_account or "").strip():
            excess_affected_accounts.add(etx.payment_account.strip())
        db.delete(etx)
    if excess_wage_ids:
        excess_wrs = db.query(models.WageRecord).filter(
            or_(models.WageRecord.company_id == company.id, models.WageRecord.company_id.is_(None)),
            models.WageRecord.id.in_(list(excess_wage_ids)),
            models.WageRecord.payroll_id == payroll_id,
            models.WageRecord.description == "Advance",
        ).all()
        for ewr in excess_wrs:
            db.delete(ewr)

    delete_linked_ledger_transactions(
        db,
        company.id,
        source_modules=("HR_PAYROLL",),
        record_ids=[payroll_id],
        module_names=("HR", "Payroll", "HR & Payroll"),
        source_txn_types=("PAYROLL_PAYMENT",),
    )
    for acc_nm in excess_affected_accounts:
        _recalculate_account_balance(db, company.id, acc_nm)

    gross = float(p.gross_salary or 0.0)
    perm_ded = float(p.permission_deduction or 0.0)
    net_sal, total_deductions, balance, new_status = resolve_payroll_payment_settlement(
        gross=gross,
        perm_ded=perm_ded,
        is_final_att_sal=is_final_att_sal,
        adv_ded=0.0,
        paid_amt=0.0,
    )

    if isinstance(bd_obj, dict):
        prev_b = float(bd_obj.get("previous_balance", 0.0) or 0.0)
        for k in (
            "payment_splits",
            "salary_payment_splits",
            "excess_advance_payment_splits",
            "total_cash_paid",
            "salary_paid_amount",
            "excess_advance_amount",
            "excess_advance_wage_id",
            "salary_payment_reference",
            "excess_advance_reference",
        ):
            bd_obj.pop(k, None)
        bd_obj["previous_balance_paid"] = 0.0
        bd_obj["remaining_previous_balance"] = round(prev_b, 2)
        bd_obj["current_period_paid"] = 0.0
        bd_obj["remaining_current_balance"] = round(balance - max(0.0, prev_b), 2)
        try:
            p.calculation_breakdown = json.dumps(bd_obj)
        except Exception:
            pass

    before_state = {
        "paid_amount": p.paid_amount,
        "advance_deduction": p.advance_deduction,
        "payment_date": getattr(p, "payment_date", None),
        "payment_account": p.payment_account,
        "status": p.status,
    }
    p.advance_deduction = 0.0
    p.deductions = total_deductions
    p.net_salary = net_sal
    p.paid_amount = 0.0
    p.balance = balance
    p.status = new_status
    p.payment_date = None
    p.payment_account_id = None
    p.payment_account = None

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="PAYROLL_SETTLEMENT_DELETED",
        entity_type="payrolls",
        entity_id=payroll_id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
        after_state={
            "paid_amount": 0.0,
            "advance_deduction": 0.0,
            "balance": balance,
            "status": new_status,
        },
    )
    db.commit()
    db.refresh(p)
    return p


def _partition_splits_for_salary_and_advance(
    normalized_splits: list[dict],
    salary_paid: float,
    excess_advance: float,
) -> tuple[list[dict], list[dict]]:
    """Partitions payment splits sequentially between Salary Payment and Excess Employee Advance."""
    if not normalized_splits:
        return [], []
    if excess_advance <= 0.005:
        return list(normalized_splits), []

    rem_sal_p = int(round(max(0.0, salary_paid) * 100))
    salary_splits: list[dict] = []
    advance_splits: list[dict] = []

    for sp in normalized_splits:
        sp_p = int(sp.get("amount_paise") or round(float(sp.get("amount") or 0.0) * 100))
        if sp_p <= 0:
            continue
        if rem_sal_p >= sp_p:
            salary_splits.append(dict(sp))
            rem_sal_p -= sp_p
        elif rem_sal_p > 0:
            sal_part = dict(sp)
            sal_part["amount_paise"] = rem_sal_p
            sal_part["amount"] = round(rem_sal_p / 100.0, 2)
            salary_splits.append(sal_part)

            adv_p = sp_p - rem_sal_p
            adv_part = dict(sp)
            adv_part["amount_paise"] = adv_p
            adv_part["amount"] = round(adv_p / 100.0, 2)
            advance_splits.append(adv_part)
            rem_sal_p = 0
        else:
            advance_splits.append(dict(sp))

    return salary_splits, advance_splits


@router.post("/payroll/{payroll_id}/payment", response_model=schemas.Payroll)
def record_payroll_payment(
    payroll_id: int,
    req: schemas.PayrollPaymentRequest,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.payroll", "disburse")),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    _ensure_payroll_payment_columns(db)
    p = db.query(models.Payroll).filter(
        models.Payroll.company_id == company.id,
        models.Payroll.id == payroll_id,
    ).first()
    if not p:
        raise HTTPException(status_code=404, detail="Payroll not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="payrolls",
        entity_id=payroll_id,
    )

    adv_ded = float(req.advance_deduction or 0.0)
    paid_amt = float(req.paid_amount or 0.0)
    if adv_ded < 0 or paid_amt < 0:
        raise HTTPException(status_code=400, detail="Deduction and paid amounts cannot be negative.")
    if getattr(req, "permission_deduction", None) is not None and float(req.permission_deduction) < 0:
        raise HTTPException(status_code=400, detail="Permission deduction cannot be negative.")
    if getattr(req, "net_salary", None) is not None and not math.isfinite(float(req.net_salary)):
        raise HTTPException(status_code=400, detail="Invalid Final Net Salary amount.")

    pay_date_str = (req.payment_date or datetime.utcnow().strftime("%Y-%m-%d")).strip()[:10]
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, company.id, pay_date_str, action_label="record payroll payment")
    try:
        pay_dt = datetime.strptime(pay_date_str, "%Y-%m-%d")
    except ValueError:
        pay_dt = datetime.utcnow()

    from services.multi_payment_service import (
        build_split_detail_json,
        normalize_and_validate_payment_splits,
        serialize_splits_public,
        summarize_split_accounts,
    )

    raw_splits = getattr(req, "payment_splits", None)
    if paid_amt <= 0 and raw_splits:
        paid_amt = round(sum(float(s.get("amount") or 0.0) for s in raw_splits if isinstance(s, dict)), 2)

    normalized_splits = normalize_and_validate_payment_splits(
        db,
        company.id,
        expected_total=paid_amt,
        payment_splits=raw_splits,
        fallback_account_id=req.payment_account_id,
        fallback_account_name=req.payment_account,
        fallback_payment_mode=(getattr(req, "payment_mode", None) or "").strip() or "Bank",
        allow_zero_total=True,
    )
    if normalized_splits:
        LockManager.acquire_level4_accounts_sorted(
            db, models.Account, [s["payment_account_id"] for s in normalized_splits]
        )

    # Avoid double-counting permission_deduction / daily_salary_adjustments when already inside attendance_salary
    is_final_att_sal = False
    bd = {}
    if p.calculation_breakdown:
        try:
            bd = json.loads(p.calculation_breakdown)
            if not isinstance(bd, dict):
                bd = {}
            is_final_att_sal = bool(bd.get("attendance_salary_is_final_payable"))
        except Exception:
            bd = {}
            is_final_att_sal = False

    round_cfg_pay = get_company_round_off_settings(reg_db, company.id)
    old_perm_ded = float(p.permission_deduction or 0.0)
    raw_perm_base = float(bd.get("raw_permission_deduction", old_perm_ded) or 0.0)
    auto_perm_ded = apply_round_off(raw_perm_base, round_cfg_pay["round_off_permission_deduction"])

    bd.setdefault("original_calculated_permission_deduction", bd.get("auto_permission_deduction", auto_perm_ded))
    bd.setdefault("original_calculated_net_salary", bd.get("auto_net_salary", float(p.net_salary or 0.0)))

    gross = float(p.gross_salary or 0.0)
    req_perm = getattr(req, "permission_deduction", None)
    if req_perm is not None:
        if not math.isfinite(float(req_perm)):
            raise HTTPException(status_code=400, detail="Invalid Permission Deduction amount.")
        perm_ded = round(float(req_perm), 2)
    elif (p.status or "Unpaid") == "Unpaid" and not bd.get("manual_permission_deduction_override"):
        perm_ded = auto_perm_ded
    else:
        perm_ded = old_perm_ded

    if is_final_att_sal:
        delta_perm = round(perm_ded - old_perm_ded, 2)
        if abs(delta_perm) > 0.001:
            p.attendance_salary = round(float(p.attendance_salary or 0.0) - delta_perm, 2)
            p.gross_salary = round(float(p.gross_salary or 0.0) - delta_perm, 2)
            gross = float(p.gross_salary or 0.0)
    p.permission_deduction = perm_ded

    auto_net_sal, _, _, _ = resolve_payroll_payment_settlement(
        gross=gross,
        perm_ded=perm_ded,
        is_final_att_sal=is_final_att_sal,
        adv_ded=adv_ded,
        paid_amt=paid_amt,
        net_salary_override=None,
        final_net_round_mode=round_cfg_pay["round_off_final_net_salary"],
    )
    req_net = getattr(req, "net_salary", None)
    net_sal, total_deductions, balance, new_status = resolve_payroll_payment_settlement(
        gross=gross,
        perm_ded=perm_ded,
        is_final_att_sal=is_final_att_sal,
        adv_ded=adv_ded,
        paid_amt=paid_amt,
        net_salary_override=req_net,
        final_net_round_mode=round_cfg_pay["round_off_final_net_salary"],
    )

    salary_cap = round(max(0.0, net_sal), 2)
    if paid_amt > salary_cap + 0.01:
        salary_paid = salary_cap
        excess_advance = round(paid_amt - salary_paid, 2)
        settled_balance = round(net_sal - salary_paid, 2)
        if abs(settled_balance) <= 0.01:
            settled_balance = 0.0
            settled_status = "Paid"
        else:
            settled_status = "Overpaid" if settled_balance < -0.01 else ("Partial" if salary_paid > 0 else "Unpaid")
    else:
        salary_paid = round(paid_amt, 2)
        excess_advance = 0.0
        settled_balance = balance
        settled_status = new_status

    salary_splits, advance_splits = _partition_splits_for_salary_and_advance(
        normalized_splits,
        salary_paid=salary_paid,
        excess_advance=excess_advance,
    )
    primary_sal_ref = (
        (salary_splits[0].get("reference_no") or f"PAY-PR-{payroll_id}")
        if salary_splits
        else (f"PAY-PR-{payroll_id}" if adv_ded > 0 else None)
    )
    primary_adv_ref = (
        (
            f"{advance_splits[0]['reference_no']}-ADV"
            if (advance_splits[0].get("reference_no") or "").strip()
            else f"ADV-PR-{payroll_id}"
        )
        if (excess_advance > 0 and advance_splits)
        else None
    )

    prev_bal_val = float(bd.get("previous_balance", 0.0) or 0.0)
    prev_bal_paid = round(min(max(0.0, prev_bal_val), salary_paid), 2) if prev_bal_val > 0 else 0.0
    rem_prev_bal = round(max(0.0, prev_bal_val - prev_bal_paid), 2) if prev_bal_val > 0 else prev_bal_val
    cur_sal_paid = round(max(0.0, salary_paid - prev_bal_paid), 2)
    rem_cur_bal = round(settled_balance - max(0.0, rem_prev_bal), 2)

    if isinstance(bd, dict):
        bd["manual_permission_deduction_override"] = abs(perm_ded - auto_perm_ded) > 0.01
        bd["manual_net_salary_override"] = (
            req_net is not None and abs(float(req_net) - auto_net_sal) > 0.01
        )
        bd["auto_permission_deduction"] = auto_perm_ded
        bd["auto_net_salary"] = auto_net_sal
        bd["final_permission_deduction"] = perm_ded
        bd["final_net_salary"] = net_sal
        bd["round_off_settings"] = round_cfg_pay
        bd["previous_balance_paid"] = prev_bal_paid
        bd["remaining_previous_balance"] = rem_prev_bal
        bd["current_period_paid"] = cur_sal_paid
        bd["remaining_current_balance"] = rem_cur_bal
        bd["total_cash_paid"] = round(paid_amt, 2)
        bd["salary_paid_amount"] = salary_paid
        bd["excess_advance_amount"] = excess_advance
        if primary_sal_ref:
            bd["salary_payment_reference"] = primary_sal_ref
        else:
            bd.pop("salary_payment_reference", None)
        if primary_adv_ref:
            bd["excess_advance_reference"] = primary_adv_ref
        else:
            bd.pop("excess_advance_reference", None)
        if normalized_splits:
            bd["payment_splits"] = serialize_splits_public(normalized_splits)
            bd["salary_payment_splits"] = serialize_splits_public(salary_splits)
            if advance_splits:
                bd["excess_advance_payment_splits"] = serialize_splits_public(advance_splits)
            else:
                bd.pop("excess_advance_payment_splits", None)
        else:
            bd.pop("payment_splits", None)
            bd.pop("salary_payment_splits", None)
            bd.pop("excess_advance_payment_splits", None)
        try:
            p.calculation_breakdown = json.dumps(bd)
        except Exception:
            pass

    p.advance_deduction = round(adv_ded, 2)
    p.deductions = total_deductions
    p.net_salary = net_sal
    p.paid_amount = salary_paid
    p.balance = settled_balance
    p.status = settled_status
    p.payment_date = pay_date_str if (paid_amt > 0 or adv_ded > 0) else getattr(p, "payment_date", None)
    if paid_amt == 0 and adv_ded == 0:
        p.payment_date = None
    if salary_splits:
        p.payment_account_id = salary_splits[0]["payment_account_id"]
        p.payment_account = summarize_split_accounts(salary_splits)
    elif normalized_splits:
        p.payment_account_id = normalized_splits[0]["payment_account_id"]
        p.payment_account = summarize_split_accounts(normalized_splits)
    else:
        p.payment_account_id = None
        p.payment_account = None

    from services.remark_utils import append_remark
    req_remark = (getattr(req, "remarks", None) or "").strip()
    if req_remark:
        p.remarks = append_remark(getattr(p, "remarks", None), req_remark)
    effective_rem = req_remark or (getattr(p, "remarks", None) or "").strip() or None

    # Update or insert/remove Advance Deduction and Payment wage records
    existing_ded = db.query(models.WageRecord).filter(
        models.WageRecord.company_id == company.id,
        models.WageRecord.payroll_id == payroll_id,
        models.WageRecord.description == "Advance Deduction",
    ).all()
    if adv_ded > 0:
        if existing_ded:
            existing_ded[0].amount = adv_ded
            existing_ded[0].date = pay_dt
            if effective_rem:
                existing_ded[0].remarks = effective_rem
        else:
            db.add(models.WageRecord(
                company_id=company.id,
                employee_id=p.employee_id,
                date=pay_dt,
                description="Advance Deduction",
                amount=adv_ded,
                is_paid=False,
                payroll_id=payroll_id,
                remarks=effective_rem,
            ))
    else:
        for d_row in existing_ded:
            db.delete(d_row)

    existing_pay_wr = db.query(models.WageRecord).filter(
        models.WageRecord.company_id == company.id,
        models.WageRecord.payroll_id == payroll_id,
        models.WageRecord.description == "Payment",
    ).all()
    if salary_paid > 0:
        if existing_pay_wr:
            existing_pay_wr[0].amount = salary_paid
            existing_pay_wr[0].date = pay_dt
            if effective_rem:
                existing_pay_wr[0].remarks = effective_rem
            for extra_pr in existing_pay_wr[1:]:
                db.delete(extra_pr)
        else:
            db.add(models.WageRecord(
                company_id=company.id,
                employee_id=p.employee_id,
                date=pay_dt,
                description="Payment",
                amount=salary_paid,
                is_paid=False,
                payroll_id=payroll_id,
                remarks=effective_rem,
            ))
    else:
        for pr_row in existing_pay_wr:
            db.delete(pr_row)

    # Idempotent Daily Ledger Transaction sync for Salary Payment (1 row per salary split, prevent duplicates)
    existing_txns = db.query(models.Transaction).filter(
        models.Transaction.company_id == company.id,
        or_(
            and_(
                models.Transaction.source_module == "HR_PAYROLL",
                models.Transaction.source_record_id == payroll_id,
                models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
            ),
            and_(
                models.Transaction.module == "HR",
                models.Transaction.related_record_id == payroll_id,
                or_(
                    models.Transaction.source_transaction_type.is_(None),
                    models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
                ),
            ),
        ),
    ).order_by(models.Transaction.id.asc()).all()

    affected_accounts = {
        (t.payment_account or "").strip()
        for t in existing_txns
        if (t.payment_account or "").strip()
    }
    for sp in normalized_splits:
        affected_accounts.add(sp["payment_account"])

    emp_obj = db.query(models.Employee).filter(models.Employee.id == p.employee_id).first()
    emp_label = emp_obj.name if emp_obj else f"Emp ID: {p.employee_id}"

    if salary_splits:
        split_group_id = f"PAYROLL_{payroll_id}"
        for idx, sp in enumerate(salary_splits):
            sp_amt = sp["amount"]
            sp_acc_name = sp["payment_account"]
            sp_mode = sp["payment_mode"]
            if adv_ded > 0:
                desc = f"Payment & Advance - {emp_label} ({p.from_date} to {p.to_date})"
            else:
                desc = f"Salary Payment - {emp_label} ({p.from_date} to {p.to_date})"
            if len(salary_splits) > 1:
                desc = f"{desc} [{idx + 1}/{len(salary_splits)}: {sp_acc_name}]"
            sal_ref = (sp.get("reference_no") or "").strip() or (
                f"PAY-PR-{payroll_id}" if len(salary_splits) == 1 else f"PAY-PR-{payroll_id}-{idx + 1}"
            )
            base_det = {
                "employee_name": emp_label,
                "payment_amount": sp_amt,
                "total_payment_amount": salary_paid,
                "total_cash_paid": round(paid_amt, 2),
                "excess_advance_amount": excess_advance,
                "advance_deduction": round(adv_ded, 2),
                "payroll_id": payroll_id,
                "salary_reference": sal_ref,
                **({"excess_advance_reference": primary_adv_ref} if primary_adv_ref else {}),
            }
            detail_json = build_split_detail_json(
                salary_splits,
                base_detail=base_det,
                split_group=split_group_id,
                split_index=idx,
            )
            off_id = (
                f"HR_PAYROLL_{payroll_id}_PAY"
                if len(salary_splits) == 1
                else f"HR_PAYROLL_{payroll_id}_PAY_{idx}"
            )
            if idx < len(existing_txns):
                tx = existing_txns[idx]
                tx.offline_id = off_id
                tx.txn_date = pay_date_str
                tx.amount = sp_amt
                tx.payment_account = sp_acc_name
                tx.subcategory = sp_mode
                tx.reference = sal_ref
                tx.detail = detail_json
                tx.description = desc
                tx.remarks = p.remarks
                tx.source_module = "HR_PAYROLL"
                tx.source_section = "PAYROLL"
                tx.source_record_id = payroll_id
                tx.source_transaction_type = "PAYROLL_PAYMENT"
                tx.updated_at = datetime.utcnow().isoformat()
            else:
                db.add(models.Transaction(
                    company_id=company.id,
                    offline_id=off_id,
                    txn_date=pay_date_str,
                    txn_type="Debit",
                    module="HR",
                    category="Salary",
                    subcategory=sp_mode,
                    detail=detail_json,
                    amount=sp_amt,
                    payment_account=sp_acc_name,
                    related_record_id=payroll_id,
                    reference=sal_ref,
                    source_module="HR_PAYROLL",
                    source_section="PAYROLL",
                    source_record_id=payroll_id,
                    source_transaction_type="PAYROLL_PAYMENT",
                    description=desc,
                    remarks=p.remarks,
                    created_at=datetime.utcnow().isoformat(),
                    updated_at=datetime.utcnow().isoformat(),
                ))
        for stale in existing_txns[len(salary_splits):]:
            db.delete(stale)
    elif adv_ded > 0 and excess_advance <= 0:
        desc = f"Payment & Advance - {emp_label} ({p.from_date} to {p.to_date})"
        detail_json = json.dumps({
            "employee_name": emp_label,
            "payment_amount": 0.0,
            "advance_deduction": round(adv_ded, 2),
            "payroll_id": payroll_id,
        })
        if existing_txns:
            existing_txns[0].txn_date = pay_date_str
            existing_txns[0].amount = 0.0
            existing_txns[0].payment_account = "Advance"
            existing_txns[0].reference = f"PAY-PR-{payroll_id}"
            existing_txns[0].detail = detail_json
            existing_txns[0].description = desc
            existing_txns[0].remarks = p.remarks
            existing_txns[0].updated_at = datetime.utcnow().isoformat()
            for stale in existing_txns[1:]:
                db.delete(stale)
        else:
            db.add(models.Transaction(
                company_id=company.id,
                offline_id=f"HR_PAYROLL_{payroll_id}_PAY",
                txn_date=pay_date_str,
                txn_type="Debit",
                module="HR",
                category="Salary",
                detail=detail_json,
                amount=0.0,
                payment_account="Advance",
                related_record_id=payroll_id,
                reference=f"PAY-PR-{payroll_id}",
                source_module="HR_PAYROLL",
                source_section="PAYROLL",
                source_record_id=payroll_id,
                source_transaction_type="PAYROLL_PAYMENT",
                description=desc,
                remarks=p.remarks,
                created_at=datetime.utcnow().isoformat(),
                updated_at=datetime.utcnow().isoformat(),
            ))
    else:
        for stale in existing_txns:
            db.delete(stale)

    # Idempotent Excess Salary -> Employee Advance allocation (WageRecord + separate EMPLOYEE_ADVANCE Transaction)
    existing_excess_txns = db.query(models.Transaction).filter(
        models.Transaction.company_id == company.id,
        models.Transaction.source_module == "HR_PAYROLL",
        models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
        models.Transaction.related_record_id == payroll_id,
        models.Transaction.offline_id.like(f"HR_PAYROLL_{payroll_id}_EXCESS_ADV%"),
    ).order_by(models.Transaction.id.asc()).all()
    for etx in existing_excess_txns:
        if (etx.payment_account or "").strip():
            affected_accounts.add(etx.payment_account.strip())

    tracked_excess_wid = bd.get("excess_advance_wage_id") if isinstance(bd, dict) else None
    excess_wr: Optional[models.WageRecord] = None
    if tracked_excess_wid is not None:
        try:
            excess_wr = db.query(models.WageRecord).filter(
                models.WageRecord.id == int(tracked_excess_wid),
                or_(models.WageRecord.company_id == company.id, models.WageRecord.company_id.is_(None)),
                models.WageRecord.payroll_id == payroll_id,
                models.WageRecord.description == "Advance",
            ).first()
        except (TypeError, ValueError):
            excess_wr = None
    if excess_wr is None and existing_excess_txns and existing_excess_txns[0].source_record_id:
        excess_wr = db.query(models.WageRecord).filter(
            models.WageRecord.id == int(existing_excess_txns[0].source_record_id),
            or_(models.WageRecord.company_id == company.id, models.WageRecord.company_id.is_(None)),
            models.WageRecord.payroll_id == payroll_id,
            models.WageRecord.description == "Advance",
        ).first()

    if excess_advance > 0 and advance_splits:
        excess_rem = (
            f"Excess salary payment allocated to Employee Advance (Payroll #PR-{payroll_id}"
            f"{f' • {effective_rem}' if effective_rem else ''})"
        )
        if excess_wr is None:
            excess_wr = models.WageRecord(
                company_id=company.id,
                employee_id=p.employee_id,
                date=pay_dt,
                description="Advance",
                amount=excess_advance,
                is_paid=False,
                payroll_id=payroll_id,
                remarks=excess_rem,
            )
            db.add(excess_wr)
            db.flush()
        else:
            excess_wr.date = pay_dt
            excess_wr.amount = excess_advance
            excess_wr.remarks = excess_rem

        if isinstance(bd, dict):
            bd["excess_advance_wage_id"] = excess_wr.id
            try:
                p.calculation_breakdown = json.dumps(bd)
            except Exception:
                pass

        adv_split_group = f"HR_EXCESS_ADV_{payroll_id}"
        for idx, sp in enumerate(advance_splits):
            sp_amt = sp["amount"]
            sp_acc_name = sp["payment_account"]
            sp_mode = sp["payment_mode"]
            raw_sp_ref = (sp.get("reference_no") or "").strip()
            adv_ref = (
                f"{raw_sp_ref}-ADV"
                if raw_sp_ref
                else (f"ADV-PR-{payroll_id}" if len(advance_splits) == 1 else f"ADV-PR-{payroll_id}-{idx + 1}")
            )
            adv_desc = f"Employee Advance (Excess Payroll #PR-{payroll_id}) - {emp_label} ({p.from_date} to {p.to_date})"
            if len(advance_splits) > 1:
                adv_desc = f"{adv_desc} [{idx + 1}/{len(advance_splits)}: {sp_acc_name}]"
            adv_det_json = build_split_detail_json(
                advance_splits,
                base_detail={
                    "employee_id": p.employee_id,
                    "employee_name": emp_label,
                    "wage_id": excess_wr.id,
                    "payroll_id": payroll_id,
                    "excess_advance_amount": excess_advance,
                    "salary_paid_amount": salary_paid,
                    "advance_reference": adv_ref,
                    **({"salary_reference": primary_sal_ref} if primary_sal_ref else {}),
                },
                split_group=adv_split_group,
                split_index=idx,
            )
            adv_off_id = (
                f"HR_PAYROLL_{payroll_id}_EXCESS_ADV"
                if len(advance_splits) == 1
                else f"HR_PAYROLL_{payroll_id}_EXCESS_ADV_{idx}"
            )
            if idx < len(existing_excess_txns):
                etx = existing_excess_txns[idx]
                etx.offline_id = adv_off_id
                etx.txn_date = pay_date_str
                etx.txn_type = "Debit"
                etx.module = "HR"
                etx.category = "Advance"
                etx.subcategory = sp_mode
                etx.detail = adv_det_json
                etx.amount = sp_amt
                etx.payment_account = sp_acc_name
                etx.related_record_id = payroll_id
                etx.reference = adv_ref
                etx.source_module = "HR_PAYROLL"
                etx.source_section = "EMPLOYEE_ACCOUNT_LEDGER"
                etx.source_record_id = excess_wr.id
                etx.source_transaction_type = "EMPLOYEE_ADVANCE"
                etx.description = adv_desc
                etx.remarks = excess_rem
                etx.updated_at = datetime.utcnow().isoformat()
            else:
                db.add(models.Transaction(
                    company_id=company.id,
                    offline_id=adv_off_id,
                    txn_date=pay_date_str,
                    txn_type="Debit",
                    module="HR",
                    category="Advance",
                    subcategory=sp_mode,
                    detail=adv_det_json,
                    amount=sp_amt,
                    payment_account=sp_acc_name,
                    related_record_id=payroll_id,
                    reference=adv_ref,
                    source_module="HR_PAYROLL",
                    source_section="EMPLOYEE_ACCOUNT_LEDGER",
                    source_record_id=excess_wr.id,
                    source_transaction_type="EMPLOYEE_ADVANCE",
                    description=adv_desc,
                    remarks=excess_rem,
                    created_at=datetime.utcnow().isoformat(),
                    updated_at=datetime.utcnow().isoformat(),
                ))
        for stale_adv_tx in existing_excess_txns[len(advance_splits):]:
            db.delete(stale_adv_tx)
    else:
        for stale_adv_tx in existing_excess_txns:
            db.delete(stale_adv_tx)
        if excess_wr is not None:
            db.delete(excess_wr)
        if isinstance(bd, dict) and "excess_advance_wage_id" in bd:
            bd.pop("excess_advance_wage_id", None)
            try:
                p.calculation_breakdown = json.dumps(bd)
            except Exception:
                pass

    db.flush()
    for acc_nm in affected_accounts:
        _recalculate_account_balance(db, company.id, acc_nm)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="PAYROLL_PAYMENT_RECORDED",
        entity_type="payrolls",
        entity_id=payroll_id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={
            "advance_deduction": p.advance_deduction,
            "permission_deduction": p.permission_deduction,
            "original_calculated_permission_deduction": bd.get("original_calculated_permission_deduction"),
            "original_calculated_net_salary": bd.get("original_calculated_net_salary"),
            "net_salary": p.net_salary,
            "paid_amount": p.paid_amount,
            "balance": p.balance,
            "status": p.status,
            "payment_date": p.payment_date,
            "payment_account_id": p.payment_account_id,
            "payment_account": p.payment_account,
            "payment_splits": serialize_splits_public(normalized_splits),
        },
    )
    db.commit()
    db.refresh(p)
    return p


# --- Holiday Management Logic ---

def _normalize_holiday_date(date_val: str) -> str:
    if not date_val or not isinstance(date_val, str):
        raise HTTPException(status_code=400, detail="Holiday date is required (YYYY-MM-DD).")
    raw = date_val.strip()[:10]
    try:
        return datetime.strptime(raw, "%Y-%m-%d").strftime("%Y-%m-%d")
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid holiday_date format. Expected YYYY-MM-DD.")


def _normalize_holiday_scope(scope_val: Optional[str]) -> str:
    raw = (scope_val or "company").lower().strip()
    if raw in ("organisation", "organization", "org", "org_wide"):
        return "organisation"
    if raw in ("company", "local"):
        return "company"
    raise HTTPException(status_code=400, detail="Invalid holiday scope. Use 'company' or 'organisation'.")


def _resolve_company_org_id(company: models.Company, current_user: models.User) -> int:
    org_id = company.organization_id or getattr(company, "organisation_id", None) or getattr(current_user, "organization_id", None)
    if not org_id:
        raise HTTPException(status_code=400, detail="Company is not bound to an organization.")
    return int(org_id)


def _is_org_holiday_manager(reg_db: Session, user: models.User, org_id: int) -> bool:
    """True for System SuperAdmin or authorized organization-level users of `org_id`."""
    if RBACService.is_system_admin_user(reg_db, user):
        return True
    active_urs = reg_db.query(models.UserRole).filter(
        models.UserRole.user_id == user.id,
        (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active"),
    ).all()
    for ur in active_urs:
        ur_org = getattr(ur, "organization_id", None)
        if ur_org and ur_org != org_id:
            continue
        if getattr(ur, "is_org_admin", False) and (ur_org == org_id or getattr(user, "organization_id", None) == org_id):
            return True
        if ur.role_id:
            role_obj = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
            if role_obj and (getattr(role_obj, "scope", "") or "").lower().strip() in ("organisation", "organization"):
                if ur_org == org_id or (getattr(role_obj, "organization_id", None) == org_id):
                    return True
    if getattr(user, "role", "") == "OrgAdmin" and getattr(user, "organization_id", None) == org_id:
        return True
    return False


def _format_holiday(h: models.Holiday, reg_db: Session) -> dict:
    comp_name = None
    org_name = None
    created_by_name = None
    if h.company_id:
        c = reg_db.query(models.Company).filter(models.Company.id == h.company_id).first()
        comp_name = c.name if c else None
    if h.organization_id:
        o = reg_db.query(models.Organization).filter(models.Organization.organization_id == h.organization_id).first()
        org_name = o.org_name if o else None
    if h.created_by:
        u = reg_db.query(models.User).filter(models.User.id == h.created_by).first()
        created_by_name = u.username if u else None
    return {
        "id": h.id,
        "organization_id": h.organization_id,
        "company_id": h.company_id,
        "scope": h.scope,
        "holiday_date": h.holiday_date,
        "name": h.name,
        "description": h.description,
        "is_active": h.is_active,
        "created_by": h.created_by,
        "created_by_name": created_by_name,
        "created_at": h.created_at,
        "updated_at": h.updated_at,
        "company_name": comp_name,
        "organization_name": org_name,
    }


def _query_holidays_for_context(
    reg_db: Session,
    org_id: int,
    company_id: int,
    from_date: Optional[str] = None,
    to_date: Optional[str] = None,
    holiday_date: Optional[str] = None,
    scope: Optional[str] = None,
):
    q = reg_db.query(models.Holiday).filter(
        models.Holiday.is_active == True,
        models.Holiday.organization_id == org_id,
        or_(
            models.Holiday.scope == "organisation",
            models.Holiday.company_id == company_id,
        ),
    )
    if holiday_date:
        q = q.filter(models.Holiday.holiday_date == _normalize_holiday_date(holiday_date))
    if from_date:
        q = q.filter(models.Holiday.holiday_date >= _normalize_holiday_date(from_date))
    if to_date:
        q = q.filter(models.Holiday.holiday_date <= _normalize_holiday_date(to_date))
    if scope:
        q = q.filter(models.Holiday.scope == _normalize_holiday_scope(scope))
    rows = q.order_by(models.Holiday.holiday_date.asc(), models.Holiday.id.asc()).all()
    return [_format_holiday(h, reg_db) for h in rows]


@router.get("/holidays", response_model=list[schemas.HolidayOut])
def list_holidays(
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    holiday_date: Optional[str] = Query(None),
    scope: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.holidays", "view")),
    reg_db: Session = Depends(get_registry_db),
):
    org_id = _resolve_company_org_id(company, current_user)
    return _query_holidays_for_context(reg_db, org_id, company.id, from_date, to_date, holiday_date, scope)


@router.get("/attendance/holidays", response_model=list[schemas.HolidayOut])
def list_attendance_holidays(
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    holiday_date: Optional[str] = Query(None),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    """Returns configured holidays applicable to active company for Attendance indicators."""
    can_view_holidays = RBACService.has_permission(reg_db, current_user, company.id, "hr.holidays", "view")
    can_view_att = RBACService.has_permission(reg_db, current_user, company.id, "hr.attendance", "view")
    if not (can_view_holidays or can_view_att):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access Denied: Requires 'hr.holidays.view' or 'hr.attendance.view' permission.",
        )
    org_id = _resolve_company_org_id(company, current_user)
    return _query_holidays_for_context(reg_db, org_id, company.id, from_date, to_date, holiday_date)


@router.post("/holidays", response_model=schemas.HolidayOut)
def create_holiday(
    payload: schemas.HolidayCreate,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.holidays", "create")),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    org_id = _resolve_company_org_id(company, current_user)
    norm_date = _normalize_holiday_date(payload.holiday_date)
    clean_name = (payload.name or "").strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Holiday name is required.")

    req_scope = _normalize_holiday_scope(payload.scope)
    is_org_mgr = _is_org_holiday_manager(reg_db, current_user, org_id)

    if req_scope == "organisation":
        if not is_org_mgr:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Only authorized organization-level users can create organization-wide holidays.",
            )
        target_company_id = None
        if payload.organization_id and payload.organization_id != org_id and not RBACService.is_system_admin_user(reg_db, current_user):
            raise HTTPException(status_code=403, detail="Cross-organization holiday creation is forbidden.")
        target_org_id = payload.organization_id if (payload.organization_id and RBACService.is_system_admin_user(reg_db, current_user)) else org_id
    else:
        target_company_id = payload.company_id or company.id
        target_comp = reg_db.query(models.Company).filter(models.Company.id == target_company_id).first()
        if not target_comp:
            raise HTTPException(status_code=404, detail="Target company not found.")
        target_comp_org = target_comp.organization_id or getattr(target_comp, "organisation_id", None)
        if not RBACService.is_system_admin_user(reg_db, current_user):
            if target_comp_org != org_id:
                raise HTTPException(status_code=403, detail="Cross-organization holiday creation is forbidden.")
            if target_company_id != company.id and not is_org_mgr:
                raise HTTPException(status_code=403, detail="Company-level users can only create holidays for their own company.")
        target_org_id = target_comp_org or org_id

    dup_q = reg_db.query(models.Holiday).filter(
        models.Holiday.is_active == True,
        models.Holiday.organization_id == target_org_id,
        models.Holiday.holiday_date == norm_date,
        models.Holiday.scope == req_scope,
    )
    if req_scope == "company":
        dup_q = dup_q.filter(models.Holiday.company_id == target_company_id)
    else:
        dup_q = dup_q.filter(models.Holiday.company_id.is_(None))
    if dup_q.first():
        scope_label = "organization-wide" if req_scope == "organisation" else "company-level"
        raise HTTPException(status_code=400, detail=f"A {scope_label} holiday already exists on {norm_date}.")

    holiday = models.Holiday(
        organization_id=target_org_id,
        company_id=target_company_id,
        scope=req_scope,
        holiday_date=norm_date,
        name=clean_name,
        description=(payload.description or "").strip() or None,
        is_active=True,
        created_by=current_user.id,
    )
    reg_db.add(holiday)
    reg_db.commit()
    reg_db.refresh(holiday)
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="HOLIDAY_CREATED",
        entity_type="holidays",
        entity_id=holiday.id,
        company_id=company.id,
        organisation_id=target_org_id,
        after_state={"holiday_date": norm_date, "name": clean_name, "scope": req_scope, "company_id": target_company_id},
    )
    db.commit()
    return _format_holiday(holiday, reg_db)


@router.put("/holidays/{holiday_id}", response_model=schemas.HolidayOut)
def update_holiday(
    holiday_id: int,
    payload: schemas.HolidayUpdate,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.holidays", "edit")),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    holiday = reg_db.query(models.Holiday).filter(models.Holiday.id == holiday_id, models.Holiday.is_active == True).first()
    if not holiday:
        raise HTTPException(status_code=404, detail="Holiday not found.")

    org_id = _resolve_company_org_id(company, current_user)
    is_sys = RBACService.is_system_admin_user(reg_db, current_user)
    if not is_sys and holiday.organization_id != org_id:
        raise HTTPException(status_code=403, detail="Cross-organization holiday access is forbidden.")

    is_org_mgr = _is_org_holiday_manager(reg_db, current_user, holiday.organization_id)
    if holiday.scope == "organisation" and not is_org_mgr:
        raise HTTPException(status_code=403, detail="Only authorized organization-level users can edit organization-wide holidays.")
    if holiday.scope == "company" and holiday.company_id != company.id and not is_org_mgr:
        raise HTTPException(status_code=403, detail="Company-level users can only edit holidays belonging to their company.")

    new_scope = _normalize_holiday_scope(payload.scope) if payload.scope is not None else holiday.scope
    if new_scope == "organisation":
        if not is_org_mgr:
            raise HTTPException(status_code=403, detail="Only authorized organization-level users can promote a holiday to organization-wide.")
        new_company_id = None
    else:
        new_company_id = holiday.company_id or company.id

    new_date = _normalize_holiday_date(payload.holiday_date) if payload.holiday_date is not None else holiday.holiday_date
    new_name = (payload.name.strip() if payload.name is not None else holiday.name)
    if not new_name:
        raise HTTPException(status_code=400, detail="Holiday name cannot be empty.")

    dup_q = reg_db.query(models.Holiday).filter(
        models.Holiday.id != holiday.id,
        models.Holiday.is_active == True,
        models.Holiday.organization_id == holiday.organization_id,
        models.Holiday.holiday_date == new_date,
        models.Holiday.scope == new_scope,
    )
    if new_scope == "company":
        dup_q = dup_q.filter(models.Holiday.company_id == new_company_id)
    else:
        dup_q = dup_q.filter(models.Holiday.company_id.is_(None))
    if dup_q.first():
        raise HTTPException(status_code=400, detail=f"Another holiday with this scope already exists on {new_date}.")

    before_hol = {"holiday_date": holiday.holiday_date, "name": holiday.name, "scope": holiday.scope}
    holiday.holiday_date = new_date
    holiday.name = new_name
    if payload.description is not None:
        holiday.description = payload.description.strip() or None
    holiday.scope = new_scope
    holiday.company_id = new_company_id
    reg_db.commit()
    reg_db.refresh(holiday)
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="HOLIDAY_UPDATED",
        entity_type="holidays",
        entity_id=holiday.id,
        company_id=company.id,
        organisation_id=holiday.organization_id,
        before_state=before_hol,
        after_state={"holiday_date": holiday.holiday_date, "name": holiday.name, "scope": holiday.scope},
    )
    db.commit()
    return _format_holiday(holiday, reg_db)


@router.delete("/holidays/{holiday_id}")
def delete_holiday(
    holiday_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.holidays", "delete")),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    holiday = reg_db.query(models.Holiday).filter(models.Holiday.id == holiday_id, models.Holiday.is_active == True).first()
    if not holiday:
        raise HTTPException(status_code=404, detail="Holiday not found.")

    org_id = _resolve_company_org_id(company, current_user)
    is_sys = RBACService.is_system_admin_user(reg_db, current_user)
    if not is_sys and holiday.organization_id != org_id:
        raise HTTPException(status_code=403, detail="Cross-organization holiday access is forbidden.")

    is_org_mgr = _is_org_holiday_manager(reg_db, current_user, holiday.organization_id)
    if holiday.scope == "organisation" and not is_org_mgr:
        raise HTTPException(status_code=403, detail="Only authorized organization-level users can delete organization-wide holidays.")
    if holiday.scope == "company" and holiday.company_id != company.id and not is_org_mgr:
        raise HTTPException(status_code=403, detail="Company-level users can only delete holidays belonging to their company.")

    before_del = {"holiday_date": holiday.holiday_date, "name": holiday.name, "scope": holiday.scope}
    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="holidays",
        entity_id=holiday_id,
        parent_record=holiday,
        actor=current_user,
        company_id=company.id,
        organisation_id=org_id,
        action="HOLIDAY_DELETED",
        summary=f"Deleted Holiday '{holiday.name}' ({holiday.holiday_date})",
    )
    reg_db.delete(holiday)
    reg_db.commit()
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="HOLIDAY_DELETED",
        entity_type="holidays",
        entity_id=holiday_id,
        company_id=company.id,
        organisation_id=org_id,
        before_state=before_del,
    )
    db.commit()
    return {"status": "deleted", "id": holiday_id}


@router.delete("/job-work/{entry_id}")
def delete_job_work_entry(
    entry_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.job_work", "delete", fallback="hr.delete")),
    db: Session = Depends(get_tenant_db),
):
    """Deletes a Job Work entry along with its unpaid employee wage split records."""
    entry = db.query(models.JobWorkEntrie).filter(
        or_(models.JobWorkEntrie.company_id == company.id, models.JobWorkEntrie.company_id.is_(None)),
        models.JobWorkEntrie.id == entry_id,
    ).first()
    if not entry:
        raise HTTPException(status_code=404, detail="Job Work entry not found")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="job_work_entries",
        entity_id=entry_id,
        is_delete=True,
    )

    # Locate linked wage_records created by this job work split
    emp_ids = []
    for tok in (entry.employee_ids or "").split(","):
        tok = tok.strip()
        if tok.isdigit():
            emp_ids.append(int(tok))

    entry_date_str = str(entry.date or "").strip()[:10]
    job_prefix = f"Job Work: {entry.job_type} (%"

    wr_q = db.query(models.WageRecord).filter(
        or_(models.WageRecord.company_id == company.id, models.WageRecord.company_id.is_(None)),
        models.WageRecord.description.like(job_prefix),
    )
    if emp_ids:
        wr_q = wr_q.filter(models.WageRecord.employee_id.in_(emp_ids))

    candidate_wages = wr_q.all()
    matched_wages = []
    target_share = round(float(entry.share_per_employee or 0.0), 2)
    for w in candidate_wages:
        w_date_str = w.date.strftime("%Y-%m-%d") if hasattr(w.date, "strftime") else str(w.date or "")[:10]
        if entry_date_str and w_date_str != entry_date_str:
            continue
        if abs(round(float(w.amount or 0.0), 2) - target_share) <= 0.05:
            matched_wages.append(w)

    # Block deletion only if any split wage is still tied to an existing saved/paid payroll
    active_payroll_ids = {
        int(w.payroll_id) for w in matched_wages
        if w.payroll_id is not None and int(w.payroll_id) > 0
    }
    if active_payroll_ids:
        existing_payroll = db.query(models.Payroll).filter(
            models.Payroll.id.in_(active_payroll_ids)
        ).first()
        if existing_payroll:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Cannot delete this Job Work entry because its wages are already included in a saved payroll batch. Delete the payroll first.",
            )

    if any(bool(w.is_paid) for w in matched_wages):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Cannot delete this Job Work entry because one or more split wages are already marked paid.",
        )

    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="job_work_entries",
        entity_id=entry_id,
        parent_record=entry,
        children={"wage_records": matched_wages},
        actor=current_user,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="JOB_WORK_DELETED",
        summary=f"Deleted Job Work '{entry.job_type}' ({entry_date_str}) Rs.{float(entry.total_amount or 0):.2f}",
    )

    for w in matched_wages:
        db.delete(w)

    before_state = {
        "job_type": entry.job_type,
        "quantity": entry.quantity,
        "price_per_unit": entry.price_per_unit,
        "total_amount": entry.total_amount,
        "date": entry_date_str,
        "employee_ids": entry.employee_ids,
    }
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="JOB_WORK_DELETED",
        entity_type="job_work_entries",
        entity_id=entry_id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
    )
    db.delete(entry)
    db.commit()
    return {"status": "deleted", "id": entry_id, "deleted_wage_records": len(matched_wages)}


@router.post("/employees/{employee_id}/advance")
def create_employee_advance(
    employee_id: int,
    payload: dict = Body(...),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.advances", "disburse")),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    """Creates an Employee Advance with single or multi-account payment splits and atomic Daily Ledger posting."""
    cached = IdempotencyGuard.check_or_reserve(
        x_idempotency_key, current_user.id, {"employee_id": employee_id, **payload}, tenant_id=company.id
    )
    if cached:
        return cached[1]

    emp_obj = db.query(models.Employee).filter(
        models.Employee.id == employee_id,
        or_(models.Employee.company_id == company.id, models.Employee.company_id.is_(None)),
    ).first()
    if not emp_obj:
        raise HTTPException(status_code=404, detail="Employee not found.")

    from services.ledger_cascade_service import _parse_date_str, _parse_dt
    from services.financial_period_service import ensure_period_open_for_date
    from services.multi_payment_service import (
        build_split_detail_json,
        normalize_and_validate_payment_splits,
        serialize_splits_public,
    )

    raw_splits = payload.get("payment_splits")
    amount = payload.get("amount")
    if (amount is None or float(amount or 0.0) <= 0) and isinstance(raw_splits, list) and raw_splits:
        amount = round(sum(float(s.get("amount") or 0.0) for s in raw_splits if isinstance(s, dict)), 2)
    else:
        amount = round(float(amount or 0.0), 2)
    if amount <= 0:
        raise HTTPException(status_code=400, detail="Advance amount must be greater than zero.")

    date_str = _parse_date_str(payload.get("date"))
    adv_dt = _parse_dt(date_str)
    ensure_period_open_for_date(db, company.id, date_str, action_label="record employee advance")

    normalized_splits = normalize_and_validate_payment_splits(
        db,
        company.id,
        expected_total=amount,
        payment_splits=raw_splits,
        fallback_account_id=payload.get("account_id") if payload.get("account_id") is not None else payload.get("payment_account_id"),
        fallback_account_name=payload.get("payment_account"),
        fallback_payment_mode=payload.get("payment_account_type") or payload.get("payment_mode") or "Cash",
        fallback_reference_no=payload.get("reference"),
    )
    LockManager.acquire_level4_accounts_sorted(
        db, models.Account, [s["payment_account_id"] for s in normalized_splits]
    )

    remarks = (payload.get("remarks") or "").strip() or None
    adv = models.WageRecord(
        company_id=company.id,
        employee_id=employee_id,
        date=adv_dt,
        description="Advance",
        amount=amount,
        is_paid=False,
        payroll_id=0,
        remarks=remarks,
    )
    db.add(adv)
    db.flush()

    emp_name = emp_obj.name or f"Emp ID: {employee_id}"
    now_iso = datetime.utcnow().isoformat()
    affected_accounts = set()
    for idx, sp in enumerate(normalized_splits):
        affected_accounts.add(sp["payment_account"])
        base_desc = f"Employee Advance - {emp_name}: {remarks}" if remarks else f"Employee Advance - {emp_name} (Emp ID: {employee_id})"
        desc = f"{base_desc} [{idx + 1}/{len(normalized_splits)}: {sp['payment_account']}]" if len(normalized_splits) > 1 else base_desc
        detail_json = build_split_detail_json(
            normalized_splits,
            base_detail={"employee_id": employee_id, "employee_name": emp_name, "wage_id": adv.id},
            split_group=f"HR_ADV_{adv.id}",
            split_index=idx,
        )
        off_id = f"HR_ADV_{adv.id}" if len(normalized_splits) == 1 else f"HR_ADV_{adv.id}_{idx}"
        db.add(models.Transaction(
            company_id=company.id,
            offline_id=off_id,
            txn_date=date_str,
            txn_type="Debit",
            module="HR",
            category="Advance",
            subcategory=sp["payment_mode"],
            detail=detail_json,
            amount=sp["amount"],
            payment_account=sp["payment_account"],
            related_record_id=adv.id,
            reference=sp.get("reference_no"),
            source_module="HR_PAYROLL",
            source_section="EMPLOYEE_ACCOUNT_LEDGER",
            source_record_id=adv.id,
            source_transaction_type="EMPLOYEE_ADVANCE",
            description=desc,
            remarks=remarks,
            created_at=now_iso,
            updated_at=now_iso,
        ))

    db.flush()
    for acc_nm in affected_accounts:
        _recalculate_account_balance(db, company.id, acc_nm)

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="EMPLOYEE_ADVANCE_CREATED",
        entity_type="wage_records",
        entity_id=adv.id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state={
            "employee_id": employee_id,
            "amount": amount,
            "date": date_str,
            "payment_splits": serialize_splits_public(normalized_splits),
            "remarks": remarks,
        },
    )
    db.commit()
    db.refresh(adv)
    res_payload = {
        "id": adv.id,
        "employee_id": adv.employee_id,
        "amount": adv.amount,
        "date": date_str,
        "remarks": adv.remarks,
        "payment_splits": serialize_splits_public(normalized_splits),
    }
    if x_idempotency_key:
        IdempotencyGuard.record_completed(
            x_idempotency_key, current_user.id, 200, res_payload, tenant_id=company.id
        )
    return res_payload


@router.put("/advances/{wage_id}")
def update_employee_advance(
    wage_id: int,
    payload: dict = Body(...),
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.advances", "disburse", fallback="hr.payroll.delete")),
    db: Session = Depends(get_tenant_db),
):
    """Updates an Employee Advance in Employee Account Ledger and syncs single or multi-split Daily Ledger rows."""
    adv = db.query(models.WageRecord).filter(
        models.WageRecord.id == wage_id,
        or_(models.WageRecord.company_id == company.id, models.WageRecord.company_id.is_(None)),
    ).first()
    if not adv:
        raise HTTPException(status_code=404, detail="Advance record not found")

    if (adv.description or "").strip() != "Advance":
        raise HTTPException(status_code=400, detail="Only standalone Advance disbursements can be modified via this endpoint.")

    raw_splits = payload.get("payment_splits")
    if isinstance(raw_splits, list) and raw_splits and "amount" not in payload:
        new_amount = round(sum(float(s.get("amount") or 0.0) for s in raw_splits if isinstance(s, dict)), 2)
    else:
        new_amount = round(float(payload.get("amount", adv.amount) or 0.0), 2)
    if new_amount <= 0:
        raise HTTPException(status_code=400, detail="Advance amount must be greater than 0.")

    if adv.payroll_id and int(adv.payroll_id) > 0 and abs(float(adv.amount or 0.0) - new_amount) > 0.01:
        existing_payroll = db.query(models.Payroll).filter(models.Payroll.id == int(adv.payroll_id)).first()
        if existing_payroll:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Cannot change amount of this Advance because it is settled inside Payroll #{existing_payroll.id}.",
            )

    from services.ledger_cascade_service import (
        _parse_date_str,
        _parse_dt,
    )
    from services.multi_payment_service import (
        build_split_detail_json,
        normalize_and_validate_payment_splits,
        serialize_splits_public,
        summarize_split_accounts,
    )

    date_str = _parse_date_str(payload.get("date") or adv.date)
    adv_dt = _parse_dt(date_str)
    old_state = {"amount": adv.amount, "date": str(adv.date)}

    adv.amount = new_amount
    adv.date = adv_dt
    if "remarks" in payload:
        adv.remarks = (payload.get("remarks") or "").strip() or None

    existing_txns = db.query(models.Transaction).filter(
        or_(models.Transaction.company_id == company.id, models.Transaction.company_id.is_(None)),
        models.Transaction.source_module == "HR_PAYROLL",
        models.Transaction.source_record_id == wage_id,
        models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
    ).order_by(models.Transaction.id.asc()).all()

    fallback_acc = (payload.get("payment_account") or "").strip() or (
        (existing_txns[0].payment_account if existing_txns else None) or "Cash"
    )
    normalized_splits = normalize_and_validate_payment_splits(
        db,
        company.id,
        expected_total=new_amount,
        payment_splits=raw_splits if isinstance(raw_splits, list) and raw_splits else None,
        fallback_account_id=payload.get("account_id") if payload.get("account_id") is not None else payload.get("payment_account_id"),
        fallback_account_name=fallback_acc,
        fallback_payment_mode=payload.get("payment_account_type") or payload.get("payment_mode") or "Cash",
        fallback_reference_no=payload.get("reference"),
    )

    emp_obj = db.query(models.Employee).filter(models.Employee.id == adv.employee_id).first()
    emp_name = emp_obj.name if emp_obj else f"Emp ID: {adv.employee_id}"
    remarks = (adv.remarks or "").strip()
    now_iso = datetime.utcnow().isoformat()

    affected_accounts = {
        (t.payment_account or "").strip() for t in existing_txns if (t.payment_account or "").strip()
    }
    for sp in normalized_splits:
        affected_accounts.add(sp["payment_account"])

    for idx, sp in enumerate(normalized_splits):
        base_desc = f"Employee Advance - {emp_name}: {remarks}" if remarks else f"Employee Advance - {emp_name} (Emp ID: {adv.employee_id})"
        desc = f"{base_desc} [{idx + 1}/{len(normalized_splits)}: {sp['payment_account']}]" if len(normalized_splits) > 1 else base_desc
        detail_json = build_split_detail_json(
            normalized_splits,
            base_detail={"employee_id": adv.employee_id, "employee_name": emp_name, "wage_id": wage_id},
            split_group=f"HR_ADV_{wage_id}",
            split_index=idx,
        )
        off_id = f"HR_ADV_{wage_id}" if len(normalized_splits) == 1 else f"HR_ADV_{wage_id}_{idx}"
        if idx < len(existing_txns):
            tx = existing_txns[idx]
            tx.offline_id = off_id
            tx.txn_date = date_str
            tx.amount = sp["amount"]
            tx.payment_account = sp["payment_account"]
            tx.subcategory = sp["payment_mode"]
            tx.reference = sp.get("reference_no") or tx.reference
            tx.detail = detail_json
            tx.description = desc
            tx.remarks = remarks or None
            tx.updated_at = now_iso
        else:
            db.add(models.Transaction(
                company_id=company.id,
                offline_id=off_id,
                txn_date=date_str,
                txn_type="Debit",
                module="HR",
                category="Advance",
                subcategory=sp["payment_mode"],
                detail=detail_json,
                amount=sp["amount"],
                payment_account=sp["payment_account"],
                related_record_id=wage_id,
                reference=sp.get("reference_no"),
                source_module="HR_PAYROLL",
                source_section="EMPLOYEE_ACCOUNT_LEDGER",
                source_record_id=wage_id,
                source_transaction_type="EMPLOYEE_ADVANCE",
                description=desc,
                remarks=remarks or None,
                created_at=now_iso,
                updated_at=now_iso,
            ))
    for stale in existing_txns[len(normalized_splits):]:
        db.delete(stale)

    db.flush()
    for acc_nm in affected_accounts:
        _recalculate_account_balance(db, company.id, acc_nm)

    payment_account_summary = summarize_split_accounts(normalized_splits)
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="EMPLOYEE_ADVANCE_UPDATED",
        entity_type="wage_records",
        entity_id=wage_id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=old_state,
        after_state={
            "amount": new_amount,
            "date": date_str,
            "payment_account": payment_account_summary,
            "payment_splits": serialize_splits_public(normalized_splits),
            "remarks": remarks,
        },
    )
    db.commit()
    db.refresh(adv)
    return {
        "id": adv.id,
        "employee_id": adv.employee_id,
        "amount": adv.amount,
        "date": date_str,
        "payment_account": payment_account_summary,
        "payment_splits": serialize_splits_public(normalized_splits),
        "remarks": adv.remarks,
    }


@router.delete("/advances/{wage_id}")
def delete_employee_advance(
    wage_id: int,
    company: models.Company = Depends(get_current_company),
    current_user: models.User = Depends(require_permission("hr.advances", "delete", fallback="hr.advances.disburse")),
    db: Session = Depends(get_tenant_db),
):
    """Deletes an Employee Advance from Employee Account Ledger and its linked Daily Ledger entry."""
    adv = db.query(models.WageRecord).filter(
        models.WageRecord.id == wage_id,
        or_(models.WageRecord.company_id == company.id, models.WageRecord.company_id.is_(None)),
    ).first()
    if not adv:
        raise HTTPException(status_code=404, detail="Advance record not found")

    if (adv.description or "").strip() != "Advance":
        raise HTTPException(status_code=400, detail="Only standalone Advance disbursements can be deleted via this endpoint.")
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, company.id, adv.date, action_label="delete employee advance")

    from services.ledger_cascade_service import (
        delete_linked_ledger_transactions,
        validate_and_unlink_advance_from_payroll,
    )

    validate_and_unlink_advance_from_payroll(db, current_user, adv)

    from services.audit_recycle_service import archive_to_recycle_bin
    adv_txns = db.query(models.Transaction).filter(
        models.Transaction.company_id == company.id,
        models.Transaction.source_module == "HR_PAYROLL",
        models.Transaction.source_record_id == wage_id,
        models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
    ).all()
    emp_obj = db.query(models.Employee).filter(models.Employee.id == adv.employee_id).first()
    emp_lbl = emp_obj.name if emp_obj else f"Emp #{adv.employee_id}"
    archive_to_recycle_bin(
        db,
        entity_type="wage_records",
        entity_id=wage_id,
        parent_record=adv,
        children={"transactions": adv_txns},
        actor=current_user,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="EMPLOYEE_ADVANCE_DELETED",
        summary=f"Deleted Employee Advance #{wage_id} for {emp_lbl} Rs.{float(adv.amount or 0):.2f}",
    )

    deleted_txn_ids = delete_linked_ledger_transactions(
        db,
        company.id,
        source_modules=("HR_PAYROLL",),
        record_ids=[wage_id],
        module_names=("HR", "Payroll", "HR & Payroll"),
        source_txn_types=("EMPLOYEE_ADVANCE",),
    )

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="EMPLOYEE_ADVANCE_DELETED",
        entity_type="wage_records",
        entity_id=wage_id,
        company_id=company.id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state={
            "employee_id": adv.employee_id,
            "amount": adv.amount,
            "date": str(adv.date),
        },
    )
    db.delete(adv)
    db.commit()
    return {"status": "deleted", "id": wage_id, "deleted_ledger_transactions": deleted_txn_ids}


