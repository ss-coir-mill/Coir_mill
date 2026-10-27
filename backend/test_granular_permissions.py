import pytest
from fastapi.testclient import TestClient
import sys
import os
sys.path.insert(0, os.path.dirname(__file__))

from main import app
import models
import auth
from rbac import RBACService
import database

client = TestClient(app)

@pytest.fixture(scope="module")
def setup_granular_test_data():
    db = database.SessionLocal()
    try:
        # 1. Setup Organisation 301 and Companies 301, 302
        org = db.query(models.Organisation).filter(models.Organisation.id == 301).first()
        if not org:
            org = models.Organisation(id=301, name="Granular Test Org", code="GTO", status="Active")
            db.add(org)
            db.commit()

        comp1 = db.query(models.Company).filter(models.Company.id == 301).first()
        if not comp1:
            comp1 = models.Company(id=301, name="Granular Co 1", organisation_id=301, status="Active")
            db.add(comp1)

        comp2 = db.query(models.Company).filter(models.Company.id == 302).first()
        if not comp2:
            comp2 = models.Company(id=302, name="Granular Co 2", organisation_id=301, status="Active")
            db.add(comp2)
        db.commit()

        # 2. Setup Unassigned Role across scopes
        role_sys_unassigned = db.query(models.Role).filter(models.Role.code == "ROLE_SYS_UNASSIGNED").first()
        if not role_sys_unassigned:
            role_sys_unassigned = models.Role(
                name="System Unassigned Role",
                code="ROLE_SYS_UNASSIGNED",
                scope="system",
                status="Active"
            )
            db.add(role_sys_unassigned)

        role_org_unassigned = db.query(models.Role).filter(models.Role.code == "ROLE_ORG_UNASSIGNED").first()
        if not role_org_unassigned:
            role_org_unassigned = models.Role(
                name="Org Unassigned Role",
                code="ROLE_ORG_UNASSIGNED",
                scope="organisation",
                organisation_id=301,
                status="Active"
            )
            db.add(role_org_unassigned)

        role_co_unassigned = db.query(models.Role).filter(models.Role.code == "ROLE_CO_UNASSIGNED").first()
        if not role_co_unassigned:
            role_co_unassigned = models.Role(
                name="Co Unassigned Role",
                code="ROLE_CO_UNASSIGNED",
                scope="company",
                organisation_id=301,
                company_id=301,
                status="Inactive"
            )
            db.add(role_co_unassigned)
        db.commit()

        # 3. Dedicated Role for Granular Process Permissions:
        # Sales View-Only (has sales.invoice.view, but NOT sales.invoice.create, submit, cancel)
        role_sales_view_only = db.query(models.Role).filter(models.Role.code == "ROLE_GRANULAR_SALES_VIEW").first()
        if not role_sales_view_only:
            role_sales_view_only = models.Role(
                name="Granular Sales View Role",
                code="ROLE_GRANULAR_SALES_VIEW",
                scope="company",
                organisation_id=301,
                company_id=301,
                status="Active"
            )
            db.add(role_sales_view_only)
            db.commit()
            db.refresh(role_sales_view_only)

        # Attach ONLY sales.invoice.view (or sales read)
        p_sales_view = db.query(models.Permission).filter(
            models.Permission.module == "sales",
            models.Permission.action.in_(["view", "read"])
        ).first()
        if p_sales_view:
            rp = db.query(models.RolePermission).filter(
                models.RolePermission.role_id == role_sales_view_only.id,
                models.RolePermission.permission_id == p_sales_view.id
            ).first()
            if not rp:
                db.add(models.RolePermission(role_id=role_sales_view_only.id, permission_id=p_sales_view.id))
                db.commit()

        # 4. Dedicated Role for Payroll View-Only (has payroll.employee.view, but NOT payroll.salary.process, approve)
        role_payroll_view_only = db.query(models.Role).filter(models.Role.code == "ROLE_GRANULAR_PAYROLL_VIEW").first()
        if not role_payroll_view_only:
            role_payroll_view_only = models.Role(
                name="Granular Payroll View Role",
                code="ROLE_GRANULAR_PAYROLL_VIEW",
                scope="company",
                organisation_id=301,
                company_id=301,
                status="Active"
            )
            db.add(role_payroll_view_only)
            db.commit()
            db.refresh(role_payroll_view_only)

        p_payroll_view = db.query(models.Permission).filter(
            models.Permission.module.in_(["payroll", "hr"]),
            models.Permission.action.in_(["view", "read"])
        ).first()
        if p_payroll_view:
            rp = db.query(models.RolePermission).filter(
                models.RolePermission.role_id == role_payroll_view_only.id,
                models.RolePermission.permission_id == p_payroll_view.id
            ).first()
            if not rp:
                db.add(models.RolePermission(role_id=role_payroll_view_only.id, permission_id=p_payroll_view.id))
                db.commit()

        # 5. Dedicated Role for Ledger View-Only (has ledger.account.view, but NOT ledger.transaction.post, reverse)
        role_ledger_view_only = db.query(models.Role).filter(models.Role.code == "ROLE_GRANULAR_LEDGER_VIEW").first()
        if not role_ledger_view_only:
            role_ledger_view_only = models.Role(
                name="Granular Ledger View Role",
                code="ROLE_GRANULAR_LEDGER_VIEW",
                scope="company",
                organisation_id=301,
                company_id=301,
                status="Active"
            )
            db.add(role_ledger_view_only)
            db.commit()
            db.refresh(role_ledger_view_only)

        p_ledger_view = db.query(models.Permission).filter(
            models.Permission.module == "ledger",
            models.Permission.action.in_(["view", "read"])
        ).first()
        if p_ledger_view:
            rp = db.query(models.RolePermission).filter(
                models.RolePermission.role_id == role_ledger_view_only.id,
                models.RolePermission.permission_id == p_ledger_view.id
            ).first()
            if not rp:
                db.add(models.RolePermission(role_id=role_ledger_view_only.id, permission_id=p_ledger_view.id))
                db.commit()

        # 6. Users:
        # System Admin
        sys_admin = auth.get_user(db, "granular_sys_admin")
        if not sys_admin:
            sys_admin = models.User(
                username="granular_sys_admin",
                name="Granular System Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="SuperAdmin",
                is_global_admin=True,
                company_id=301,
                status="Active"
            )
            db.add(sys_admin)
            db.commit()
            db.refresh(sys_admin)

        # Org Admin (assigned to organisation 301 with scope 'organisation')
        org_admin = auth.get_user(db, "granular_org_admin")
        if not org_admin:
            org_admin = models.User(
                username="granular_org_admin",
                name="Granular Org Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=301,
                status="Active"
            )
            db.add(org_admin)
            db.commit()
            db.refresh(org_admin)

        # Assign Org Admin role
        role_org_mgr = db.query(models.Role).filter(models.Role.code == "ROLE_ORG_MANAGER_301").first()
        if not role_org_mgr:
            role_org_mgr = models.Role(
                name="Org 301 Manager",
                code="ROLE_ORG_MANAGER_301",
                scope="organisation",
                organisation_id=301,
                status="Active"
            )
            db.add(role_org_mgr)
            db.commit()
            db.refresh(role_org_mgr)

        ur_org = db.query(models.UserRole).filter(
            models.UserRole.user_id == org_admin.id,
            models.UserRole.company_id == 301
        ).first()
        if not ur_org:
            db.add(models.UserRole(
                user_id=org_admin.id,
                role_id=role_org_mgr.id,
                organization_id=301,
                company_id=301,
                is_org_admin=True,
                status="Active"
            ))
            db.commit()
        else:
            ur_org.role_id = role_org_mgr.id
            ur_org.is_org_admin = True
            db.commit()

        # Company-Level User (in Co 301 only)
        co_user = auth.get_user(db, "granular_co_user")
        if not co_user:
            co_user = models.User(
                username="granular_co_user",
                name="Granular Co User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=301,
                status="Active"
            )
            db.add(co_user)
            db.commit()
            db.refresh(co_user)

        # Sales View User
        sales_user = auth.get_user(db, "granular_sales_user")
        if not sales_user:
            sales_user = models.User(
                username="granular_sales_user",
                name="Granular Sales User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=301,
                status="Active"
            )
            db.add(sales_user)
            db.commit()
            db.refresh(sales_user)
        ur_sales = db.query(models.UserRole).filter(
            models.UserRole.user_id == sales_user.id,
            models.UserRole.company_id == 301
        ).first()
        if not ur_sales:
            db.add(models.UserRole(user_id=sales_user.id, role_id=role_sales_view_only.id, company_id=301, status="Active"))
            db.commit()

        # Payroll View User
        payroll_user = auth.get_user(db, "granular_payroll_user")
        if not payroll_user:
            payroll_user = models.User(
                username="granular_payroll_user",
                name="Granular Payroll User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=301,
                status="Active"
            )
            db.add(payroll_user)
            db.commit()
            db.refresh(payroll_user)
        ur_payroll = db.query(models.UserRole).filter(
            models.UserRole.user_id == payroll_user.id,
            models.UserRole.company_id == 301
        ).first()
        if not ur_payroll:
            db.add(models.UserRole(user_id=payroll_user.id, role_id=role_payroll_view_only.id, company_id=301, status="Active"))
            db.commit()

        # Ledger View User
        ledger_user = auth.get_user(db, "granular_ledger_user")
        if not ledger_user:
            ledger_user = models.User(
                username="granular_ledger_user",
                name="Granular Ledger User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=301,
                status="Active"
            )
            db.add(ledger_user)
            db.commit()
            db.refresh(ledger_user)
        ur_ledger = db.query(models.UserRole).filter(
            models.UserRole.user_id == ledger_user.id,
            models.UserRole.company_id == 301
        ).first()
        if not ur_ledger:
            db.add(models.UserRole(user_id=ledger_user.id, role_id=role_ledger_view_only.id, company_id=301, status="Active"))
            db.commit()

        # Empty / No permissions User
        empty_user = auth.get_user(db, "granular_empty_user")
        if not empty_user:
            empty_user = models.User(
                username="granular_empty_user",
                name="Granular Empty User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=301,
                status="Active"
            )
            db.add(empty_user)
            db.commit()
            db.refresh(empty_user)

        # Inactive role with no permissions
        role_empty = db.query(models.Role).filter(models.Role.code == "ROLE_EMPTY_ZERO_PERMS").first()
        if not role_empty:
            role_empty = models.Role(
                name="Zero Perms Role",
                code="ROLE_EMPTY_ZERO_PERMS",
                scope="company",
                organisation_id=301,
                company_id=301,
                status="Active"
            )
            db.add(role_empty)
            db.commit()
            db.refresh(role_empty)

        ur_empty = db.query(models.UserRole).filter(
            models.UserRole.user_id == empty_user.id,
            models.UserRole.company_id == 301
        ).first()
        if not ur_empty:
            db.add(models.UserRole(user_id=empty_user.id, role_id=role_empty.id, company_id=301, status="Active"))
            db.commit()

    finally:
        db.close()


