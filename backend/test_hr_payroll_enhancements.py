import datetime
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
                "hr.advances.view",
                "hr.advances.disburse",
                "hr.payroll.view",
                "hr.payroll.calculate",
                "hr.payroll.disburse",
                "hr.payroll.delete",
                "ledger.daily.view",
                "ledger.vouchers.edit",
                "ledger.vouchers.reverse",
                "purchases.orders.edit",
                "purchases.orders.cancel",
                "sales.invoices.edit",
                "assets.maintenance.edit",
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
    zero_hrs = client.post(
        "/hr/employees",
        json={"name": "Zero Hrs Emp", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 0},
        headers=hdrs,
    )
    assert zero_hrs.status_code == 200, zero_hrs.text
    assert zero_hrs.json()["daily_working_hours"] == pytest.approx(0.0)
    assert zero_hrs.json()["permission_rate"] == pytest.approx(0.0)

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
    # Manual salary adjustments are removed and remain 0.0 even if legacy fields are sent
    assert att["salary_adjustment"] == pytest.approx(0.0)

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
    assert row["salary_adjustment"] == pytest.approx(0.0)
    assert row["adjustment_reason"] is None
    assert row["final_payable_salary"] == pytest.approx(800.0)

    # Verify Audit Trail recorded compensation & permission entries
    db = database.SessionLocal()
    try:
        logs = db.query(models.AuditLog).filter(models.AuditLog.company_id == 9901).all()
        actions = {l.action for l in logs}
        assert "ATTENDANCE_PERMISSION_RECORDED" in actions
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
    # Daily salary adjustments are removed -> Net = 9375
    prev = client.post(
        "/hr/payroll/preview",
        json={"from_date": "2026-01-25", "to_date": "2026-02-05", "employee_ids": [emp_m["id"]]},
        headers=hdrs,
    )
    assert prev.status_code == 200, prev.text
    item = prev.json()["employees"][0]
    assert item["eligible_working_days"] == pytest.approx(9.0)
    assert item["base_wage"] == pytest.approx(9375.0)
    assert item["daily_salary_adjustments"] == pytest.approx(0.0)
    assert item["net_salary"] == pytest.approx(9375.0)

    # Confirm payroll calculation
    calc = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-01-25", "to_date": "2026-02-05", "employee_ids": [emp_m["id"]]},
        headers=hdrs,
    )
    assert calc.status_code == 200, calc.text
    saved = calc.json()[0]
    assert saved["net_salary"] == pytest.approx(9375.0)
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
    assert fetched["net_salary"] == pytest.approx(9375.0)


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
    # Basic clerk CANNOT enter permission hours
    assert (
        client.post(
            "/hr/attendance",
            json={"employee_id": emp["id"], "date": "2026-06-10T09:00:00", "status": "Present", "permission_hours": 1.0},
            headers=basic_hdrs,
        ).status_code
        == 403
    )
    # Basic clerk CAN mark normal Present attendance without permission hours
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

    # 2. Daily: 6 actual hours + 2 permission hours -> 800*(6/8)=600, NO double deduction (0), net 600
    r_dy = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_dy["id"],
            "date": "2025-02-10T09:00:00",
            "status": "Present",
            "hours_worked": 6.0,
            "permission_hours": 2.0,
            "permission_reason": "Personal errand",
        },
        headers=hdrs,
    )
    assert r_dy.status_code == 200, r_dy.text
    assert r_dy.json()["calculated_daily_salary"] == pytest.approx(600.0)
    assert r_dy.json()["permission_reason"] == "Personal errand"
    assert r_dy.json()["adjustment_reason"] is None

    summary_feb10 = client.get("/hr/attendance/daily-summary?date_str=2025-02-10", headers=hdrs).json()
    dy_row = next(r for r in summary_feb10 if r["employee_id"] == emp_dy["id"])
    assert dy_row["calculated_daily_salary"] == pytest.approx(600.0)
    assert dy_row["permission_deduction"] == pytest.approx(0.0)
    assert dy_row["final_payable_salary"] == pytest.approx(600.0)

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

    # Preview Daily across Feb 10-11: (600 + 800 base = 1400) - 200 perm = 1200 (no adjustment)
    prev_dy = client.post(
        "/hr/payroll/preview",
        json={"from_date": "2025-02-10", "to_date": "2025-02-11", "employee_ids": [emp_dy["id"]]},
        headers=hdrs,
    )
    assert prev_dy.status_code == 200
    dy_p = prev_dy.json()["employees"][0]
    assert dy_p["base_wage"] == pytest.approx(1400.0)
    assert dy_p["permission_deduction"] == pytest.approx(200.0)
    assert dy_p["daily_salary_adjustments"] == pytest.approx(0.0)
    assert dy_p["net_salary"] == pytest.approx(1200.0)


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
    # Sum of 4 days Final Payable Salary (no manual adjustment): 800 + 600 + 700 + 800 = 2900
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-01T09:00:00", "status": "Present", "hours_worked": 8.0}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-02T09:00:00", "status": "Present", "hours_worked": 6.0, "permission_hours": 2.0, "permission_reason": "Personal"}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-03T09:00:00", "status": "Present", "hours_worked": 8.0, "permission_hours": 1.0, "permission_reason": "Clinic"}, headers=hdrs).status_code == 200
    assert client.post("/hr/attendance", json={"employee_id": e1["id"], "date": "2026-12-04T09:00:00", "status": "Present", "hours_worked": 8.0}, headers=hdrs).status_code == 200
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
    assert by_id[e1["id"]]["attendance_salary"] == pytest.approx(2900.0)
    assert by_id[e1["id"]]["net_salary"] == pytest.approx(2900.0)
    assert by_id[e1["id"]]["permission_deduction"] == pytest.approx(100.0)
    assert by_id[e1["id"]]["daily_salary_adjustments"] == pytest.approx(0.0)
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
    assert created1[0]["attendance_salary"] == pytest.approx(2900.0)
    assert created1[0]["net_salary"] == pytest.approx(2900.0)
    p1_id = created1[0]["id"]

    # Confirm e2 and e3 have NO payroll rows created for Dec 1..4
    all_p = client.get("/hr/payroll", headers=hdrs).json()
    assert not any(p["employee_id"] in (e2["id"], e3["id"]) and p["from_date"] == "2026-12-01" for p in all_p)

    # Inactive Payment Account rejected (400)
    bad_pay = client.post(
        f"/hr/payroll/{p1_id}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 2900.0, "payment_date": "2026-12-05", "payment_account_id": inactive_acc_id},
        headers=hdrs,
    )
    assert bad_pay.status_code == 400

    # Record valid payment with HDFC Payroll Bank -> saves payment_account_id, posts Daily Ledger Debit once, updates balance 10000 -> 7100
    ok_pay = client.post(
        f"/hr/payroll/{p1_id}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 2900.0, "payment_date": "2026-12-05", "payment_account_id": active_acc_id, "payment_account": "HDFC Payroll Bank"},
        headers=hdrs,
    )
    assert ok_pay.status_code == 200, ok_pay.text
    paid_row = ok_pay.json()
    assert paid_row["payment_account_id"] == active_acc_id
    assert paid_row["payment_account"] == "HDFC Payroll Bank"
    assert paid_row["net_salary"] == pytest.approx(2900.0)
    assert paid_row["paid_amount"] == pytest.approx(2900.0)
    assert paid_row["balance"] == pytest.approx(0.0)
    assert paid_row["status"] == "Paid"

    # Re-posting/updating payment is idempotent (no duplicate ledger row)
    ok_pay2 = client.post(
        f"/hr/payroll/{p1_id}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 2500.0, "payment_date": "2026-12-05", "payment_account_id": active_acc_id},
        headers=hdrs,
    )
    assert ok_pay2.status_code == 200
    assert ok_pay2.json()["balance"] == pytest.approx(400.0)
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
    assert fetched_p1["attendance_salary"] == pytest.approx(2900.0)
    assert fetched_p1["net_salary"] == pytest.approx(2900.0)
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


def test_13_delete_employee_cascades_dependencies_and_rounds_auto_conversion_rate(hr_env):
    hdrs = hr_env["admin_hdrs"]

    # 1. Auto conversion rate defaults to rounded-off integer value (e.g. 800 / 9 = 88.8889 -> 89.0)
    emp = client.post(
        "/hr/employees",
        json={"name": "Cascade Del Emp", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800.0, "daily_working_hours": 9.0},
        headers=hdrs,
    ).json()
    assert emp["permission_rate_mode"] == "auto"
    assert emp["permission_rate"] == pytest.approx(89.0)

    # Create child Attendance + WageRecord + Payroll linked to this employee
    att_res = client.post(
        "/hr/attendance",
        json={"employee_id": emp["id"], "date": "2026-12-06T09:00:00", "status": "Present", "hours_worked": 9.0},
        headers=hdrs,
    )
    assert att_res.status_code == 200
    pay_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-06", "to_date": "2026-12-06", "employee_ids": [emp["id"]]},
        headers=hdrs,
    )
    assert pay_res.status_code == 200

    # Delete employee -> must cleanly cascade/unlink dependencies instead of failing with FK IntegrityError
    del_resp = client.delete(f"/hr/employees/{emp['id']}", headers=hdrs)
    assert del_resp.status_code == 200, del_resp.text
    assert del_resp.json()["status"] == "deleted"

    # Confirm employee and dependent attendances/payrolls are removed
    all_emps = client.get("/hr/employees", headers=hdrs).json()
    assert not any(e["id"] == emp["id"] for e in all_emps)

    # Verify /sync/delete path also cascades employee dependencies cleanly
    emp2 = client.post(
        "/hr/employees",
        json={"name": "Sync Del Emp", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800.0, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    assert client.post(
        "/hr/attendance",
        json={"employee_id": emp2["id"], "date": "2026-12-06T09:00:00", "status": "Present", "hours_worked": 8.0},
        headers=hdrs,
    ).status_code == 200
    sync_del = client.post(
        "/sync/delete",
        json={"table": "employees", "where": "id = ?", "where_args": [emp2["id"]]},
        headers=hdrs,
    )
    assert sync_del.status_code == 200, sync_del.text
    assert sync_del.json()["rows_affected"] >= 1
    assert not any(e["id"] == emp2["id"] for e in client.get("/hr/employees", headers=hdrs).json())


def test_14_full_payment_with_advance_deduction_and_fractional_gross_marks_paid(hr_env):
    hdrs = hr_env["admin_hdrs"]

    db = database.SessionLocal()
    try:
        acc = models.Account(
            company_id=9901,
            name="Payroll Rounding Test Bank",
            type="Bank",
            opening_balance=20000.0,
            current_balance=20000.0,
            active=1,
        )
        db.add(acc)
        db.commit()
        db.refresh(acc)
        acc_id = acc.id
    finally:
        db.close()

    # Monthly 15000 in Dec 2026 (27 working days) -> 15000 / 27 = 555.56/day -> 4 days = 2222.22 gross (UI rounds to 2222)
    emp = client.post(
        "/hr/employees",
        json={
            "name": "Round Off Payroll Emp",
            "designation": "Weaver",
            "wage_type": "Monthly",
            "wage_rate": 15000.0,
            "daily_working_hours": 8.0,
            "joining_date": "2026-12-01",
        },
        headers=hdrs,
    ).json()

    for dt_str in ("2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10"):
        assert (
            client.post(
                "/hr/attendance",
                json={"employee_id": emp["id"], "date": f"{dt_str}T09:00:00", "status": "Present"},
                headers=hdrs,
            ).status_code
            == 200
        )

    created = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-07", "to_date": "2026-12-10", "employee_ids": [emp["id"]]},
        headers=hdrs,
    )
    assert created.status_code == 200, created.text
    p = created.json()[0]
    p_id = p["id"]
    assert p["gross_salary"] == pytest.approx(2222.22, abs=0.05)

    # Payslip UI shows rounded Net Salary = 2222 -> user deducts 500 advance + pays 1722 (Balance Due = 0)
    res = client.post(
        f"/hr/payroll/{p_id}/payment",
        json={
            "advance_deduction": 500.0,
            "paid_amount": 1722.0,
            "payment_date": "2026-12-11",
            "payment_account_id": acc_id,
            "payment_account": "Payroll Rounding Test Bank",
        },
        headers=hdrs,
    )
    assert res.status_code == 200, res.text
    data = res.json()
    assert data["balance"] == pytest.approx(0.0)
    assert data["status"] == "Paid"

    # Full settlement via Advance Deduction only (paid_amount = 0) also marks Paid
    emp2 = client.post(
        "/hr/employees",
        json={
            "name": "Full Advance Ded Emp",
            "designation": "Weaver",
            "wage_type": "Monthly",
            "wage_rate": 15000.0,
            "daily_working_hours": 8.0,
            "joining_date": "2026-12-01",
        },
        headers=hdrs,
    ).json()
    for dt_str in ("2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10"):
        assert client.post("/hr/attendance", json={"employee_id": emp2["id"], "date": f"{dt_str}T09:00:00", "status": "Present"}, headers=hdrs).status_code == 200
    p2 = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-07", "to_date": "2026-12-10", "employee_ids": [emp2["id"]]},
        headers=hdrs,
    ).json()[0]
    res2 = client.post(
        f"/hr/payroll/{p2['id']}/payment",
        json={"advance_deduction": 2222.0, "paid_amount": 0.0, "payment_date": "2026-12-11"},
        headers=hdrs,
    )
    assert res2.status_code == 200, res2.text
    assert res2.json()["balance"] == pytest.approx(0.0)
    assert res2.json()["status"] == "Paid"


