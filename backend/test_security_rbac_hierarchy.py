"""
Comprehensive Security Integration Test Suite for SS Coir Account Manager RBAC
=============================================================================
Validates all 18 security scenarios covering:
1. Operational Financial Protection (Issue 1)
2. Self-Modification Prohibition (Issue 2)
3. Cross-Tier Privilege Escalation Prohibition & Strict 3-Tier Hierarchy (Issue 3)
4. Privilege Ceiling Enforcement
5. Read-Only Profile Gateway Enforcement
"""

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session
from sqlalchemy import text
import sys
import os

# Add backend directory to path
backend_dir = os.path.dirname(os.path.abspath(__file__))
if backend_dir not in sys.path:
    sys.path.insert(0, backend_dir)

from main import app
import models, database, auth
from rbac import invalidate_permissions_cache

client = TestClient(app)


@pytest.fixture
def db_session():
    db = database.SessionLocal()
    try:
        yield db
    finally:
        db.rollback()
        db.close()


def _get_auth_headers(username: str, role_name: str, user_id: int, company_id: int = 1, org_id: int = 1031):
    """Generates a valid JWT access token for testing."""
    token_data = {
        "sub": username,
        "id": user_id,
        "role": role_name,
        "company_id": company_id,
        "organization_id": org_id,
        "organisation_id": org_id
    }
    token = auth.create_access_token(token_data)
    return {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": str(company_id),
        "Content-Type": "application/json"
    }


