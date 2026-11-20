import os
import sys
import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from main import app
from database import SessionLocal
import models
import auth
from permission_registry import (
    MASTER_PERMISSIONS,
    get_default_permission_codes_for_level,
    get_default_permission_ids_for_level
)
from rbac import RBACService

client = TestClient(app)

@pytest.fixture(scope="function")
def db_session():
    db = SessionLocal()
    try:
        yield db
    finally:
        try:
            db.close()
        except Exception:
            pass


def test_permission_defaults_matrix(db_session):
    """Verify that get_default_permission_codes_for_level accurately maps the 4 tiers."""
    sys_codes = get_default_permission_codes_for_level("system")
    org_codes = get_default_permission_codes_for_level("organisation")
    comp_codes = get_default_permission_codes_for_level("company")
    ro_codes = get_default_permission_codes_for_level("read_only")

    assert len(sys_codes) == 88, f"System Level must cover all 88 permissions, got {len(sys_codes)}"
    assert len(org_codes) == 41, f"Organization Level must cover CEO preset (41 permissions), got {len(org_codes)}"
    assert len(comp_codes) == 73, f"Company Level must cover Admin preset (73 permissions), got {len(comp_codes)}"
    assert len(ro_codes) == 25, f"Read Only must cover view/read features strictly (25 permissions), got {len(ro_codes)}"

    # Read Only must NOT contain any write/mutation action
    mutation_keywords = {"create", "add", "edit", "update", "delete", "remove", "approve", "cancel", "pay", "purge", "sync"}
    for c in ro_codes:
        parts = c.split(".")
        action = parts[-1]
        assert action not in mutation_keywords, f"Read Only default contains mutation action: {c}"

    # Verify ID resolution against DB
    sys_ids = get_default_permission_ids_for_level(db_session, "system")
    assert len(sys_ids) == len(sys_codes)


def test_system_admin_full_access(db_session):
    """System Admin has universal visibility across all 4 levels and platform data."""
    admin_user = db_session.query(models.User).filter(
        (models.User.role == "SuperAdmin") | (models.User.is_global_admin == True)
    ).first()
    assert admin_user is not None, "SuperAdmin must exist"

    token = auth.create_access_token(data={"sub": admin_user.username})
    headers = {"Authorization": f"Bearer {token}"}

    # System Admin can list all roles
    res = client.get("/roles", headers=headers)
    assert res.status_code == 200
    roles = res.json()
    assert len(roles) > 0
    scopes = set(r["scope"] for r in roles)
    assert "system" in scopes or any(r["is_system_role"] for r in roles)

    # System Admin can get defaults for all tiers
    for level in ["system", "organisation", "company", "read_only"]:
        def_res = client.get(f"/roles/defaults?level={level}", headers=headers)
        assert def_res.status_code == 200
        assert "permission_codes" in def_res.json()
        assert len(def_res.json()["permission_codes"]) > 0