def test_15_delete_payroll_removes_settlement_wages_daily_ledger_and_updates_account_ledger(hr_env):
    hdrs = hr_env["admin_hdrs"]

    emp = client.post(
        "/hr/employees",
        json={"name": "Ledger Clean Emp", "designation": "Weaver", "wage_type": "Daily", "wage_rate": 1000.0, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()

    # Seed payment bank account + manually disbursed employee Advance (outside payroll)
    db = database.SessionLocal()
    try:
        acc = models.Account(
            company_id=9901,
            name="Payroll Ledger Bank",
            type="Bank",
            opening_balance=10000.0,
            current_balance=10000.0,
            active=1,
        )
        adv = models.WageRecord(
            company_id=9901,
            employee_id=emp["id"],
            description="Advance",
            amount=1000.0,
            date=datetime.datetime(2026, 12, 1, 9, 0, 0),
            is_paid=False,
            payroll_id=0,
        )
        db.add_all([acc, adv])
        db.commit()
        db.refresh(acc)
        db.refresh(adv)
        acc_id = acc.id
        adv_id = adv.id
    finally:
        db.close()

    # Mark 2 days present (Dec 1..2 -> Rs. 2000 gross)
    for dt_str in ("2026-12-01", "2026-12-02"):
        assert client.post("/hr/attendance", json={"employee_id": emp["id"], "date": f"{dt_str}T09:00:00", "status": "Present"}, headers=hdrs).status_code == 200

    # Calculate payroll
    calc = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-01", "to_date": "2026-12-02", "employee_ids": [emp["id"]]},
        headers=hdrs,
    )
    assert calc.status_code == 200, calc.text
    p_row = calc.json()[0]
    p_id = p_row["id"]

    # Record payment with Advance Deduction (500) + Paid Amount (1500)
    pay = client.post(
        f"/hr/payroll/{p_id}/payment",
        json={
            "advance_deduction": 500.0,
            "paid_amount": 1500.0,
            "payment_date": "2026-12-03",
            "payment_account_id": acc_id,
            "payment_account": "Payroll Ledger Bank",
        },
        headers=hdrs,
    )
    assert pay.status_code == 200, pay.text
    assert pay.json()["status"] == "Paid"
    assert pay.json()["balance"] == pytest.approx(0.0)

    # Confirm Advance Deduction, Payment, Daily Ledger combined breakdown exist and bank balance dropped 10000 -> 8500
    db = database.SessionLocal()
    try:
        wages_before = db.query(models.WageRecord).filter(models.WageRecord.employee_id == emp["id"]).all()
        descs_before = {(w.description or "").strip() for w in wages_before}
        assert "Advance" in descs_before
        assert "Advance Deduction" in descs_before
        assert "Payment" in descs_before
        txn_before = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == p_id,
        ).first()
        assert txn_before is not None
        assert txn_before.description.startswith("Payment & Advance - Ledger Clean Emp")
        assert txn_before.amount == pytest.approx(1500.0)
        import json as _json
        detail_parsed = _json.loads(txn_before.detail or "{}")
        assert detail_parsed.get("payment_amount") == pytest.approx(1500.0)
        assert detail_parsed.get("advance_deduction") == pytest.approx(500.0)
        assert detail_parsed.get("employee_name") == "Ledger Clean Emp"
        acc_mid = db.query(models.Account).filter(models.Account.id == acc_id).first()
        assert acc_mid.current_balance == pytest.approx(8500.0)
    finally:
        db.close()

    # Delete individual payroll row (Payroll List delete endpoint)
    del_res = client.delete(f"/hr/payroll/{p_id}", headers=hdrs)
    assert del_res.status_code == 200, del_res.text

    # Verify Account Ledger data is updated:
    # - Payroll row removed
    # - Payroll-linked Advance Deduction, Payment, and generated Wage rows deleted
    # - Manual Advance preserved & unlinked (payroll_id == 0)
    # - Daily Ledger Transaction deleted & bank balance restored to 10000.0
    # - Attendance re-opened (is_closed == 0, payroll_id is None)
    all_payrolls = client.get("/hr/payroll", headers=hdrs).json()
    assert not any(p["id"] == p_id for p in all_payrolls)

    db = database.SessionLocal()
    try:
        wages_after = db.query(models.WageRecord).filter(models.WageRecord.employee_id == emp["id"]).all()
        descs_after = {(w.description or "").strip() for w in wages_after}
        assert "Advance Deduction" not in descs_after
        assert "Payment" not in descs_after
        assert not any(d.startswith("Daily Wage: 2.0 days") for d in descs_after)
        adv_rows = [w for w in wages_after if w.id == adv_id]
        assert len(adv_rows) == 1
        assert adv_rows[0].description == "Advance"
        assert adv_rows[0].payroll_id == 0

        txns_after = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == p_id,
        ).all()
        assert txns_after == []

        acc_after = db.query(models.Account).filter(models.Account.id == acc_id).first()
        assert acc_after.current_balance == pytest.approx(10000.0)

        atts_after = db.query(models.Attendance).filter(models.Attendance.employee_id == emp["id"]).all()
        assert len(atts_after) == 2
        assert all(a.is_closed == 0 and a.payroll_id is None for a in atts_after)
    finally:
        db.close()


def test_16_delete_employee_with_product_entries_and_hr_links(hr_env):
    """Deleting an employee who handled ProductEntry, Attendance, WageRecord, and Payroll must succeed (not 500)."""
    hdrs = hr_env["admin_hdrs"]

    emp = client.post(
        "/hr/employees",
        json={"name": "FK Cleanup Worker", "designation": "Operator", "wage_type": "Daily", "wage_rate": 600, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    emp_id = emp["id"]

    # Seed linked ProductEntry + Attendance + WageRecord
    db = database.SessionLocal()
    try:
        prod = models.Product(company_id=9901, name="Delete Test Yarn", primary_unit="KG")
        db.add(prod)
        db.flush()

        pe = models.ProductEntry(
            company_id=9901,
            product_id=prod.id,
            quantity_entered=50.0,
            unit_type="Primary",
            quantity_primary_produced=50.0,
            handled_by_employee_id=emp_id,
        )
        db.add(pe)
        db.commit()
        pe_id = pe.id
    finally:
        db.close()

    assert client.post(
        "/hr/attendance",
        json={"employee_id": emp_id, "date": "2026-08-05T09:00:00", "status": "Present"},
        headers=hdrs,
    ).status_code == 200

    del_res = client.delete(f"/hr/employees/{emp_id}", headers=hdrs)
    assert del_res.status_code == 200, del_res.text
    assert del_res.json()["status"] == "deleted"

    db = database.SessionLocal()
    try:
        assert db.query(models.Employee).filter(models.Employee.id == emp_id).first() is None
        pe_after = db.query(models.ProductEntry).filter(models.ProductEntry.id == pe_id).first()
        assert pe_after is not None
        assert pe_after.handled_by_employee_id is None
        assert db.query(models.Attendance).filter(models.Attendance.employee_id == emp_id).count() == 0
        assert db.query(models.WageRecord).filter(models.WageRecord.employee_id == emp_id).count() == 0
    finally:
        db.close()


def test_17_update_attendance_status_and_clear_permission(hr_env):
    """Updating existing attendance (including switching a permission-hours day to Absent) must succeed cleanly."""
    hdrs = hr_env["admin_hdrs"]
    marker_hdrs = hr_env["basic_hdrs"]

    emp = client.post(
        "/hr/employees",
        json={"name": "Att Update Emp", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()

    # Admin records Present with 2 hrs permission
    r1 = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp["id"],
            "date": "2026-08-12T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 2.0,
            "permission_reason": "Personal work",
        },
        headers=hdrs,
    )
    assert r1.status_code == 200, r1.text

    # Marker (without hr.attendance.permission_entry) updates same day to Absent -> clears permission without 403/error
    r2 = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp["id"],
            "date": "2026-08-12T09:00:00",
            "status": "Absent",
            "hours_worked": 0.0,
            "permission_hours": 0.0,
        },
        headers=marker_hdrs,
    )
    assert r2.status_code == 200, r2.text
    assert r2.json()["status"] == "Absent"
    assert r2.json()["permission_hours"] == pytest.approx(0.0)