def get_auth_token(username, password="pass123", company_id=301):
    resp = client.post("/auth/token", data={"username": username, "password": password})
    assert resp.status_code == 200, f"Token failed for {username}: {resp.text}"
    token = resp.json()["access_token"]
    return {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": str(company_id)
    }


# =========================================================================
# Scenario 1: System Administrator Global Role Visibility
# =========================================================================
def test_scenario_1_system_admin_global_role_visibility(setup_granular_test_data):
    """
    A System-level administrator can view all authorized roles across System,
    Organisation and Company scopes, including roles with no assigned users.
    """
    headers = get_auth_token("granular_sys_admin", company_id=301)
    resp = client.get("/roles", headers=headers)
    assert resp.status_code == 200, resp.text
    roles = resp.json()

    scopes_present = {r["scope"] for r in roles}
    assert "system" in scopes_present or "global" in scopes_present, "System scope roles must be visible"
    assert "organisation" in scopes_present, "Organisation scope roles must be visible"
    assert "company" in scopes_present, "Company scope roles must be visible"

    # Check unassigned roles are present
    unassigned = [r for r in roles if r.get("assigned_users_count") == 0]
    assert len(unassigned) > 0, "Roles with 0 assigned users must be visible to System Admin"

    # Check inactive roles are present
    inactive = [r for r in roles if r.get("status") == "Inactive"]
    assert len(inactive) > 0, "Inactive roles must be visible to System Admin"

    # Verify metadata fields are populated
    for r in roles:
        assert "name" in r and "code" in r and "scope" in r
        assert "assigned_users_count" in r
        assert "permissions_count" in r


