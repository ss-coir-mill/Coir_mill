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
    del_sys_resp = client.delete("/roles/1", headers=headers)
    assert del_sys_resp.status_code == 400, "Should reject deleting system role"

def test_company_user_assignment_with_role_id(admin_auth):
    """Test assigning a user to a company using integer role_id."""
    _, headers = admin_auth
    
    # Assign User 5 (Kavin) as Accountant (Role ID 6) in Company 1
    assign_resp = client.post("/companies/1/users", json={
        "user_id": 5,
        "role_id": 6
    }, headers=headers)
    assert assign_resp.status_code == 200, assign_resp.text
    cu_data = assign_resp.json()
    assert cu_data["role_id"] == 6
    assert cu_data["role"] == "Accountant"

    # Verify in DB
    db = SessionLocal()
    try:
        cu = db.query(models.CompanyUser).filter(
            models.CompanyUser.company_id == 1,
            models.CompanyUser.user_id == 5
        ).first()
        assert cu is not None
        assert cu.role_id == 6
        assert cu.role == "Accountant"
    finally:
        # Revert back to Staff (Role ID 10)
        cu.role_id = 10
        cu.role = "Staff"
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
