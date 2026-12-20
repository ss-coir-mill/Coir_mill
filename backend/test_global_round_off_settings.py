import os
import sys
from datetime import datetime
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from services.rounding_service import apply_round_off, get_company_round_off_settings
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_global_round_off.db"
_ro_engine = create_engine(
    f"sqlite:///{SCRATCH_DB.as_posix()}",
    connect_args={"check_same_thread": False},
)
_RoSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=_ro_engine)

client = TestClient(app)


def _get_ro_db():
    db = _RoSessionLocal()
    try:
        yield db
    finally:
        db.close()


@pytest.fixture(scope="module")
def ro_env():
    prev_tenant = app.dependency_overrides.get(get_tenant_db)
    prev_reg = app.dependency_overrides.get(get_registry_db)
    prev_db = app.dependency_overrides.get(database.get_db)
    app.dependency_overrides[get_tenant_db] = _get_ro_db
    app.dependency_overrides[get_registry_db] = _get_ro_db
    app.dependency_overrides[database.get_db] = _get_ro_db

    if SCRATCH_DB.exists():
        _ro_engine.dispose()
        SCRATCH_DB.unlink()

    models.Base.metadata.create_all(bind=_ro_engine)
    db = _RoSessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=9701, org_name="RO Org", code="ROO", is_active=True)
        db.add(org)
        db.commit()

        comp = models.Company(id=9801, name="RO Coir Mill", organization_id=9701, status="Active", is_active=True)
        db.add(comp)
        db.commit()

        sys_user = models.User(
            id=9901,
            username="ro_superadmin",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
        )
        org_user = models.User(
            id=9902,
            username="ro_manager",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="Admin",
            organization_id=9701,
            company_id=9801,
            is_global_admin=False,
            is_active=True,
        )
        basic_hr = models.User(
            id=9903,
            username="ro_hr_clerk",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="User",
            organization_id=9701,
            company_id=9801,
            is_global_admin=False,
            is_active=True,
        )
        db.add_all([sys_user, org_user, basic_hr])
        db.flush()

        hr_role = models.Role(
            name="RO HR Clerk",
            code="RO_HR_CLERK",
            scope="company",
            organization_id=9701,
            is_active=True,
            status="Active",
        )
        db.add(hr_role)
        db.flush()
        for code in ("hr.employees.view", "hr.employees.create", "hr.employees.edit", "hr.payroll.view", "hr.payroll.calculate"):
            p = db.query(models.Permission).filter(models.Permission.permission_code == code).first()
            if p:
                db.add(models.RolePermission(role_id=hr_role.id, permission_id=p.id))
        db.add(models.UserRole(user_id=9903, role_id=hr_role.id, company_id=9801, is_active=True))
        db.commit()
    finally:
        db.close()

    sys_headers = {"Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_superadmin', 'user_id': 9901, 'role': 'SuperAdmin'})}", "X-Company-ID": "9801"}
    mgr_headers = {"Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_manager', 'user_id': 9902, 'role': 'Admin'})}", "X-Company-ID": "9801"}
    clerk_headers = {"Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_hr_clerk', 'user_id': 9903, 'role': 'User'})}", "X-Company-ID": "9801"}

    yield {"sys": sys_headers, "mgr": mgr_headers, "clerk": clerk_headers}

    app.dependency_overrides.clear()
    if prev_tenant is not None:
        app.dependency_overrides[get_tenant_db] = prev_tenant
    if prev_reg is not None:
        app.dependency_overrides[get_registry_db] = prev_reg
    if prev_db is not None:
        app.dependency_overrides[database.get_db] = prev_db
    _ro_engine.dispose()
    if SCRATCH_DB.exists():
        SCRATCH_DB.unlink()


def test_apply_round_off_all_eight_modes():
    assert apply_round_off(123.74, "none") == 123.74
    assert apply_round_off(123.74, "editable") == 123.74
    assert apply_round_off(12.49, "normal") == 12.0
    assert apply_round_off(12.50, "normal") == 13.0
    assert apply_round_off(12.01, "ceiling") == 13.0
    assert apply_round_off(12.99, "floor") == 12.0
    assert apply_round_off(-12.01, "floor") == -13.0
    assert apply_round_off(12.49, "nearest_5") == 10.0
    assert apply_round_off(12.50, "nearest_5") == 15.0
    assert apply_round_off(14.99, "nearest_10") == 10.0
    assert apply_round_off(15.00, "nearest_10") == 20.0
    # Deterministic two-step: clean -> nearest ₹5 -> nearest ₹10 (₹5 midpoint -> ₹10)
    assert apply_round_off(12.49, "nearest_5_then_10") == 10.0
    assert apply_round_off(12.50, "nearest_5_then_10") == 20.0
    assert apply_round_off(17.49, "nearest_5_then_10") == 20.0


