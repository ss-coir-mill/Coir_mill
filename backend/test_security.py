from fastapi.testclient import TestClient
import sys
import os
sys.path.append(os.path.dirname(__file__))
from main import app
from database import SessionLocal, get_db
from tenant_db_manager import TenantDatabaseManager
import models

client = TestClient(app)

def test_legacy_company_exists():
    db = SessionLocal()
    company = db.query(models.Company).filter(models.Company.id == 1).first()
    assert company is not None
    assert company.name in ["Legacy System Default", "SS Coir Mill", "Delta Mill Works"]
    db.close()

def test_unauthorized_company_access():
    db = SessionLocal()
    # Ensure Company 999 exists and admin is NOT in it
    comp999 = db.query(models.Company).filter(models.Company.id == 999).first()
    if not comp999:
        comp999 = models.Company(id=999, name="Isolated Tenant 999", status="Active")
        db.add(comp999)
        db.commit()
    db.close()

    # Login to get token for admin (who is in Company 1, not 999)
    response = client.post("/auth/token", data={"username": "admin", "password": "admin"})
    assert response.status_code == 200, "Authentication failed"
    token = response.json()["access_token"]
    
    # Try to access Company 999 (which admin does not have access to)
    headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "999"
    }
    # Using the ledger GET accounts endpoint
    ledger_response = client.get("/ledger/accounts", headers=headers)
    
    # Should be 403 Forbidden because admin is not a member of Company 999
    assert ledger_response.status_code == 403

def test_authorized_company_access():
    response = client.post("/auth/token", data={"username": "admin", "password": "admin"})
    token = response.json()["access_token"]
    headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "1"
    }
    ledger_response = client.get("/ledger/accounts", headers=headers)
    # Should be 200 OK
    assert ledger_response.status_code == 200
    assert isinstance(ledger_response.json(), list)

def test_ledger_idempotency():
    response = client.post("/auth/token", data={"username": "admin", "password": "admin"})
    token = response.json()["access_token"]
    headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "1"
    }
    
    # First Sync
    txns = [
        {
            "offline_id": "test_txn_1",
            "txn_date": "2026-10-09",
            "txn_type": "Income",
            "module": "Sales",
            "category": "Sales",
            "detail": "Test Sale",
            "amount": 100.0
        }
    ]
    resp1 = client.post("/ledger/transactions", json=txns, headers=headers)
    assert resp1.status_code == 200
    created_txns = resp1.json()
    assert len(created_txns) == 1
    
    # Second Sync (Duplicate)
    resp2 = client.post("/ledger/transactions", json=txns, headers=headers)
    assert resp2.status_code == 200
    
    # Verify only 1 transaction exists in db for this offline_id
    db = SessionLocal()
    company = db.query(models.Company).filter(models.Company.id == 1).first()
    tenant_db = TenantDatabaseManager.get_company_session(company)
    count = tenant_db.query(models.Transaction).filter(models.Transaction.offline_id == "test_txn_1").count()
    assert count == 1
    
    # Cleanup
    tenant_db.query(models.Transaction).filter(models.Transaction.offline_id == "test_txn_1").delete()
    tenant_db.commit()
    tenant_db.close()
    db.close()
