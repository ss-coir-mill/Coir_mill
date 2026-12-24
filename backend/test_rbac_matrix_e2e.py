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
def setup_rbac_matrix():
    db = database.SessionLocal()
    try:
        # 1. Setup Organisation & Companies
        org = db.query(models.Organisation).filter(models.Organisation.id == 201).first()
        if not org:
            org = models.Organisation(id=201, name="Matrix Test Org", code="MTO", status="Active")
            db.add(org)
            db.commit()

        comp1 = db.query(models.Company).filter(models.Company.id == 201).first()
        if not comp1:
            comp1 = models.Company(id=201, name="Matrix Co 1", organisation_id=201, status="Active")
            db.add(comp1)

        comp2 = db.query(models.Company).filter(models.Company.id == 202).first()
        if not comp2:
            comp2 = models.Company(id=202, name="Matrix Co 2", organisation_id=201, status="Active")
            db.add(comp2)
        db.commit()

        # 2. Setup Canonical Roles with granular permissions
        # Role: Sales Viewer (only sales.read)
        role_sales_view = db.query(models.Role).filter(models.Role.code == "ROLE_SALES_VIEWER").first()
        if not role_sales_view:
            role_sales_view = models.Role(
                name="Sales Viewer",
                code="ROLE_SALES_VIEWER",
                scope="company",
                company_id=201,
                status="Active"
            )
            db.add(role_sales_view)
            db.commit()
            db.refresh(role_sales_view)

            sales_read_perm = db.query(models.Permission).filter(
                models.Permission.module == "sales",
                models.Permission.action == "read"
            ).first()
            if sales_read_perm:
                db.add(models.RolePermission(role_id=role_sales_view.id, permission_id=sales_read_perm.id))
                db.commit()

        # Role: General Auditor / Read-Only (only sales.read, inventory.read, ledger.read)
        role_read_only = db.query(models.Role).filter(models.Role.code == "ROLE_READ_ONLY").first()
        if not role_read_only:
            role_read_only = models.Role(
                name="Read Only Auditor",
                code="ROLE_READ_ONLY",
                scope="company",
                company_id=201,
                status="Active"
            )
            db.add(role_read_only)
            db.commit()
            db.refresh(role_read_only)

            for mod, act in [("sales", "read"), ("inventory", "read"), ("ledger", "read")]:
                perm = db.query(models.Permission).filter(
                    models.Permission.module == mod,
                    models.Permission.action == act
                ).first()
                if perm:
                    db.add(models.RolePermission(role_id=role_read_only.id, permission_id=perm.id))
            db.commit()

        # Role: Empty Role (no permissions at all)
        role_empty = db.query(models.Role).filter(models.Role.code == "ROLE_EMPTY_ACCESS").first()
        if not role_empty:
            role_empty = models.Role(
                name="Empty Access Role",
                code="ROLE_EMPTY_ACCESS",
                scope="company",
                company_id=201,
                status="Active"
            )
            db.add(role_empty)
            db.commit()
            db.refresh(role_empty)

        # Ensure permissions attached to role_sales_view
        sales_read_perm = db.query(models.Permission).filter(
            models.Permission.module == "sales",
            models.Permission.action.in_(["read", "view"])
        ).first()
        if sales_read_perm:
            rp = db.query(models.RolePermission).filter(
                models.RolePermission.role_id == role_sales_view.id,
                models.RolePermission.permission_id == sales_read_perm.id
            ).first()
            if not rp:
                db.add(models.RolePermission(role_id=role_sales_view.id, permission_id=sales_read_perm.id))
                db.commit()

        # Ensure permissions attached to role_read_only
        for mod in ["sales", "inventory", "treasury", "ledger"]:
            perm = db.query(models.Permission).filter(
                models.Permission.module == mod,
                models.Permission.action.in_(["read", "view"])
            ).first()
            if perm:
                rp = db.query(models.RolePermission).filter(
                    models.RolePermission.role_id == role_read_only.id,
                    models.RolePermission.permission_id == perm.id
                ).first()
                if not rp:
                    db.add(models.RolePermission(role_id=role_read_only.id, permission_id=perm.id))
        db.commit()

        # 3. Setup Users
        # User A: SuperAdmin
        user_a = auth.get_user(db, "matrix_user_a")
        if not user_a:
            user_a = models.User(
                username="matrix_user_a",
                name="Matrix Super Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="SuperAdmin",
                is_global_admin=True,
                company_id=201,
                status="Active"
            )
            db.add(user_a)
            db.commit()
            db.refresh(user_a)

        # User B: Sales View Only User
        user_b = auth.get_user(db, "matrix_user_b")
        if not user_b:
            user_b = models.User(
                username="matrix_user_b",
                name="Sales Viewer User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=201,
                status="Active"
            )
            db.add(user_b)
            db.commit()
            db.refresh(user_b)
        ur_b = db.query(models.UserRole).filter(models.UserRole.user_id == user_b.id, models.UserRole.company_id == 201).first()
        if not ur_b:
            db.add(models.UserRole(user_id=user_b.id, role_id=role_sales_view.id, company_id=201, status="Active"))
            db.commit()

        # User C: Read-Only User
        user_c = auth.get_user(db, "matrix_user_c")
        if not user_c:
            user_c = models.User(
                username="matrix_user_c",
                name="Read Only User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=201,
                status="Active"
            )
            db.add(user_c)
            db.commit()
            db.refresh(user_c)
        ur_c = db.query(models.UserRole).filter(models.UserRole.user_id == user_c.id, models.UserRole.company_id == 201).first()
        if not ur_c:
            db.add(models.UserRole(user_id=user_c.id, role_id=role_read_only.id, company_id=201, status="Active"))
            db.commit()

        # User D: No Permissions User
        user_d = auth.get_user(db, "matrix_user_d")
        if not user_d:
            user_d = models.User(
                username="matrix_user_d",
                name="No Permission User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=201,
                status="Active"
            )
            db.add(user_d)
            db.commit()
            db.refresh(user_d)
        ur_d = db.query(models.UserRole).filter(models.UserRole.user_id == user_d.id, models.UserRole.company_id == 201).first()
        if not ur_d:
            db.add(models.UserRole(user_id=user_d.id, role_id=role_empty.id, company_id=201, status="Active"))
            db.commit()

        # User E: Multi-Company User (Sales Viewer in Co 201, NO role in Co 202)
        user_e = auth.get_user(db, "matrix_user_e")
        if not user_e:
            user_e = models.User(
                username="matrix_user_e",
                name="Multi Company User",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                is_global_admin=False,
                company_id=201,
                status="Active"
            )
            db.add(user_e)
            db.commit()
            db.refresh(user_e)
        ur_e = db.query(models.UserRole).filter(models.UserRole.user_id == user_e.id, models.UserRole.company_id == 201).first()
        if not ur_e:
            db.add(models.UserRole(user_id=user_e.id, role_id=role_sales_view.id, company_id=201, status="Active"))
            db.commit()

        db.commit()
    finally:
        db.close()


