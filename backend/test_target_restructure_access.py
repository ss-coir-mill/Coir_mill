import pytest
from fastapi.testclient import TestClient
import sys
import os
from datetime import datetime, timezone, timedelta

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

def test_permissions_crud(admin_auth):
    """Verify Permissions table CRUD matching Target Table 5."""
    _, headers = admin_auth

    db = SessionLocal()
    try:
        db.query(models.Permission).filter(models.Permission.permission_code == "auditing.export").delete()
        db.commit()
    finally:
        db.close()

    # 1. Create permission
    perm_payload = {
        "page_name": "Auditing",
        "action": "export",
        "description": "Export audit reports"
    }
    resp = client.post("/permissions", json=perm_payload, headers=headers)
    assert resp.status_code == 201, resp.text
    perm_data = resp.json()
    assert perm_data["page_name"] == "Auditing"
    assert perm_data["action"] == "export"
    perm_id = perm_data["permission_id"]

    # 2. List permissions
    list_resp = client.get("/permissions", headers=headers)
    assert list_resp.status_code == 200
    ids = [p["permission_id"] for p in list_resp.json()]
    assert perm_id in ids

    # 3. Update permission
    update_resp = client.put(f"/permissions/{perm_id}", json={"action": "view_and_export"}, headers=headers)
    assert update_resp.status_code == 200
    assert update_resp.json()["action"] == "view_and_export"

    # 4. Delete permission
    del_resp = client.delete(f"/permissions/{perm_id}", headers=headers)
    assert del_resp.status_code == 200

def test_user_role_assignment_without_role_id(admin_auth):
    """Verify Table 7 requirement: user role assignment works without requiring a role_id."""
    _, headers = admin_auth

    db = SessionLocal()
    try:
        # User 5 and Company 1 belong to the same organization (1)
        u = db.query(models.User).filter(models.User.id == 5).first()
        c = db.query(models.Company).filter(models.Company.id == 1).first()
        assert u is not None and c is not None

        # Clean up any existing user_role for u=5, c=1 for clean test
        db.query(models.UserRole).filter(
            models.UserRole.company_id == 1,
            models.UserRole.user_id == 5
        ).delete()
        db.commit()
    finally:
        db.close()

    payload = {
        "company_id": 1,
        "user_id": 5,
        "is_org_admin": True,
        "start_date": datetime.now(timezone.utc).isoformat(),
        "is_active": True
    }
    resp = client.post("/user-roles", json=payload, headers=headers)
    assert resp.status_code == 201, resp.text
    data = resp.json()
    assert data["user_id"] == 5
    assert data["company_id"] == 1
    assert data["is_org_admin"] is True
    assert data["role_id"] is None
    ur_id = data["user_role_id"]

    # Verify duplicate prevention: posting again updates rather than duplicating
    payload["is_org_admin"] = False
    resp2 = client.post("/user-roles", json=payload, headers=headers)
    assert resp2.status_code == 201
    assert resp2.json()["user_role_id"] == ur_id
    assert resp2.json()["is_org_admin"] is False

    # Cleanup
    del_resp = client.delete(f"/user-roles/{ur_id}", headers=headers)
    assert del_resp.status_code == 200

def test_cross_organization_assignment_rejection(admin_auth):
    """Verify cross-organization assignments between differing user and company orgs are rejected with HTTP 400."""
    _, headers = admin_auth

    db = SessionLocal()
    try:
        # Create a test organization Org 999
        org2 = db.query(models.Organization).filter(models.Organization.organization_id == 999).first()
        if not org2:
            org2 = models.Organization(organization_id=999, org_name="Foreign Org", is_active=True)
            db.add(org2)
            db.commit()

        # Create or update Company 999 belonging to Org 999
        comp999 = db.query(models.Company).filter(models.Company.id == 999).first()
        if not comp999:
            comp999 = models.Company(id=999, name="Foreign Company", organisation_id=999, organization_id=999, status="Active")
            db.add(comp999)
        else:
            comp999.organisation_id = 999
            comp999.organization_id = 999
        db.commit()
    finally:
        db.close()

    # User 5 belongs to Org 1; Company 999 belongs to Org 999
    payload = {
        "company_id": 999,
        "user_id": 5,
        "is_org_admin": False
    }
    resp = client.post("/user-roles", json=payload, headers=headers)
    assert resp.status_code == 400, f"Expected 400 Bad Request, got {resp.status_code}: {resp.text}"
    assert "Cross-organization assignment rejected" in resp.json()["detail"]

    # Clean up test company and organization
    db = SessionLocal()
    try:
        db.query(models.UserRole).filter(models.UserRole.company_id == 999).delete()
        db.query(models.Company).filter(models.Company.id == 999).delete()
        db.query(models.Organization).filter(models.Organization.organization_id == 999).delete()
        db.commit()
    finally:
        db.close()
