import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(os.environ.get("TEST_HR_ENH_DB", Path(__file__).parent / ".pytest_hr_enhancements.db"))
if SCRATCH_DB.exists():
    SCRATCH_DB.unlink()

os.environ["DATABASE_URL"] = f"sqlite:///{SCRATCH_DB.as_posix()}"
os.environ["ALLOW_SQLITE"] = "1"
os.environ["ENV"] = "testing"

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from tenant_db_manager import get_tenant_db

client = TestClient(app)


def _grant_role_perms(db, role_id: int, codes: list[str]):
    for code in codes:
        perm = db.query(models.Permission).filter(models.Permission.permission_code == code).first()
        assert perm is not None, f"Missing permission {code}"
        db.add(models.RolePermission(role_id=role_id, permission_id=perm.id))
    db.commit()


@pytest.fixture(scope="module")
def hr_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=9801, org_name="HR Enh Org", code="HRE", is_active=True)
        db.add(org)
        db.commit()

        comp = models.Company(id=9901, name="Coir Mill Alpha", organization_id=9801, status="Active", is_active=True)
        db.add(comp)
        db.commit()

        # Role 1: Full HR Admin
        r_admin = models.Role(
            name="HR Full Admin",
            code="HR_FULL_ADMIN",
            scope="company",
            organization_id=9801,
            company_id=9901,
            status="Active",
            is_active=True,
        )
        # Role 2: Basic Attendance & View Clerk (NO comp config, NO rate override, NO perm entry, NO salary adjustment)
        r_basic = models.Role(
            name="HR Basic Clerk",
            code="HR_BASIC_CLERK",
            scope="company",
            organization_id=9801,
            company_id=9901,
            status="Active",
            is_active=True,
        )
        db.add_all([r_admin, r_basic])
        db.commit()

        _grant_role_perms(
            db,
            r_admin.id,
            [
                "hr.employees.view",
                "hr.employees.create",
                "hr.employees.edit",
                "hr.employees.delete",
                "hr.employees.configure_compensation",
                "hr.employees.override_conversion_rate",
                "hr.attendance.view",
                "hr.attendance.mark",
                "hr.attendance.permission_entry",
                "hr.attendance.adjust_salary",
                "hr.holidays.view",
                "hr.holidays.create",
                "hr.holidays.edit",
                "hr.holidays.delete",
                "hr.payroll.view",
                "hr.payroll.calculate",
                "hr.payroll.disburse",
            ],
        )
        _grant_role_perms(
            db,
            r_basic.id,
            [
                "hr.employees.view",
                "hr.employees.create",
                "hr.employees.edit",
                "hr.attendance.view",
                "hr.attendance.mark",
            ],
        )

        pwd = auth.get_password_hash("TestPass123!")
        u_admin = models.User(
            id=9811,
            username="hr_admin_user",
            hashed_password=pwd,
            role="Admin",
            organization_id=9801,
            company_id=9901,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_basic = models.User(
            id=9812,
            username="hr_basic_clerk",
            hashed_password=pwd,
            role="Supervisor",
            organization_id=9801,
            company_id=9901,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([u_admin, u_basic])
        db.commit()

        db.add_all([
            models.UserRole(
                user_id=u_admin.id, role_id=r_admin.id, organization_id=9801, company_id=9901, is_active=True, status="Active"
            ),
            models.UserRole(
                user_id=u_basic.id, role_id=r_basic.id, organization_id=9801, company_id=9901, is_active=True, status="Active"
            ),
        ])
        db.commit()

        invalidate_permissions_cache()
        yield {
            "admin_hdrs": {"Authorization": f"Bearer {auth.create_access_token({'sub': u_admin.username})}", "X-Company-ID": "9901"},
            "basic_hdrs": {"Authorization": f"Bearer {auth.create_access_token({'sub': u_basic.username})}", "X-Company-ID": "9901"},
        }
    finally:
        app.dependency_overrides.pop(get_tenant_db, None)
        db.close()


def test_01_employee_daily_hours_validation_and_persistence(hr_env):
    hdrs = hr_env["admin_hdrs"]
    bad = client.post(
        "/hr/employees",
        json={"name": "Invalid Hrs", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 0},
        headers=hdrs,
    )
    assert bad.status_code == 400

    neg = client.post(
        "/hr/employees",
        json={"name": "Neg Hrs", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": -4},
        headers=hdrs,
    )
    assert neg.status_code == 400

    ok = client.post(
        "/hr/employees",
        json={"name": "Custom Hrs Worker", "designation": "Fitter", "wage_type": "Daily", "wage_rate": 900, "daily_working_hours": 9.0},
        headers=hdrs,
    )
    assert ok.status_code == 200, ok.text
    emp = ok.json()
    assert emp["daily_working_hours"] == pytest.approx(9.0)
    assert emp["permission_rate_mode"] == "auto"
    assert emp["permission_rate"] == pytest.approx(100.0)


def test_02_conversion_rate_formulas_and_28_29_30_31_month_days(hr_env):
    hdrs = hr_env["admin_hdrs"]

    r_hr = client.get("/hr/conversion-rate/preview?wage_type=Hourly&wage_rate=150&daily_working_hours=8", headers=hdrs)
    assert r_hr.status_code == 200
    assert r_hr.json()["conversion_rate"] == pytest.approx(150.0)

    r_day = client.get("/hr/conversion-rate/preview?wage_type=Daily&wage_rate=800&daily_working_hours=8", headers=hdrs)
    assert r_day.json()["conversion_rate"] == pytest.approx(100.0)

    r_wk = client.get("/hr/conversion-rate/preview?wage_type=Weekly&wage_rate=4800&daily_working_hours=8", headers=hdrs)
    assert r_wk.json()["conversion_rate"] == pytest.approx(100.0)
    assert r_wk.json()["applicable_working_days"] == pytest.approx(6.0)

    # Monthly across 28-day Feb 2025 (24 Mon-Sat), 29-day leap Feb 2024 (25 Mon-Sat), 30-day Apr 2026 (26 Mon-Sat), 31-day Jan 2026 (27 Mon-Sat)
    feb28 = client.get(
        "/hr/conversion-rate/preview?wage_type=Monthly&wage_rate=24000&daily_working_hours=8&reference_date=2025-02-10",
        headers=hdrs,
    ).json()
    assert feb28["calendar_days_in_period"] == 28
    assert feb28["applicable_working_days"] == 24
    assert feb28["conversion_rate"] == pytest.approx(125.0)

    feb29 = client.get(
        "/hr/conversion-rate/preview?wage_type=Monthly&wage_rate=24000&daily_working_hours=8&reference_date=2024-02-10",
        headers=hdrs,
    ).json()
    assert feb29["calendar_days_in_period"] == 29
    assert feb29["applicable_working_days"] == 25
    assert feb29["conversion_rate"] == pytest.approx(120.0)

    apr30 = client.get(
        "/hr/conversion-rate/preview?wage_type=Monthly&wage_rate=26000&daily_working_hours=8&reference_date=2026-04-10",
        headers=hdrs,
    ).json()
    assert apr30["calendar_days_in_period"] == 30
    assert apr30["applicable_working_days"] == 26
    assert apr30["conversion_rate"] == pytest.approx(125.0)

    jan31 = client.get(
        "/hr/conversion-rate/preview?wage_type=Monthly&wage_rate=27000&daily_working_hours=8&reference_date=2026-01-10",
        headers=hdrs,
    ).json()
    assert jan31["calendar_days_in_period"] == 31
    assert jan31["applicable_working_days"] == 27
    assert jan31["conversion_rate"] == pytest.approx(125.0)


def test_03_auto_recalculation_and_manual_override_preservation_and_audit(hr_env):
    hdrs = hr_env["admin_hdrs"]
    emp = client.post(
        "/hr/employees",
        json={"name": "Auto To Manual", "designation": "Spinner", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    assert emp["permission_rate"] == pytest.approx(100.0)
    assert emp["permission_rate_mode"] == "auto"

    # Change daily hours to 10 in auto mode -> rate updates to 80
    upd_auto = client.put(f"/hr/employees/{emp['id']}", json={"daily_working_hours": 10.0}, headers=hdrs).json()
    assert upd_auto["permission_rate"] == pytest.approx(80.0)
    assert upd_auto["permission_rate_mode"] == "auto"

    # Manual override to 150
    upd_man = client.put(
        f"/hr/employees/{emp['id']}",
        json={"permission_rate_mode": "manual", "permission_rate": 150.0},
        headers=hdrs,
    ).json()
    assert upd_man["permission_rate_mode"] == "manual"
    assert upd_man["permission_rate"] == pytest.approx(150.0)
    assert upd_man["calculated_permission_rate"] == pytest.approx(80.0)

    # Unrelated edit (phone) preserves manual override
    upd_phone = client.put(f"/hr/employees/{emp['id']}", json={"phone": "9998887776"}, headers=hdrs).json()
    assert upd_phone["permission_rate_mode"] == "manual"
    assert upd_phone["permission_rate"] == pytest.approx(150.0)

    # Reset back to auto
    upd_reset = client.put(f"/hr/employees/{emp['id']}", json={"permission_rate_mode": "auto"}, headers=hdrs).json()
    assert upd_reset["permission_rate_mode"] == "auto"
    assert upd_reset["permission_rate"] == pytest.approx(80.0)


def test_04_attendance_defaults_permission_bounds_and_adjustments_audit(hr_env):
    hdrs = hr_env["admin_hdrs"]
    emp = client.post(
        "/hr/employees",
        json={"name": "Att Worker", "designation": "Weaver", "wage_type": "Daily", "wage_rate": 900, "daily_working_hours": 9.0},
        headers=hdrs,
    ).json()

    # Permission exceeding eligible hours (10 > 9) rejected
    bad_perm = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-05-04T09:00:00", "status": "Present", "permission_hours": 10.0},
        headers=hdrs,
    )
    assert bad_perm.status_code == 400

    # Valid entry with default working hours + 2h permission + Rs. 200 bonus adjustment
    ok = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp["id"],
            "date": "2026-05-04T09:00:00",
            "status": "Present",
            "permission_hours": 2.0,
            "permission_reason": "Clinic",
            "salary_adjustment": 200.0,
            "adjustment_reason": "Night shift bonus",
        },
        headers=hdrs,
    )
    assert ok.status_code == 200, ok.text
    att = ok.json()
    assert att["hours_worked"] == pytest.approx(9.0)
    assert att["calculated_daily_salary"] == pytest.approx(900.0)
    assert att["salary_adjustment"] == pytest.approx(200.0)

    # Reposting same date updates existing row instead of duplicating!
    upd = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp["id"],
            "date": "2026-05-04T09:00:00",
            "status": "Present",
            "permission_hours": 1.0,
            "permission_reason": "Clinic updated",
            "salary_adjustment": -50.0,
            "adjustment_reason": "Damaged tool",
        },
        headers=hdrs,
    )
    assert upd.status_code == 200
    assert upd.json()["id"] == att["id"]

    summary = client.get("/hr/attendance/daily-summary?date_str=2026-05-04", headers=hdrs).json()
    row = next(r for r in summary if r["employee_id"] == emp["id"])
    assert row["calculated_daily_salary"] == pytest.approx(900.0)
    assert row["permission_deduction"] == pytest.approx(100.0)
    assert row["salary_adjustment"] == pytest.approx(-50.0)
    assert row["final_payable_salary"] == pytest.approx(750.0)
    assert row["adjusted_by_name"] == "hr_admin_user"

    # Verify Audit Trail recorded compensation & salary adjustments
    db = database.SessionLocal()
    try:
        logs = db.query(models.AuditLog).filter(models.AuditLog.company_id == 9901).all()
        actions = {l.action for l in logs}
        assert "ATTENDANCE_ADJUSTED" in actions
        assert "EMPLOYEE_COMPENSATION_UPDATED" in actions
    finally:
        db.close()