def test_18_delete_job_work_entry_and_unpaid_wage_splits(hr_env):
    """DELETE /hr/job-work/{entry_id} deletes JobWorkEntrie and unpaid split WageRecords."""
    hdrs = hr_env["admin_hdrs"]

    emp1 = client.post(
        "/hr/employees",
        json={"name": "JW Emp 1", "designation": "Turner", "wage_type": "Daily", "wage_rate": 500},
        headers=hdrs,
    ).json()
    emp2 = client.post(
        "/hr/employees",
        json={"name": "JW Emp 2", "designation": "Turner", "wage_type": "Daily", "wage_rate": 500},
        headers=hdrs,
    ).json()

    db = database.SessionLocal()
    try:
        jw = models.JobWorkEntrie(
            company_id=9901,
            job_type="Husking",
            price_per_unit=10.0,
            quantity=30.0,
            total_amount=300.0,
            date="2026-08-15",
            employee_ids=f"{emp1['id']},{emp2['id']}",
            employee_names="JW Emp 1, JW Emp 2",
            share_per_employee=150.0,
        )
        db.add(jw)
        db.flush()
        db.add_all([
            models.WageRecord(
                company_id=9901,
                employee_id=emp1["id"],
                date=datetime.datetime(2026, 8, 15, 9, 0),
                description="Job Work: Husking (30.0 units @ ₹10.0)",
                amount=150.0,
                is_paid=False,
                payroll_id=0,
            ),
            models.WageRecord(
                company_id=9901,
                employee_id=emp2["id"],
                date=datetime.datetime(2026, 8, 15, 9, 0),
                description="Job Work: Husking (30.0 units @ ₹10.0)",
                amount=150.0,
                is_paid=False,
                payroll_id=0,
            ),
        ])
        db.commit()
        jw_id = jw.id
    finally:
        db.close()

    del_res = client.delete(f"/hr/job-work/{jw_id}", headers=hdrs)
    assert del_res.status_code == 200, del_res.text
    assert del_res.json()["deleted_wage_records"] == 2

    db = database.SessionLocal()
    try:
        assert db.query(models.JobWorkEntrie).filter(models.JobWorkEntrie.id == jw_id).first() is None
        remaining_wages = db.query(models.WageRecord).filter(
            models.WageRecord.employee_id.in_([emp1["id"], emp2["id"]])
        ).all()
        assert remaining_wages == []
    finally:
        db.close()


def test_19_daily_ledger_delete_cascades_bidirectional_across_modules(hr_env):
    import models_assets
    hdrs = hr_env["admin_hdrs"]

    db = database.SessionLocal()
    try:
        acct = db.query(models.Account).filter(
            models.Account.company_id == 9901,
            models.Account.name == "Bidirectional Test Cash",
        ).first()
        if acct is None:
            acct = models.Account(
                company_id=9901,
                name="Bidirectional Test Cash",
                type="Cash",
                opening_balance=10000.0,
                current_balance=10000.0,
                active=True,
            )
            db.add(acct)
        db.commit()
        db.refresh(acct)
        acct_id = acct.id
    finally:
        db.close()

    # 1. Create employee + attendance + standalone Advance + Payroll payment
    emp = client.post(
        "/hr/employees",
        json={"name": "Bidirectional Emp", "designation": "Operator", "wage_type": "Daily", "wage_rate": 600},
        headers=hdrs,
    ).json()
    emp_id = emp["id"]

    att_res = client.post(
        "/hr/attendance",
        json={"employee_id": emp_id, "date": "2026-09-01T09:00:00", "status": "Present"},
        headers=hdrs,
    )
    assert att_res.status_code == 200, att_res.text

    db = database.SessionLocal()
    try:
        att = db.query(models.Attendance).filter(
            models.Attendance.employee_id == emp_id
        ).first()
        assert att is not None
        att_id = att.id
        adv1 = models.WageRecord(
            company_id=9901,
            employee_id=emp_id,
            date=datetime.datetime(2026, 9, 1, 10, 0),
            description="Advance",
            amount=300.0,
            is_paid=False,
            payroll_id=0,
        )
        db.add(adv1)
        db.flush()
        adv1_id = adv1.id
        adv1_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-09-01",
            txn_type="Debit",
            module="HR",
            category="Advance",
            amount=300.0,
            payment_account="Bidirectional Test Cash",
            related_record_id=adv1_id,
            source_module="HR_PAYROLL",
            source_section="EMPLOYEE_ACCOUNT_LEDGER",
            source_record_id=adv1_id,
            source_transaction_type="EMPLOYEE_ADVANCE",
            description="Advance to Bidirectional Emp",
        )
        db.add(adv1_txn)
        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        acct_row.current_balance = 9700.0
        db.commit()
        adv1_txn_id = adv1_txn.id
    finally:
        db.close()

    # Create payroll & disburse settlement
    p_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-09-01", "to_date": "2026-09-01", "employee_ids": [emp_id]},
        headers=hdrs,
    )
    assert p_res.status_code == 200, p_res.text
    payroll_id = p_res.json()[0]["id"]

    pay_res = client.post(
        f"/hr/payroll/{payroll_id}/payment",
        json={
            "advance_deduction": 100.0,
            "paid_amount": 500.0,
            "payment_date": "2026-09-02",
            "payment_account": "Bidirectional Test Cash",
            "payment_account_id": acct_id,
        },
        headers=hdrs,
    )
    assert pay_res.status_code == 200, pay_res.text

    db = database.SessionLocal()
    try:
        pr_txn = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == payroll_id,
        ).first()
        assert pr_txn is not None
        pr_txn_id = pr_txn.id
        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        assert acct_row.current_balance == pytest.approx(9200.0)
    finally:
        db.close()

    # Daily Ledger DELETE -> must delete Payroll, settlement WageRecords, unlink adv1, reopen Attendance, restore balance!
    del_pr_txn = client.delete(f"/ledger/transactions/{pr_txn_id}", headers=hdrs)
    assert del_pr_txn.status_code == 200, del_pr_txn.text

    db = database.SessionLocal()
    try:
        assert db.query(models.Transaction).filter(models.Transaction.id == pr_txn_id).first() is None
        assert db.query(models.Payroll).filter(models.Payroll.id == payroll_id).first() is None
        att_after = db.query(models.Attendance).filter(models.Attendance.id == att_id).first()
        assert att_after.is_closed == 0 and att_after.payroll_id is None
        adv1_after = db.query(models.WageRecord).filter(models.WageRecord.id == adv1_id).first()
        assert adv1_after is not None and adv1_after.payroll_id == 0
        settlements = db.query(models.WageRecord).filter(
            models.WageRecord.employee_id == emp_id,
            models.WageRecord.description.in_(["Payment", "Advance Deduction"]),
        ).all()
        assert settlements == []
        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        assert acct_row.current_balance == pytest.approx(9700.0)
    finally:
        db.close()

    # 2. Vice versa: Payroll DELETE -> deletes Daily Ledger HR_PAYROLL transaction & restores balance
    p2_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-09-01", "to_date": "2026-09-01", "employee_ids": [emp_id]},
        headers=hdrs,
    )
    assert p2_res.status_code == 200, p2_res.text
    payroll2_id = p2_res.json()[0]["id"]
    pay2_res = client.post(
        f"/hr/payroll/{payroll2_id}/payment",
        json={
            "advance_deduction": 0.0,
            "paid_amount": 400.0,
            "payment_date": "2026-09-03",
            "payment_account": "Bidirectional Test Cash",
            "payment_account_id": acct_id,
        },
        headers=hdrs,
    )
    assert pay2_res.status_code == 200, pay2_res.text

    del_p2 = client.delete(f"/hr/payroll/{payroll2_id}", headers=hdrs)
    assert del_p2.status_code == 200, del_p2.text
    db = database.SessionLocal()
    try:
        remaining_pr_txn = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == payroll2_id,
        ).first()
        assert remaining_pr_txn is None
        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        assert acct_row.current_balance == pytest.approx(9700.0)
    finally:
        db.close()

    # 3. Employee Advance <-> Daily Ledger (both directions)
    # 3a. Daily Ledger DELETE on EMPLOYEE_ADVANCE removes WageRecord adv1 & restores balance to 10000
    del_adv1_txn = client.delete(f"/ledger/transactions/{adv1_txn_id}", headers=hdrs)
    assert del_adv1_txn.status_code == 200, del_adv1_txn.text
    db = database.SessionLocal()
    try:
        assert db.query(models.WageRecord).filter(models.WageRecord.id == adv1_id).first() is None
        assert db.query(models.Transaction).filter(models.Transaction.id == adv1_txn_id).first() is None
        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        assert acct_row.current_balance == pytest.approx(10000.0)

        # 3b. HR Advance DELETE removes Daily Ledger EMPLOYEE_ADVANCE txn & restores balance
        adv2 = models.WageRecord(
            company_id=9901,
            employee_id=emp_id,
            date=datetime.datetime(2026, 9, 4, 10, 0),
            description="Advance",
            amount=250.0,
            is_paid=False,
            payroll_id=0,
        )
        db.add(adv2)
        db.flush()
        adv2_id = adv2.id
        adv2_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-09-04",
            txn_type="Debit",
            module="HR",
            category="Advance",
            amount=250.0,
            payment_account="Bidirectional Test Cash",
            related_record_id=adv2_id,
            source_module="HR_PAYROLL",
            source_section="EMPLOYEE_ACCOUNT_LEDGER",
            source_record_id=adv2_id,
            source_transaction_type="EMPLOYEE_ADVANCE",
            description="Advance 2 to Bidirectional Emp",
        )
        db.add(adv2_txn)
        acct_row.current_balance = 9750.0
        db.commit()
        adv2_txn_id = adv2_txn.id
    finally:
        db.close()

    del_adv2 = client.delete(f"/hr/advances/{adv2_id}", headers=hdrs)
    assert del_adv2.status_code == 200, del_adv2.text
    db = database.SessionLocal()
    try:
        assert db.query(models.WageRecord).filter(models.WageRecord.id == adv2_id).first() is None
        assert db.query(models.Transaction).filter(models.Transaction.id == adv2_txn_id).first() is None
        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        assert acct_row.current_balance == pytest.approx(10000.0)

        # 4. Purchase Invoice, GST Invoice/Sales, and Asset Maintenance <-> Daily Ledger
        vendor = models.Vendor(company_id=9901, name="Test Husk Vendor")
        client_rec = models.Client(
            company_id=9901,
            company_name="Test Coir Buyer",
            contact_person="Buyer",
            phone="9999999999",
            address="Coimbatore",
        )
        atype = models_assets.AssetType(
            company_id=9901,
            code="TEST_MACH",
            name="Test Machine",
            category="Machinery",
        )
        db.add_all([vendor, client_rec, atype])
        db.flush()

        asset = models_assets.UniversalAsset(
            company_id=9901,
            asset_type_id=atype.id,
            asset_code="AST-TEST-1",
            name="Decorticator 1",
        )
        rmp = models.RawMaterialPurchase(
            company_id=9901,
            vendor_id=vendor.id,
            supplier=vendor.name,
            cost=1000.0,
            paid_amount=500.0,
            payment_status="Partial",
        )
        db.add_all([asset, rmp])
        db.flush()

        pinv = models.PurchaseInvoice(
            company_id=9901,
            invoice_no="PINV-TEST-1",
            purchase_id=rmp.id,
            vendor_id=vendor.id,
            grand_total=1000.0,
            paid_amount=500.0,
            balance_amount=500.0,
            status="Partially Paid",
        )
        inv = models.Invoice(
            company_id=9901,
            client_id=client_rec.id,
            total_amount=800.0,
            paid_amount=300.0,
            payment_status="Partial",
        )
        db.add_all([pinv, inv])
        db.flush()

        ginv = models.GstInvoice(
            company_id=9901,
            invoice_no="GINV-TEST-1",
            sale_id=inv.id,
            customer_snapshot=client_rec.company_name,
            grand_total=800.0,
            paid_amount=300.0,
            balance_amount=500.0,
            status="Partially Paid",
        )
        am_rec = models_assets.AssetMaintenanceRecord(
            company_id=9901,
            maintenance_code="MNT-TEST-1",
            asset_id=asset.id,
            maintenance_type="Repair",
            maintenance_date=datetime.datetime(2026, 9, 5, 10, 0),
            total_cost=700.0,
            total_paid=250.0,
            total_outstanding=450.0,
            payment_status="PARTIALLY PAID",
        )
        db.add_all([ginv, am_rec])
        db.flush()

        am_pay = models_assets.AssetMaintenancePayment(
            voucher_number="AMP-TEST-1",
            company_id=9901,
            maintenance_id=am_rec.id,
            payment_date=datetime.datetime(2026, 9, 5, 12, 0),
            payment_account="Bidirectional Test Cash",
            amount=250.0,
        )
        db.add(am_pay)
        db.flush()

        pinv_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-09-05",
            txn_type="Debit",
            module="Purchase",
            category="Raw Material",
            amount=500.0,
            payment_account="Bidirectional Test Cash",
            related_record_id=pinv.id,
            source_module="PURCHASE_INVOICE",
            source_record_id=pinv.id,
            description="Payment for PINV-TEST-1",
        )
        ginv_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-09-05",
            txn_type="Credit",
            module="Sales",
            category="Invoice",
            amount=300.0,
            payment_account="Bidirectional Test Cash",
            related_record_id=ginv.id,
            source_module="GST_INVOICE",
            source_record_id=ginv.id,
            description="Receipt for GINV-TEST-1",
        )
        am_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-09-05",
            txn_type="Debit",
            module="Asset Maintenance",
            category="Repair",
            amount=250.0,
            payment_account="Bidirectional Test Cash",
            related_record_id=am_pay.id,
            source_module="ASSET_MAINTENANCE",
            source_record_id=am_pay.id,
            description="Maintenance payment MNT-TEST-1",
        )
        db.add_all([pinv_txn, ginv_txn, am_txn])
        db.flush()
        am_pay.financial_transaction_id = am_txn.id
        # Balance = 10000 - 500 + 300 - 250 = 9550
        acct_row.current_balance = 9550.0
        db.commit()
        rmp_id, pinv_id, inv_id, ginv_id, am_id = rmp.id, pinv.id, inv.id, ginv.id, am_rec.id
        pinv_txn_id, ginv_txn_id, am_txn_id = pinv_txn.id, ginv_txn.id, am_txn.id
    finally:
        db.close()

    assert client.delete(f"/ledger/transactions/{pinv_txn_id}", headers=hdrs).status_code == 200
    assert client.delete(f"/ledger/transactions/{ginv_txn_id}", headers=hdrs).status_code == 200
    assert client.delete(f"/ledger/transactions/{am_txn_id}", headers=hdrs).status_code == 200

    db = database.SessionLocal()
    try:
        pinv_after = db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == pinv_id).first()
        rmp_after = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == rmp_id).first()
        assert pinv_after.paid_amount == pytest.approx(0.0)
        assert pinv_after.balance_amount == pytest.approx(1000.0)
        assert pinv_after.status == "Unpaid"
        assert rmp_after.paid_amount == pytest.approx(0.0)
        assert rmp_after.payment_status == "Unpaid"

        ginv_after = db.query(models.GstInvoice).filter(models.GstInvoice.id == ginv_id).first()
        inv_after = db.query(models.Invoice).filter(models.Invoice.id == inv_id).first()
        assert ginv_after.paid_amount == pytest.approx(0.0)
        assert ginv_after.status == "Unpaid"
        assert inv_after.paid_amount == pytest.approx(0.0)
        assert inv_after.payment_status == "Unpaid"

        am_after = db.query(models_assets.AssetMaintenanceRecord).filter(
            models_assets.AssetMaintenanceRecord.id == am_id
        ).first()
        assert am_after.total_paid == pytest.approx(0.0)
        assert am_after.total_outstanding == pytest.approx(700.0)
        assert (am_after.payment_status or "").upper() == "UNPAID"
        assert db.query(models_assets.AssetMaintenancePayment).filter(
            models_assets.AssetMaintenancePayment.maintenance_id == am_id
        ).all() == []

        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        assert acct_row.current_balance == pytest.approx(10000.0)

        # 5. Purchase Invoice DELETE -> removes linked Daily Ledger txn & restores balance
        pinv2 = models.PurchaseInvoice(
            company_id=9901,
            invoice_no="PINV-TEST-2",
            grand_total=400.0,
            paid_amount=400.0,
            balance_amount=0.0,
            status="Paid",
        )
        db.add(pinv2)
        db.flush()
        pinv2_id = pinv2.id
        pinv2_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-09-06",
            txn_type="Debit",
            module="Purchase",
            category="Raw Material",
            amount=400.0,
            payment_account="Bidirectional Test Cash",
            related_record_id=pinv2_id,
            source_module="PURCHASE_INVOICE",
            source_record_id=pinv2_id,
            description="Payment for PINV-TEST-2",
        )
        db.add(pinv2_txn)
        acct_row.current_balance = 9600.0
        db.commit()
        pinv2_txn_id = pinv2_txn.id
    finally:
        db.close()

    del_pinv2 = client.delete(f"/inventory/purchase-invoices/{pinv2_id}", headers=hdrs)
    assert del_pinv2.status_code == 200, del_pinv2.text
    db = database.SessionLocal()
    try:
        assert db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == pinv2_id).first() is None
        assert db.query(models.Transaction).filter(models.Transaction.id == pinv2_txn_id).first() is None
        acct_row = db.query(models.Account).filter(models.Account.id == acct_id).first()
        assert acct_row.current_balance == pytest.approx(10000.0)
    finally:
        db.close()


