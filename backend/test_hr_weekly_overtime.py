import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(os.environ.get("TEST_WEEKLY_OT_DB", Path(__file__).parent / ".pytest_weekly_ot.db"))
os.environ.setdefault("DATABASE_URL", f"sqlite:///{SCRATCH_DB.as_posix()}")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("ENV", "testing")

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from tenant_db_manager import get_tenant_db

client = TestClient(app)


@pytest.fixture(scope="module")
def weekly_ot_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
            models.WageRecord,
            models.Payroll,
            models.Attendance,
            models.Employee,
            models.AppConfiguration,
            models.UserRole,
            models.RolePermission,
            models.Role,
            models.User,
            models.Company,
            models.Organization,
        ):
            db.query(tbl).delete()
        db.commit()

        org = models.Organization(organization_id=9501, org_name="Weekly OT Org", code="WOTO", is_active=True)
        db.add(org)
        db.commit()

        comp = models.Company(id=9601, name="Weekly OT Mill", organization_id=9501, status="Active", is_active=True)
        db.add(comp)
        db.commit()

        role = models.Role(
            name="Weekly OT Admin",
            code="WOT_ADMIN",
            scope="company",
            organization_id=9501,
            company_id=9601,
            status="Active",
            is_active=True,
        )
        db.add(role)
        db.commit()

        for code in (
            "hr.employees.view",
            "hr.employees.create",
            "hr.employees.edit",
            "hr.employees.configure_compensation",
            "hr.employees.override_conversion_rate",
            "hr.attendance.view",
            "hr.attendance.mark",
            "hr.attendance.permission_entry",
            "hr.attendance.adjust_salary",
            "hr.payroll.view",
            "hr.payroll.calculate",
        ):
            perm = db.query(models.Permission).filter(models.Permission.permission_code == code).first()
            assert perm is not None
            db.add(models.RolePermission(role_id=role.id, permission_id=perm.id))
        db.commit()

        pwd = auth.get_password_hash("TestPass123!")
        user = models.User(
            id=9701,
            username="wot_manager",
            hashed_password=pwd,
            role="Manager",
            organization_id=9501,
            company_id=9601,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add(user)
        db.commit()

        db.add(
            models.UserRole(
                user_id=user.id,
                role_id=role.id,
                organization_id=9501,
                company_id=9601,
                is_org_admin=False,
                is_active=True,
                status="Active",
            )
        )
        db.commit()

        token = auth.create_access_token({"sub": user.username})
        invalidate_permissions_cache()
        yield {"token": token, "company_id": 9601}
    finally:
        app.dependency_overrides.pop(get_tenant_db, None)
        db.close()


def _headers(env):
    return {"Authorization": f"Bearer {env['token']}", "X-Company-ID": str(env["company_id"])}


def test_weekly_wage_type_and_settings_seeded(weekly_ot_env):
    r_wt = client.get("/hr/wage-types", headers=_headers(weekly_ot_env))
    assert r_wt.status_code == 200, r_wt.text
    names = {row["name"] for row in r_wt.json()}
    assert {"Hourly", "Daily", "Weekly", "Monthly"}.issubset(names)


def test_weekly_permission_rate_payroll(weekly_ot_env):
    hdrs = _headers(weekly_ot_env)

    # 1. Weekly Present employee: ₹4800/week, custom permission_rate ₹120/hr
    r_emp_wk_present = client.post(
        "/hr/employees",
        json={
            "name": "Weekly Active",
            "designation": "Operator",
            "phone": "9000001001",
            "wage_type": "Weekly",
            "wage_rate": 4800.0,
            "permission_rate": 120.0,
        },
        headers=hdrs,
    )
    assert r_emp_wk_present.status_code == 200, r_emp_wk_present.text
    emp_wk_present = r_emp_wk_present.json()

    # 2. Weekly Absent employee: ₹4800/week, only Absent marked -> base_wage = 0
    r_emp_wk_absent = client.post(
        "/hr/employees",
        json={
            "name": "Weekly Absent",
            "designation": "Helper",
            "phone": "9000001002",
            "wage_type": "Weekly",
            "wage_rate": 4800.0,
        },
        headers=hdrs,
    )
    assert r_emp_wk_absent.status_code == 200, r_emp_wk_absent.text
    emp_wk_absent = r_emp_wk_absent.json()

    # 3. Daily employee (₹800/day -> ₹100/hr)
    r_emp_daily = client.post(
        "/hr/employees",
        json={
            "name": "Daily Worker",
            "designation": "Fitter",
            "phone": "9000001003",
            "wage_type": "Daily",
            "wage_rate": 800.0,
            "permission_rate": 100.0,
        },
        headers=hdrs,
    )
    assert r_emp_daily.status_code == 200, r_emp_daily.text
    emp_daily = r_emp_daily.json()

    # Attendance entries for 2026-03-02 .. 2026-03-07 (Monday..Saturday = 6 working days; Mar 1 is Sunday):
    # Weekly Active: Present all 6 days + 2h permission on Mar 2 (-240) -> 6 * 800 - 240 = 4560
    r_a1 = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_wk_present["id"],
            "date": "2026-03-02T09:00:00",
            "status": "Present",
            "permission_hours": 2.0,
            "permission_reason": "Personal",
        },
        headers=hdrs,
    )
    assert r_a1.status_code == 200, r_a1.text
    for dt_str in ("2026-03-03", "2026-03-04", "2026-03-05", "2026-03-06", "2026-03-07"):
        assert (
            client.post(
                "/hr/attendance",
                json={"employee_id": emp_wk_present["id"], "date": f"{dt_str}T09:00:00", "status": "Present"},
                headers=hdrs,
            ).status_code
            == 200
        )

    # Weekly Absent: Absent -> permission_hours forced to 0
    r_a2 = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_wk_absent["id"],
            "date": "2026-03-02T09:00:00",
            "status": "Absent",
            "permission_hours": 2.0,
        },
        headers=hdrs,
    )
    assert r_a2.status_code == 200, r_a2.text
    assert r_a2.json()["permission_hours"] == 0.0

    # Daily Worker: 2 days Present * 800 = 1600, Permission: 1h * 100 = 100
    # Net = 1600 - 100 = 1500
    assert client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_daily["id"],
            "date": "2026-03-02T09:00:00",
            "status": "Present",
            "permission_hours": 1.0,
        },
        headers=hdrs,
    ).status_code == 200

    assert client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_daily["id"],
            "date": "2026-03-03T09:00:00",
            "status": "Present",
        },
        headers=hdrs,
    ).status_code == 200

    # Calculate payroll
    r_pay = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-03-01", "to_date": "2026-03-07"},
        headers=hdrs,
    )
    assert r_pay.status_code == 200, r_pay.text
    by_emp = {p["employee_id"]: p for p in r_pay.json()}

    p_wk = by_emp[emp_wk_present["id"]]
    assert p_wk["wage_type"] == "Weekly"
    assert p_wk["base_wage"] == pytest.approx(4800.0)
    assert p_wk["permission_deduction"] == pytest.approx(240.0)
    assert p_wk["attendance_salary"] == pytest.approx(4560.0)
    assert p_wk["gross_salary"] == pytest.approx(4560.0)
    assert p_wk["net_salary"] == pytest.approx(4560.0)

    p_wk_abs = by_emp[emp_wk_absent["id"]]
    assert p_wk_abs["base_wage"] == pytest.approx(0.0)
    assert p_wk_abs["net_salary"] == pytest.approx(0.0)

    p_daily = by_emp[emp_daily["id"]]
    assert p_daily["base_wage"] == pytest.approx(1600.0)
    assert p_daily["permission_deduction"] == pytest.approx(100.0)
    assert p_daily["attendance_salary"] == pytest.approx(1500.0)
    assert p_daily["gross_salary"] == pytest.approx(1500.0)
    assert p_daily["net_salary"] == pytest.approx(1500.0)
