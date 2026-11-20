import pytest
import datetime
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
def setup_company_healing_test():
    db = SessionLocal()
    try:
        # Ensure company 1 exists
        c1 = db.query(models.Company).filter(models.Company.id == 1).first()
        if not c1:
            c1 = models.Company(id=1, name="SS Coir Test Company", status="Active")
            db.add(c1)
            db.commit()

        # Ensure admin user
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
    finally:
        db.close()

def test_company_creation_and_auto_heal():
    # Login as admin
    login_resp = client.post("/auth/token", data={"username": "admin", "password": "admin"})
    assert login_resp.status_code == 200
    token = login_resp.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}", "X-Company-ID": "1"}

    db = SessionLocal()
    unique_name = f"TestCo_{int(datetime.datetime.now().timestamp())}"
    try:
        # 1. Create a company in Provisioning-Failed state directly in DB
        comp = models.Company(
            name=unique_name,
            code=f"TC_{int(datetime.datetime.now().timestamp()) % 10000}",
            organisation_id=1,
            organization_id=1,
            status="Provisioning-Failed",
            provisioning_error="Simulated network failure",
            created_at=datetime.datetime.now(datetime.timezone.utc),
            updated_at=datetime.datetime.now(datetime.timezone.utc),
        )
        db.add(comp)
        db.commit()
        db.refresh(comp)

        # 2. Attempt to provision/create via POST endpoint with the same name
        # Previously, this returned 400 "already exists" and blocked the user.
        # Now, it must auto-heal, complete provisioning, and return the company with status 'Active'.
        payload = {
            "name": unique_name,
            "address": "123 Industrial Estate",
            "phone": "9998887770",
            "db_name": "u528000132_ssms_db"
        }
        res = client.post("/organisations/1/companies", headers=headers, json=payload)
        assert res.status_code in (200, 201), f"Expected 200/201, got {res.status_code}: {res.text}"
        data = res.json()
        assert data["name"] == unique_name
        assert data["status"] == "Active"

        # 3. Clean up the test company using the router's delete endpoint
        del_resp = client.delete(f"/companies/{comp.id}", headers=headers)
        assert del_resp.status_code == 200
    finally:
        db.close()
