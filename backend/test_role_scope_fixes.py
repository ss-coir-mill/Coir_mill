import pytest
from fastapi.testclient import TestClient
import sys
import os
sys.path.insert(0, os.path.dirname(__file__))

from main import app
import models
import auth
from rbac import RBACService

client = TestClient(app)

@pytest.fixture(scope="module")
def setup_data():
    import database
    import migrate_registry
    migrate_registry.migrate_registry(database.engine)
    db = database.SessionLocal()
    try:
        # Create Org 1 and Org 2
        org1 = db.query(models.Organisation).filter(models.Organisation.id == 101).first()
        if not org1:
            org1 = models.Organisation(id=101, name="Scope Test Org 1", code="STO1", status="Active")
            db.add(org1)
        org2 = db.query(models.Organisation).filter(models.Organisation.id == 102).first()
        if not org2:
            org2 = models.Organisation(id=102, name="Scope Test Org 2", code="STO2", status="Active")
            db.add(org2)
        db.commit()

        # Create Companies: Comp 101 & 102 under Org 1, Comp 103 under Org 2
        c101 = db.query(models.Company).filter(models.Company.id == 101).first()
        if not c101:
            c101 = models.Company(id=101, name="Company 101 Org 1", organisation_id=101, status="Active")
            db.add(c101)
        c102 = db.query(models.Company).filter(models.Company.id == 102).first()
        if not c102:
            c102 = models.Company(id=102, name="Company 102 Org 1", organisation_id=101, status="Active")
            db.add(c102)
        c103 = db.query(models.Company).filter(models.Company.id == 103).first()
        if not c103:
            c103 = models.Company(id=103, name="Company 103 Org 2", organisation_id=102, status="Active")
            db.add(c103)
        db.commit()

        # SuperAdmin user
        super_admin = auth.get_user(db, "scope_super_admin")
        if not super_admin:
            super_admin = models.User(
                username="scope_super_admin",
                name="Scope Super Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="SuperAdmin",
                is_global_admin=True,
                company_id=101
            )
            db.add(super_admin)
            db.commit()

        # Regular user for role assignment
        test_user = auth.get_user(db, "scope_user")
        if not test_user:
            test_user = models.User(
                username="scope_user",
                name="Scope Test User",
                hashed_password=auth.get_password_hash("pass123"),
                role="Staff",
                is_global_admin=False,
                company_id=101
            )
            db.add(test_user)
            db.commit()
        else:
            test_user.role = "Staff"
            db.commit()

        # OrgAdmin user restricted to Org 101
        org_admin = auth.get_user(db, "scope_org_admin")
        if not org_admin:
            org_admin = models.User(
                username="scope_org_admin",
                name="Scope Org Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="OrgAdmin",
                is_global_admin=False,
                company_id=101
            )
            db.add(org_admin)
            db.commit()

        return {
            "org1_id": 101,
            "org2_id": 102,
            "c101_id": 101,
            "c102_id": 102,
            "c103_id": 103,
            "user_id": test_user.id
        }
    finally:
        db.close()

@pytest.fixture(scope="module")
def admin_headers(setup_data):
    resp = client.post("/auth/token", data={"username": "scope_super_admin", "password": "pass123"})
    assert resp.status_code == 200, f"Login failed: {resp.text}"
    token = resp.json()["access_token"]
    return {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "101"
    }