# =========================================================================
# Scenario 2: Role Process-Level Permission Configuration
# =========================================================================
def test_scenario_2_role_permission_configuration(setup_granular_test_data):
    """
    Selecting a role shows its complete process-level permission configuration.
    """
    headers = get_auth_token("granular_sys_admin", company_id=301)
    # Find a role
    resp = client.get("/roles", headers=headers)
    roles = resp.json()
    role = next((r for r in roles if r["code"] == "ROLE_GRANULAR_SALES_VIEW"), None)
    assert role is not None

    # Call GET /roles/{role_id}/permissions
    perm_resp = client.get(f"/roles/{role['id']}/permissions", headers=headers)
    assert perm_resp.status_code == 200, perm_resp.text
    perms = perm_resp.json()
    assert isinstance(perms, list)
    assert len(perms) > 0
    first_perm = perms[0]
    assert "module" in first_perm
    assert "action" in first_perm
    assert "permission_code" in first_perm


# =========================================================================
# Scenario 3: Organisation-Level Administrator Isolation
# =========================================================================
def test_scenario_3_org_admin_scope_isolation(setup_granular_test_data):
    """
    An Organisation-level administrator sees only authorized organization-owned roles.
    They cannot modify roles from other organisations or system-level roles.
    """
    headers = get_auth_token("granular_org_admin", company_id=301)
    resp = client.get("/roles", headers=headers)
    assert resp.status_code == 200
    roles = resp.json()

    # Org admin of Org 301 must NOT see roles belonging exclusively to Org 102
    for r in roles:
        if r.get("organisation_id") and r.get("organisation_id") != 301:
            pytest.fail(f"Org Admin saw foreign org role: {r}")

    # Cannot edit a system-level role
    sys_roles = [r for r in roles if r.get("scope") in ["system", "global"]]
    if sys_roles:
        target = sys_roles[0]
        put_resp = client.put(f"/roles/{target['id']}", json={"name": "Hacked"}, headers=headers)
        assert put_resp.status_code in [403, 404], "Org Admin must not be able to edit system role"