def test_org_admin_scope_isolation_and_restrictions(db_session):
    """
    Org Admin:
    1. Sees ONLY Company Level and Read Only roles for companies in their organization.
    2. Must NOT see System Level or Organization Level roles.
    3. Blocked from viewing/modifying System or Org roles.
    4. Blocked from creating System or Org roles.
    5. Blocked from viewing System Level or Org Level users in user lists.
    """
    # Create or retrieve a test Organization and Company
    test_org = db_session.query(models.Organisation).filter(models.Organisation.code == "ORG_TEST_ISO").first()
    if not test_org:
        test_org = models.Organisation(name="Test Isolation Org", code="ORG_TEST_ISO")
        db_session.add(test_org)
        db_session.commit()
        db_session.refresh(test_org)

    test_comp = db_session.query(models.Company).filter(models.Company.code == "COMP_TEST_ISO").first()
    if not test_comp:
        test_comp = models.Company(name="Test Isolation Company", code="COMP_TEST_ISO", organization_id=test_org.id)
        db_session.add(test_comp)
        db_session.commit()
        db_session.refresh(test_comp)

    # Create an OrgAdmin user for this org
    org_admin_user = db_session.query(models.User).filter(models.User.username == "test_orgadmin_iso").first()
    if not org_admin_user:
        hashed_pwd = auth.get_password_hash("orgpass123")
        org_admin_user = models.User(
            username="test_orgadmin_iso",
            name="Org Admin Tester",
            hashed_password=hashed_pwd,
            password_hash=hashed_pwd,
            role="OrgAdmin",
            organization_id=test_org.id,
            company_id=test_comp.id,
            is_global_admin=False,
            is_active=True,
            status="Active"
        )
        db_session.add(org_admin_user)
        db_session.commit()
        db_session.refresh(org_admin_user)

    # Create a Company Level role and Read Only role under this org
    comp_role = db_session.query(models.Role).filter(models.Role.code == "role_comp_iso").first()
    if not comp_role:
        comp_role = models.Role(
            name="Test Comp Iso Role",
            code="role_comp_iso",
            scope="company",
            organization_id=test_org.id,
            company_id=test_comp.id,
            is_system_role=False,
            status="Active"
        )
        db_session.add(comp_role)
        db_session.commit()

    token = auth.create_access_token(data={"sub": org_admin_user.username})
    headers = {"Authorization": f"Bearer {token}"}

    # 1. OrgAdmin queries /roles: Must ONLY see company / read_only roles for their org
    res = client.get("/roles", headers=headers)
    assert res.status_code == 200
    roles = res.json()
    for r in roles:
        assert r["scope"] in ("company", "read_only", "readonly"), f"OrgAdmin saw invalid scope: {r['scope']}"
        assert r["is_system_role"] is False, "OrgAdmin saw a system role!"
        if r.get("organisation_id"):
            assert r["organisation_id"] == test_org.id, "OrgAdmin saw role from another organisation!"

    # 2. OrgAdmin tries to create a System Level role: Must be rejected with 403
    create_sys_res = client.post("/roles", json={
        "name": "Unauthorized Sys Role",
        "code": "unauth_sys_role",
        "scope": "system"
    }, headers=headers)
    assert create_sys_res.status_code == 403

    # 3. OrgAdmin tries to create an Organisation Level role: Must be rejected with 403
    create_org_res = client.post("/roles", json={
        "name": "Unauthorized Org Role",
        "code": "unauth_org_role",
        "scope": "organisation",
        "organisation_id": test_org.id
    }, headers=headers)
    assert create_org_res.status_code == 403

    # 4. OrgAdmin creates a Company Level role with auto-defaults: Must succeed
    clean_test_code = "valid_comp_auto_role"
    existing_r = db_session.query(models.Role).filter(models.Role.code == clean_test_code).first()
    if existing_r:
        db_session.query(models.RolePermission).filter(models.RolePermission.role_id == existing_r.id).delete()
        db_session.delete(existing_r)
        db_session.commit()

    create_comp_res = client.post("/roles", json={
        "name": "Valid Comp Auto Role",
        "code": clean_test_code,
        "scope": "company",
        "organisation_id": test_org.id,
        "company_id": test_comp.id
    }, headers=headers)
    assert create_comp_res.status_code == 201
    created_data = create_comp_res.json()
    assert created_data["scope"] == "company"
    assert created_data["permissions_count"] > 0, "Default permissions must be auto-populated"

    # 5. OrgAdmin queries /auth/users: Must NOT see System Level or Org Level users
    users_res = client.get("/auth/users", headers=headers)
    assert users_res.status_code == 200
    user_list = users_res.json()
    for u in user_list:
        assert u.get("is_global_admin") is not True, f"OrgAdmin saw global admin user: {u['username']}"
        assert u.get("role") not in ("SuperAdmin", "Admin", "Owner", "OrgAdmin"), f"OrgAdmin saw admin user: {u['username']}"
        assert u["id"] != org_admin_user.id, "OrgAdmin must not see own user profile in Company Level users list"

    # Teardown created role
    if "id" in created_data:
        clean_db = SessionLocal()
        try:
            clean_db.query(models.RolePermission).filter(models.RolePermission.role_id == created_data["id"]).delete()
            clean_db.query(models.Role).filter(models.Role.id == created_data["id"]).delete()
            clean_db.commit()
        except Exception:
            clean_db.rollback()
        finally:
            clean_db.close()