def test_company_level_role_multi_company(setup_data, admin_headers):
    """Verify Company-Level Role multi-company selection, persistence, and cross-org validation."""
    data = setup_data
    headers = admin_headers

    # 1. Attempt to create company-level role with cross-organization company (101 from org1 and 103 from org2)
    fail_payload = {
        "name": "Cross Org Role",
        "code": "cross_org_role",
        "scope": "company",
        "organisation_id": data["org1_id"],
        "company_ids": [data["c101_id"], data["c103_id"]],
        "permission_ids": [17]
    }
    fail_resp = client.post("/roles", json=fail_payload, headers=headers)
    assert fail_resp.status_code == 400, "Should reject cross-org company selection"
    assert "does not belong to the selected organisation" in fail_resp.text

    # 2. Attempt to create company-level role with NO companies
    empty_comp_payload = {
        "name": "No Comp Role",
        "code": "no_comp_role",
        "scope": "company",
        "organisation_id": data["org1_id"],
        "company_ids": [],
        "permission_ids": [17]
    }
    empty_resp = client.post("/roles", json=empty_comp_payload, headers=headers)
    assert empty_resp.status_code == 400, "Should reject empty companies for company-level role"

    # 3. Create valid multi-company role (companies 101 & 102 under org 101)
    valid_payload = {
        "name": "Regional Plant Manager",
        "code": "regional_plant_mgr",
        "scope": "company",
        "organisation_id": data["org1_id"],
        "company_ids": [data["c101_id"], data["c102_id"]],
        "permission_ids": [17, 18]
    }
    create_resp = client.post("/roles", json=valid_payload, headers=headers)
    assert create_resp.status_code == 201, create_resp.text
    role_data = create_resp.json()
    role_id = role_data["id"]

    assert role_data["scope"] == "company"
    assert role_data["organisation_id"] == data["org1_id"]
    assert set(role_data["company_ids"]) == {data["c101_id"], data["c102_id"]}

    # 4. Update the role to only company 102
    update_resp = client.put(f"/roles/{role_id}", json={
        "company_ids": [data["c102_id"]]
    }, headers=headers)
    assert update_resp.status_code == 200, update_resp.text
    updated = update_resp.json()
    assert updated["company_ids"] == [data["c102_id"]]

    # 5. Clean up role
    del_resp = client.delete(f"/roles/{role_id}", headers=headers)
    assert del_resp.status_code == 200

def test_system_and_org_role_scopes(setup_data, admin_headers):
    """Verify System-Level and Org-Level scope rules and isolation."""
    data = setup_data
    headers = admin_headers

    # 1. Create System-Level role: organisation_id and company_id should be None
    sys_payload = {
        "name": "Global Auditor",
        "code": "global_auditor",
        "scope": "system",
        "organisation_id": data["org1_id"],  # Should be cleared by system scope
        "company_ids": [data["c101_id"]],    # Should be cleared by system scope
        "permission_ids": [18]
    }
    sys_resp = client.post("/roles", json=sys_payload, headers=headers)
    assert sys_resp.status_code == 201, sys_resp.text
    sys_role = sys_resp.json()
    assert sys_role["scope"] == "system"
    assert sys_role["organisation_id"] is None
    assert sys_role["company_ids"] == []

    # 2. Create Org-Level role: company_ids should be cleared, organisation_id preserved
    org_payload = {
        "name": "Org Controller",
        "code": "org_controller",
        "scope": "organisation",
        "organisation_id": data["org1_id"],
        "company_ids": [data["c101_id"]],    # Should be ignored / cleared
        "permission_ids": [18]
    }
    org_resp = client.post("/roles", json=org_payload, headers=headers)
    assert org_resp.status_code == 201, org_resp.text
    org_role = org_resp.json()
    assert org_role["scope"] == "organisation"
    assert org_role["organisation_id"] == data["org1_id"]
    assert org_role["company_ids"] == []

    # Cleanup
    client.delete(f"/roles/{sys_role['id']}", headers=headers)
    client.delete(f"/roles/{org_role['id']}", headers=headers)