def test_20_daily_ledger_modify_update_cascades_bidirectional_across_modules(hr_env):
    import models_assets
    hdrs = hr_env["admin_hdrs"]

    db = database.SessionLocal()
    try:
        acc_a = models.Account(
            company_id=9901,
            name="Mod Cash A",
            type="Cash",
            opening_balance=10000.0,
            current_balance=10000.0,
            active=True,
        )
        acc_b = models.Account(
            company_id=9901,
            name="Mod Bank B",
            type="Bank",
            opening_balance=5000.0,
            current_balance=5000.0,
            active=True,
        )
        db.add_all([acc_a, acc_b])
        db.commit()
        db.refresh(acc_a)
        db.refresh(acc_b)
        acc_a_id, acc_b_id = acc_a.id, acc_b.id
    finally:
        db.close()

    emp = client.post(
        "/hr/employees",
        json={"name": "Modify Emp", "designation": "Operator", "wage_type": "Daily", "wage_rate": 600},
        headers=hdrs,
    ).json()
    emp_id = emp["id"]
    assert client.post(
        "/hr/attendance",
        json={"employee_id": emp_id, "date": "2026-10-01T09:00:00", "status": "Present"},
        headers=hdrs,
    ).status_code == 200

    # 1. HR Payroll <-> Daily Ledger modify/update
    p_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-10-01", "to_date": "2026-10-01", "employee_ids": [emp_id]},
        headers=hdrs,
    )
    assert p_res.status_code == 200, p_res.text
    p_id = p_res.json()[0]["id"]

    assert client.post(
        f"/hr/payroll/{p_id}/payment",
        json={
            "advance_deduction": 0.0,
            "paid_amount": 400.0,
            "payment_date": "2026-10-02",
            "payment_account": "Mod Cash A",
            "payment_account_id": acc_a_id,
        },
        headers=hdrs,
    ).status_code == 200

    db = database.SessionLocal()
    try:
        pr_txn = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == p_id,
        ).first()
        assert pr_txn is not None
        pr_txn_id = pr_txn.id
    finally:
        db.close()

    # Daily Ledger PUT -> Payroll (600 Paid on Mod Bank B) + Account Ledger Payment row + Balances
    upd_pr_tx = client.put(
        f"/ledger/transactions/{pr_txn_id}",
        json={"amount": 600.0, "payment_account": "Mod Bank B", "txn_date": "2026-10-03"},
        headers=hdrs,
    )
    assert upd_pr_tx.status_code == 200, upd_pr_tx.text

    db = database.SessionLocal()
    try:
        p_after = db.query(models.Payroll).filter(models.Payroll.id == p_id).first()
        assert p_after.paid_amount == pytest.approx(600.0)
        assert p_after.balance == pytest.approx(0.0)
        assert p_after.status == "Paid"
        assert p_after.payment_account == "Mod Bank B"
        pay_wr = db.query(models.WageRecord).filter(
            models.WageRecord.payroll_id == p_id,
            models.WageRecord.description == "Payment",
        ).first()
        assert pay_wr is not None and pay_wr.amount == pytest.approx(600.0)
        assert db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance == pytest.approx(10000.0)
        assert db.query(models.Account).filter(models.Account.id == acc_b_id).first().current_balance == pytest.approx(4400.0)
    finally:
        db.close()

    # Vice versa: Payroll payment update -> Daily Ledger txn & balances
    assert client.post(
        f"/hr/payroll/{p_id}/payment",
        json={
            "advance_deduction": 0.0,
            "paid_amount": 500.0,
            "payment_date": "2026-10-04",
            "payment_account": "Mod Cash A",
            "payment_account_id": acc_a_id,
        },
        headers=hdrs,
    ).status_code == 200

    db = database.SessionLocal()
    try:
        pr_txn2 = db.query(models.Transaction).filter(models.Transaction.id == pr_txn_id).first()
        assert pr_txn2.amount == pytest.approx(500.0)
        assert pr_txn2.payment_account == "Mod Cash A"
        assert db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance == pytest.approx(9500.0)
        assert db.query(models.Account).filter(models.Account.id == acc_b_id).first().current_balance == pytest.approx(5000.0)

        # 2. Employee Advance <-> Daily Ledger modify/update
        adv = models.WageRecord(
            company_id=9901,
            employee_id=emp_id,
            date=datetime.datetime(2026, 10, 4, 10, 0),
            description="Advance",
            amount=300.0,
            is_paid=False,
            payroll_id=0,
        )
        db.add(adv)
        db.flush()
        adv_id = adv.id
        adv_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-10-04",
            txn_type="Debit",
            module="HR",
            category="Advance",
            amount=300.0,
            payment_account="Mod Cash A",
            related_record_id=adv_id,
            source_module="HR_PAYROLL",
            source_section="EMPLOYEE_ACCOUNT_LEDGER",
            source_record_id=adv_id,
            source_transaction_type="EMPLOYEE_ADVANCE",
            description="Advance to Modify Emp",
        )
        db.add(adv_txn)
        db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance = 9200.0
        db.commit()
        adv_txn_id = adv_txn.id
    finally:
        db.close()

    # Daily Ledger PUT -> Employee Account Ledger Advance
    assert client.put(
        f"/ledger/transactions/{adv_txn_id}",
        json={"amount": 450.0, "payment_account": "Mod Bank B", "txn_date": "2026-10-05"},
        headers=hdrs,
    ).status_code == 200

    db = database.SessionLocal()
    try:
        adv_after = db.query(models.WageRecord).filter(models.WageRecord.id == adv_id).first()
        assert adv_after.amount == pytest.approx(450.0)
        assert adv_after.date.strftime("%Y-%m-%d") == "2026-10-05"
        assert db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance == pytest.approx(9500.0)
        assert db.query(models.Account).filter(models.Account.id == acc_b_id).first().current_balance == pytest.approx(4550.0)
    finally:
        db.close()

    # Vice versa: PUT /hr/advances/{adv_id} -> Daily Ledger
    upd_adv = client.put(
        f"/hr/advances/{adv_id}",
        json={"amount": 200.0, "payment_account": "Mod Cash A", "date": "2026-10-06", "remarks": "Corrected"},
        headers=hdrs,
    )
    assert upd_adv.status_code == 200, upd_adv.text

    db = database.SessionLocal()
    try:
        adv_txn_after = db.query(models.Transaction).filter(models.Transaction.id == adv_txn_id).first()
        assert adv_txn_after.amount == pytest.approx(200.0)
        assert adv_txn_after.payment_account == "Mod Cash A"
        assert adv_txn_after.txn_date == "2026-10-06"
        assert db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance == pytest.approx(9300.0)
        assert db.query(models.Account).filter(models.Account.id == acc_b_id).first().current_balance == pytest.approx(5000.0)

        # 3. Purchase Invoice, Raw Material Purchase, GST Invoice, Sales Order, Asset Maintenance <-> Daily Ledger
        vendor = models.Vendor(company_id=9901, name="Mod Vendor")
        client_rec = models.Client(
            company_id=9901,
            company_name="Mod Buyer",
            contact_person="Buyer",
            phone="8888888888",
            address="Pollachi",
        )
        atype = models_assets.AssetType(company_id=9901, code="MOD_MACH", name="Mod Machine", category="Machinery")
        db.add_all([vendor, client_rec, atype])
        db.flush()

        asset = models_assets.UniversalAsset(
            company_id=9901, asset_type_id=atype.id, asset_code="AST-MOD-1", name="Decorticator Mod"
        )
        rmp1 = models.RawMaterialPurchase(
            company_id=9901,
            vendor_id=vendor.id,
            supplier=vendor.name,
            quantity_primary=10.0,
            price_per_unit=100.0,
            cost=1000.0,
            paid_amount=400.0,
            payment_status="Partial",
        )
        rmp2 = models.RawMaterialPurchase(
            company_id=9901,
            vendor_id=vendor.id,
            supplier=vendor.name,
            quantity_primary=10.0,
            price_per_unit=90.0,
            cost=900.0,
            paid_amount=0.0,
            payment_status="Unpaid",
        )
        db.add_all([asset, rmp1, rmp2])
        db.flush()

        pinv = models.PurchaseInvoice(
            company_id=9901,
            invoice_no="PINV-MOD-1",
            purchase_id=rmp1.id,
            vendor_id=vendor.id,
            grand_total=1000.0,
            paid_amount=400.0,
            balance_amount=600.0,
            payment_account="Mod Cash A",
            payment_account_id=acc_a_id,
            status="Partially Paid",
        )
        sale1 = models.Invoice(company_id=9901, client_id=client_rec.id, total_amount=800.0, paid_amount=300.0, payment_status="Partial")
        sale2 = models.Invoice(company_id=9901, client_id=client_rec.id, total_amount=750.0, paid_amount=0.0, payment_status="Unpaid")
        db.add_all([pinv, sale1, sale2])
        db.flush()

        ginv = models.GstInvoice(
            company_id=9901,
            invoice_no="GINV-MOD-1",
            sale_id=sale1.id,
            customer_snapshot=client_rec.company_name,
            grand_total=800.0,
            paid_amount=300.0,
            balance_amount=500.0,
            status="Partially Paid",
        )
        am_rec = models_assets.AssetMaintenanceRecord(
            company_id=9901,
            maintenance_code="MNT-MOD-1",
            asset_id=asset.id,
            maintenance_type="Repair",
            maintenance_date=datetime.datetime(2026, 10, 5, 10, 0),
            total_cost=700.0,
            total_paid=250.0,
            total_outstanding=450.0,
            payment_status="PARTIALLY PAID",
        )
        db.add_all([ginv, am_rec])
        db.flush()

        am_pay = models_assets.AssetMaintenancePayment(
            voucher_number="AMP-MOD-1",
            company_id=9901,
            maintenance_id=am_rec.id,
            payment_date=datetime.datetime(2026, 10, 5, 12, 0),
            payment_account="Mod Cash A",
            amount=250.0,
        )
        db.add(am_pay)
        db.flush()

        pinv_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-10-05",
            txn_type="Debit",
            module="Purchase",
            category="Raw Material",
            amount=400.0,
            payment_account="Mod Cash A",
            related_record_id=pinv.id,
            source_module="PURCHASE_INVOICE",
            source_record_id=pinv.id,
            description="Payment for PINV-MOD-1",
        )
        ginv_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-10-05",
            txn_type="Credit",
            module="Sales",
            category="Invoice Payment",
            amount=300.0,
            payment_account="Mod Cash A",
            related_record_id=ginv.id,
            source_module="GST_INVOICE",
            source_record_id=ginv.id,
            description="Receipt for GINV-MOD-1",
        )
        am_txn = models.Transaction(
            company_id=9901,
            txn_date="2026-10-05",
            txn_type="Debit",
            module="Asset",
            category="Asset Maintenance",
            amount=250.0,
            payment_account="Mod Cash A",
            related_record_id=am_rec.id,
            source_module="ASSET_MAINTENANCE",
            source_record_id=am_pay.id,
            description="Maintenance payment MNT-MOD-1",
        )
        db.add_all([pinv_txn, ginv_txn, am_txn])
        db.flush()
        am_pay.financial_transaction_id = am_txn.id
        # Cash A = 9300 - 400 + 300 - 250 = 8950; Bank B = 5000
        db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance = 8950.0
        db.commit()
        rmp1_id, rmp2_id, pinv_id = rmp1.id, rmp2.id, pinv.id
        sale1_id, sale2_id, ginv_id = sale1.id, sale2.id, ginv.id
        am_id, am_pay_id = am_rec.id, am_pay.id
        pinv_txn_id, ginv_txn_id, am_txn_id = pinv_txn.id, ginv_txn.id, am_txn.id
        buyer_id = client_rec.id
    finally:
        db.close()

    # Daily Ledger PUT -> Purchase Invoice (1000 Paid on Bank B)
    assert client.put(
        f"/ledger/transactions/{pinv_txn_id}",
        json={"amount": 1000.0, "payment_account": "Mod Bank B", "txn_date": "2026-10-07"},
        headers=hdrs,
    ).status_code == 200
    # Daily Ledger PUT -> GST Invoice + Sales Order (800 Paid on Bank B)
    assert client.put(
        f"/ledger/transactions/{ginv_txn_id}",
        json={"amount": 800.0, "payment_account": "Mod Bank B", "txn_date": "2026-10-07"},
        headers=hdrs,
    ).status_code == 200
    # Daily Ledger PUT -> Asset Maintenance Voucher (700 FULLY PAID on Bank B)
    assert client.put(
        f"/ledger/transactions/{am_txn_id}",
        json={"amount": 700.0, "payment_account": "Mod Bank B", "txn_date": "2026-10-07"},
        headers=hdrs,
    ).status_code == 200

    db = database.SessionLocal()
    try:
        pinv_after = db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == pinv_id).first()
        rmp1_after = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == rmp1_id).first()
        assert pinv_after.paid_amount == pytest.approx(1000.0)
        assert pinv_after.balance_amount == pytest.approx(0.0)
        assert pinv_after.status == "Paid"
        assert pinv_after.payment_account == "Mod Bank B"
        assert rmp1_after.paid_amount == pytest.approx(1000.0)
        assert rmp1_after.payment_status == "Paid"

        ginv_after = db.query(models.GstInvoice).filter(models.GstInvoice.id == ginv_id).first()
        sale1_after = db.query(models.Invoice).filter(models.Invoice.id == sale1_id).first()
        assert ginv_after.paid_amount == pytest.approx(800.0)
        assert ginv_after.balance_amount == pytest.approx(0.0)
        assert ginv_after.status == "Paid"
        assert sale1_after.paid_amount == pytest.approx(800.0)
        assert sale1_after.payment_status == "Paid"

        am_after = db.query(models_assets.AssetMaintenanceRecord).filter(models_assets.AssetMaintenanceRecord.id == am_id).first()
        am_pay_after = db.query(models_assets.AssetMaintenancePayment).filter(models_assets.AssetMaintenancePayment.id == am_pay_id).first()
        assert am_pay_after.amount == pytest.approx(700.0)
        assert am_pay_after.payment_account == "Mod Bank B"
        assert am_after.total_paid == pytest.approx(700.0)
        assert am_after.total_outstanding == pytest.approx(0.0)
        assert am_after.payment_status == "FULLY PAID"

        # Cash A lost 500 payroll + 200 advance = 9300; Bank B = 5000 - 1000 + 800 - 700 = 4100
        assert db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance == pytest.approx(9300.0)
        assert db.query(models.Account).filter(models.Account.id == acc_b_id).first().current_balance == pytest.approx(4100.0)
    finally:
        db.close()

    # Vice versa: Purchase Invoice PUT -> Daily Ledger txn & balances
    upd_pinv = client.put(
        f"/inventory/purchase-invoices/{pinv_id}",
        json={"paid_amount": 600.0, "payment_account": "Mod Cash A", "payment_date": "2026-10-08"},
        headers=hdrs,
    )
    assert upd_pinv.status_code == 200, upd_pinv.text

    # Vice versa: Raw Material Purchase PUT -> Daily Ledger txn, then Daily Ledger PUT -> Raw Material Purchase
    upd_rmp2 = client.put(
        f"/inventory/raw_materials/{rmp2_id}",
        json={"paid_amount": 350.0, "payment_account": "Mod Bank B", "payment_date": "2026-10-08"},
        headers=hdrs,
    )
    assert upd_rmp2.status_code == 200, upd_rmp2.text

    # Vice versa: Sales Invoice PUT -> Daily Ledger txn
    upd_sale2 = client.put(
        f"/sales/invoices/{sale2_id}",
        json={
            "client_id": buyer_id,
            "total_amount": 750.0,
            "items": [],
            "paid_amount": 400.0,
            "payment_account": "Mod Cash A",
            "payment_date": "2026-10-08",
        },
        headers=hdrs,
    )
    assert upd_sale2.status_code == 200, upd_sale2.text

    db = database.SessionLocal()
    try:
        pinv_txn_after = db.query(models.Transaction).filter(models.Transaction.id == pinv_txn_id).first()
        assert pinv_txn_after.amount == pytest.approx(600.0)
        assert pinv_txn_after.payment_account == "Mod Cash A"

        rmp2_txn = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "PURCHASE",
            models.Transaction.source_record_id == rmp2_id,
        ).first()
        assert rmp2_txn is not None and rmp2_txn.amount == pytest.approx(350.0)
        rmp2_txn_id = rmp2_txn.id

        sale2_txn = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9901,
            models.Transaction.source_module == "SALES",
            models.Transaction.source_record_id == sale2_id,
        ).first()
        assert sale2_txn is not None and sale2_txn.amount == pytest.approx(400.0)

        # Cash A = 9300 - 600 + 400 = 9100; Bank B = 4100 + 1000 - 350 = 4750
        assert db.query(models.Account).filter(models.Account.id == acc_a_id).first().current_balance == pytest.approx(9100.0)
        assert db.query(models.Account).filter(models.Account.id == acc_b_id).first().current_balance == pytest.approx(4750.0)
    finally:
        db.close()

    # And editing rmp2's Daily Ledger txn updates rmp2 in RawMaterialPurchase
    assert client.put(
        f"/ledger/transactions/{rmp2_txn_id}",
        json={"amount": 500.0, "payment_account": "Mod Bank B"},
        headers=hdrs,
    ).status_code == 200
    db = database.SessionLocal()
    try:
        rmp2_final = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == rmp2_id).first()
        assert rmp2_final.paid_amount == pytest.approx(500.0)
        assert rmp2_final.payment_status == "Partial"
        assert db.query(models.Account).filter(models.Account.id == acc_b_id).first().current_balance == pytest.approx(4600.0)
    finally:
        db.close()