def test_05_cross_month_mid_joining_holiday_payroll_duplicate_and_immutability(hr_env):
    hdrs = hr_env["admin_hdrs"]

    # Create isolated monthly employee: Rs. 27000/mo, joined 2026-01-25
    emp_m = client.post(
        "/hr/employees",
        json={
            "name": "Cross Month Monthly",
            "designation": "Supervisor",
            "wage_type": "Monthly",
            "wage_rate": 27000.0,
            "daily_working_hours": 9.0,
            "joining_date": "2026-01-25",
        },
        headers=hdrs,
    ).json()

    # Special Holiday on 2026-01-26 (Republic Day) created by hr_admin_user
    hol = client.post(
        "/hr/holidays",
        json={"holiday_date": "2026-01-26", "name": "Republic Day", "scope": "company"},
        headers=hdrs,
    )
    assert hol.status_code == 200, hol.text
    assert hol.json()["created_by_name"] == "hr_admin_user"

    # Mark Monthly employee attendance across all working days of 2026-01-25 .. 2026-02-05
    # Jan 25 is Sunday (off); Jan 26 is Special Holiday (worked) -> Present; Jan 27..31 Present
    for dt_str in ("2026-01-26", "2026-01-27", "2026-01-28", "2026-01-29", "2026-01-30", "2026-01-31"):
        assert (
            client.post(
                "/hr/attendance",
                json={"employee_id": emp_m["id"], "date": f"{dt_str}T09:00:00", "status": "Present"},
                headers=hdrs,
            ).status_code
            == 200
        )
    # Feb 1 is Sunday (off); Feb 2 Absent; Feb 3 Present (+100 bonus); Feb 4..5 Present
    assert (
        client.post(
            "/hr/attendance",
            json={"employee_id": emp_m["id"], "date": "2026-02-02T09:00:00", "status": "Absent"},
            headers=hdrs,
        ).status_code
        == 200
    )
    assert (
        client.post(
            "/hr/attendance",
            json={
                "employee_id": emp_m["id"],
                "date": "2026-02-03T09:00:00",
                "status": "Present",
                "salary_adjustment": 100.0,
                "adjustment_reason": "Bonus",
            },
            headers=hdrs,
        ).status_code
        == 200
    )
    for dt_str in ("2026-02-04", "2026-02-05"):
        assert (
            client.post(
                "/hr/attendance",
                json={"employee_id": emp_m["id"], "date": f"{dt_str}T09:00:00", "status": "Present"},
                headers=hdrs,
            ).status_code
            == 200
        )

    # Preview cross-month payroll: 2026-01-25 .. 2026-02-05
    # Jan 25 is Sunday (off). Jan 26..31 = 6 working days out of Jan's 27 working days -> 6 * (27000/27) = 6000
    # Feb 1 is Sunday (off). Feb 2..5 = 4 working days minus 1 Absent = 3 out of Feb's 24 working days -> 3 * (27000/24) = 3375
    # Base = 9375, +100 adjustment -> Net = 9475
    prev = client.post(
        "/hr/payroll/preview",
        json={"from_date": "2026-01-25", "to_date": "2026-02-05", "employee_ids": [emp_m["id"]]},
        headers=hdrs,
    )
    assert prev.status_code == 200, prev.text
    item = prev.json()["employees"][0]
    assert item["eligible_working_days"] == pytest.approx(9.0)
    assert item["base_wage"] == pytest.approx(9375.0)
    assert item["daily_salary_adjustments"] == pytest.approx(100.0)
    assert item["net_salary"] == pytest.approx(9475.0)

    # Confirm payroll calculation
    calc = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-01-25", "to_date": "2026-02-05", "employee_ids": [emp_m["id"]]},
        headers=hdrs,
    )
    assert calc.status_code == 200, calc.text
    saved = calc.json()[0]
    assert saved["net_salary"] == pytest.approx(9475.0)
    assert saved["daily_working_hours"] == pytest.approx(9.0)

    # Duplicate/overlapping period payroll is prevented (409)
    dup = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-02-01", "to_date": "2026-02-10", "employee_ids": [emp_m["id"]]},
        headers=hdrs,
    )
    assert dup.status_code == 409

    # Mutating employee salary/hours AFTER payroll does NOT alter saved historical payroll!
    client.put(f"/hr/employees/{emp_m['id']}", json={"wage_rate": 54000.0, "daily_working_hours": 10.0}, headers=hdrs)
    fetched = client.get(f"/hr/payroll/{saved['id']}", headers=hdrs).json()
    assert fetched["wage_rate"] == pytest.approx(27000.0)
    assert fetched["daily_working_hours"] == pytest.approx(9.0)
    assert fetched["net_salary"] == pytest.approx(9475.0)


