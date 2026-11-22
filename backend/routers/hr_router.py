from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
from datetime import datetime
import models, schemas, database, auth
from tenant_db_manager import get_tenant_db
from rbac import require_permission
from services.lock_manager import LockManager
from services.tenant_guard import TenantGuard
from services.governance_guard import (
    VerificationLockGuard,
    GovernanceAuditHook,
    SoDGuard
)

router = APIRouter(prefix="/hr", tags=["hr"])

def _ensure_default_wage_types(db: Session, company_id: int):
    existing = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, models.AppConfiguration.category == "Wage Type").all()
    if not existing:
        defaults = ["Hourly", "Daily", "Monthly"]
        for d in defaults:
            db.add(models.AppConfiguration(company_id=company_id, category="Wage Type", name=d, status="Active"))
        db.commit()

def _ensure_default_working_hours(db: Session, company_id: int):
    existing_hours = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, 
        models.AppConfiguration.category == "System Settings",
        models.AppConfiguration.name == "Standard Working Hours/Day"
    ).first()
    if not existing_hours:
        db.add(models.AppConfiguration(
            company_id=company_id, category="System Settings", name="Standard Working Hours/Day", description="8", status="Active"
        ))
    
    existing_days = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, 
        models.AppConfiguration.category == "System Settings",
        models.AppConfiguration.name == "Working Days/Month"
    ).first()
    if not existing_days:
        db.add(models.AppConfiguration(
            company_id=company_id, category="System Settings", name="Working Days/Month", description="26", status="Active"
        ))
    
    if not existing_hours or not existing_days:
        db.commit()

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
@router.post("/employees", response_model=schemas.Employee)
def create_employee(emp: schemas.EmployeeCreate, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "create")), db: Session = Depends(get_tenant_db)):
    if not emp.wage_type or emp.wage_type.strip() == "":
        raise HTTPException(status_code=400, detail="Wage Type is required")
    if emp.wage_rate is None or emp.wage_rate <= 0:
        raise HTTPException(status_code=400, detail="Wage Rate must be greater than 0")
    
    db_emp = models.Employee(company_id=company_id, **emp.dict())
    db.add(db_emp)
    db.commit()
    db.refresh(db_emp)
    return db_emp

@router.get("/employees", response_model=list[schemas.Employee])
def get_employees(company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read")), db: Session = Depends(get_tenant_db)):
    return db.query(models.Employee).filter(models.Employee.company_id == company_id).all()

@router.get("/employees/{employee_id}", response_model=schemas.Employee)
def get_employee(employee_id: int, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read")), db: Session = Depends(get_tenant_db)):
    emp = db.query(models.Employee).filter(models.Employee.company_id == company_id, models.Employee.id == employee_id).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")
    return emp

@router.put("/employees/{employee_id}", response_model=schemas.Employee)
def update_employee(employee_id: int, emp_update: schemas.EmployeeUpdate, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "update")), db: Session = Depends(get_tenant_db)):
    emp = db.query(models.Employee).filter(models.Employee.company_id == company_id, models.Employee.id == employee_id).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")
    
    update_data = emp_update.dict(exclude_unset=True)
    if "wage_type" in update_data:
        if not update_data["wage_type"] or update_data["wage_type"].strip() == "":
            raise HTTPException(status_code=400, detail="Wage Type is required")
    if "wage_rate" in update_data:
        if update_data["wage_rate"] is None or update_data["wage_rate"] <= 0:
            raise HTTPException(status_code=400, detail="Wage Rate must be greater than 0")

    for key, value in update_data.items():
        setattr(emp, key, value)
    db.commit()
    db.refresh(emp)
    return emp