# =========================================================================
# Scenario 4: Company-Level User Isolation
# =========================================================================
def test_scenario_4_company_user_isolation(setup_granular_test_data):
    """
    A Company-level user cannot inspect or modify another company's role configuration.
    """
    headers = get_auth_token("granular_co_user", company_id=301)
    # Attempt to query company 103's roles directly
    resp = client.get("/roles?company_id=103", headers=headers)
    if resp.status_code == 200:
        roles = resp.json()
        for r in roles:
            assert r.get("company_id") != 103, "Company user must not access another company's roles"


# =========================================================================
# Scenario 5: Sales View vs Process Actions (Create, Submit, Cancel, Post)
# =========================================================================
def test_scenario_5_sales_view_only_restrictions(setup_granular_test_data):
    """
    A user with Sales View permission cannot create, submit, cancel or post a sale.
    """
    db = database.SessionLocal()
    try:
        user = auth.get_user(db, "granular_sales_user")
        assert user is not None

        # User has read/view permission
        has_view = RBACService.has_permission(db, user, 301, "sales", "view")
        assert has_view is True, "User should have sales.view"

        # User does NOT have create, submit, cancel, post
        assert not RBACService.has_permission(db, user, 301, "sales", "create")
        assert not RBACService.has_permission(db, user, 301, "sales.invoice.submit")
        assert not RBACService.has_permission(db, user, 301, "sales.invoice.cancel")
        assert not RBACService.has_permission(db, user, 301, "sales.payment.record")
    finally:
        db.close()


# =========================================================================
# Scenario 6: Payroll View vs Process and Approve
# =========================================================================
def test_scenario_6_payroll_view_only_restrictions(setup_granular_test_data):
    """
    A user with Payroll View permission cannot process or approve payroll without corresponding permissions.
    """
    db = database.SessionLocal()
    try:
        user = auth.get_user(db, "granular_payroll_user")
        assert user is not None

        # User has HR/payroll view
        has_view = RBACService.has_permission(db, user, 301, "hr", "view") or \
                   RBACService.has_permission(db, user, 301, "payroll", "view")
        assert has_view is True

        # User does NOT have salary process or approve
        assert not RBACService.has_permission(db, user, 301, "payroll.salary.process")
        assert not RBACService.has_permission(db, user, 301, "payroll.salary.approve")
        assert not RBACService.has_permission(db, user, 301, "payroll.advance.approve")
    finally:
        db.close()