def test_scenario_1_and_2_unauthorized_advance_payment_blocked(db_session: Session):
    """
    Scenario 2: User without hr.advances.disburse receives HTTP 403 on backend advance sync.
    """
    user = db_session.query(models.User).filter(models.User.id == 9991).first()
    if not user:
        user = models.User(
            id=9991,
            username="test_no_advance_user",
            name="No Advance User",
            email="noadv@test.com",
            role="Worker",
            is_active=True,
            status="Active",
            company_id=1,
            organization_id=1031
        )
        db_session.add(user)
        db_session.commit()

    headers = _get_auth_headers("test_no_advance_user", "Worker", 9991, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    # Attempt to insert an advance payment into wage_records
    res = client.post(
        "/sync/insert",
        json={
            "table": "wage_records",
            "values": {
                "employee_id": 1,
                "amount": 5000.0,
                "wage_type": "advance",
                "description": "Salary Advance",
                "date": "2026-11-17"
            }
        },
        headers=headers
    )
    assert res.status_code == 403
    assert "Access Denied" in res.json().get("detail", "")
    assert "hr.advances.disburse" in res.json().get("detail", "")


def test_scenario_3_authorized_advance_payment_allowed(db_session: Session):
    """
    Scenario 3: User with hr.advances.disburse (or SuperAdmin) can disburse advance.
    """
    emp = db_session.query(models.Employee).filter(models.Employee.company_id == 1).first()
    if not emp:
        emp = models.Employee(name="Test Emp", wage_type="Daily", wage_rate=500.0, company_id=1)
        db_session.add(emp)
        db_session.commit()

    admin_headers = _get_auth_headers("admin", "SuperAdmin", 1, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.post(
        "/sync/insert",
        json={
            "table": "wage_records",
            "values": {
                "employee_id": emp.id,
                "amount": 100.0,
                "wage_type": "advance",
                "description": "Advance Test",
                "date": "2026-11-17",
                "company_id": 1
            }
        },
        headers=admin_headers
    )
    assert res.status_code == 200
    assert res.json().get("status") == "success"


def test_scenario_4_org_user_cannot_modify_own_role_permissions(db_session: Session):
    """
    Scenario 4: Organisation-level user cannot modify their own role permissions (Issue 2).
    """
    org_role = db_session.query(models.Role).filter(models.Role.id == 9901).first()
    if not org_role:
        org_role = models.Role(
            id=9901,
            name="OrgAdmin",
            code="org_admin_9901",
            scope="organisation",
            organisation_id=1031,
            is_active=True,
            status="Active"
        )
        db_session.add(org_role)
        db_session.commit()

    org_user = db_session.query(models.User).filter(models.User.id == 9992).first()
    if not org_user:
        org_user = models.User(
            id=9992,
            username="test_org_admin_self",
            name="Org Admin Self",
            role="OrgAdmin",
            is_active=True,
            status="Active",
            company_id=1,
            organization_id=1031
        )
        db_session.add(org_user)
        db_session.commit()
    else:
        org_user.role = "OrgAdmin"
        db_session.commit()

    ur = db_session.query(models.UserRole).filter(models.UserRole.user_id == 9992, models.UserRole.role_id == 9901).first()
    if not ur:
        ur = models.UserRole(
            user_id=9992,
            role_id=9901,
            organization_id=1031,
            is_org_admin=True,
            is_active=True
        )
        db_session.add(ur)
        db_session.commit()

    headers = _get_auth_headers("test_org_admin_self", "OrgAdmin", 9992, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    perm = db_session.query(models.Permission).first()
    perm_id = perm.id if perm else 122

    # Attempt to modify permissions for own role (9901)
    res = client.put(
        f"/roles/9901/permissions",
        json={"permission_ids": [perm_id]},
        headers=headers
    )
    assert res.status_code == 403
    assert "Users cannot modify their own role permissions" in res.json().get("detail", "")


def test_scenario_5_org_user_cannot_modify_system_user(db_session: Session):
    """
    Scenario 5: Organisation-level user cannot modify System-level users (Issue 3).
    """
    headers = _get_auth_headers("test_org_admin_self", "OrgAdmin", 9992, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    # Attempt to update user 1 (SuperAdmin)
    res = client.put(
        "/auth/users/1",
        json={"name": "Hacked SuperAdmin"},
        headers=headers
    )
    assert res.status_code == 403
    assert "Cannot modify a System-level user" in res.json().get("detail", "")

    # Attempt to change status of user 1
    res = client.patch(
        "/auth/users/1/status",
        json={"status": "Inactive"},
        headers=headers
    )
    assert res.status_code == 403
    assert "Cannot modify a System-level user" in res.json().get("detail", "")


def test_scenario_6_org_user_cannot_modify_system_role(db_session: Session):
    """
    Scenario 6: Organisation-level user cannot modify System-level roles (Issue 3).
    """
    headers = _get_auth_headers("test_org_admin_self", "OrgAdmin", 9992, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    perm = db_session.query(models.Permission).first()
    perm_id = perm.id if perm else 122

    # Attempt to update permissions for SuperAdmin role (id=1)
    res = client.put(
        "/roles/1/permissions",
        json={"permission_ids": [perm_id]},
        headers=headers
    )
    assert res.status_code == 403
    assert "Cannot modify" in res.json().get("detail", "")


def test_scenario_7_privilege_ceiling_enforced(db_session: Session):
    """
    Scenario 7: Organisation-level user cannot grant permissions they do not hold.
    """
    perms = db_session.query(models.Permission).limit(2).all()
    perm1 = perms[0]
    perm2 = perms[1]

    # Create subordinate role in org 1031
    sub_role = db_session.query(models.Role).filter(models.Role.id == 9902).first()
    if not sub_role:
        sub_role = models.Role(
            id=9902,
            name="OrgSubordinateRole",
            code="org_sub_role",
            scope="company",
            organisation_id=1031,
            is_active=True,
            status="Active"
        )
        db_session.add(sub_role)
        db_session.commit()

    # Org Admin 9992 role has ONLY perm1
    db_session.query(models.RolePermission).filter(models.RolePermission.role_id == 9901).delete()
    db_session.add(models.RolePermission(role_id=9901, role_name="OrgAdmin", permission_id=perm1.id))
    db_session.commit()

    headers = _get_auth_headers("test_org_admin_self", "OrgAdmin", 9992, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    # Attempt to grant perm2 (which 9992 does NOT possess) to sub_role 9902
    res = client.put(
        "/roles/9902/permissions",
        json={"permission_ids": [perm1.id, perm2.id]},
        headers=headers
    )
    assert res.status_code == 403
    assert "Privilege escalation detected" in res.json().get("detail", "")


def test_scenario_8_org_user_can_modify_subordinate_company_role(db_session: Session):
    """
    Scenario 8: Organisation-level user can modify subordinate role with permissions they hold.
    """
    perm = db_session.query(models.Permission).first()
    perm_id = perm.id

    db_session.query(models.RolePermission).filter(models.RolePermission.role_id == 9901).delete()
    db_session.add(models.RolePermission(role_id=9901, role_name="OrgAdmin", permission_id=perm_id))
    db_session.commit()

    headers = _get_auth_headers("test_org_admin_self", "OrgAdmin", 9992, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    # Grant only perm_id (which 9992 holds) to sub_role 9902
    res = client.put(
        "/roles/9902/permissions",
        json={"permission_ids": [perm_id]},
        headers=headers
    )
    assert res.status_code == 200
    assert res.json().get("status") == "success"


def test_scenario_9_company_user_cannot_modify_org_role(db_session: Session):
    """
    Scenario 9: Company-level user cannot modify Organisation-level or System-level roles.
    """
    comp_user = db_session.query(models.User).filter(models.User.id == 9993).first()
    if not comp_user:
        comp_user = models.User(
            id=9993,
            username="test_company_admin",
            name="Company Admin",
            role="CompanyAdmin",
            is_active=True,
            status="Active",
            company_id=1,
            organization_id=1031
        )
        db_session.add(comp_user)
        db_session.commit()
    else:
        comp_user.role = "CompanyAdmin"
        db_session.commit()

    # Clear any old user_roles and assign strict company-level role
    db_session.query(models.UserRole).filter(models.UserRole.user_id == 9993).delete()
    
    comp_role = db_session.query(models.Role).filter(models.Role.id == 9905).first()
    if not comp_role:
        comp_role = models.Role(
            id=9905,
            name="TestCompanyAdminRole",
            code="test_company_admin_role",
            scope="company",
            organisation_id=1031,
            company_id=1,
            is_active=True
        )
        db_session.add(comp_role)
        db_session.commit()

    # Give TestCompanyAdminRole role management permission so they pass company-tier auth check
    perm_manage = db_session.query(models.Permission).filter(
        (models.Permission.permission_code == "settings.roles.manage") | (models.Permission.name.like("%Roles%"))
    ).first()
    if perm_manage:
        db_session.query(models.RolePermission).filter(models.RolePermission.role_id == 9905).delete()
        db_session.add(models.RolePermission(role_id=9905, role_name="TestCompanyAdminRole", permission_id=perm_manage.id))
        db_session.commit()

    ur = models.UserRole(
        user_id=9993,
        role_id=9905,
        company_id=1,
        organization_id=1031,
        is_org_admin=False,
        is_active=True
    )
    db_session.add(ur)
    db_session.commit()

    perm = db_session.query(models.Permission).first()
    perm_id = perm.id

    headers = _get_auth_headers("test_company_admin", "CompanyAdmin", 9993, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    # Attempt to modify org role 9901
    res = client.put(
        "/roles/9901/permissions",
        json={"permission_ids": [perm_id]},
        headers=headers
    )
    assert res.status_code == 403
    assert any(msg in res.json().get("detail", "") for msg in ("Company-level users cannot", "requires Organization Administrator"))


def test_scenario_10_read_only_user_blocked_from_all_mutations(db_session: Session):
    """
    Scenario 10: Read-Only user cannot perform any database mutations (advance, payroll, ledger).
    """
    ro_user = db_session.query(models.User).filter(models.User.id == 9994).first()
    if not ro_user:
        ro_user = models.User(
            id=9994,
            username="test_readonly_user",
            name="Read Only User",
            role="ReadOnly",
            is_active=True,
            status="Active",
            company_id=1,
            organization_id=1031
        )
        db_session.add(ro_user)
        db_session.commit()

    headers = _get_auth_headers("test_readonly_user", "ReadOnly", 9994, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    # Attempt insert
    res1 = client.post(
        "/sync/insert",
        json={"table": "wage_records", "values": {"amount": 100}},
        headers=headers
    )
    assert res1.status_code == 403
    assert "Read-only accounts cannot modify data" in res1.json().get("detail", "")

    # Attempt update
    res2 = client.post(
        "/sync/update",
        json={"table": "employees", "values": {"name": "New Name"}},
        headers=headers
    )
    assert res2.status_code == 403
    assert "Read-only accounts cannot modify data" in res2.json().get("detail", "")

    # Attempt delete
    res3 = client.post(
        "/sync/delete",
        json={"table": "payrolls"},
        headers=headers
    )
    assert res3.status_code == 403
    assert "Read-only accounts cannot modify data" in res3.json().get("detail", "")


def test_scenario_11_payroll_calculation_blocked_without_permission(db_session: Session):
    """
    Scenario 11: Payroll calculation blocked for user lacking hr.payroll.calculate.
    """
    headers = _get_auth_headers("test_no_advance_user", "Worker", 9991, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.post(
        "/sync/insert",
        json={
            "table": "payrolls",
            "values": {"employee_id": 1, "month": "2026-11", "net_pay": 15000}
        },
        headers=headers
    )
    assert res.status_code == 403
    assert "hr.payroll.calculate" in res.json().get("detail", "")


def test_scenario_12_vendor_payment_blocked_without_permission(db_session: Session):
    """
    Scenario 12: Vendor payment blocked for user lacking purchases.payments.disburse.
    """
    headers = _get_auth_headers("test_no_advance_user", "Worker", 9991, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.post(
        "/sync/insert",
        json={
            "table": "transactions",
            "values": {
                "source_module": "PURCHASE",
                "amount": 25000,
                "txn_type": "Debit",
                "payment_account": "Bank"
            }
        },
        headers=headers
    )
    assert res.status_code == 403
    assert "purchases.payments.disburse" in res.json().get("detail", "")


def test_scenario_13_customer_receipt_blocked_without_permission(db_session: Session):
    """
    Scenario 13: Customer receipt blocked for user lacking sales.receipts.collect.
    """
    headers = _get_auth_headers("test_no_advance_user", "Worker", 9991, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.post(
        "/sync/insert",
        json={
            "table": "transactions",
            "values": {
                "source_module": "SALES",
                "amount": 30000,
                "txn_type": "Credit",
                "payment_account": "Cash"
            }
        },
        headers=headers
    )
    assert res.status_code == 403
    assert "sales.receipts.collect" in res.json().get("detail", "")


def test_scenario_14_asset_maintenance_payment_blocked_without_permission(db_session: Session):
    """
    Scenario 14: Asset maintenance payment blocked for user lacking assets.maintenance.pay.
    """
    headers = _get_auth_headers("test_no_advance_user", "Worker", 9991, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.post(
        "/sync/insert",
        json={
            "table": "transactions",
            "values": {
                "source_module": "ASSET_MAINTENANCE",
                "amount": 4500,
                "txn_type": "Debit",
                "payment_account": "Cash"
            }
        },
        headers=headers
    )
    assert res.status_code == 403
    assert "assets.maintenance.pay" in res.json().get("detail", "")


def test_scenario_15_voucher_posting_blocked_without_permission(db_session: Session):
    """
    Scenario 15: Voucher posting blocked for user lacking ledger.vouchers.create.
    """
    headers = _get_auth_headers("test_no_advance_user", "Worker", 9991, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.post(
        "/sync/insert",
        json={
            "table": "transactions",
            "values": {
                "source_module": "LEDGER",
                "amount": 1200,
                "description": "General Expense",
                "txn_type": "Debit"
            }
        },
        headers=headers
    )
    assert res.status_code == 403
    assert "ledger.vouchers.create" in res.json().get("detail", "")


def test_scenario_16_voucher_reversal_blocked_without_permission(db_session: Session):
    """
    Scenario 16: Voucher reversal blocked for user lacking ledger.vouchers.reverse.
    """
    headers = _get_auth_headers("test_no_advance_user", "Worker", 9991, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.post(
        "/sync/delete",
        json={
            "table": "transactions",
            "where": "id = ?",
            "where_args": [1]
        },
        headers=headers
    )
    assert res.status_code == 403
    assert "ledger.vouchers.reverse" in res.json().get("detail", "")


def test_scenario_17_cross_organisation_role_tampering_blocked(db_session: Session):
    """
    Scenario 17: Cross-organisation role tampering blocked.
    """
    foreign_role = db_session.query(models.Role).filter(models.Role.id == 9903).first()
    if not foreign_role:
        foreign_role = models.Role(
            id=9903,
            name="Org201Role",
            code="org201_role",
            scope="organisation",
            organisation_id=201,
            is_active=True,
            status="Active"
        )
        db_session.add(foreign_role)
        db_session.commit()

    perm = db_session.query(models.Permission).first()
    perm_id = perm.id

    # User in org 1031 attempts to modify role in org 201
    headers = _get_auth_headers("test_org_admin_self", "OrgAdmin", 9992, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.put(
        "/roles/9903/permissions",
        json={"permission_ids": [perm_id]},
        headers=headers
    )
    assert res.status_code == 403
    assert "belonging to another organisation" in res.json().get("detail", "")


def test_scenario_18_standard_platform_template_roles_protected(db_session: Session):
    """
    Scenario 18: Standard platform template roles cannot be altered by tenant administrators.
    """
    template_role = db_session.query(models.Role).filter(models.Role.id == 9904).first()
    if not template_role:
        template_role = models.Role(
            id=9904,
            name="GlobalTemplateRole",
            code="global_template_role",
            scope="company",
            organisation_id=None,
            is_active=True,
            status="Active"
        )
        db_session.add(template_role)
        db_session.commit()

    perm = db_session.query(models.Permission).first()
    perm_id = perm.id

    headers = _get_auth_headers("test_org_admin_self", "OrgAdmin", 9992, company_id=1, org_id=1031)
    invalidate_permissions_cache()

    res = client.put(
        "/roles/9904/permissions",
        json={"permission_ids": [perm_id]},
        headers=headers
    )
    assert res.status_code == 403
    assert "System-level or platform template roles" in res.json().get("detail", "")