@router.delete("/employees/{employee_id}")
def delete_employee(employee_id: int, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "delete")), db: Session = Depends(get_tenant_db)):
    emp = db.query(models.Employee).filter(models.Employee.company_id == company_id, models.Employee.id == employee_id).first()
    if not emp:
        raise HTTPException(status_code=404, detail="Employee not found")
    db.delete(emp)
    db.commit()
    return {"status": "deleted"}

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
@router.get("/attendance", response_model=list[schemas.Attendance])
def get_attendance(date_str: str = None, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read")), db: Session = Depends(get_tenant_db)):
    query = db.query(models.Attendance)
    if date_str:
        try:
            target_date = datetime.strptime(date_str, "%Y-%m-%d").date()
            query = query.filter(models.Attendance.date >= target_date, models.Attendance.date < target_date.replace(day=target_date.day + 1))
        except Exception:
            pass
    return query.all()

@router.post("/attendance", response_model=schemas.Attendance)
def create_attendance(att: schemas.AttendanceCreate, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "create")), db: Session = Depends(get_tenant_db)):
    att_data = att.dict()
    # Issue 1: Zero out permission hours and hours worked if Absent
    if att.status == "Absent":
        att_data['permission_hours'] = 0.0
        att_data['permission_reason'] = None
        att_data['hours_worked'] = 0.0

    db_att = models.Attendance(company_id=company_id, **att_data)
    db.add(db_att)
    
    # Auto-calculate wage for Hourly or Daily worker if marked Present
    emp = db.query(models.Employee).filter(models.Employee.company_id == company_id, models.Employee.id == att.employee_id).first()
    if emp:
        wage_rate = emp.wage_rate or 0.0
        if emp.wage_type == "Hourly" and att.status == "Present" and att.hours_worked > 0:
            wage_amount = att.hours_worked * wage_rate
            date_fmt = att.date.strftime("%Y-%m-%d") if att.date else "Today"
            wage = models.WageRecord(
                employee_id=emp.id,
                date=att.date or datetime.utcnow(),
                description=f"Hourly Wage: {att.hours_worked} hrs @ ₹{wage_rate}/hr ({date_fmt})",
                amount=wage_amount,
                is_paid=False
            )
            db.add(wage)
        elif emp.wage_type == "Daily" and att.status in ["Present", "Half Day"]:
            rate_mult = 1.0 if att.status == "Present" else 0.5
            wage_amount = wage_rate * rate_mult
            date_fmt = att.date.strftime("%Y-%m-%d") if att.date else "Today"
            wage = models.WageRecord(
                employee_id=emp.id,
                date=att.date or datetime.utcnow(),
                description=f"Daily Wage ({att.status}) @ ₹{wage_rate} ({date_fmt})",
                amount=wage_amount,
                is_paid=False
            )
            db.add(wage)

    db.commit()
    db.refresh(db_att)
    return db_att

