import os
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

test_db_path = os.path.join(os.path.dirname(__file__), "test_org_cred_suite.db")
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

client = TestClient(app)

@pytest.fixture(scope="module", autouse=True)
def setup_test_suite():
    database.SQLALCHEMY_DATABASE_URL = f"sqlite:///{test_db_path}"
    database.engine = create_engine(f"sqlite:///{test_db_path}", connect_args={"check_same_thread": False})
    database.SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=database.engine)

    models.Base.metadata.create_all(bind=database.engine)
    migrate_registry.migrate_registry(database.engine)
    
    db = database.SessionLocal()
    try:
        admin = auth.get_user(db, "admin")
        if not admin:
            admin = models.User(
                username="admin",
                name="System Administrator",
                hashed_password=auth.get_password_hash("admin"),
                role="SuperAdmin",
                designation="System Admin",
                is_global_admin=True
            )
            db.add(admin)
            db.commit()
    finally:
        db.close()
    yield
    if os.path.exists(test_db_path):
        try:
            os.remove(test_db_path)
        except Exception:
            pass

def get_auth_token():
    res = client.post("/auth/token", data={"username": "admin", "password": "admin"})
    assert res.status_code == 200, res.text
    return res.json()["access_token"]

def test_organisation_lifecycle_with_protection():
    token = get_auth_token()
    headers = {"Authorization": f"Bearer {token}"}

    # 1. Create Organisation with profile fields
    res = client.post("/organisations", headers=headers, json={
        "name": "Acme Industries",
        "code": "ACME",
        "founder_name": "John Doe",
        "phone": "9876543210",
        "email": "john@acme.com",
        "description": "Leading industrial manufacturer",
        "address": "123 Industrial Park, TN"
    })
    assert res.status_code == 201, res.text
    org = res.json()
    assert org["name"] == "Acme Industries"
    assert org["founder_name"] == "John Doe"
    org_id = org["id"]

    # 2. Update Organisation
    res = client.put(f"/organisations/{org_id}", headers=headers, json={
        "name": "Acme Global Industries",
        "founder_name": "Jonathan Doe",
        "description": "Updated global description"
    })
    assert res.status_code == 200, res.text
    updated = res.json()
    assert updated["name"] == "Acme Global Industries"
    assert updated["founder_name"] == "Jonathan Doe"
    assert updated["description"] == "Updated global description"

    # 3. Create a company under this organisation
    res = client.post(f"/organisations/{org_id}/companies", headers=headers, json={
        "name": "Acme Subsidiary A",
        "code": "ACME_A",
        "address": "Unit 1, Acme Park",
        "phone": "9876543211",
        "email": "unit1@acme.com"
    })
    assert res.status_code == 201, res.text
    comp_a = res.json()
    comp_a_id = comp_a["id"]

    # 4. Attempt to delete organisation while it has active company -> must be BLOCKED
    res = client.delete(f"/organisations/{org_id}", headers=headers)
    assert res.status_code == 400
    assert "Cannot delete organisation" in res.json()["detail"]

    # 5. Company delete lifecycle
    # Check delete company when clean -> succeeds
    res = client.delete(f"/companies/{comp_a_id}", headers=headers)
    assert res.status_code == 200
    assert "deleted successfully" in res.json()["message"]

    # 6. Now that companies are gone, deleting organisation should succeed
    res = client.delete(f"/organisations/{org_id}", headers=headers)
    assert res.status_code == 200
    assert "deleted successfully" in res.json()["message"]

def test_company_delete_blocked_by_business_records():
    token = get_auth_token()
    headers = {"Authorization": f"Bearer {token}"}

    # Create clean org and company
    res = client.post("/organisations", headers=headers, json={
        "name": "Beta Corp",
        "code": "BETA",
        "founder_name": "Bob Smith"
    })
    assert res.status_code == 201
    org_id = res.json()["id"]

    res = client.post(f"/organisations/{org_id}/companies", headers=headers, json={
        "name": "Beta Trading",
        "code": "BETA_TRD"
    })
    assert res.status_code == 201
    comp_id = res.json()["id"]

    # Insert an employee under this company to simulate business dependency
    db = database.SessionLocal()
    try:
        emp = models.Employee(
            company_id=comp_id,
            name="Test Worker",
            designation="Operator",
            phone="9000000000",
            wage_type="Daily",
            wage_rate=500.0
        )
        db.add(emp)
        db.commit()
    finally:
        db.close()

    # Attempt to delete company -> MUST BE BLOCKED
    res = client.delete(f"/companies/{comp_id}", headers=headers)
    assert res.status_code == 400
    assert "Cannot delete company" in res.json()["detail"]
    assert "employees" in res.json()["detail"]

    # Clean up test records
    db = database.SessionLocal()
    try:
        db.query(models.Employee).filter(models.Employee.company_id == comp_id).delete()
        db.commit()
    finally:
        db.close()

    # Now deletion must succeed
    res = client.delete(f"/companies/{comp_id}", headers=headers)
    assert res.status_code == 200
    res = client.delete(f"/organisations/{org_id}", headers=headers)
    assert res.status_code == 200

def test_user_credentials_with_name_and_account():
    token = get_auth_token()
    headers = {"Authorization": f"Bearer {token}"}

    # Create user with name and relevant_account_id
    res = client.post("/auth/users", headers=headers, json={
        "username": "cred_user_test",
        "name": "Jane Doe Manager",
        "relevant_account_id": 42,
        "password": "Password123!",
        "designation": "Finance Head",
        "phone": "9999888877",
        "role": "Manager"
    })
    assert res.status_code == 200, res.text
    u = res.json()
    assert u["username"] == "cred_user_test"
    assert u["name"] == "Jane Doe Manager"
    assert u["relevant_account_id"] == 42
    assert "password" not in u
    assert "hashed_password" not in u
    user_id = u["id"]

    # Update user name and account
    res = client.put(f"/auth/users/{user_id}", headers=headers, json={
        "name": "Jane D. Manager Updated",
        "relevant_account_id": 55,
        "designation": "Chief Financial Officer"
    })
    assert res.status_code == 200, res.text
    updated = res.json()
    assert updated["name"] == "Jane D. Manager Updated"
    assert updated["relevant_account_id"] == 55
    assert updated["designation"] == "Chief Financial Officer"

    # Delete test user
    res = client.delete(f"/auth/users/{user_id}", headers=headers)
    assert res.status_code == 200
