import pytest
from fastapi.testclient import TestClient
import sys
import os
sys.path.insert(0, os.path.dirname(__file__))

from main import app
from database import SessionLocal
import models
import auth

client = TestClient(app)

@pytest.fixture(scope="module", autouse=True)
def setup_rbac_test_suite():
    import database
    import migrate_registry
    migrate_registry.migrate_registry(database.engine)
    db = database.SessionLocal()
    try:
        # Ensure company 1
        c1 = db.query(models.Company).filter(models.Company.id == 1).first()
        if not c1:
            c1 = models.Company(id=1, name="SS Coir Test Company", status="Active")
            db.add(c1)
            db.commit()
        # Ensure admin
        admin = auth.get_user(db, "admin")
        if not admin:
            admin = models.User(
                username="admin",
                name="Admin User",
                hashed_password=auth.get_password_hash("admin"),
                role="SuperAdmin",
                is_global_admin=True,
                company_id=1
            )
            db.add(admin)
            db.commit()
        # Ensure test user 5
        u5 = db.query(models.User).filter(models.User.id == 5).first()
        if not u5:
            u5 = models.User(
                id=5,
                username="test_user_5",
                name="Test User 5",
                hashed_password=auth.get_password_hash("pass"),
                role="Staff",
                company_id=1
            )
            db.add(u5)
            db.commit()
        # Ensure config item
        cfg = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.company_id == 1,
            models.AppConfiguration.category == "Wage Type"
        ).first()
        if not cfg:
            db.add(models.AppConfiguration(company_id=1, category="Wage Type", name="Daily", status="Active"))
            db.commit()
    finally:
        db.close()

@pytest.fixture(scope="module")
def admin_auth():
    resp = client.post("/auth/token", data={"username": "admin", "password": "admin"})
    assert resp.status_code == 200, f"Login failed: {resp.text}"
    token = resp.json()["access_token"]
    headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "1"
    }
    return token, headers

def test_roles_listing(admin_auth):
    """Verify that GET /roles returns standard system roles."""
    _, headers = admin_auth
    resp = client.get("/roles", headers=headers)
    assert resp.status_code == 200, resp.text
    roles = resp.json()
    assert len(roles) >= 12
    role_codes = {r["code"] for r in roles}
    assert "super_admin" in role_codes
    assert "org_admin" in role_codes
    assert "company_admin" in role_codes
    assert "accountant" in role_codes

def test_custom_role_lifecycle_and_audit(admin_auth):
    """Test creating, updating, and deleting a custom role with audit verification."""
    _, headers = admin_auth
    
    # 1. Create custom role
    create_payload = {
        "name": "QA Quality Inspector",
        "code": "qa_quality_inspector",
        "scope": "company",
        "description": "Custom role for QA inspection",
        "permission_ids": [17, 18]  # inventory:create, inventory:read
    }
    create_resp = client.post("/roles", json=create_payload, headers=headers)
    assert create_resp.status_code == 201, create_resp.text
    created = create_resp.json()
    role_id = created["id"]
    assert created["code"] == "qa_quality_inspector"
    assert len(created["permissions"]) == 2

    # 2. Update custom role
    update_resp = client.put(f"/roles/{role_id}", json={
        "description": "Updated QA role description",
        "permission_ids": [18]  # inventory:read only
    }, headers=headers)
    assert update_resp.status_code == 200, update_resp.text
    updated = update_resp.json()
    assert updated["description"] == "Updated QA role description"
    assert len(updated["permissions"]) == 1

    # 3. Check audit log was recorded
    audit_resp = client.get(f"/audit-logs?entity_type=role", headers=headers)
    assert audit_resp.status_code == 200, audit_resp.text
    audit_logs = audit_resp.json()
    assert len(audit_logs) >= 2
    actions = [al["action"] for al in audit_logs]
    assert "CREATE_ROLE" in actions
    assert "UPDATE_ROLE" in actions

    # 4. Delete custom role
    del_resp = client.delete(f"/roles/{role_id}", headers=headers)
    assert del_resp.status_code == 200, del_resp.text

    # 5. Verify system role deletion is rejected
    roles_resp = client.get("/roles", headers=headers)
    sys_roles = [r for r in roles_resp.json() if r.get("is_system_role")]
    if sys_roles:
        del_sys_resp = client.delete(f"/roles/{sys_roles[0]['id']}", headers=headers)
        assert del_sys_resp.status_code == 400, "Should reject deleting system role"

def test_company_user_assignment_with_role_id(admin_auth):
    """Test assigning a user to a company using integer role_id."""
    _, headers = admin_auth
    
    # Assign User 5 as Accountant in Company 1
    roles_resp = client.get("/roles", headers=headers)
    acct_roles = [r for r in roles_resp.json() if r["code"] == "accountant"]
    acct_role_id = acct_roles[0]["id"] if acct_roles else 6

    assign_resp = client.post("/companies/1/users", json={
        "user_id": 5,
        "role_id": acct_role_id
    }, headers=headers)
    assert assign_resp.status_code == 200, assign_resp.text
    cu_data = assign_resp.json()
    assert cu_data["role_id"] == acct_role_id
    assert cu_data["role"] == "Accountant"

    # Verify in DB
    db = SessionLocal()
    try:
        u = db.query(models.User).filter(
            models.User.id == 5
        ).first()
        assert u is not None
        assert u.role == "Accountant"
    finally:
        # Revert back to Staff
        if u:
            u.role = "Staff"
            db.commit()
        db.close()

def test_scoped_configuration_items(admin_auth):
    """Verify scoped configuration items endpoint."""
    _, headers = admin_auth
    resp = client.get("/config/items?category=Wage+Type", headers=headers)
    assert resp.status_code == 200, resp.text
    items = resp.json()
    assert len(items) > 0
    assert any(i["name"] in ["Hourly", "Daily", "Monthly"] for i in items)