def test_21_zero_rate_hours_conversion_and_employee_info_preservation(hr_env):
    admin_hdrs = hr_env["admin_hdrs"]
    basic_hdrs = hr_env["basic_hdrs"]

    # 1. Basic user (without override_conversion_rate) CAN create employee with 0 wage, 0 hours, 0 conversion rate
    zero_emp_res = client.post(
        "/hr/employees",
        json={
            "name": "All Zero Worker",
            "designation": "Trainee",
            "wage_type": "Daily",
            "wage_rate": 0.0,
            "daily_working_hours": 0.0,
            "permission_rate": 0.0,
            "permission_rate_mode": "manual",
        },
        headers=basic_hdrs,
    )
    assert zero_emp_res.status_code == 200, zero_emp_res.text
    z_emp = zero_emp_res.json()
    assert z_emp["wage_rate"] == pytest.approx(0.0)
    assert z_emp["daily_working_hours"] == pytest.approx(0.0)
    assert z_emp["permission_rate"] == pytest.approx(0.0)
    assert z_emp["permission_rate_mode"] == "manual"

    # 2. Updating unrelated Employee Info (e.g. phone) preserves 0 hours, 0 wage, and 0 conversion rate
    upd_phone = client.put(
        f"/hr/employees/{z_emp['id']}",
        json={"phone": "9876543210"},
        headers=basic_hdrs,
    )
    assert upd_phone.status_code == 200, upd_phone.text
    u_zero = upd_phone.json()
    assert u_zero["phone"] == "9876543210"
    assert u_zero["daily_working_hours"] == pytest.approx(0.0)
    assert u_zero["wage_rate"] == pytest.approx(0.0)
    assert u_zero["permission_rate"] == pytest.approx(0.0)
    assert u_zero["permission_rate_mode"] == "manual"

    # 3. Basic user CAN set 0 Rs conversion rate on an 800/day employee without override_conversion_rate
    emp_zero_conv_res = client.post(
        "/hr/employees",
        json={
            "name": "Zero Conv Worker",
            "designation": "Packer",
            "wage_type": "Daily",
            "wage_rate": 800.0,
            "daily_working_hours": 8.0,
            "permission_rate": 0.0,
            "permission_rate_mode": "manual",
        },
        headers=basic_hdrs,
    )
    assert emp_zero_conv_res.status_code == 200, emp_zero_conv_res.text
    zc_emp = emp_zero_conv_res.json()
    assert zc_emp["wage_rate"] == pytest.approx(800.0)
    assert zc_emp["permission_rate"] == pytest.approx(0.0)
    assert zc_emp["permission_rate_mode"] == "manual"

    # Non-zero manual override is still blocked for basic user without override_conversion_rate
    denied_nonzero = client.post(
        "/hr/employees",
        json={
            "name": "Custom Nonzero Blocked",
            "designation": "Packer",
            "wage_type": "Daily",
            "wage_rate": 800.0,
            "daily_working_hours": 8.0,
            "permission_rate": 250.0,
            "permission_rate_mode": "manual",
        },
        headers=basic_hdrs,
    )
    assert denied_nonzero.status_code == 403

    # 4. Attendance & payroll with 0 Rs conversion rate yields 0 permission deduction; 0 wage/hours computes 0 cleanly
    att_zc = client.post(
        "/hr/attendance",
        json={
            "employee_id": zc_emp["id"],
            "date": "2026-12-01T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 2.0,
            "permission_reason": "Zero rate check",
        },
        headers=admin_hdrs,
    )
    assert att_zc.status_code == 200, att_zc.text
    assert att_zc.json()["calculated_daily_salary"] == pytest.approx(800.0)
    summary_zc = client.get("/hr/attendance/daily-summary?date_str=2026-12-01", headers=admin_hdrs).json()
    row_zc = next(r for r in summary_zc if r["employee_id"] == zc_emp["id"])
    assert row_zc["effective_conversion_rate"] == pytest.approx(0.0)
    assert row_zc["permission_deduction"] == pytest.approx(0.0)
    assert row_zc["final_payable_salary"] == pytest.approx(800.0)

    # Preview conversion rate accepts 0 daily_working_hours and 0 wage_rate cleanly
    prev_zero = client.get("/hr/conversion-rate/preview?wage_type=Daily&wage_rate=0&daily_working_hours=0", headers=basic_hdrs)
    assert prev_zero.status_code == 200
    assert prev_zero.json()["conversion_rate"] == pytest.approx(0.0)