def test_06_granular_rbac_permissions_and_sync_enforcement(hr_env):
    admin_hdrs = hr_env["admin_hdrs"]
    basic_hdrs = hr_env["basic_hdrs"]

    emp = client.post(
        "/hr/employees",
        json={"name": "RBAC Subject", "designation": "Packer", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 8.0},
        headers=admin_hdrs,
    ).json()

    # Basic clerk CANNOT modify compensation / working hours
    assert (
        client.put(f"/hr/employees/{emp['id']}", json={"daily_working_hours": 10.0}, headers=basic_hdrs).status_code
        == 403
    )
    # Basic clerk CANNOT override conversion rate manually
    assert (
        client.put(
            f"/hr/employees/{emp['id']}",
            json={"permission_rate_mode": "manual", "permission_rate": 200.0},
            headers=basic_hdrs,
        ).status_code
        == 403
    )
    # Basic clerk CANNOT enter permission hours or daily salary adjustment
    assert (
        client.post(
            "/hr/attendance",
            json={"employee_id": emp["id"], "date": "2026-06-10T09:00:00", "status": "Present", "permission_hours": 1.0},
            headers=basic_hdrs,
        ).status_code
        == 403
    )
    assert (
        client.post(
            "/hr/attendance",
            json={"employee_id": emp["id"], "date": "2026-06-10T09:00:00", "status": "Present", "salary_adjustment": 100.0},
            headers=basic_hdrs,
        ).status_code
        == 403
    )
    # Basic clerk CANNOT bypass via /sync/push-table either
    assert (
        client.post(
            "/sync/push-table",
            json={
                "table_name": "attendances",
                "records": [{"employee_id": emp["id"], "date": "2026-06-10", "status": "Present", "salary_adjustment": 100.0}],
            },
            headers=basic_hdrs,
        ).status_code
        == 403
    )
    # Basic clerk CAN mark normal Present attendance without permission hours or salary adjustment
    ok_basic = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-06-10T09:00:00", "status": "Present"},
        headers=basic_hdrs,
    )
    assert ok_basic.status_code == 200


