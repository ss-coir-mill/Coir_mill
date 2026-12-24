import os
import sys
from datetime import datetime
from sqlalchemy import event
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, os.path.dirname(__file__))

SCRATCH_DB = Path(os.environ.get("TEST_EMP_TYPE_DB", Path(__file__).parent / ".pytest_emp_type_perf.db"))
if SCRATCH_DB.exists():
    SCRATCH_DB.unlink()

os.environ.setdefault("DATABASE_URL", f"sqlite:///{SCRATCH_DB.as_posix()}")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("ENV", "testing")

import auth
import database
import main as app_main
import models
from services.schema_cache import invalidate_schema_cache
from tenant_db_manager import get_tenant_db

_eng = database.engine
_SessionLocal = database.SessionLocal


@pytest.fixture(scope="module")
def hr_client():
    prev_tenant = app_main.app.dependency_overrides.get(get_tenant_db)
    app_main.app.dependency_overrides[get_tenant_db] = database.get_db
    models.Base.metadata.create_all(bind=_eng)
    invalidate_schema_cache()

    db = _SessionLocal()
    try:
        if not db.query(models.Organisation).filter(models.Organisation.organization_id == 9101).first():
            db.add(models.Organisation(organization_id=9101, org_name="Test EmpType Org 9101", code="TEO91", is_active=True))
        if not db.query(models.Company).filter(models.Company.id == 910008).first():
            db.add(models.Company(id=910008, organization_id=9101, name="Test EmpType Co 910008", status="Active", is_active=True))
        if not db.query(models.User).filter(models.User.username == "test_hr_super_91").first():
            db.add(models.User(
                id=9101,
                username="test_hr_super_91",
                email="hrsuper91@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="SuperAdmin",
                is_global_admin=True,
                is_active=True,
                status="Active",
            ))
        # Legacy employee with NULL employee_type
        emp_legacy = models.Employee(
            id=91001,
            company_id=910008,
            name="Legacy Worker",
            designation="Spinner",
            phone="9876543210",
            wage_type="Daily",
            wage_rate=650.0,
            daily_working_hours=8.0,
            employee_type=None,
            is_active=True,
        )
        emp_ext = models.Employee(
            id=91002,
            company_id=910008,
            name="External Contractor",
            designation="Mechanic",
            phone="9123456789",
            wage_type="Hourly",
            wage_rate=200.0,
            daily_working_hours=8.0,
            employee_type="External Employee",
            is_active=True,
        )
        emp_intern = models.Employee(
            id=91003,
            company_id=910008,
            name="Trainee Ravi",
            designation="Helper",
            phone="9000011111",
            wage_type="Monthly",
            wage_rate=12000.0,
            daily_working_hours=8.0,
            employee_type="Intern / Trainee",
            is_active=True,
        )
        db.add_all([emp_legacy, emp_ext, emp_intern])
        for eid in (91001, 91002, 91003):
            db.add(
                models.Attendance(
                    company_id=910008,
                    employee_id=eid,
                    date=datetime(2026, 12, 24, 9, 0, 0),
                    status="Present",
                    hours_worked=8.0,
                )
            )
        db.commit()
    finally:
        db.close()

    tok = auth.create_access_token({"sub": "test_hr_super_91"})
    client = TestClient(app_main.app)
    yield client, {"Authorization": f"Bearer {tok}", "X-Company-Id": "910008"}
    if prev_tenant is not None:
        app_main.app.dependency_overrides[get_tenant_db] = prev_tenant
    else:
        app_main.app.dependency_overrides.pop(get_tenant_db, None)


