import os
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

# Setup test environment with isolated SQLite registry
test_db_path = os.path.join(os.path.dirname(__file__), "test_registry_suite.db")
if os.path.exists(test_db_path):
    try:
        os.remove(test_db_path)
    except Exception:
        pass

os.environ["DATABASE_URL"] = f"sqlite:///{test_db_path}"

import database
import models
from main import app
import auth
import migrate_registry
from tenant_db_manager import TenantDatabaseManager
from provisioning_service import DatabaseProvisioningService

client = TestClient(app)

@pytest.fixture(scope="module", autouse=True)
def setup_test_suite():
    orig_engine = database.engine
    orig_SessionLocal = database.SessionLocal
    orig_url = database.SQLALCHEMY_DATABASE_URL

    database.SQLALCHEMY_DATABASE_URL = f"sqlite:///{test_db_path}"
    database.engine = create_engine(f"sqlite:///{test_db_path}", connect_args={"check_same_thread": False})
    database.SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=database.engine)

    # Run migrations on test database
    models.Base.metadata.create_all(bind=database.engine)
    migrate_registry.migrate_registry(database.engine)
    
    # Create test users
    db = database.SessionLocal()
    try:
        # Admin
        admin = auth.get_user(db, "admin")
        if not admin:
            admin = models.User(
                username="admin",
                hashed_password=auth.get_password_hash("admin"),
                role="Admin",
                designation="System Admin",
                is_global_admin=True
            )
            db.add(admin)
            db.commit()
            db.refresh(admin)

        # Sales User
        sales_user = auth.get_user(db, "sales_rep")
        if not sales_user:
            sales_user = models.User(
                username="sales_rep",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                designation="Sales Representative"
            )
            db.add(sales_user)
            db.commit()
            db.refresh(sales_user)

        # HR User
        hr_user = auth.get_user(db, "hr_manager")
        if not hr_user:
            hr_user = models.User(
                username="hr_manager",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                designation="HR Manager"
            )
            db.add(hr_user)
            db.commit()
            db.refresh(hr_user)

        # ReadOnly User
        ro_user = auth.get_user(db, "auditor")
        if not ro_user:
            ro_user = models.User(
                username="auditor",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                designation="External Auditor"
            )
            db.add(ro_user)
            db.commit()
            db.refresh(ro_user)
    finally:
        db.close()

    yield

    # Teardown
    TenantDatabaseManager.reset_all_pools()
    database.engine = orig_engine
    database.SessionLocal = orig_SessionLocal
    database.SQLALCHEMY_DATABASE_URL = orig_url
    if os.path.exists(test_db_path):
        try:
            os.remove(test_db_path)
        except Exception:
            pass


def get_token(username="admin", password="admin"):
    resp = client.post("/auth/token", data={"username": username, "password": password})
    assert resp.status_code == 200, f"Auth failed for {username}: {resp.text}"
    return resp.json()["access_token"]


def test_organisation_creation():
    token = get_token("admin", "admin")
    headers = {"Authorization": f"Bearer {token}"}

    payload = {
        "name": "Coir Industries Federation",
        "code": "cif_group"
    }
    resp = client.post("/organisations", json=payload, headers=headers)
    assert resp.status_code == 201
    data = resp.json()
    assert data["name"] == "Coir Industries Federation"
    assert data["code"] == "cif_group"
    assert data["status"] == "Active"