def test_rbac_scope_enforcement(setup_data):
    """Test RBACService enforcement across System, Organisation, and Company scopes."""
    import database
    data = setup_data
    db = database.SessionLocal()
    try:
        user = db.query(models.User).filter(models.User.id == data["user_id"]).first()
        super_admin = db.query(models.User).filter(models.User.username == "scope_super_admin").first()

        # 1. SuperAdmin (System-Level) has access to ANY company in ANY organisation
        assert RBACService.has_permission(db, super_admin, data["c101_id"], "inventory", "read") is True
        assert RBACService.has_permission(db, super_admin, data["c103_id"], "inventory", "read") is True

        perm = db.query(models.Permission).filter(models.Permission.module == "inventory", models.Permission.action == "read").first()
        if not perm:
            perm = models.Permission(module="inventory", action="read", name="Read Inventory")
            db.add(perm)
            db.commit()

        # 2. Create a custom Company-Level role assigned to company 101 only
        comp_role = db.query(models.Role).filter(models.Role.code == "comp_101_only").first()
        if not comp_role:
            comp_role = models.Role(
                name="Comp 101 Only Role",
                code="comp_101_only",
                scope="company",
                organisation_id=data["org1_id"],
                company_id=data["c101_id"]
            )
            db.add(comp_role)
            db.commit()

        rp_comp = db.query(models.RolePermission).filter(
            models.RolePermission.role_id == comp_role.id,
            models.RolePermission.permission_id == perm.id
        ).first()
        if not rp_comp:
            db.add(models.RolePermission(role_id=comp_role.id, permission_id=perm.id))
        rc_comp = db.query(models.RoleCompany).filter(
            models.RoleCompany.role_id == comp_role.id,
            models.RoleCompany.company_id == data["c101_id"]
        ).first()
        if not rc_comp:
            db.add(models.RoleCompany(role_id=comp_role.id, company_id=data["c101_id"]))
        db.commit()

        # Assign user to company 101 with this role
        ucp101 = db.query(models.UserCompanyPermission).filter(
            models.UserCompanyPermission.user_id == user.id,
            models.UserCompanyPermission.company_id == data["c101_id"]
        ).first()
        if not ucp101:
            ucp101 = models.UserCompanyPermission(user_id=user.id, company_id=data["c101_id"], role_id=comp_role.id)
            db.add(ucp101)
        else:
            ucp101.role_id = comp_role.id
        db.commit()

        # Verify: user has permission for company 101
        assert RBACService.has_permission(db, user, data["c101_id"], "inventory", "read") is True

        # Assign user to company 102 with the SAME company-scoped role (which only authorized comp 101)
        ucp102 = db.query(models.UserCompanyPermission).filter(
            models.UserCompanyPermission.user_id == user.id,
            models.UserCompanyPermission.company_id == data["c102_id"]
        ).first()
        if not ucp102:
            ucp102 = models.UserCompanyPermission(user_id=user.id, company_id=data["c102_id"], role_id=comp_role.id)
            db.add(ucp102)
        else:
            ucp102.role_id = comp_role.id
        db.commit()

        # Verify: user does NOT have permission for company 102 because role is restricted to comp 101
        assert RBACService.has_permission(db, user, data["c102_id"], "inventory", "read") is False

        # 3. Create an Organisation-Level role under Org 101
        org_role = db.query(models.Role).filter(models.Role.code == "org_101_scope_role").first()
        if not org_role:
            org_role = models.Role(
                name="Org 101 Scope Role",
                code="org_101_scope_role",
                scope="organisation",
                organisation_id=data["org1_id"]
            )
            db.add(org_role)
            db.commit()
        rp_org = db.query(models.RolePermission).filter(
            models.RolePermission.role_id == org_role.id,
            models.RolePermission.permission_id == perm.id
        ).first()
        if not rp_org:
            db.add(models.RolePermission(role_id=org_role.id, permission_id=perm.id))
            db.commit()

        # Assign user to company 101 (in Org 101) with org_role -> Allowed
        ucp101.role_id = org_role.id
        db.commit()
        assert RBACService.has_permission(db, user, data["c101_id"], "inventory", "read") is True

        # Assign user to company 103 (in Org 102) with org_role (Org 101) -> Denied
        ucp103 = db.query(models.UserCompanyPermission).filter(
            models.UserCompanyPermission.user_id == user.id,
            models.UserCompanyPermission.company_id == data["c103_id"]
        ).first()
        if not ucp103:
            ucp103 = models.UserCompanyPermission(user_id=user.id, company_id=data["c103_id"], role_id=org_role.id)
            db.add(ucp103)
        else:
            ucp103.role_id = org_role.id
        db.commit()
        assert RBACService.has_permission(db, user, data["c103_id"], "inventory", "read") is False

        # Cleanup
        db.delete(ucp101)
        db.delete(ucp102)
        db.delete(ucp103)
        db.query(models.RolePermission).filter(models.RolePermission.role_id.in_([comp_role.id, org_role.id])).delete()
        db.query(models.RoleCompany).filter(models.RoleCompany.role_id.in_([comp_role.id, org_role.id])).delete()
        db.delete(comp_role)
        db.delete(org_role)
        db.commit()
    finally:
        db.close()