def test_global_round_off_config_and_hr_payroll_application_and_historical_preservation(ro_env):
    sys_h = ro_env["sys"]
    clerk_h = ro_env["clerk"]

    # 1. Configure Global Round-Off Settings via SuperAdmin:
    #    - Conversion Rate: nearest_5 (e.g. 995 / 8 = 124.375 -> 125.0)
    #    - Permission Deduction: nearest_5_then_10 (e.g. 2 hrs * 125 = 250 -> 250, or 1 hr * 125? test 122.5 -> 125 -> 130)
    #    - Final Net Salary: nearest_10
    res_g = client.put(
        "/global-format-settings",
        json={
            "date_format": "dd/MM/yyyy",
            "currency_symbol": "₹",
            "currency_code": "INR",
            "preferences": {
                "round_off_conversion_rate": "nearest_5",
                "round_off_permission_deduction": "nearest_10",
                "round_off_final_net_salary": "nearest_10",
                "round_off_purchase_total": "nearest_5_then_10",
                "round_off_sales_total": "ceiling",
            },
        },
        headers=sys_h,
    )
    assert res_g.status_code == 200, res_g.text
    prefs = res_g.json()["preferences"]
    assert prefs["round_off_conversion_rate"] == "nearest_5"
    assert prefs["round_off_permission_deduction"] == "nearest_10"
    assert prefs["round_off_final_net_salary"] == "nearest_10"
    assert prefs["round_off_purchase_total"] == "nearest_5_then_10"
    assert prefs["round_off_sales_total"] == "ceiling"

    db = _RoSessionLocal()
    try:
        resolved = get_company_round_off_settings(db, 9801)
        assert resolved["round_off_conversion_rate"] == "nearest_5"
        assert resolved["round_off_sales_total"] == "ceiling"
    finally:
        db.close()

    # 2. HR Conversion Rate Preview follows Global Setting (995 / 8 = 124.375 -> nearest_5 = 125.0)
    conv_res = client.get(
        "/hr/conversion-rate/preview?wage_type=Daily&wage_rate=995&daily_working_hours=8",
        headers=clerk_h,
    )
    assert conv_res.status_code == 200, conv_res.text
    assert conv_res.json()["conversion_rate"] == 125.0

    # 3. Create Employee + Attendance with Permission Hours and calculate Payroll:
    #    Daily 995/day, 8 hrs, conv_rate = 125/hr.
    #    Worked 1 day (Present, 8 hrs) with 1 hr permission -> raw_perm = 125 -> nearest_10(125) = 130.0
    #    Pre-deduction earned = 995.0 -> net before net rounding = 995 - 130 = 865.0 -> nearest_10(865) = 870.0
    emp_res = client.post(
        "/hr/employees",
        json={"name": "Round Off Worker", "wage_type": "Daily", "wage_rate": 995.0, "daily_working_hours": 8.0},
        headers=sys_h,
    )
    assert emp_res.status_code in (200, 201), emp_res.text
    emp_id = emp_res.json()["id"]
    assert emp_res.json()["calculated_permission_rate"] == 125.0

    db = _RoSessionLocal()
    try:
        db.add(
            models.Attendance(
                company_id=9801,
                employee_id=emp_id,
                date=datetime(2026, 12, 10),
                status="Present",
                hours_worked=8.0,
                permission_hours=1.0,
                permission_reason="Clinic",
            )
        )
        db.commit()
    finally:
        db.close()

    calc_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-10", "to_date": "2026-12-10", "employee_ids": [emp_id]},
        headers=sys_h,
    )
    assert calc_res.status_code in (200, 201), calc_res.text
    pr = calc_res.json()[0]
    assert pr["permission_deduction"] == 130.0
    assert pr["net_salary"] == 870.0

    # 4. Changing Global Round-Off Settings later MUST NOT corrupt already-saved historical payroll record!
    #    Also test Editable Conversion Rate allowing HR Clerk without override_conversion_rate!
    res_g2 = client.put(
        "/global-format-settings",
        json={
            "date_format": "dd/MM/yyyy",
            "currency_symbol": "₹",
            "currency_code": "INR",
            "preferences": {
                "round_off_conversion_rate": "editable",
                "round_off_permission_deduction": "floor",
                "round_off_final_net_salary": "floor",
            },
        },
        headers=sys_h,
    )
    assert res_g2.status_code == 200, res_g2.text

    # Historical saved payroll retains net_salary == 870.0 & permission_deduction == 130.0
    hist_res = client.get("/hr/payroll", headers=sys_h)
    assert hist_res.status_code == 200
    saved_row = next(r for r in hist_res.json() if r["id"] == pr["id"])
    assert saved_row["net_salary"] == 870.0
    assert saved_row["permission_deduction"] == 130.0

    # When Conversion Rate is set to 'editable', HR clerk can directly specify custom non-zero rate
    emp2_res = client.post(
        "/hr/employees",
        json={
            "name": "Editable Rate Worker",
            "wage_type": "Daily",
            "wage_rate": 800.0,
            "daily_working_hours": 8.0,
            "permission_rate_mode": "manual",
            "permission_rate": 111.5,
        },
        headers=clerk_h,
    )
    assert emp2_res.status_code in (200, 201), emp2_res.text
    assert emp2_res.json()["permission_rate"] == 111.5