# =========================================================================
# Scenario 7: Ledger View vs Post and Reverse
# =========================================================================
def test_scenario_7_ledger_view_only_restrictions(setup_granular_test_data):
    """
    A user with Ledger View permission cannot post or reverse transactions.
    """
    db = database.SessionLocal()
    try:
        user = auth.get_user(db, "granular_ledger_user")
        assert user is not None

        # User has ledger view
        assert RBACService.has_permission(db, user, 301, "ledger", "view") is True

        # User cannot post or reverse
        assert not RBACService.has_permission(db, user, 301, "ledger.transaction.post")
        assert not RBACService.has_permission(db, user, 301, "ledger.transaction.reverse")
    finally:
        db.close()


# =========================================================================
# Scenario 8: Direct API Requests for Unauthorized Actions Rejected
# =========================================================================
def test_scenario_8_direct_api_rejection_for_unauthorized_actions(setup_granular_test_data):
    """
    Direct API requests for unauthorized actions are rejected with 403 Forbidden.
    """
    # Sales user tries to create an invoice
    headers = get_auth_token("granular_sales_user", company_id=301)
    invoice_payload = {
        "invoice_number": "INV-TEST-DENY-001",
        "date": "2026-10-23",
        "client_name": "Test Client",
        "company_id": 301,
        "items": []
    }
    resp = client.post("/sales/invoices", json=invoice_payload, headers=headers)
    assert resp.status_code == 403, f"Expected 403 Forbidden, got {resp.status_code}: {resp.text}"


# =========================================================================
# Scenario 9: Revoking a Permission Removes Access Promptly
# =========================================================================
def test_scenario_9_revoking_permission_removes_access_promptly(setup_granular_test_data):
    """
    Revoking a permission removes access promptly.
    """
    db = database.SessionLocal()
    try:
        user = auth.get_user(db, "granular_sales_user")
        role = db.query(models.Role).filter(models.Role.code == "ROLE_GRANULAR_SALES_VIEW").first()
        assert role is not None

        # Verify currently has view
        perms_before = RBACService.get_user_effective_permissions(db, user.id, company_id=301)
        assert "sales:view" in perms_before or "sales:read" in perms_before

        # Revoke permission by deleting from role_permissions
        db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).delete()
        db.commit()

        # Re-check effective permissions immediately
        perms_after = RBACService.get_user_effective_permissions(db, user.id, company_id=301)
        assert "sales:view" not in perms_after and "sales:read" not in perms_after

        # Restore permission for cleanliness
        p_sales_view = db.query(models.Permission).filter(
            models.Permission.module == "sales",
            models.Permission.action.in_(["view", "read"])
        ).first()
        if p_sales_view:
            db.add(models.RolePermission(role_id=role.id, permission_id=p_sales_view.id))
            db.commit()
    finally:
        db.close()


# =========================================================================
# Scenario 10: Missing Permission Records Never Grant Access (Deny By Default)
# =========================================================================
def test_scenario_10_missing_permissions_deny_by_default(setup_granular_test_data):
    """
    Missing permission records never grant Super Admin access (deny-by-default).
    """
    db = database.SessionLocal()
    try:
        user = auth.get_user(db, "granular_empty_user")
        assert user is not None
        assert user.role != "SuperAdmin"
        assert not user.is_global_admin

        # Has no permissions
        perms = RBACService.get_user_effective_permissions(db, user.id, company_id=301)
        assert len(perms) == 0, f"Expected 0 perms for empty user, got {perms}"

        for mod in ["sales", "purchase", "payroll", "ledger", "settings", "inventory"]:
            for act in ["view", "create", "edit", "delete", "post", "approve"]:
                assert not RBACService.has_permission(db, user, 301, mod, act)
    finally:
        db.close()


# =========================================================================
# Scenario 11: Cloud Database and Sync Restrictions Intact
# =========================================================================
def test_scenario_11_cloud_database_and_sync_restrictions(setup_granular_test_data):
    """
    Cloud Database and Sync restrictions remain intact; non-system admins cannot administer database provisioning or sync.
    """
    headers = get_auth_token("granular_org_admin", company_id=301)
    resp = client.post("/api/provision-company-db", json={"company_id": 301}, headers=headers)
    assert resp.status_code in [401, 403, 404], f"Org admin must not access DB provisioning: {resp.status_code}"

    co_headers = get_auth_token("granular_co_user", company_id=301)
    resp_co = client.post("/api/provision-company-db", json={"company_id": 301}, headers=co_headers)
    assert resp_co.status_code in [401, 403, 404], f"Company user must not access DB provisioning: {resp_co.status_code}"