def test_organisation_companies_isolation(setup_data, admin_headers):
    """Verify that an OrgAdmin cannot access companies of a different organization."""
    data = setup_data

    # Log in as OrgAdmin (belongs to Org 101)
    login_resp = client.post("/auth/token", data={"username": "scope_org_admin", "password": "pass123"})
    assert login_resp.status_code == 200, login_resp.text
    org_token = login_resp.json()["access_token"]
    org_headers = {
        "Authorization": f"Bearer {org_token}",
        "X-Company-ID": "101"
    }

    # 1. OrgAdmin requesting own organization companies (Org 101) -> 200 OK
    own_resp = client.get(f"/organisations/{data['org1_id']}/companies", headers=org_headers)
    assert own_resp.status_code == 200, own_resp.text
    own_comps = own_resp.json()
    comp_ids = {c["id"] for c in own_comps}
    assert data["c101_id"] in comp_ids
    assert data["c102_id"] in comp_ids
    assert data["c103_id"] not in comp_ids

    # 2. OrgAdmin requesting other organization companies (Org 102) -> 403 Forbidden
    other_resp = client.get(f"/organisations/{data['org2_id']}/companies", headers=org_headers)
    assert other_resp.status_code == 403, "OrgAdmin should be denied access to other organization's companies"

    # 3. SuperAdmin requesting other organization companies (Org 102) -> 200 OK
    super_resp = client.get(f"/organisations/{data['org2_id']}/companies", headers=admin_headers)
    assert super_resp.status_code == 200, "SuperAdmin should have access across organizations"
    super_comps = super_resp.json()
    assert any(c["id"] == data["c103_id"] for c in super_comps)