def test_payroll_5_and_10_rounding_and_editable_final_net_salary(hr_env):
    from services.hr_calculation_service import ceil_to_5_and_10, floor_to_5_and_10

    # Floor to 5s & 10s (toward -infinity)
    assert floor_to_5_and_10(123.0) == pytest.approx(120.0)
    assert floor_to_5_and_10(127.8) == pytest.approx(125.0)
    assert floor_to_5_and_10(125.0) == pytest.approx(125.0)
    assert floor_to_5_and_10(120.0) == pytest.approx(120.0)
    assert floor_to_5_and_10(4.99) == pytest.approx(0.0)
    assert floor_to_5_and_10(0.0) == pytest.approx(0.0)
    assert floor_to_5_and_10(-2.0) == pytest.approx(-5.0)
    assert floor_to_5_and_10(-5.0) == pytest.approx(-5.0)

    # Ceiling to 5s & 10s (toward +infinity)
    assert ceil_to_5_and_10(123.0) == pytest.approx(125.0)
    assert ceil_to_5_and_10(126.2) == pytest.approx(130.0)
    assert ceil_to_5_and_10(125.0) == pytest.approx(125.0)
    assert ceil_to_5_and_10(120.0) == pytest.approx(120.0)
    assert ceil_to_5_and_10(0.01) == pytest.approx(5.0)
    assert ceil_to_5_and_10(0.0) == pytest.approx(0.0)
    assert ceil_to_5_and_10(-2.0) == pytest.approx(0.0)
    assert ceil_to_5_and_10(-7.0) == pytest.approx(-5.0)

    hdrs = hr_env["admin_hdrs"]
    db = database.SessionLocal()
    try:
        emp = models.Employee(
            company_id=9901,
            name="Rounding Worker",
            designation="Operator",
            wage_type="Daily",
            wage_rate=808.0,
            daily_working_hours=8.0,
            permission_rate=101.0,
            permission_rate_mode="manual",
        )
        db.add(emp)
        db.flush()
        acc = db.query(models.Account).filter(models.Account.company_id == 9901).first()
        if not acc:
            acc = models.Account(
                company_id=9901,
                name="Payroll Cash",
                type="Cash",
                opening_balance=10000.0,
                current_balance=10000.0,
                active=1,
            )
            db.add(acc)
            db.flush()
        acc_id, acc_name = acc.id, acc.name
        db.commit()
        emp_id = emp.id
    finally:
        db.close()

    att_res = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_id,
            "date": "2026-12-08T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 1.2,
            "permission_reason": "5-and-10 floor test",
        },
        headers=hdrs,
    )
    assert att_res.status_code == 200, att_res.text

    calc = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-08", "to_date": "2026-12-08", "employee_ids": [emp_id]},
        headers=hdrs,
    )
    assert calc.status_code == 200, calc.text
    pid = calc.json()[0]["id"]

    # Reject negative permission_deduction
    bad_perm = client.post(
        f"/hr/payroll/{pid}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 0.0, "permission_deduction": -5.0},
        headers=hdrs,
    )
    assert bad_perm.status_code == 400

    # Save edited Final Net Salary (e.g. manual override 750.0) & floored permission deduction (120.0)
    partial = client.post(
        f"/hr/payroll/{pid}/payment",
        json={
            "advance_deduction": 0.0,
            "paid_amount": 500.0,
            "net_salary": 750.0,
            "permission_deduction": floor_to_5_and_10(121.2),
            "payment_date": "2026-12-09",
            "payment_account_id": acc_id,
            "payment_account": acc_name,
        },
        headers=hdrs,
    )
    assert partial.status_code == 200, partial.text
    p_json = partial.json()
    assert p_json["permission_deduction"] == pytest.approx(120.0)
    assert p_json["net_salary"] == pytest.approx(750.0)
    assert p_json["balance"] == pytest.approx(250.0)
    assert p_json["status"] == "Partial"

    # Full settlement against the edited Final Net Salary
    settled = client.post(
        f"/hr/payroll/{pid}/payment",
        json={
            "advance_deduction": 0.0,
            "paid_amount": 750.0,
            "net_salary": 750.0,
            "permission_deduction": 120.0,
            "payment_date": "2026-12-09",
            "payment_account_id": acc_id,
            "payment_account": acc_name,
        },
        headers=hdrs,
    )
    assert settled.status_code == 200, settled.text
    s_json = settled.json()
    assert s_json["net_salary"] == pytest.approx(750.0)
    assert s_json["balance"] == pytest.approx(0.0)
    assert s_json["status"] == "Paid"

    fetched = client.get(f"/hr/payroll/{pid}", headers=hdrs).json()
    assert fetched["net_salary"] == pytest.approx(750.0)
    assert fetched["permission_deduction"] == pytest.approx(120.0)
    assert fetched["status"] == "Paid"
    assert fetched["payment_date"] == "2026-12-09"
    assert fetched["payment_date"] != fetched.get("create_date") or fetched["payment_date"] == "2026-12-09"

    # Daily Ledger entry uses the specified Payment Date ("2026-12-09")
    db_chk = database.SessionLocal()
    try:
        txn = db_chk.query(models.Transaction).filter(
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == pid,
            models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
        ).first()
        assert txn is not None
        assert txn.txn_date == "2026-12-09"
    finally:
        db_chk.close()