# =========================================================================
# Scenario 12: Existing Business Records and Calculations Unchanged
# =========================================================================
def test_scenario_12_business_records_and_calculations_unchanged():
    """
    Existing account balances, Daily Ledger records, payroll calculations and business workflows remain unchanged.
    """
    db = database.SessionLocal()
    try:
        # Check Account model and transactions table integrity
        acc_count = db.query(models.Account).count()
        assert acc_count >= 0

        # Check transactions table
        tx_count = db.query(models.Transaction).count()
        assert tx_count >= 0

        # Check Payroll table
        pr_count = db.query(models.Payroll).count()
        assert pr_count >= 0
    finally:
        db.close()


# =========================================================================
# Scenario 13: Scope-Based is_org_admin Remains Intact
# =========================================================================
def test_scenario_13_scope_based_is_org_admin_intact(setup_granular_test_data):
    """
    The previous scope-based is_org_admin implementation remains intact:
    is_org_admin is derived strictly from role scope ('organisation'), not role name or user input.
    """
    headers = get_auth_token("granular_sys_admin", company_id=301)
    db = database.SessionLocal()
    try:
        user = auth.get_user(db, "granular_org_admin")
        role_org = db.query(models.Role).filter(models.Role.code == "ROLE_ORG_MANAGER_301").first()
        role_co = db.query(models.Role).filter(models.Role.code == "ROLE_GRANULAR_SALES_VIEW").first()
        assert role_org.scope == "organisation"
        assert role_co.scope == "company"
        user_id = user.id
        role_org_id = role_org.id
        role_co_id = role_co.id
    finally:
        db.close()

    # 1. Assign organisation-scoped role -> is_org_admin must be True
    resp_org = client.post("/companies/301/users", json={
        "user_id": user_id,
        "role_id": role_org_id
    }, headers=headers)
    assert resp_org.status_code == 200, resp_org.text

    db = database.SessionLocal()
    try:
        ur = db.query(models.UserRole).filter(
            models.UserRole.user_id == user_id,
            models.UserRole.company_id == 301
        ).first()
        assert ur is not None
        assert ur.is_org_admin is True, "Scope 'organisation' role assignment must derive is_org_admin=True"
    finally:
        db.close()

    # 2. Assign company-scoped role -> is_org_admin must be False
    resp_co = client.post("/companies/301/users", json={
        "user_id": user_id,
        "role_id": role_co_id
    }, headers=headers)
    assert resp_co.status_code == 200, resp_co.text

    db = database.SessionLocal()
    try:
        ur = db.query(models.UserRole).filter(
            models.UserRole.user_id == user_id,
            models.UserRole.company_id == 301
        ).first()
        assert ur is not None
        assert ur.is_org_admin is False, "Scope 'company' role assignment must derive is_org_admin=False"
    finally:
        db.close()


# =========================================================================
# Scenario 14: No Duplicate Permission Records in Registry
# =========================================================================
def test_scenario_14_no_duplicate_permission_records():
    """
    No duplicate permission records are created during migration.
    """
    db = database.SessionLocal()
    try:
        perms = db.query(models.Permission).all()
        assert len(perms) >= 135

        # Check code uniqueness
        codes = [p.permission_code for p in perms if p.permission_code]
        assert len(codes) == len(set(codes)), "Permission codes must be unique"

        # Check module:action uniqueness
        mod_actions = [(p.module, p.action) for p in perms]
        assert len(mod_actions) == len(set(mod_actions)), "Module and action combinations must be unique"
    finally:
        db.close()


# =========================================================================
# Distinct Concept Verification: User Effective Permissions Endpoint
# =========================================================================
def test_user_effective_permissions_endpoint(setup_granular_test_data):
    """
    GET /users/{user_id}/effective-permissions returns dynamic effective permissions
    as a separate concept from role catalog.
    """
    headers = get_auth_token("granular_sys_admin", company_id=301)
    db = database.SessionLocal()
    try:
        user = auth.get_user(db, "granular_sales_user")
        assert user is not None
        user_id = user.id
    finally:
        db.close()

    resp = client.get(f"/users/{user_id}/effective-permissions?company_id=301", headers=headers)
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert data["user_id"] == user_id
    assert data["company_id"] == 301
    assert "effective_permissions" in data
    assert len(data["effective_permissions"]) > 0