def test_user_profile_edit_and_role_dropdown_integration(setup_data, admin_headers):
    """
    Test end-to-end integration:
    1. Create custom role in Role & Permission (/roles).
    2. Confirm role appears in role lookup endpoint (/roles).
    3. Create a user.
    4. Edit the user with updated profile fields, status, and assign the new custom role.
    5. Verify changes are saved and persisted directly in MySQL/SQLite database.
    6. Verify UserCompanyPermission relationship is properly synced.
    7. Verify duplicate username validation returns 400.
    8. Verify unauthorized users are rejected with 403.
    """
    import database
    data = setup_data

    # Clean up any leftover artifacts from prior runs
    db_cleanup = database.SessionLocal()
    try:
        old_user = db_cleanup.query(models.User).filter(models.User.username == "inspector_alice").first()
        if old_user:
            db_cleanup.query(models.UserCompanyPermission).filter(models.UserCompanyPermission.user_id == old_user.id).delete(synchronize_session=False)
            db_cleanup.delete(old_user)
        old_role = db_cleanup.query(models.Role).filter((models.Role.code == "audit_inspector_v2") | (models.Role.name == "Audit Inspector")).first()
        if old_role:
            db_cleanup.query(models.RoleCompany).filter(models.RoleCompany.role_id == old_role.id).delete(synchronize_session=False)
            db_cleanup.query(models.RolePermission).filter(models.RolePermission.role_id == old_role.id).delete(synchronize_session=False)
            db_cleanup.delete(old_role)
        db_cleanup.commit()
    finally:
        db_cleanup.close()

    # 1. Create a custom role via POST /roles
    role_payload = {
        "name": "Audit Inspector",
        "code": "audit_inspector_v2",
        "scope": "company",
        "organisation_id": data["org1_id"],
        "company_ids": [data["c101_id"]],
        "description": "Custom auditor role for company inspection"
    }
    create_role_res = client.post("/roles", json=role_payload, headers=admin_headers)
    assert create_role_res.status_code in (200, 201), create_role_res.text
    created_role = create_role_res.json()
    role_id = created_role["id"]
    assert created_role["name"] == "Audit Inspector"
    assert created_role["code"] == "audit_inspector_v2"

    # 2. Confirm role appears in role lookup endpoint GET /roles
    list_roles_res = client.get("/roles", headers=admin_headers)
    assert list_roles_res.status_code == 200
    roles_list = list_roles_res.json()
    assert any(r["id"] == role_id and r["name"] == "Audit Inspector" for r in roles_list)

    # 3. Create a new test user via POST /auth/users
    new_user_payload = {
        "username": "inspector_alice",
        "name": "Alice Initial",
        "password": "initial_password_123",
        "designation": "Junior Staff",
        "phone": "1112223333",
        "role": "User",
        "company_id": data["c101_id"]
    }
    create_user_res = client.post("/auth/users", json=new_user_payload, headers=admin_headers)
    assert create_user_res.status_code in (200, 201), create_user_res.text
    user_data = create_user_res.json()
    user_id = user_data["id"]
    assert user_data["username"] == "inspector_alice"
    assert user_data["role"] == "User"

    # 4. Edit the user via PUT /auth/users/{user_id}
    update_payload = {
        "name": "Alice Inspector Senior",
        "designation": "Lead Auditor",
        "phone": "9998887777",
        "role": "Audit Inspector",
        "role_id": role_id,
        "status": "Active"
    }
    update_res = client.put(f"/auth/users/{user_id}", json=update_payload, headers=admin_headers)
    assert update_res.status_code == 200, update_res.text
    updated_user = update_res.json()
    assert updated_user["name"] == "Alice Inspector Senior"
    assert updated_user["designation"] == "Lead Auditor"
    assert updated_user["phone"] == "9998887777"
    assert updated_user["role"] == "Audit Inspector"
    assert updated_user["status"] == "Active"

    # 5. Verify direct database persistence
    db = database.SessionLocal()
    try:
        db_user = db.query(models.User).filter(models.User.id == user_id).first()
        assert db_user is not None
        assert db_user.name == "Alice Inspector Senior"
        assert db_user.designation == "Lead Auditor"
        assert db_user.phone == "9998887777"
        assert db_user.role == "Audit Inspector"
        assert db_user.status == "Active"

        # 6. Verify UserCompanyPermission synchronization
        ucp = db.query(models.UserCompanyPermission).filter(
            models.UserCompanyPermission.user_id == user_id,
            models.UserCompanyPermission.company_id == data["c101_id"]
        ).first()
        assert ucp is not None, "UserCompanyPermission should be created or updated with the assigned role"
        assert ucp.role_id == role_id, f"Expected role_id {role_id}, got {ucp.role_id}"
    finally:
        db.close()

    # 7. Verify status toggle via PATCH /auth/users/{user_id}/status
    patch_status_res = client.patch(
        f"/auth/users/{user_id}/status",
        json={"status": "Inactive"},
        headers=admin_headers
    )
    assert patch_status_res.status_code == 200, patch_status_res.text
    assert patch_status_res.json()["new_status"] == "Inactive"

    # Verify status in database
    db = database.SessionLocal()
    try:
        db_user_after_patch = db.query(models.User).filter(models.User.id == user_id).first()
        assert db_user_after_patch.status == "Inactive"
    finally:
        db.close()

    # 8. Verify duplicate username collision check
    dup_res = client.put(
        f"/auth/users/{user_id}",
        json={"username": "scope_super_admin"},
        headers=admin_headers
    )
    assert dup_res.status_code == 400, "Should reject collision with existing username"
    assert "already in use" in dup_res.text

    # 9. Verify unauthorized user cannot edit another user's profile
    # Create normal non-admin user
    normal_login = client.post("/auth/token", data={"username": "scope_staff_c101", "password": "pass123"})
    if normal_login.status_code == 200:
        staff_token = normal_login.json()["access_token"]
        unauth_res = client.put(
            f"/auth/users/{user_id}",
            json={"name": "Hacked Name"},
            headers={"Authorization": f"Bearer {staff_token}"}
        )
        assert unauth_res.status_code == 403, "Non-admin should not be permitted to update other users"