def test_account_ledger_deletion_after_payroll_and_attendance_permission_report(hr_env):
    """
    1. After creating Payroll, eligible Account Ledger Details (Advance on unpaid/unsettled payroll,
       and Payroll settlement entries on unlocked payroll) can be deleted with Daily Ledger & balance sync;
       Verified/Locked or Paid/Deducted payroll guards remain enforced with clear error messages.
    2. /hr/employees/{id}/report computes permission_deduction, final_payable_salary, permission_type,
       and permission_reason accurately without defaulting to full pay when permissions apply.
    """
    hdrs = hr_env["admin_hdrs"]
    db = database.SessionLocal()
    try:
        emp = models.Employee(
            company_id=9901,
            name="Perm & Ledger Worker",
            designation="Helper",
            wage_type="Daily",
            wage_rate=800.0,
            daily_working_hours=8.0,
            permission_rate=100.0,
            permission_rate_mode="manual",
        )
        zero_perm_emp = models.Employee(
            company_id=9901,
            name="Paid Perm Worker",
            designation="Operator",
            wage_type="Daily",
            wage_rate=800.0,
            daily_working_hours=8.0,
            permission_rate=0.0,
            permission_rate_mode="manual",
        )
        acc = db.query(models.Account).filter(models.Account.company_id == 9901).first()
        if not acc:
            acc = models.Account(company_id=9901, name="Main Ledger Cash", type="Cash", opening_balance=10000.0, current_balance=10000.0, active=1)
            db.add(acc)
        db.add_all([emp, zero_perm_emp])
        db.commit()
        db.refresh(emp)
        db.refresh(zero_perm_emp)
        db.refresh(acc)
        emp_id = emp.id
        zero_emp_id = zero_perm_emp.id
        acc_id, acc_name = acc.id, acc.name
        start_bal = float(acc.current_balance or 0.0)
    finally:
        db.close()

    # Record attendance with full worked hours + 2h deductible permission + reason
    r1 = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_id,
            "date": "2026-12-10T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 2.0,
            "permission_reason": "Medical checkup",
        },
        headers=hdrs,
    )
    assert r1.status_code == 200, r1.text

    # Employee with 0 permission rate (Paid Permission)
    r2 = client.post(
        "/hr/attendance",
        json={
            "employee_id": zero_emp_id,
            "date": "2026-12-10T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 1.0,
            "permission_reason": "Official bank errand",
        },
        headers=hdrs,
    )
    assert r2.status_code == 200, r2.text

    # Verify /report shows net pay (800 - 200 = 600) + reason + type, not full 800
    rep1 = client.get(f"/hr/employees/{emp_id}/report", headers=hdrs)
    assert rep1.status_code == 200, rep1.text
    rep1_j = rep1.json()
    att1 = rep1_j["attendances"][0]
    assert att1["permission_hours"] == pytest.approx(2.0)
    assert att1["permission_reason"] == "Medical checkup"
    assert att1["permission_deduction"] == pytest.approx(200.0)
    assert att1["calculated_daily_salary"] == pytest.approx(800.0)
    assert att1["final_payable_salary"] == pytest.approx(600.0)
    assert rep1_j["summary"]["total_attendance_salary"] == pytest.approx(600.0)
    assert rep1_j["summary"]["total_permission_deduction"] == pytest.approx(200.0)

    # Zero permission rate keeps full payment without erroneous deduction while still showing reason
    rep2 = client.get(f"/hr/employees/{zero_emp_id}/report", headers=hdrs)
    assert rep2.status_code == 200, rep2.text
    att2 = rep2.json()["attendances"][0]
    assert att2["permission_reason"] == "Official bank errand"
    assert att2["permission_deduction"] == pytest.approx(0.0)
    assert att2["final_payable_salary"] == pytest.approx(800.0)

    # Create two advances with Daily Ledger postings before Payroll creation
    db = database.SessionLocal()
    try:
        adv_a_obj = models.WageRecord(
            company_id=9901,
            employee_id=emp_id,
            description="Advance",
            amount=300.0,
            date=datetime.datetime(2026, 12, 10, 9, 0, 0),
            is_paid=False,
            payroll_id=0,
        )
        adv_b_obj = models.WageRecord(
            company_id=9901,
            employee_id=emp_id,
            description="Advance",
            amount=200.0,
            date=datetime.datetime(2026, 12, 10, 9, 0, 0),
            is_paid=False,
            payroll_id=0,
        )
        db.add_all([adv_a_obj, adv_b_obj])
        db.flush()
        db.add_all([
            models.Transaction(
                company_id=9901,
                txn_date="2026-12-10",
                txn_type="Debit",
                module="HR",
                category="Advance",
                amount=300.0,
                payment_account=acc_name,
                related_record_id=adv_a_obj.id,
                source_module="HR_PAYROLL",
                source_record_id=adv_a_obj.id,
                source_transaction_type="EMPLOYEE_ADVANCE",
                description="Employee Advance - Perm & Ledger Worker",
            ),
            models.Transaction(
                company_id=9901,
                txn_date="2026-12-10",
                txn_type="Debit",
                module="HR",
                category="Advance",
                amount=200.0,
                payment_account=acc_name,
                related_record_id=adv_b_obj.id,
                source_module="HR_PAYROLL",
                source_record_id=adv_b_obj.id,
                source_transaction_type="EMPLOYEE_ADVANCE",
                description="Employee Advance - Perm & Ledger Worker",
            ),
        ])
        from services.common_account_service import recalculate_account_balance_common_aware
        db.flush()
        recalculate_account_balance_common_aware(db, 9901, account_name=acc_name)
        db.commit()
        adv_a_id = adv_a_obj.id
        adv_b_id = adv_b_obj.id
    finally:
        db.close()

    # Create Payroll -> links open advances to payroll_id
    calc = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-10", "to_date": "2026-12-10", "employee_ids": [emp_id]},
        headers=hdrs,
    )
    assert calc.status_code == 200, calc.text
    pid = calc.json()[0]["id"]

    # Deleting adv_a AFTER Payroll creation succeeds cleanly because Payroll is Unpaid & advance_deduction == 0
    del_a = client.delete(f"/hr/advances/{adv_a_id}", headers=hdrs)
    assert del_a.status_code == 200, del_a.text
    db = database.SessionLocal()
    try:
        p_after = db.query(models.Payroll).filter(models.Payroll.id == pid).first()
        assert float(p_after.advance_received or 0.0) == pytest.approx(200.0)
    finally:
        db.close()

    # Settle Payroll with Paid = 400 + Advance Deduction = 200
    pay_res = client.post(
        f"/hr/payroll/{pid}/payment",
        json={
            "advance_deduction": 200.0,
            "paid_amount": 400.0,
            "net_salary": 400.0,
            "payment_date": "2026-12-11",
            "payment_account_id": acc_id,
            "payment_account": acc_name,
        },
        headers=hdrs,
    )
    assert pay_res.status_code == 200, pay_res.text

    # Deleting adv_b while Payroll is Paid/Settled is rejected clearly (409)
    blocked_b = client.delete(f"/hr/advances/{adv_b_id}", headers=hdrs)
    assert blocked_b.status_code == 409
    assert "Payroll #" in blocked_b.json()["detail"]

    # Delete Payroll Settlement (Account Ledger Detail) via DELETE /hr/payroll/{pid}/payment
    del_settle = client.delete(f"/hr/payroll/{pid}/payment", headers=hdrs)
    assert del_settle.status_code == 200, del_settle.text
    ds_j = del_settle.json()
    assert ds_j["status"] == "Unpaid"
    assert ds_j["paid_amount"] == pytest.approx(0.0)
    assert ds_j["advance_deduction"] == pytest.approx(0.0)
    assert ds_j["payment_date"] is None

    # After settlement is deleted, adv_b can now also be deleted cleanly, restoring starting account balance
    del_b = client.delete(f"/hr/advances/{adv_b_id}", headers=hdrs)
    assert del_b.status_code == 200, del_b.text
    db = database.SessionLocal()
    try:
        acc_after = db.query(models.Account).filter(models.Account.id == acc_id).first()
        assert float(acc_after.current_balance or 0.0) == pytest.approx(start_bal)
    finally:
        db.close()

    # Verification Lock safeguard blocks deleting settlement on verified Payroll (no bypass)
    from unittest.mock import patch
    from fastapi import HTTPException
    with patch(
        "services.governance_guard.VerificationLockGuard.check_mutation_allowed",
        side_effect=HTTPException(status_code=423, detail="Payroll record is verified and locked."),
    ) as mock_guard:
        locked_del = client.delete(f"/hr/payroll/{pid}/payment", headers=hdrs)
        assert locked_del.status_code == 423
        assert "verified and locked" in locked_del.json()["detail"].lower()
        assert mock_guard.called