def test_company_creation_and_automated_provisioning():
    token = get_token("admin", "admin")
    headers = {"Authorization": f"Bearer {token}"}

    # Get created org ID
    org_resp = client.get("/organisations", headers=headers)
    assert org_resp.status_code == 200
    orgs = org_resp.json()
    test_org = next(o for o in orgs if o["code"] == "cif_group")

    payload = {
        "name": "Delta Mill Works",
        "code": "delta_mill",
        "organisation_id": test_org["id"]
    }
    comp_resp = client.post(f"/organisations/{test_org['id']}/companies", json=payload, headers=headers)
    assert comp_resp.status_code == 201
    comp_data = comp_resp.json()
    assert comp_data["name"] == "Delta Mill Works"
    assert comp_data["status"] == "Active"
    assert comp_data["db_name"].startswith("ssms_")

    # Verify company database was provisioned with default accounts
    comp_id = comp_data["id"]
    comp_headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": str(comp_id)
    }
    accounts_resp = client.get("/ledger/accounts", headers=comp_headers)
    assert accounts_resp.status_code == 200, f"Failed to get accounts: {accounts_resp.text}"
    accounts = accounts_resp.json()
    account_names = {a["name"] for a in accounts}
    assert "Petty Cash" in account_names
    assert "Cash" in account_names
    assert "Bank Account" in account_names


def test_unauthorized_company_isolation():
    """Verify that a user NOT assigned to Company B cannot access it."""
    token = get_token("admin", "admin")
    headers = {"Authorization": f"Bearer {token}"}

    org_resp = client.get("/organisations", headers=headers)
    test_org = next(o for o in org_resp.json() if o["code"] == "cif_group")

    # Create Company 2 ("Echo Fiber Mill")
    payload = {
        "name": "Echo Fiber Mill",
        "code": "echo_fiber",
        "organisation_id": test_org["id"]
    }
    comp_resp = client.post(f"/organisations/{test_org['id']}/companies", json=payload, headers=headers)
    assert comp_resp.status_code == 201
    comp2_id = comp_resp.json()["id"]

    # sales_rep attempts to access Company 2 without being assigned
    sales_token = get_token("sales_rep", "pass123")
    sales_headers = {
        "Authorization": f"Bearer {sales_token}",
        "X-Company-ID": str(comp2_id)
    }
    resp = client.get("/ledger/accounts", headers=sales_headers)
    assert resp.status_code == 403
    assert "Not authorized" in resp.json()["detail"] or "Access Denied" in resp.json()["detail"]


def test_company_user_assignment_and_role_access():
    admin_token = get_token("admin", "admin")
    admin_headers = {"Authorization": f"Bearer {admin_token}"}

    # Find Echo Fiber Mill
    comp_resp = client.get("/organisations/2/companies", headers=admin_headers)
    if comp_resp.status_code != 200 or not comp_resp.json():
        orgs = client.get("/organisations", headers=admin_headers).json()
        target_org = next(o for o in orgs if o["code"] == "cif_group")
        comps = client.get(f"/organisations/{target_org['id']}/companies", headers=admin_headers).json()
    else:
        comps = comp_resp.json()

    echo_comp = next(c for c in comps if "Echo" in c["name"])
    echo_id = echo_comp["id"]

    db = database.SessionLocal()
    sales_user = auth.get_user(db, "sales_rep")
    sales_id = sales_user.id
    db.close()

    # Assign sales_rep to Echo Fiber Mill as 'SalesUser'
    assign_resp = client.post(
        f"/companies/{echo_id}/users",
        json={"user_id": sales_id, "role": "SalesUser"},
        headers=admin_headers
    )
    assert assign_resp.status_code == 200
    assert assign_resp.json()["role"] == "SalesUser"

    # Now sales_rep accesses Echo Fiber Mill
    sales_token = get_token("sales_rep", "pass123")
    sales_headers = {
        "Authorization": f"Bearer {sales_token}",
        "X-Company-ID": str(echo_id)
    }
    acc_resp = client.get("/ledger/accounts", headers=sales_headers)
    assert acc_resp.status_code == 200
    assert isinstance(acc_resp.json(), list)


def test_auth_me_profile_returns_orgs_and_companies():
    admin_token = get_token("admin", "admin")
    headers = {"Authorization": f"Bearer {admin_token}"}

    me_resp = client.get("/auth/me", headers=headers)
    assert me_resp.status_code == 200
    data = me_resp.json()
    assert data["username"] == "admin"
    assert len(data["organisations"]) >= 1
    assert len(data["companies"]) >= 1
    comp_names = [c["name"] for c in data["companies"]]
    assert any("Delta" in name or "SS Coir" in name for name in comp_names)