def _login_and_headers(username, password="pass123", company_id=201):
    res = client.post("/auth/token", data={"username": username, "password": password})
    assert res.status_code == 200, f"Login failed for {username}: {res.text}"
    token = res.json()["access_token"]
    headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": str(company_id)
    }
    return headers


def test_scenario_a_super_admin(setup_rbac_matrix):
    """User A: Super Admin has universal access (read and write) across all modules."""
    headers = _login_and_headers("matrix_user_a", company_id=201)

    # Super admin can read sales
    res = client.get("/sales/clients", headers=headers)
    assert res.status_code == 200

    # Super admin can read ledger accounts
    res = client.get("/ledger/accounts", headers=headers)
    assert res.status_code == 200

    # Super admin can read HR employees
    res = client.get("/hr/employees", headers=headers)
    assert res.status_code == 200


def test_scenario_b_sales_view_only_user(setup_rbac_matrix):
    """User B: Sales View only user can GET sales clients, but mutations return 403 Forbidden."""
    headers = _login_and_headers("matrix_user_b", company_id=201)

    # 1. GET /sales/clients is permitted
    res_get = client.get("/sales/clients", headers=headers)
    assert res_get.status_code == 200

    # 2. POST /sales/clients is rejected with 403 Forbidden (both partial & valid payloads)
    payload = {
        "name": "Test Client Corp",
        "contact_person": "Jane Doe",
        "phone": "9876543210"
    }
    res_post = client.post("/sales/clients", json=payload, headers=headers)
    assert res_post.status_code == 403
    assert "Access Denied" in res_post.json().get("detail", "")

    valid_payload = {
        "company_name": "Test Client Corp",
        "contact_person": "Jane Doe",
        "phone": "9876543210",
        "address": "Pollachi",
    }
    res_post_valid = client.post("/sales/clients", json=valid_payload, headers=headers)
    assert res_post_valid.status_code == 403
    assert "Access Denied" in res_post_valid.json().get("detail", "")

    # 3. Access to another module (e.g. /hr/employees) is rejected with 403 Forbidden
    res_hr = client.get("/hr/employees", headers=headers)
    assert res_hr.status_code == 403


def test_scenario_c_read_only_user(setup_rbac_matrix):
    """User C: Read-Only User can view multiple modules, but cannot create/mutate."""
    headers = _login_and_headers("matrix_user_c", company_id=201)

    # Read operations succeed
    assert client.get("/sales/clients", headers=headers).status_code == 200
    assert client.get("/ledger/accounts", headers=headers).status_code == 200

    # Write operations fail closed with 403
    txn_payload = [{
        "txn_date": "2026-10-23",
        "account_id": 1,
        "amount": 500.0,
        "txn_type": "Debit",
        "category": "Expense"
    }]
    res_ledger_post = client.post("/ledger/transactions", json=txn_payload, headers=headers)
    assert res_ledger_post.status_code == 403


def test_scenario_d_no_permissions_deny_by_default(setup_rbac_matrix):
    """User D: User with role but 0 permissions is denied by default on all operational endpoints."""
    headers = _login_and_headers("matrix_user_d", company_id=201)

    # All module endpoints fail closed
    assert client.get("/sales/clients", headers=headers).status_code == 403
    assert client.get("/ledger/accounts", headers=headers).status_code == 403
    assert client.get("/hr/employees", headers=headers).status_code == 403


def test_scenario_e_multi_company_boundary_enforcement(setup_rbac_matrix):
    """User E: Multi-company user has sales.read in Company 201, but is rejected in Company 202."""
    # 1. In Company 201: access succeeds
    headers_co1 = _login_and_headers("matrix_user_e", company_id=201)
    res_co1 = client.get("/sales/clients", headers=headers_co1)
    assert res_co1.status_code == 200

    # 2. In Company 202: no role assigned for Co 202 -> company validation rejects with 403 Forbidden
    headers_co2 = _login_and_headers("matrix_user_e", company_id=202)
    res_co2 = client.get("/sales/clients", headers=headers_co2)
    assert res_co2.status_code == 403