def test_employee_report_and_payroll_permission_day_salary_all_scenarios(hr_env):
    """
    Verifies Day Salary & Permission calculations in /hr/employees/{id}/report and /hr/payroll/preview across:
      1. No permission -> full applicable Day Salary.
      2. Approved permission across Daily, Hourly, and Monthly wage types (incl. WageRecord sync & stale un-prorated row repair).
      3. Rejected permission -> no unauthorized deduction in report or payroll.
      4. Multiple permissions on the same day -> consolidated once without duplicate base salary or duplicate deductions.
      5. Legacy net-saved attendance row -> preserved without double deduction.
    """
    hdrs = hr_env["admin_hdrs"]

    # 1. Daily employee (₹800/day, 8h -> ₹100/hr)
    daily_emp = client.post(
        "/hr/employees",
        json={"name": "Daily Perm Test", "designation": "Operator", "wage_type": "Daily", "wage_rate": 800.0, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    # 2. Hourly employee (₹100/hr, 8h -> ₹100/hr conv)
    hourly_emp = client.post(
        "/hr/employees",
        json={"name": "Hourly Perm Test", "designation": "Weaver", "wage_type": "Hourly", "wage_rate": 100.0, "daily_working_hours": 8.0},
        headers=hdrs,
    ).json()
    # 3. Monthly employee (Dec 2026 has 27 working days with Sunday off -> ₹27000/27 = ₹1000/day, ₹125/hr)
    monthly_emp = client.post(
        "/hr/employees",
        json={"name": "Monthly Perm Test", "designation": "Clerk", "wage_type": "Monthly", "wage_rate": 27000.0, "daily_working_hours": 8.0, "joining_date": "2026-12-01"},
        headers=hdrs,
    ).json()

    # Daily Day 1 (No permission) -> full 800
    assert client.post(
        "/hr/attendance",
        json={"employee_id": daily_emp["id"], "date": "2026-12-01T09:00:00", "status": "Present", "hours_worked": 8.0},
        headers=hdrs,
    ).status_code == 200
    # Daily Day 2 (Approved 2h permission on 8h shift) -> before=800, ded=200, final=600 (+ WageRecord=600)
    assert client.post(
        "/hr/attendance",
        json={
            "employee_id": daily_emp["id"],
            "date": "2026-12-02T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 2.0,
            "permission_reason": "Hospital",
        },
        headers=hdrs,
    ).status_code == 200

    # Hourly Day 2 (8h worked + 1.5h permission) -> before=800, ded=150, final=650
    assert client.post(
        "/hr/attendance",
        json={
            "employee_id": hourly_emp["id"],
            "date": "2026-12-02T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 1.5,
            "permission_reason": "Personal",
        },
        headers=hdrs,
    ).status_code == 200

    # Monthly Day 2 (8h worked + 2h permission) -> before=1000, ded=250, final=750
    assert client.post(
        "/hr/attendance",
        json={
            "employee_id": monthly_emp["id"],
            "date": "2026-12-02T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 2.0,
            "permission_reason": "Bank visit",
        },
        headers=hdrs,
    ).status_code == 200

    # Insert direct DB test rows on Daily employee:
    # - Dec 03: Stale un-prorated full salary (800.0) when hours_worked=6.0 & permission_hours=2.0 -> must prorate to 600, NOT show 800!
    # - Dec 04: Rejected permission (8h worked + 2h permission flagged REJECTED in governance_registry) -> full 800, 0 deduction!
    # - Dec 05: Multiple permission entries on the same day (1.0h "Morning" + 1.5h "Evening") -> consolidated once (800 - 250 = 550)!
    # - Dec 06: Legacy net-saved row (calculated_daily_salary=700 for 8h + 1h perm) -> remains 700 (no double deduction)!
    db = database.SessionLocal()
    try:
        stale_att = models.Attendance(
            company_id=9901,
            employee_id=daily_emp["id"],
            date=datetime.datetime(2026, 12, 3, 9, 0, 0),
            status="Present",
            hours_worked=6.0,
            permission_hours=2.0,
            permission_reason="Early exit",
            calculated_daily_salary=800.0,
            holiday_additional_pay=0.0,
        )
        rej_att = models.Attendance(
            company_id=9901,
            employee_id=daily_emp["id"],
            date=datetime.datetime(2026, 12, 4, 9, 0, 0),
            status="Present",
            hours_worked=8.0,
            permission_hours=2.0,
            permission_reason="Unapproved outing",
            calculated_daily_salary=800.0,
            holiday_additional_pay=0.0,
        )
        multi_1 = models.Attendance(
            company_id=9901,
            employee_id=daily_emp["id"],
            date=datetime.datetime(2026, 12, 5, 9, 0, 0),
            status="Present",
            hours_worked=8.0,
            permission_hours=1.0,
            permission_reason="Morning clinic",
            calculated_daily_salary=800.0,
            holiday_additional_pay=0.0,
        )
        multi_2 = models.Attendance(
            company_id=9901,
            employee_id=daily_emp["id"],
            date=datetime.datetime(2026, 12, 5, 14, 0, 0),
            status="Present",
            hours_worked=8.0,
            permission_hours=1.5,
            permission_reason="Evening errand",
            calculated_daily_salary=800.0,
            holiday_additional_pay=0.0,
        )
        legacy_net = models.Attendance(
            company_id=9901,
            employee_id=daily_emp["id"],
            date=datetime.datetime(2026, 12, 6, 9, 0, 0),
            status="Present",
            hours_worked=8.0,
            permission_hours=1.0,
            permission_reason="Legacy medical",
            calculated_daily_salary=700.0,
            holiday_additional_pay=0.0,
        )
        db.add_all([stale_att, rej_att, multi_1, multi_2, legacy_net])
        db.commit()
        db.refresh(rej_att)
        rej_id = rej_att.id
    finally:
        db.close()

    from services.governance_guard import governance_registry
    from services.governance_state import VerificationStatus
    st_rej = governance_registry.get_or_create_state("attendances", rej_id)
    st_rej.verification_status = VerificationStatus.REJECTED

    rep_d = client.get(f"/hr/employees/{daily_emp['id']}/report?from_date=2026-12-01&to_date=2026-12-06", headers=hdrs).json()
    by_date = {a["date"]: a for a in rep_d["attendances"]}
    assert len(by_date) == 6

    # Dec 01: No permission -> 800
    assert by_date["2026-12-01"]["daily_salary_before_permission"] == pytest.approx(800.0)
    assert by_date["2026-12-01"]["applicable_deduction"] == pytest.approx(0.0)
    assert by_date["2026-12-01"]["final_payable_salary"] == pytest.approx(800.0)

    # Dec 02: Approved 2h permission -> before=800, ded=200, final=600, WageRecord=600
    assert by_date["2026-12-02"]["permission_status"] == "Approved"
    assert by_date["2026-12-02"]["daily_salary_before_permission"] == pytest.approx(800.0)
    assert by_date["2026-12-02"]["applicable_deduction"] == pytest.approx(200.0)
    assert by_date["2026-12-02"]["final_payable_salary"] == pytest.approx(600.0)
    daily_wages = [w for w in rep_d["salary_wages"] if "2026-12-02" in w["date"]]
    assert daily_wages and daily_wages[0]["amount"] == pytest.approx(600.0)

    # Dec 03: Stale full salary + 6h worked + 2h permission -> repaired to 600 (NOT full 800!)
    assert by_date["2026-12-03"]["daily_salary_before_permission"] == pytest.approx(800.0)
    assert by_date["2026-12-03"]["applicable_deduction"] == pytest.approx(200.0)
    assert by_date["2026-12-03"]["final_payable_salary"] == pytest.approx(600.0)

    # Dec 04: Rejected permission -> 0 deduction, full 800 payable
    assert by_date["2026-12-04"]["permission_status"] == "Rejected"
    assert by_date["2026-12-04"]["permission_deduction"] == pytest.approx(0.0)
    assert by_date["2026-12-04"]["applicable_deduction"] == pytest.approx(0.0)
    assert by_date["2026-12-04"]["final_payable_salary"] == pytest.approx(800.0)

    # Dec 05: Multiple permissions on one day -> single day 800 - 250 = 550, combined reasons
    assert by_date["2026-12-05"]["permission_hours"] == pytest.approx(2.5)
    assert by_date["2026-12-05"]["permission_reason"] == "Morning clinic; Evening errand"
    assert by_date["2026-12-05"]["permission_deduction"] == pytest.approx(250.0)
    assert by_date["2026-12-05"]["final_payable_salary"] == pytest.approx(550.0)

    # Dec 06: Legacy net-saved row -> 700 without double deduction
    assert by_date["2026-12-06"]["daily_salary_before_permission"] == pytest.approx(800.0)
    assert by_date["2026-12-06"]["permission_deduction"] == pytest.approx(100.0)
    assert by_date["2026-12-06"]["final_payable_salary"] == pytest.approx(700.0)

    # Total attendance salary in Report matches Payroll preview (800 + 600 + 600 + 800 + 550 + 700 = 4050)
    assert rep_d["summary"]["total_attendance_salary"] == pytest.approx(4050.0)
    prev_res = client.post(
        "/hr/payroll/preview",
        json={
            "from_date": "2026-12-01",
            "to_date": "2026-12-06",
            "employee_ids": [daily_emp["id"], hourly_emp["id"], monthly_emp["id"]],
        },
        headers=hdrs,
    )
    assert prev_res.status_code == 200, prev_res.text
    prev_by_id = {x["employee_id"]: x for x in prev_res.json()["employees"]}
    assert prev_by_id[daily_emp["id"]]["attendance_salary"] == pytest.approx(4050.0)
    assert prev_by_id[hourly_emp["id"]]["attendance_salary"] == pytest.approx(650.0)
    assert prev_by_id[monthly_emp["id"]]["attendance_salary"] == pytest.approx(750.0)

    # Hourly and Monthly reports also match
    rep_h = client.get(f"/hr/employees/{hourly_emp['id']}/report", headers=hdrs).json()
    assert rep_h["attendances"][0]["daily_salary_before_permission"] == pytest.approx(800.0)
    assert rep_h["attendances"][0]["final_payable_salary"] == pytest.approx(650.0)

    rep_m = client.get(f"/hr/employees/{monthly_emp['id']}/report", headers=hdrs).json()
    assert rep_m["attendances"][0]["daily_salary_before_permission"] == pytest.approx(1000.0)
    assert rep_m["attendances"][0]["permission_deduction"] == pytest.approx(250.0)
    assert rep_m["attendances"][0]["final_payable_salary"] == pytest.approx(750.0)


def test_payroll_deduction_breakdown_endpoint_returns_permission_and_advance_details(hr_env):
    hdrs = hr_env["admin_hdrs"]
    db = database.SessionLocal()
    emp_res = client.post(
        "/hr/employees",
        json={"name": "Breakdown Worker", "designation": "Helper", "wage_type": "Daily", "wage_rate": 800.0, "daily_working_hours": 8.0},
        headers=hdrs,
    )
    assert emp_res.status_code == 200, emp_res.text
    emp_id = emp_res.json()["id"]

    # Record attendance with approved permission + reason
    att_res = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_id,
            "date": "2026-12-03",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 2.0,
            "permission_reason": "Family Hospital Visit",
        },
        headers=hdrs,
    )
    assert att_res.status_code == 200, att_res.text

    # Record an Employee Advance with remark
    try:
        adv = models.WageRecord(
            company_id=9901,
            employee_id=emp_id,
            date=datetime.datetime(2026, 12, 2),
            description="Advance",
            amount=500.0,
            remarks="Emergency travel advance",
        )
        db.add(adv)
        db.commit()
    finally:
        db.close()

    calc_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-01", "to_date": "2026-12-05", "employee_ids": [emp_id]},
        headers=hdrs,
    )
    assert calc_res.status_code == 200, calc_res.text
    payroll_id = calc_res.json()[0]["id"]

    # Record settlement with advance deduction
    pay_res = client.post(
        f"/hr/payroll/{payroll_id}/payment",
        json={"advance_deduction": 200.0, "paid_amount": 0.0, "remarks": "Deducted first installment"},
        headers=hdrs,
    )
    assert pay_res.status_code == 200, pay_res.text

    bd_res = client.get(f"/hr/payroll/{payroll_id}/deduction-breakdown", headers=hdrs)
    assert bd_res.status_code == 200, bd_res.text
    data = bd_res.json()
    assert len(data["permission_entries"]) == 1
    assert data["permission_entries"][0]["date"] == "2026-12-03"
    assert data["permission_entries"][0]["permission_hours"] == pytest.approx(2.0)
    assert data["permission_entries"][0]["permission_reason"] == "Family Hospital Visit"
    assert data["permission_entries"][0]["permission_deduction"] > 0

    adv_descs = {a["description"]: a for a in data["advance_entries"]}
    assert "Advance" in adv_descs
    assert adv_descs["Advance"]["remarks"] == "Emergency travel advance"
    assert "Advance Deduction" in adv_descs
    assert adv_descs["Advance Deduction"]["amount"] == pytest.approx(200.0)


def test_payroll_ceil_to_10_rounding_and_settlement(hr_env):
    from services.hr_calculation_service import ceil_to_10, resolve_payroll_payment_settlement

    assert ceil_to_10(12341.0) == pytest.approx(12350.0)
    assert ceil_to_10(12350.0) == pytest.approx(12350.0)
    assert ceil_to_10(12351.0) == pytest.approx(12360.0)
    assert ceil_to_10(0.0) == pytest.approx(0.0)

    eff_net, total_ded, bal, st = resolve_payroll_payment_settlement(
        gross=12541.0,
        perm_ded=0.0,
        is_final_att_sal=False,
        adv_ded=200.0,
        paid_amt=12350.0,
    )
    assert eff_net == pytest.approx(12350.0)
    assert total_ded == pytest.approx(200.0)
    assert bal == pytest.approx(0.0)
    assert st == "Paid"










