import os
import sys
from datetime import datetime
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

# Ensure isolated SQLite test DB before importing backend modules
SCRATCH_DB = Path(os.environ.get("TEST_HOLIDAYS_DB", Path(__file__).parent / ".pytest_holidays.db"))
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


def _grant_role_permissions(db, role_id: int, perm_codes: list[str]):
    for code in perm_codes:
        perm = db.query(models.Permission).filter(models.Permission.permission_code == code).first()
        assert perm is not None, f"Missing seeded permission {code}"
        exists = db.query(models.RolePermission).filter(
            models.RolePermission.role_id == role_id,
            models.RolePermission.permission_id == perm.id,
        ).first()
        if not exists:
            db.add(models.RolePermission(role_id=role_id, permission_id=perm.id))
    db.commit()


@pytest.fixture(scope="module")
def holiday_test_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        # Clean previous test rows in isolated DB if reused
        for tbl in (
            models.Holiday,
            models.WageRecord,
            models.Payroll,
            models.Attendance,
            models.Employee,
            models.UserRole,
            models.RolePermission,
            models.Role,
            models.User,
            models.Company,
            models.Organization,
        ):
            db.query(tbl).delete()
        db.commit()

        # Two isolated organizations
        org1 = models.Organization(organization_id=9101, org_name="Holiday Org One", code="HO1", is_active=True)
        org2 = models.Organization(organization_id=9102, org_name="Holiday Org Two", code="HO2", is_active=True)
        db.add_all([org1, org2])
        db.commit()

        comp1a = models.Company(id=9201, name="Org1 Alpha Mill", organization_id=9101, status="Active", is_active=True)
        comp1b = models.Company(id=9202, name="Org1 Beta Coir", organization_id=9101, status="Active", is_active=True)
        comp2a = models.Company(id=9203, name="Org2 Gamma Mill", organization_id=9102, status="Active", is_active=True)
        db.add_all([comp1a, comp1b, comp2a])
        db.commit()

        # Roles:
        # 1) Org1 Org Admin (org-wide holidays + hr attendance)
        r_org1_admin = models.Role(
            name="Hol Org1 Admin",
            code="HOL_ORG1_ADMIN",
            scope="organisation",
            organization_id=9101,
            status="Active",
            is_active=True,
        )
        # 2) Org1 Company 1A Manager (full holiday + hr perms for company scope)
        r_comp1a_mgr = models.Role(
            name="Hol Comp1A Mgr",
            code="HOL_COMP1A_MGR",
            scope="company",
            organization_id=9101,
            company_id=9201,
            status="Active",
            is_active=True,
        )
        # 3) Attendance-only Clerk (NO holiday CRUD/view permissions)
        r_att_clerk = models.Role(
            name="Hol Att Clerk",
            code="HOL_ATT_CLERK",
            scope="company",
            organization_id=9101,
            company_id=9201,
            status="Active",
            is_active=True,
        )
        # 4) Holiday Viewer Only
        r_hol_viewer = models.Role(
            name="Hol Viewer Only",
            code="HOL_VIEWER_ONLY",
            scope="company",
            organization_id=9101,
            company_id=9201,
            status="Active",
            is_active=True,
        )
        # 5) Org2 Admin
        r_org2_admin = models.Role(
            name="Hol Org2 Admin",
            code="HOL_ORG2_ADMIN",
            scope="organisation",
            organization_id=9102,
            status="Active",
            is_active=True,
        )
        db.add_all([r_org1_admin, r_comp1a_mgr, r_att_clerk, r_hol_viewer, r_org2_admin])
        db.commit()

        full_hr_holiday_perms = [
            "hr.attendance.view",
            "hr.attendance.mark",
            "hr.employees.view",
            "hr.employees.create",
            "hr.holidays.view",
            "hr.holidays.create",
            "hr.holidays.edit",
            "hr.holidays.delete",
            "hr.payroll.view",
            "hr.payroll.calculate",
        ]
        _grant_role_permissions(db, r_org1_admin.id, full_hr_holiday_perms)
        _grant_role_permissions(db, r_org2_admin.id, full_hr_holiday_perms)
        _grant_role_permissions(db, r_comp1a_mgr.id, full_hr_holiday_perms)
        _grant_role_permissions(db, r_att_clerk.id, ["hr.attendance.view", "hr.attendance.mark"])
        _grant_role_permissions(db, r_hol_viewer.id, ["hr.holidays.view"])

        # Users
        pwd = auth.get_password_hash("TestPass123!")
        u_org1 = models.User(
            id=9301,
            username="hol_org1_admin",
            hashed_password=pwd,
            role="OrgAdmin",
            organization_id=9101,
            company_id=None,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_comp1a = models.User(
            id=9302,
            username="hol_comp1a_mgr",
            hashed_password=pwd,
            role="Manager",
            organization_id=9101,
            company_id=9201,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_clerk = models.User(
            id=9303,
            username="hol_att_clerk",
            hashed_password=pwd,
            role="Staff",
            organization_id=9101,
            company_id=9201,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_viewer = models.User(
            id=9304,
            username="hol_viewer",
            hashed_password=pwd,
            role="Staff",
            organization_id=9101,
            company_id=9201,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_org2 = models.User(
            id=9305,
            username="hol_org2_admin",
            hashed_password=pwd,
            role="OrgAdmin",
            organization_id=9102,
            company_id=None,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([u_org1, u_comp1a, u_clerk, u_viewer, u_org2])
        db.commit()

        db.add_all([
            models.UserRole(user_id=u_org1.id, role_id=r_org1_admin.id, organization_id=9101, company_id=None, is_org_admin=True, is_active=True, status="Active"),
            models.UserRole(user_id=u_comp1a.id, role_id=r_comp1a_mgr.id, organization_id=9101, company_id=9201, is_org_admin=False, is_active=True, status="Active"),
            models.UserRole(user_id=u_clerk.id, role_id=r_att_clerk.id, organization_id=9101, company_id=9201, is_org_admin=False, is_active=True, status="Active"),
            models.UserRole(user_id=u_viewer.id, role_id=r_hol_viewer.id, organization_id=9101, company_id=9201, is_org_admin=False, is_active=True, status="Active"),
            models.UserRole(user_id=u_org2.id, role_id=r_org2_admin.id, organization_id=9102, company_id=None, is_org_admin=True, is_active=True, status="Active"),
        ])

        # Employees in Comp1A for Holiday Attendance + Payroll test
        emp_monthly = models.Employee(company_id=9201, name="Emp Monthly A", designation="Supervisor", phone="9000000001", wage_type="Monthly", wage_rate=15000.0)
        emp_daily = models.Employee(company_id=9201, name="Emp Daily B", designation="Operator", phone="9000000002", wage_type="Daily", wage_rate=600.0)
        emp_hourly = models.Employee(company_id=9201, name="Emp Hourly C", designation="Helper", phone="9000000003", wage_type="Hourly", wage_rate=100.0)
        db.add_all([emp_monthly, emp_daily, emp_hourly])
        db.commit()
        db.refresh(emp_monthly)
        db.refresh(emp_daily)
        db.refresh(emp_hourly)

        tokens = {
            "org1": auth.create_access_token({"sub": u_org1.username}),
            "comp1a": auth.create_access_token({"sub": u_comp1a.username}),
            "clerk": auth.create_access_token({"sub": u_clerk.username}),
            "viewer": auth.create_access_token({"sub": u_viewer.username}),
            "org2": auth.create_access_token({"sub": u_org2.username}),
        }

        invalidate_permissions_cache()
        yield {
            "tokens": tokens,
            "emp_monthly_id": emp_monthly.id,
            "emp_daily_id": emp_daily.id,
            "emp_hourly_id": emp_hourly.id,
        }
    finally:
        app.dependency_overrides.pop(get_tenant_db, None)
        db.close()


def _headers(token: str, company_id: int) -> dict:
    return {"Authorization": f"Bearer {token}", "X-Company-ID": str(company_id)}


def test_holiday_permissions_registered_and_not_auto_granted(holiday_test_env):
    db = database.SessionLocal()
    try:
        for code in ("hr.holidays.view", "hr.holidays.create", "hr.holidays.edit", "hr.holidays.delete"):
            p = db.query(models.Permission).filter(models.Permission.permission_code == code).first()
            assert p is not None, f"Permission {code} should exist"
            assert p.module == "hr"
            assert p.screen == "Attendance"

        # Attendance-only clerk does NOT automatically get holiday management permissions
        tokens = holiday_test_env["tokens"]
        r = client.get("/hr/holidays", headers=_headers(tokens["clerk"], 9201))
        assert r.status_code == 403
        r_post = client.post(
            "/hr/holidays",
            json={"holiday_date": "2026-01-26", "name": "Republic Day", "scope": "company"},
            headers=_headers(tokens["clerk"], 9201),
        )
        assert r_post.status_code == 403
    finally:
        db.close()


def test_org_and_company_holiday_scoping_and_crud(holiday_test_env):
    tokens = holiday_test_env["tokens"]

    # 1. Org1 Admin creates an Organization-wide holiday -> shared across Comp1A (9201) & Comp1B (9202)
    r_create_org = client.post(
        "/hr/holidays",
        json={
            "holiday_date": "2026-01-14",
            "name": "Pongal",
            "description": "Harvest Festival",
            "scope": "organisation",
        },
        headers=_headers(tokens["org1"], 9201),
    )
    assert r_create_org.status_code == 200, r_create_org.text
    org_hol = r_create_org.json()
    assert org_hol["scope"] == "organisation"
    assert org_hol["company_id"] is None
    assert org_hol["organization_id"] == 9101

    # Duplicate org-wide holiday on same date is rejected cleanly
    r_dup = client.post(
        "/hr/holidays",
        json={"holiday_date": "2026-01-14", "name": "Pongal Duplicate", "scope": "organisation"},
        headers=_headers(tokens["org1"], 9202),
    )
    assert r_dup.status_code == 400

    # Comp1B sees Org1's org-wide holiday (exactly 1 row, no per-employee/company duplication)
    r_list_1b = client.get("/hr/holidays", headers=_headers(tokens["org1"], 9202))
    assert r_list_1b.status_code == 200
    assert any(h["id"] == org_hol["id"] and h["name"] == "Pongal" for h in r_list_1b.json())

    # 2. Comp1A Manager creates a Company-only holiday -> visible in Comp1A ONLY, not Comp1B
    r_create_comp = client.post(
        "/hr/holidays",
        json={
            "holiday_date": "2026-02-05",
            "name": "Mill Maintenance Day",
            "description": "Alpha Mill only",
            "scope": "company",
        },
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_create_comp.status_code == 200, r_create_comp.text
    comp_hol = r_create_comp.json()
    assert comp_hol["scope"] == "company"
    assert comp_hol["company_id"] == 9201

    ids_1a = {h["id"] for h in client.get("/hr/holidays", headers=_headers(tokens["org1"], 9201)).json()}
    ids_1b = {h["id"] for h in client.get("/hr/holidays", headers=_headers(tokens["org1"], 9202)).json()}
    assert org_hol["id"] in ids_1a and comp_hol["id"] in ids_1a
    assert org_hol["id"] in ids_1b and comp_hol["id"] not in ids_1b

    # 3. Company-level user cannot create/edit/delete Org-wide holidays
    r_forbid_org_create = client.post(
        "/hr/holidays",
        json={"holiday_date": "2026-05-01", "name": "May Day", "scope": "organisation"},
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_forbid_org_create.status_code == 403

    r_forbid_org_edit = client.put(
        f"/hr/holidays/{org_hol['id']}",
        json={"name": "Pongal Tampered"},
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_forbid_org_edit.status_code == 403

    r_forbid_org_del = client.delete(
        f"/hr/holidays/{org_hol['id']}",
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_forbid_org_del.status_code == 403

    # 4. Cross-organization isolation: Org2 cannot see, edit, or delete Org1 holidays
    r_org2_list = client.get("/hr/holidays", headers=_headers(tokens["org2"], 9203))
    assert r_org2_list.status_code == 200
    assert len(r_org2_list.json()) == 0

    assert client.put(
        f"/hr/holidays/{org_hol['id']}",
        json={"name": "Hack"},
        headers=_headers(tokens["org2"], 9203),
    ).status_code == 403
    assert client.delete(
        f"/hr/holidays/{comp_hol['id']}",
        headers=_headers(tokens["org2"], 9203),
    ).status_code == 403

    # 5. Viewer-only user can list, but cannot edit/create/delete
    assert client.get("/hr/holidays", headers=_headers(tokens["viewer"], 9201)).status_code == 200
    assert client.put(
        f"/hr/holidays/{comp_hol['id']}",
        json={"name": "NoEdit"},
        headers=_headers(tokens["viewer"], 9201),
    ).status_code == 403
    assert client.delete(
        f"/hr/holidays/{comp_hol['id']}",
        headers=_headers(tokens["viewer"], 9201),
    ).status_code == 403

    # 6. Comp1A Manager updates and deletes their own company holiday cleanly
    r_upd = client.put(
        f"/hr/holidays/{comp_hol['id']}",
        json={"name": "Alpha Mill Founders Day", "description": "Updated note"},
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_upd.status_code == 200
    assert r_upd.json()["name"] == "Alpha Mill Founders Day"

    r_del = client.delete(f"/hr/holidays/{comp_hol['id']}", headers=_headers(tokens["comp1a"], 9201))
    assert r_del.status_code == 200


def test_attendance_entry_on_holiday_and_payroll_unaffected(holiday_test_env):
    tokens = holiday_test_env["tokens"]
    emp_monthly_id = holiday_test_env["emp_monthly_id"]
    emp_daily_id = holiday_test_env["emp_daily_id"]
    emp_hourly_id = holiday_test_env["emp_hourly_id"]

    # Ensure 2026-01-14 is configured as Holiday ('Pongal') from earlier test
    r_att_hols = client.get("/hr/attendance/holidays?holiday_date=2026-01-14", headers=_headers(tokens["clerk"], 9201))
    assert r_att_hols.status_code == 200
    assert len(r_att_hols.json()) == 1
    assert r_att_hols.json()[0]["name"] == "Pongal"

    # Employee B (Daily) worked on the holiday -> Allowed!
    r_b = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_daily_id,
            "date": "2026-01-14T09:00:00",
            "status": "Present",
            "hours_worked": 8.0,
            "notes": "Worked holiday shift",
        },
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_b.status_code == 200, r_b.text
    assert r_b.json()["status"] == "Present"

    # Employee C (Hourly) worked 5 hrs on the holiday -> Allowed!
    r_c = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_hourly_id,
            "date": "2026-01-14T09:00:00",
            "status": "Present",
            "hours_worked": 5.0,
            "notes": "Worked 5 hrs on Pongal",
        },
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_c.status_code == 200, r_c.text
    assert r_c.json()["hours_worked"] == 5.0

    # Employee A (Monthly) did NOT work -> NO auto-created Absent/Present attendance row on holiday!
    db = database.SessionLocal()
    try:
        emp_a_att = db.query(models.Attendance).filter(models.Attendance.employee_id == emp_monthly_id).all()
        assert len(emp_a_att) == 0, "Holiday must NOT auto-mark employees who did not work"
    finally:
        db.close()

    # Payroll calculation: Hourly (5*100=500), Daily (1*600=600), Monthly prorated on Paid Holiday (15000/27 = 555.56)
    r_pay = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-01-14", "to_date": "2026-01-14"},
        headers=_headers(tokens["comp1a"], 9201),
    )
    assert r_pay.status_code == 200, r_pay.text
    payrolls = {p["employee_id"]: p for p in r_pay.json()}
    assert payrolls[emp_hourly_id]["net_salary"] == pytest.approx(500.0)
    assert payrolls[emp_daily_id]["net_salary"] == pytest.approx(600.0)
    assert payrolls[emp_monthly_id]["net_salary"] == pytest.approx(round(15000.0 / 27.0, 2))