def test_07_actual_working_hours_salary_all_wage_types_and_no_double_deduction(hr_env):
    hdrs = hr_env["admin_hdrs"]

    # Create employees across all 4 wage types with 8h daily shift
    emp_hr = client.post(
        "/hr/employees",
        json={"name": "Hours Hourly", "designation": "Helper", "wage_type": "Hourly", "wage_rate": 150, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    emp_dy = client.post(
        "/hr/employees",
        json={"name": "Hours Daily", "designation": "Weaver", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    emp_wk = client.post(
        "/hr/employees",
        json={"name": "Hours Weekly", "designation": "Spinner", "wage_type": "Weekly", "wage_rate": 4800, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    emp_mo = client.post(
        "/hr/employees",
        json={"name": "Hours Monthly", "designation": "Supervisor", "wage_type": "Monthly", "wage_rate": 24000, "daily_working_hours": 8.0, "joining_date": "2025-02-01"},
        headers=hdrs,
    ).json()

    # 1. Hourly: 6.5 actual hours * 150 = 975
    r_hr = client.post(
        "/hr/attendance",
        json={"employee_id": emp_hr["id"], "date": "2025-02-10T09:00:00", "status": "Present", "hours_worked": 6.5},
        headers=hdrs,
    )
    assert r_hr.status_code == 200, r_hr.text
    assert r_hr.json()["calculated_daily_salary"] == pytest.approx(975.0)

    # 2. Daily: 6 actual hours + 2 permission hours + (-50 adj) -> 800*(6/8)=600, NO double deduction (0), net 550
    r_dy = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_dy["id"],
            "date": "2025-02-10T09:00:00",
            "status": "Present",
            "hours_worked": 6.0,
            "permission_hours": 2.0,
            "permission_reason": "Personal errand",
            "salary_adjustment": -50.0,
            "adjustment_reason": "Late fine",
        },
        headers=hdrs,
    )
    assert r_dy.status_code == 200, r_dy.text
    assert r_dy.json()["calculated_daily_salary"] == pytest.approx(600.0)
    assert r_dy.json()["permission_reason"] == "Personal errand"
    assert r_dy.json()["adjustment_reason"] == "Late fine"

    summary_feb10 = client.get("/hr/attendance/daily-summary?date_str=2025-02-10", headers=hdrs).json()
    dy_row = next(r for r in summary_feb10 if r["employee_id"] == emp_dy["id"])
    assert dy_row["calculated_daily_salary"] == pytest.approx(600.0)
    assert dy_row["permission_deduction"] == pytest.approx(0.0)
    assert dy_row["final_payable_salary"] == pytest.approx(550.0)

    # Daily full shift (8h) + 2h permission -> deducts 2 * 100 = 200 -> final 600
    r_dy2 = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_dy["id"],
            "date": "2025-02-11T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 2.0,
            "permission_reason": "Hospital",
        },
        headers=hdrs,
    )
    assert r_dy2.status_code == 200
    summary_feb11 = client.get("/hr/attendance/daily-summary?date_str=2025-02-11", headers=hdrs).json()
    dy2_row = next(r for r in summary_feb11 if r["employee_id"] == emp_dy["id"])
    assert dy2_row["calculated_daily_salary"] == pytest.approx(800.0)
    assert dy2_row["permission_deduction"] == pytest.approx(200.0)
    assert dy2_row["final_payable_salary"] == pytest.approx(600.0)

    # 3. Weekly: 4800 / (6 * 8) = 100/hr -> 5 actual hrs = 500
    r_wk = client.post(
        "/hr/attendance",
        json={"employee_id": emp_wk["id"], "date": "2025-02-10T09:00:00", "status": "Present", "hours_worked": 5.0},
        headers=hdrs,
    )
    assert r_wk.status_code == 200
    assert r_wk.json()["calculated_daily_salary"] == pytest.approx(500.0)

    # 4. Monthly (Feb 2025 has 24 working days -> 24000 / 24 = 1000/day -> 125/hr): 4 actual hrs = 500
    r_mo = client.post(
        "/hr/attendance",
        json={"employee_id": emp_mo["id"], "date": "2025-02-10T09:00:00", "status": "Present", "hours_worked": 4.0},
        headers=hdrs,
    )
    assert r_mo.status_code == 200
    assert r_mo.json()["calculated_daily_salary"] == pytest.approx(500.0)

    # Preview payroll reflects updated daily earnings and adjustments (Monthly Feb 10-10 single day = 500)
    prev_mo = client.post(
        "/hr/payroll/preview",
        json={"from_date": "2025-02-10", "to_date": "2025-02-10", "employee_ids": [emp_mo["id"]]},
        headers=hdrs,
    )
    assert prev_mo.status_code == 200
    assert prev_mo.json()["employees"][0]["net_salary"] == pytest.approx(500.0)

    # Preview Daily across Feb 10-11: (600 + 800 base = 1400) - 200 perm + (-50 adj) = 1150
    prev_dy = client.post(
        "/hr/payroll/preview",
        json={"from_date": "2025-02-10", "to_date": "2025-02-11", "employee_ids": [emp_dy["id"]]},
        headers=hdrs,
    )
    assert prev_dy.status_code == 200
    dy_p = prev_dy.json()["employees"][0]
    assert dy_p["base_wage"] == pytest.approx(1400.0)
    assert dy_p["permission_deduction"] == pytest.approx(200.0)
    assert dy_p["daily_salary_adjustments"] == pytest.approx(-50.0)
    assert dy_p["net_salary"] == pytest.approx(1150.0)


def test_08_admin_role_backfill_and_employee_info_edit_persistence(hr_env):
    hdrs = hr_env["admin_hdrs"]

    # Simulate pre-existing DB Admin role missing newly-added HR permission codes -> sync_permissions backfills them
    db = database.SessionLocal()
    try:
        legacy_admin = models.Role(
            name="Admin",
            code="LEGACY_ADMIN_9901",
            description="Legacy admin",
            scope="company",
            organization_id=9801,
            company_id=9901,
            status="Active",
            is_active=True,
        )
        db.add(legacy_admin)
        db.flush()
        permission_registry.sync_permissions(db)
        granted_codes = {
            p.permission_code
            for rp, p in db.query(models.RolePermission, models.Permission)
            .join(models.Permission, models.RolePermission.permission_id == models.Permission.id)
            .filter(models.RolePermission.role_id == legacy_admin.id)
            .all()
        }
        assert "hr.employees.configure_compensation" in granted_codes
        assert "hr.employees.override_conversion_rate" in granted_codes
        assert "hr.attendance.permission_entry" in granted_codes
        assert "hr.attendance.adjust_salary" in granted_codes
    finally:
        db.close()

    # Employee Info editing: Daily Working Hours + Salary/Wage Rate persist cleanly
    emp = client.post(
        "/hr/employees",
        json={"name": "Editable Emp", "designation": "Filler", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()

    upd = client.put(
        f"/hr/employees/{emp['id']}",
        json={"daily_working_hours": 10.0, "wage_rate": 1200.0},
        headers=hdrs,
    )
    assert upd.status_code == 200, upd.text
    u_data = upd.json()
    assert u_data["daily_working_hours"] == pytest.approx(10.0)
    assert u_data["wage_rate"] == pytest.approx(1200.0)
    assert u_data["wage_type"] == "Daily"
    assert u_data["permission_rate"] == pytest.approx(120.0)

    listed = client.get("/hr/employees", headers=hdrs).json()
    reloaded = next(e for e in listed if e["id"] == emp["id"])
    assert reloaded["daily_working_hours"] == pytest.approx(10.0)
    assert reloaded["wage_rate"] == pytest.approx(1200.0)
    assert reloaded["permission_rate"] == pytest.approx(120.0)


def test_09_delete_payroll_batch_reopens_attendance_and_preserves_source_wages(hr_env):
    hdrs = hr_env["admin_hdrs"]

    emp = client.post(
        "/hr/employees",
        json={"name": "Batch Delete Emp", "designation": "Packer", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()

    att = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-07-10T09:00:00", "status": "Present"},
        headers=hdrs,
    )
    assert att.status_code == 200

    # Calculate payroll batch
    calc = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-07-10", "to_date": "2026-07-10", "employee_ids": [emp["id"]]},
        headers=hdrs,
    )
    assert calc.status_code == 200, calc.text
    created = calc.json()
    assert len(created) == 1
    create_date = created[0]["create_date"]

    # Confirm attendance is now closed by the payroll
    db = database.SessionLocal()
    try:
        att_db = db.query(models.Attendance).filter(models.Attendance.employee_id == emp["id"]).first()
        assert att_db is not None and att_db.is_closed == 1 and att_db.payroll_id == created[0]["id"]
    finally:
        db.close()

    # Delete the payroll batch
    del_res = client.delete(
        "/hr/payroll-batch",
        params={"from_date": "2026-07-10", "to_date": "2026-07-10", "create_date": create_date},
        headers=hdrs,
    )
    assert del_res.status_code == 200, del_res.text
    assert del_res.json()["deleted_count"] == 1

    # Confirm payroll row removed and attendance re-opened so it can be re-calculated
    all_payrolls = client.get("/hr/payroll", headers=hdrs).json()
    assert not any(p["id"] == created[0]["id"] for p in all_payrolls)
    db = database.SessionLocal()
    try:
        att_after = db.query(models.Attendance).filter(models.Attendance.employee_id == emp["id"]).first()
        assert att_after is not None and att_after.is_closed == 0 and att_after.payroll_id is None
    finally:
        db.close()


def test_10_selected_employees_4day_attendance_payroll_missing_dates_and_payment_ledger(hr_env):
    hdrs = hr_env["admin_hdrs"]

    # Create 3 employees in company 9901 and 1 cross-tenant employee in another company
    e1 = client.post(
        "/hr/employees",
        json={"name": "Sel Emp 1", "designation": "Weaver", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    e2 = client.post(
        "/hr/employees",
        json={"name": "Sel Emp 2", "designation": "Spinner", "wage_type": "Daily", "wage_rate": 1000, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    e3 = client.post(
        "/hr/employees",
        json={"name": "Sel Emp 3 Monthly", "designation": "Clerk", "wage_type": "Monthly", "wage_rate": 27000, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()

    db = database.SessionLocal()
    try:
        other_emp = models.Employee(company_id=9902, name="Other Tenant Emp", designation="Helper", wage_type="Daily", wage_rate=500, daily_working_hours=8.0)
        db.add(other_emp)
        acc_active = models.Account(company_id=9901, name="HDFC Payroll Bank", type="Bank", opening_balance=10000.0, current_balance=10000.0, active=1)
        acc_inactive = models.Account(company_id=9901, name="Closed Bank", type="Bank", opening_balance=1000.0, current_balance=1000.0, active=0)
        db.add_all([other_emp, acc_active, acc_inactive])
        db.commit()
        db.refresh(other_emp)
        db.refresh(acc_active)
        db.refresh(acc_inactive)
        other_emp_id = other_emp.id
        active_acc_id = acc_active.id
        inactive_acc_id = acc_inactive.id
    finally:
        db.close()

    # 1. Empty employee selection is rejected (never falls back to all employees)
    r_empty = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-01", "to_date": "2026-12-04", "employee_ids": []},
        headers=hdrs,
    )
    assert r_empty.status_code == 400

    # 2. Cross-tenant employee selection is rejected with 403
    r_cross = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-01", "to_date": "2026-12-04", "employee_ids": [e1["id"], other_emp_id]},
        headers=hdrs,
    )
    assert r_cross.status_code == 403

    # 3. 4-day attendance for Sel Emp 1 (Dec 1..Dec 4, 2026):
    # Day 1 (Dec 1): Present 8h = 800
    # Day 2 (Dec 2): Present 6h (reduced) + 2h perm -> NO double deduction -> 600
    # Day 3 (Dec 3): Present 8h + 1h perm (-100) + (+150 bonus) -> 800 - 100 + 150 = 850
    # Day 4 (Dec 4): Present 8h + (-50 penalty) -> 800 - 50 = 750
    # Out-of-range Dec 5 Present (800) MUST NOT be included!
    # Sum of 4 days Final Payable Salary = 800 + 600 + 850 + 750 = 3000
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-01T09:00:00", "status": "Present", "hours_worked": 8.0}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-02T09:00:00", "status": "Present", "hours_worked": 6.0, "permission_hours": 2.0, "permission_reason": "Personal"}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-03T09:00:00", "status": "Present", "hours_worked": 8.0, "permission_hours": 1.0, "permission_reason": "Clinic", "salary_adjustment": 150.0, "adjustment_reason": "Target bonus"}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-04T09:00:00", "status": "Present", "hours_worked": 8.0, "salary_adjustment": -50.0, "adjustment_reason": "Tool damage"}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-05T09:00:00", "status": "Present", "hours_worked": 8.0}, headers=hdrs).status_code == 200

    # Sel Emp 3 (Monthly Rs. 27000 in Dec 2026 -> 27 working days -> Rs. 1000/day):
    # Mark ONLY Dec 1 & Dec 2 (Dec 3 & Dec 4 are missing!) -> Earned = 2000 (NOT 27000 full month, NOT 4000!)
    assert client.post("/hr/attendance", json={"employee_id": e3["id"], "date": "2026-12-01T09:00:00", "status": "Present"}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e3["id"], "date": "2026-12-02T09:00:00", "status": "Present"}, headers=hdrs).status_code == 200

    # Preview for selected [e1, e3] -> e2 NOT included; e3 reports Missing Attendance for Dec 3 & 4
    prev = client.post(
        "/hr/payroll/preview",
        json={"from_date": "2026-12-01", "to_date": "2026-12-04", "employee_ids": [e1["id"], e3["id"]]},
        headers=hdrs,
    )
    assert prev.status_code == 200, prev.text
    p_data = prev.json()
    assert p_data["total_employees"] == 2
    by_id = {x["employee_id"]: x for x in p_data["employees"]}
    assert set(by_id.keys()) == {e1["id"], e3["id"]}
    assert by_id[e1["id"]]["attendance_salary"] == pytest.approx(3000.0)
    assert by_id[e1["id"]]["net_salary"] == pytest.approx(3000.0)
    assert by_id[e1["id"]]["permission_deduction"] == pytest.approx(100.0)
    assert by_id[e1["id"]]["daily_salary_adjustments"] == pytest.approx(100.0)
    assert by_id[e1["id"]]["missing_attendance_dates"] == []

    assert by_id[e3["id"]]["attendance_salary"] == pytest.approx(2000.0)
    assert by_id[e3["id"]]["net_salary"] == pytest.approx(2000.0)
    assert by_id[e3["id"]]["missing_attendance_dates"] == ["2026-12-03", "2026-12-04"]

    # Create payroll ONLY for single selected employee e1
    calc1 = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-01", "to_date": "2026-12-04", "employee_ids": [e1["id"]]},
        headers=hdrs,
    )
    assert calc1.status_code == 200, calc1.text
    created1 = calc1.json()
    assert len(created1) == 1
    assert created1[0]["employee_id"] == e1["id"]
    assert created1[0]["attendance_salary"] == pytest.approx(3000.0)
    assert created1[0]["net_salary"] == pytest.approx(3000.0)
    p1_id = created1[0]["id"]

    # Confirm e2 and e3 have NO payroll rows created for Dec 1..4
    all_p = client.get("/hr/payroll", headers=hdrs).json()
    assert not any(p["employee_id"] in (e2["id"], e3["id"]) and p["from_date"] == "2026-12-01" for p in all_p)

    # Inactive Payment Account rejected (400)
    bad_pay = client.post(
        f"/hr/payroll/{p1_id}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 3000.0, "payment_date": "2026-12-05", "payment_account_id": inactive_acc_id},
        headers=hdrs,
    )
    assert bad_pay.status_code == 400

    # Record valid payment with HDFC Payroll Bank -> saves payment_account_id, posts Daily Ledger Debit once, updates balance 10000 -> 7000
    ok_pay = client.post(
        f"/hr/payroll/{p1_id}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 3000.0, "payment_date": "2026-12-05", "payment_account_id": active_acc_id, "payment_account": "HDFC Payroll Bank"},
        headers=hdrs,
    )
    assert ok_pay.status_code == 200, ok_pay.text
    paid_row = ok_pay.json()
    assert paid_row["payment_account_id"] == active_acc_id
    assert paid_row["payment_account"] == "HDFC Payroll Bank"
    assert paid_row["net_salary"] == pytest.approx(3000.0)
    assert paid_row["paid_amount"] == pytest.approx(3000.0)
    assert paid_row["balance"] == pytest.approx(0.0)
    assert paid_row["status"] == "Paid"

    # Re-posting/updating payment is idempotent (no duplicate ledger row)
    ok_pay2 = client.post(
        f"/hr/payroll/{p1_id}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 2500.0, "payment_date": "2026-12-05", "payment_account_id": active_acc_id},
        headers=hdrs,
    )
    assert ok_pay2.status_code == 200
    assert ok_pay2.json()["balance"] == pytest.approx(500.0)
    assert ok_pay2.json()["status"] == "Partial"

    db = database.SessionLocal()
    try:
        txns = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == p1_id,
            models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
        ).all()
        assert len(txns) == 1
        assert txns[0].amount == pytest.approx(2500.0)
        assert txns[0].payment_account == "HDFC Payroll Bank"

        acc_ref = db.query(models.Account).filter(models.Account.id == active_acc_id).first()
        assert acc_ref.current_balance == pytest.approx(7500.0)
    finally:
        db.close()

    # Finalized payroll remains unchanged when employee wage rate changes later
    client.put(f"/hr/employees/{e1['id']}", json={"wage_rate": 2000.0}, headers=hdrs)
    fetched_p1 = client.get(f"/hr/payroll/{p1_id}", headers=hdrs).json()
    assert fetched_p1["attendance_salary"] == pytest.approx(3000.0)
    assert fetched_p1["net_salary"] == pytest.approx(3000.0)
    assert fetched_p1["payment_account_id"] == active_acc_id


def test_11_update_marked_attendance_no_wage_dup_and_delete_null_company_payroll_batch(hr_env):
    hdrs = hr_env["admin_hdrs"]

    emp = client.post(
        "/hr/employees",
        json={"name": "AttUpdate Emp", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800.0, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()

    # 1. Mark initial attendance, then update the same already-marked attendance twice
    r1 = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-11-10T09:00:00", "status": "Present", "hours_worked": 8.0},
        headers=hdrs,
    )
    assert r1.status_code == 200, r1.text

    r2 = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-11-10T09:00:00", "status": "Half Day", "hours_worked": 4.0, "salary_adjustment": 50.0},
        headers=hdrs,
    )
    assert r2.status_code == 200, r2.text
    assert r2.json()["id"] == r1.json()["id"]
    assert r2.json()["calculated_daily_salary"] == pytest.approx(400.0)

    db = database.SessionLocal()
    try:
        wr_rows = db.query(models.WageRecord).filter(
            models.WageRecord.company_id == 9901,
            models.WageRecord.employee_id == emp["id"],
            models.WageRecord.is_paid == False,
        ).all()
        assert len(wr_rows) == 1
        assert wr_rows[0].amount == pytest.approx(400.0)

        # Simulate legacy null company_id on attendance & verify update heals company_id without duplicating
        att_obj = db.query(models.Attendance).filter(models.Attendance.id == r1.json()["id"]).first()
        att_obj.company_id = None
        db.commit()
    finally:
        db.close()

    r3 = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-11-10T09:00:00", "status": "Present", "hours_worked": 8.0},
        headers=hdrs,
    )
    assert r3.status_code == 200, r3.text
    assert r3.json()["id"] == r1.json()["id"]

    # 2. Simulate legacy null company_id on a payroll batch and verify DELETE /hr/payroll-batch deletes it cleanly
    db = database.SessionLocal()
    try:
        legacy_p = models.Payroll(
            company_id=None,
            employee_id=emp["id"],
            from_date="2026-11-01",
            to_date="2026-11-05",
            create_date="",
            wage_type="Daily",
            net_salary=800.0,
            status="Unpaid",
        )
        db.add(legacy_p)
        db.commit()
        legacy_pid = legacy_p.id
    finally:
        db.close()

    del_res = client.delete(
        "/hr/payroll-batch?from_date=2026-11-01&to_date=2026-11-05&create_date=",
        headers=hdrs,
    )
    assert del_res.status_code == 200, del_res.text
    assert legacy_pid in del_res.json()["deleted_ids"]


def test_12_sync_query_registry_tables_without_company1_and_payroll_id_zero_attendance_update(hr_env):
    # /sync/query for registry tables (organizations, companies) must succeed even if X-Company-ID=1 does not exist
    bad_comp_hdrs = {"Authorization": hr_env["admin_hdrs"]["Authorization"], "X-Company-ID": "1"}
    q_org = client.post("/sync/query", json={"table": "organizations"}, headers=bad_comp_hdrs)
    assert q_org.status_code == 200, q_org.text
    assert any(o.get("organization_id") == 9801 for o in q_org.json())

    q_comp = client.post("/sync/query", json={"table": "companies"}, headers=bad_comp_hdrs)
    assert q_comp.status_code == 200, q_comp.text
    assert any(c.get("id") == 9901 for c in q_comp.json())

    # Attendance row with payroll_id=0 and is_closed=0 must still be editable (not falsely treated as payrolled)
    hdrs = hr_env["admin_hdrs"]
    emp = client.post(
        "/hr/employees",
        json={"name": "ZeroPid Emp", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800.0, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()

    created = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-11-12T09:00:00", "status": "Present", "hours_worked": 8.0},
        headers=hdrs,
    )
    assert created.status_code == 200, created.text

    db = database.SessionLocal()
    try:
        att = db.query(models.Attendance).filter(models.Attendance.id == created.json()["id"]).first()
        att.payroll_id = 0
        att.is_closed = 0
        db.commit()
    finally:
        db.close()

    upd = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-11-12T09:00:00", "status": "Half Day", "hours_worked": 4.0},
        headers=hdrs,
    )
    assert upd.status_code == 200, upd.text
    assert upd.json()["status"] == "Half Day"
    assert upd.json()["hours_worked"] == pytest.approx(4.0)