def test_company_level_user_blocked_from_role_permissions(db_session):
    """Company Level users must be rejected with 403 Forbidden on all Role Permission APIs."""
    comp_user = db_session.query(models.User).filter(
        models.User.role.in_(["User", "Staff", "Accountant", "Operator"]),
        models.User.is_global_admin == False
    ).first()

    if not comp_user:
        existing_comp = db_session.query(models.Company).filter(models.Company.is_active == True).first()
        cid = existing_comp.id if existing_comp else 1031
        oid = existing_comp.organization_id if existing_comp else 1031
        hashed_pwd = auth.get_password_hash("staffpass123")
        comp_user = models.User(
            username="test_company_staff",
            name="Company Staff Tester",
            hashed_password=hashed_pwd,
            password_hash=hashed_pwd,
            role="User",
            company_id=cid,
            organization_id=oid,
            is_global_admin=False,
            is_active=True
        )
        db_session.add(comp_user)
        db_session.commit()
        db_session.refresh(comp_user)

    token = auth.create_access_token(data={"sub": comp_user.username})
    headers = {"Authorization": f"Bearer {token}"}

    # All Role Permission endpoints must return 403 Forbidden
    endpoints = [
        ("GET", "/roles"),
        ("GET", "/roles/defaults?level=company"),
        ("POST", "/roles", {"name": "Hacker Role", "scope": "company"}),
        ("GET", "/roles/1"),
        ("GET", "/roles/1/permissions"),
        ("PUT", "/roles/1", {"name": "Hacked Role"}),
        ("DELETE", "/roles/1"),
        ("PUT", "/roles/1/permissions", {"permission_ids": [1, 2]})
    ]

    for item in endpoints:
        method = item[0]
        url = item[1]
        json_body = item[2] if len(item) > 2 else None

        if method == "GET":
            res = client.get(url, headers=headers)
        elif method == "POST":
            res = client.post(url, json=json_body, headers=headers)
        elif method == "PUT":
            res = client.put(url, json=json_body, headers=headers)
        elif method == "DELETE":
            res = client.delete(url, headers=headers)

        assert res.status_code == 403, f"Company user bypassed 403 on {method} {url}: got {res.status_code}"
        assert "Access Denied" in res.json()["detail"]


def test_read_only_user_restrictions(db_session):
    """
    Read Only users:
    1. Blocked from Role Permissions API (403).
    2. RBAC strictly prohibits any mutating actions, allowing only read/view.
    """
    ro_user = db_session.query(models.User).filter(models.User.role == "ReadOnly").first()
    if not ro_user:
        existing_comp = db_session.query(models.Company).filter(models.Company.is_active == True).first()
        cid = existing_comp.id if existing_comp else 1031
        oid = existing_comp.organization_id if existing_comp else 1031
        hashed_pwd = auth.get_password_hash("ropass123")
        ro_user = models.User(
            username="test_read_only_user",
            name="Read Only Tester",
            hashed_password=hashed_pwd,
            password_hash=hashed_pwd,
            role="ReadOnly",
            company_id=cid,
            organization_id=oid,
            is_global_admin=False,
            is_active=True
        )
        db_session.add(ro_user)
        db_session.commit()
        db_session.refresh(ro_user)

    token = auth.create_access_token(data={"sub": ro_user.username})
    headers = {"Authorization": f"Bearer {token}"}

    # 1. Blocked from Role Permissions
    res = client.get("/roles", headers=headers)
    assert res.status_code == 403
    assert "Read Only" in res.json()["detail"] or "Access Denied" in res.json()["detail"]

    # 2. RBAC check: Read Only user is prevented from mutating actions
    # Even if permission list check is executed, mutation actions must return False
    target_comp_id = ro_user.company_id or 1031
    assert RBACService.has_permission(db_session, ro_user, target_comp_id, "hr.employees.delete") is False
    assert RBACService.has_permission(db_session, ro_user, target_comp_id, "sales.invoice.cancel") is False
    assert RBACService.has_permission(db_session, ro_user, target_comp_id, "sales.invoice.create") is False
    assert RBACService.has_permission(db_session, ro_user, target_comp_id, "ledger.entry.post") is False