def test_employee_type_default_create_edit_and_filters(hr_client):
    client, hdrs = hr_client

    # Legacy employee with NULL employee_type defaults cleanly to 'Company Employee'
    res = client.get("/hr/employees", headers=hdrs)
    assert res.status_code == 200
    all_emps = res.json()
    legacy = next(e for e in all_emps if e["id"] == 91001)
    assert legacy["employee_type"] == "Company Employee"

    # Create Consultant employee
    create_res = client.post(
        "/hr/employees",
        headers=hdrs,
        json={
            "name": "Advisor Kumar",
            "designation": "Safety Consultant",
            "phone": "9988776655",
            "wage_type": "Weekly",
            "wage_rate": 5000.0,
            "daily_working_hours": 8.0,
            "employee_type": "Consultant",
        },
    )
    assert create_res.status_code == 200
    created = create_res.json()
    assert created["employee_type"] == "Consultant"

    # Edit Employee Type -> Temporary / Seasonal
    upd = client.put(
        f"/hr/employees/{created['id']}",
        headers=hdrs,
        json={"employee_type": "Temporary / Seasonal"},
    )
    assert upd.status_code == 200
    assert upd.json()["employee_type"] == "Temporary / Seasonal"

    # Filter by employee_type, wage_type, and search together
    ext_res = client.get("/hr/employees?employee_type=External%20Employee", headers=hdrs)
    assert ext_res.status_code == 200
    assert [e["id"] for e in ext_res.json()] == [91002]

    combo_res = client.get(
        "/hr/employees?employee_type=Intern%20/%20Trainee&wage_type=Monthly&search=Ravi",
        headers=hdrs,
    )
    assert combo_res.status_code == 200
    assert [e["id"] for e in combo_res.json()] == [91003]

    # Attendance filtering by employee_type + date_str
    att_res = client.get("/hr/attendance?date_str=2026-12-24&employee_type=External%20Employee", headers=hdrs)
    assert att_res.status_code == 200
    att_rows = att_res.json()
    assert len(att_rows) == 1
    assert att_rows[0]["employee"]["employee_type"] == "External Employee"

    # Employee report includes employee_type
    rep_res = client.get("/hr/employees/91002/report", headers=hdrs)
    assert rep_res.status_code == 200
    assert rep_res.json()["employee"]["employee_type"] == "External Employee"

    # Payroll preview includes normalized employee_type for selected Company + External employees
    prev_res = client.post(
        "/hr/payroll/preview",
        headers=hdrs,
        json={
            "from_date": "2026-12-01",
            "to_date": "2026-12-24",
            "employee_ids": [91001, 91002],
        },
    )
    assert prev_res.status_code == 200, prev_res.text
    prev_emps = {e["employee_id"]: e for e in prev_res.json().get("employees", [])}
    assert prev_emps[91001]["employee_type"] == "Company Employee"
    assert prev_emps[91002]["employee_type"] == "External Employee"


def test_attendance_and_payroll_avoid_n_plus_one_queries(hr_client):
    client, hdrs = hr_client
    # Warm schema cache once
    client.get("/hr/attendance", headers=hdrs)
    client.get("/hr/payroll", headers=hdrs)

    sql_statements = []

    def _listen(conn, cursor, stmt, params, ctx, executemany):
        sql_statements.append(stmt)

    event.listen(_eng, "before_cursor_execute", _listen)
    try:
        sql_statements.clear()
        att = client.get("/hr/attendance?date_str=2026-12-24", headers=hdrs)
        assert att.status_code == 200
        emp_queries_att = sum(1 for s in sql_statements if "FROM employees" in s)
        # Eager-loaded joinedload produces 0 extra per-row employee SELECTs
        assert emp_queries_att == 0, f"Unexpected N+1 employee queries in /hr/attendance: {sql_statements}"

        sql_statements.clear()
        pay = client.get("/hr/payroll", headers=hdrs)
        assert pay.status_code == 200
        emp_queries_pay = sum(1 for s in sql_statements if "FROM employees" in s)
        assert emp_queries_pay == 0, f"Unexpected N+1 employee queries in /hr/payroll: {sql_statements}"
    finally:
        event.remove(_eng, "before_cursor_execute", _listen)