# --- Payroll Processing Logic ---
@router.post("/payroll/calculate", response_model=list[schemas.Payroll])
def calculate_payroll(req: schemas.PayrollCreate, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "create")), db: Session = Depends(get_tenant_db)):
    from_date = req.from_date
    to_date = req.to_date
    create_date = datetime.utcnow().strftime("%Y-%m-%d")

    employees = db.query(models.Employee).filter(models.Employee.company_id == company_id).all()
    created_payrolls = []

    _ensure_default_working_hours(db, company_id)
    
    # Fetch settings
    std_hours_cfg = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, 
        models.AppConfiguration.category == "System Settings",
        models.AppConfiguration.name == "Standard Working Hours/Day"
    ).first()
    std_hours = float(std_hours_cfg.description) if std_hours_cfg and std_hours_cfg.description else 8.0

    std_days_cfg = db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == company_id, 
        models.AppConfiguration.category == "System Settings",
        models.AppConfiguration.name == "Working Days/Month"
    ).first()
    std_days = float(std_days_cfg.description) if std_days_cfg and std_days_cfg.description else 26.0

    for emp in employees:
        wage_type = emp.wage_type or "Daily"
        wage_rate = emp.wage_rate or 0.0

        # Query attendances in range
        try:
            d_from = datetime.strptime(from_date, "%Y-%m-%d")
            d_to = datetime.strptime(f"{to_date} 23:59:59", "%Y-%m-%d %H:%M:%S")
            attendances = db.query(models.Attendance).filter(models.Attendance.company_id == company_id, 
                models.Attendance.employee_id == emp.id,
                models.Attendance.date >= d_from,
                models.Attendance.date <= d_to
            ).all()
        except Exception:
            attendances = []

        payable_hours = 0.0
        payable_days = 0.0
        base_wage = 0.0
        total_permission_hours = 0.0

        if wage_type == "Hourly":
            hourly_rate = wage_rate
            for att in attendances:
                if att.status == "Present" and att.hours_worked > 0:
                    payable_hours += att.hours_worked
                if att.status != "Absent" and att.permission_hours and att.permission_hours > 0:
                    total_permission_hours += att.permission_hours
            base_wage = round(wage_rate * payable_hours, 2)
        elif wage_type == "Daily":
            hourly_rate = wage_rate / std_hours if std_hours > 0 else 0
            for att in attendances:
                if att.status == "Present":
                    payable_days += 1.0
                elif att.status == "Half Day":
                    payable_days += 0.5
                if att.status != "Absent" and att.permission_hours and att.permission_hours > 0:
                    total_permission_hours += att.permission_hours
            base_wage = round(wage_rate * payable_days, 2)
        elif wage_type == "Monthly":
            hourly_rate = (wage_rate / std_days) / std_hours if (std_days > 0 and std_hours > 0) else 0
            for att in attendances:
                if att.status == "Present":
                    payable_days += 1.0
                if att.status != "Absent" and att.permission_hours and att.permission_hours > 0:
                    total_permission_hours += att.permission_hours
            base_wage = round(wage_rate, 2)
        else:
            hourly_rate = 0.0
            for att in attendances:
                if att.status != "Absent" and att.permission_hours and att.permission_hours > 0:
                    total_permission_hours += att.permission_hours
            base_wage = round(wage_rate, 2)

        # Allowances (e.g. from job work or other wage records)
        allowances = 0.0
        # Deductions (e.g. advance deductions)
        
        permission_deduction = round(total_permission_hours * hourly_rate, 2)
        deductions = permission_deduction

        gross_salary = round(base_wage + allowances, 2)
        net_salary = round(gross_salary - deductions, 2)

        # Skip employees with 0 wage rate and no activity
        if gross_salary <= 0 and wage_rate <= 0:
            continue

        payroll = models.Payroll(
            employee_id=emp.id,
            from_date=from_date,
            to_date=to_date,
            create_date=create_date,
            wage_type=wage_type,
            wage_rate=wage_rate,
            payable_hours=payable_hours,
            payable_days=payable_days,
            base_wage=base_wage,
            attendance_salary=base_wage,
            jobwork_salary=allowances,
            gross_salary=gross_salary,
            allowances=allowances,
            deductions=deductions,
            advance_deduction=0.0,
            net_salary=net_salary,
            paid_amount=0.0,
            balance=net_salary,
            status="Unpaid",
            permission_hours=total_permission_hours,
            hourly_based_salary=hourly_rate,
            permission_deduction=permission_deduction
        )
        db.add(payroll)
        db.commit()
        db.refresh(payroll)

        # Add wage record for salary
        desc = ""
        if wage_type == "Hourly":
            desc = f"Hourly Wage: {payable_hours:.1f} hrs @ ₹{wage_rate:.0f}/hr ({from_date} to {to_date})"
        elif wage_type == "Daily":
            desc = f"Daily Wage: {payable_days:.1f} days @ ₹{wage_rate:.0f}/day ({from_date} to {to_date})"
        elif wage_type == "Monthly":
            desc = f"Monthly Wage: ₹{wage_rate:.0f}/month ({from_date} to {to_date})"
        else:
            desc = f"Wage ({wage_type}): ₹{base_wage:.0f} ({from_date} to {to_date})"

        wage_rec = models.WageRecord(
            employee_id=emp.id,
            date=datetime.utcnow(),
            description=desc,
            amount=base_wage,
            is_paid=False,
            payroll_id=payroll.id
        )
        db.add(wage_rec)
        db.commit()

        created_payrolls.append(payroll)

    return created_payrolls

@router.get("/payroll", response_model=list[schemas.Payroll])
def get_payrolls(company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read")), db: Session = Depends(get_tenant_db)):
    return db.query(models.Payroll).filter(models.Payroll.company_id == company_id).order_by(models.Payroll.create_date.desc(), models.Payroll.id.desc()).all()

@router.get("/payroll/{payroll_id}", response_model=schemas.Payroll)
def get_payroll(payroll_id: int, company_id: int = Depends(auth.get_current_company_id), current_user: models.User = Depends(require_permission("hr", "read")), db: Session = Depends(get_tenant_db)):
    p = db.query(models.Payroll).filter(models.Payroll.company_id == company_id, models.Payroll.id == payroll_id).first()
    if not p:
        raise HTTPException(status_code=404, detail="Payroll not found")
    return p


