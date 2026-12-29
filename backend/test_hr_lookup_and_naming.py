import os
import sys
import uuid
from pathlib import Path

os.environ.setdefault("ENV", "testing")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("DATABASE_URL", "sqlite:///./.pytest_hr_lookup_stub.db")
os.environ.setdefault("SECRET_KEY", "pytest_hr_lookup_secret_key")

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import auth
import database
import main
import models
from rbac import invalidate_permissions_cache
from services import schema_cache
from tenant_db_manager import get_registry_db, get_tenant_db

client = TestClient(main.app)


@pytest.fixture()
def hr_lookup_env(tmp_path):
    db_file = tmp_path / f"hr_lookup_{uuid.uuid4().hex[:8]}.db"
    test_engine = create_engine(
        f"sqlite:///{db_file.as_posix()}",
        connect_args={"check_same_thread": False},
    )
    TestSession = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)

    def _override_db():
        db = TestSession()
        try:
            yield db
        finally:
            db.close()

    prev_tenant = main.app.dependency_overrides.get(get_tenant_db)
    prev_reg = main.app.dependency_overrides.get(get_registry_db)
    prev_db = main.app.dependency_overrides.get(database.get_db)

    main.app.dependency_overrides[get_tenant_db] = _override_db
    main.app.dependency_overrides[get_registry_db] = _override_db
    main.app.dependency_overrides[database.get_db] = _override_db

    schema_cache._ONCE_GUARD_DONE.clear()
    schema_cache._TABLE_EXISTS_CACHE.clear()
    schema_cache._COLUMNS_CACHE.clear()
    invalidate_permissions_cache()
    models.Base.metadata.create_all(bind=test_engine)

    db = TestSession()
    try:
        org = models.Organization(id=10, name="Trakly Coir Group", code="TCG", status="Active")
        comp = models.Company(
            id=1,
            name="Trakly Coir Mill",
            code="TCM",
            organization_id=10,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp])

        admin_pwd = auth.get_password_hash("Admin@123")
        super_admin = models.User(
            id=1,
            username="super_admin",
            name="Global SuperAdmin",
            hashed_password=admin_pwd,
            password_hash=admin_pwd,
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
            status="Active",
        )
        ro_user = models.User(
            id=2,
            username="ro_viewer",
            name="Read Only Viewer",
            hashed_password=admin_pwd,
            password_hash=admin_pwd,
            role="ReadOnly",
            organization_id=10,
            company_id=1,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        mgr_user = models.User(
            id=3,
            username="hr_mgr",
            name="HR Manager",
            hashed_password=admin_pwd,
            password_hash=admin_pwd,
            role="Manager",
            organization_id=10,
            company_id=1,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([super_admin, ro_user, mgr_user])

        mgr_role = models.Role(
            id=30,
            name="HR Manager",
            code="HR_MGR",
            scope="company",
            organization_id=10,
            company_id=1,
            status="Active",
            is_active=True,
        )
        ro_role = models.Role(
            id=31,
            name="ReadOnly",
            code="READONLY",
            scope="company",
            organization_id=10,
            company_id=1,
            status="Active",
            is_active=True,
        )
        db.add_all([mgr_role, ro_role])

        perm_codes = [
            "hr.employees.view",
            "hr.employees.create",
            "hr.employees.edit",
            "hr.employees.manage",
        ]
        for idx, code in enumerate(perm_codes, start=100):
            p = models.Permission(
                id=idx,
                permission_code=code,
                module="hr",
                action=code.split(".")[-1],
                scope="company",
            )
            db.add(p)
            db.flush()
            db.add(models.RolePermission(role_id=30, permission_id=p.id))

        db.add(models.UserRole(user_id=3, role_id=30, organization_id=10, company_id=1, is_active=True))
        db.add(models.UserRole(user_id=2, role_id=31, organization_id=10, company_id=1, is_active=True))

        # Pre-existing employees with historical designations & custom employee type
        emp1 = models.Employee(
            company_id=1,
            name="Murugan S",
            designation="Senior Spinner",
            wage_type="Daily",
            wage_rate=650.0,
            daily_working_hours=8.0,
            employee_type="Company Employee",
            is_active=True,
        )
        emp2 = models.Employee(
            company_id=1,
            name="Selvam K",
            designation="Baler Operator",
            wage_type="Daily",
            wage_rate=550.0,
            daily_working_hours=8.0,
            employee_type="Seasonal Helper",
            is_active=True,
        )
        db.add_all([emp1, emp2])
        db.commit()
    finally:
        db.close()

    invalidate_permissions_cache()
    yield client, {
        "admin_hdrs": {
            "Authorization": f"Bearer {auth.create_access_token({'sub': 'super_admin'})}",
            "X-Company-Id": "1",
        },
        "mgr_hdrs": {
            "Authorization": f"Bearer {auth.create_access_token({'sub': 'hr_mgr'})}",
            "X-Company-Id": "1",
        },
        "ro_hdrs": {
            "Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_viewer'})}",
            "X-Company-Id": "1",
        },
    }

    if prev_tenant is not None:
        main.app.dependency_overrides[get_tenant_db] = prev_tenant
    else:
        main.app.dependency_overrides.pop(get_tenant_db, None)
    if prev_reg is not None:
        main.app.dependency_overrides[get_registry_db] = prev_reg
    else:
        main.app.dependency_overrides.pop(get_registry_db, None)
    if prev_db is not None:
        main.app.dependency_overrides[database.get_db] = prev_db
    else:
        main.app.dependency_overrides.pop(database.get_db, None)
    test_engine.dispose()


def test_designations_and_employee_types_seed_and_preserve_existing_records(hr_lookup_env):
    client, hdrs = hr_lookup_env

    # First read of Designation maps existing employee designations cleanly
    res_d = client.get("/config/items", params={"category": "Designation"}, headers=hdrs["admin_hdrs"])
    assert res_d.status_code == 200
    desig_names = {r["name"] for r in res_d.json()}
    assert "Senior Spinner" in desig_names
    assert "Baler Operator" in desig_names

    # First read of Employee Type seeds 5 canonical types + existing custom employee type
    res_t = client.get("/config/items", params={"category": "Employee Type"}, headers=hdrs["admin_hdrs"])
    assert res_t.status_code == 200
    type_names = {r["name"] for r in res_t.json()}
    assert {
        "Company Employee",
        "External Employee",
        "Intern / Trainee",
        "Temporary / Seasonal",
        "Consultant",
        "Seasonal Helper",
    }.issubset(type_names)


def test_lookup_crud_duplicate_prevention_activate_deactivate_and_rbac(hr_lookup_env):
    client, hdrs = hr_lookup_env

    # ReadOnly user is strictly blocked from mutating lookups
    ro_create = client.post(
        "/config/items",
        json={"category": "Designation", "name": "Boiler Tech", "scope": "company", "status": "Active"},
        headers=hdrs["ro_hdrs"],
    )
    assert ro_create.status_code == 403

    # HR Manager with hr.employees.manage can create Designation & Employee Type
    c_desig = client.post(
        "/config/items",
        json={
            "category": "Designation",
            "name": "Quality Inspector",
            "scope": "company",
            "status": "Active",
            "description": "Checks fiber grading",
        },
        headers=hdrs["mgr_hdrs"],
    )
    assert c_desig.status_code == 200, c_desig.text
    desig_id = c_desig.json()["id"]

    # Duplicate prevention (case-insensitive & trimmed)
    dup_desig = client.post(
        "/config/items",
        json={"category": "Designation", "name": "  quality inspector  ", "scope": "company", "status": "Active"},
        headers=hdrs["mgr_hdrs"],
    )
    assert dup_desig.status_code == 400
    assert "already exists" in dup_desig.json()["detail"].lower()

    # Create custom Employee Type
    c_type = client.post(
        "/config/items",
        json={"category": "Employee Type", "name": "Security Staff", "scope": "company", "status": "Active"},
        headers=hdrs["mgr_hdrs"],
    )
    assert c_type.status_code == 200, c_type.text

    dup_type = client.post(
        "/config/items",
        json={"category": "Employee Type", "name": "security staff", "scope": "company", "status": "Active"},
        headers=hdrs["mgr_hdrs"],
    )
    assert dup_type.status_code == 400

    # Edit & Deactivate Designation
    upd = client.put(
        f"/config/items/{desig_id}",
        json={"name": "Lead Quality Inspector", "status": "Inactive"},
        headers=hdrs["mgr_hdrs"],
    )
    assert upd.status_code == 200
    assert upd.json()["name"] == "Lead Quality Inspector"
    assert upd.json()["status"] == "Inactive"

    # Active filter hides deactivated value; unfiltered list preserves it
    active_list = client.get(
        "/config/items",
        params={"category": "Designation", "status": "Active"},
        headers=hdrs["mgr_hdrs"],
    ).json()
    assert all(r["name"] != "Lead Quality Inspector" for r in active_list)

    all_list = client.get(
        "/config/items",
        params={"category": "Designation"},
        headers=hdrs["mgr_hdrs"],
    ).json()
    assert any(r["name"] == "Lead Quality Inspector" and r["status"] == "Inactive" for r in all_list)

    # Re-activate works cleanly
    react = client.put(
        f"/config/items/{desig_id}",
        json={"status": "Active"},
        headers=hdrs["mgr_hdrs"],
    )
    assert react.status_code == 200
    assert react.json()["status"] == "Active"


def test_employee_persistence_and_filtering_with_custom_type_and_designation(hr_lookup_env):
    client, hdrs = hr_lookup_env

    # Create employee using custom Employee Type & Designation
    emp_res = client.post(
        "/hr/employees",
        json={
            "name": "Karuppiah V",
            "designation": "Boiler Operator",
            "wage_type": "Daily",
            "wage_rate": 700.0,
            "daily_working_hours": 8.0,
            "employee_type": "Security Staff",
        },
        headers=hdrs["admin_hdrs"],
    )
    assert emp_res.status_code == 200, emp_res.text
    created = emp_res.json()
    assert created["designation"] == "Boiler Operator"
    assert created["employee_type"] == "Security Staff"

    # Filter employees by custom Employee Type
    filtered = client.get(
        "/hr/employees",
        params={"employee_type": "Security Staff"},
        headers=hdrs["admin_hdrs"],
    )
    assert filtered.status_code == 200
    names = [e["name"] for e in filtered.json()]
    assert names == ["Karuppiah V"]
