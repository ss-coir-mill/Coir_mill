import pytest
from fastapi.testclient import TestClient
import sys
import os
sys.path.insert(0, os.path.dirname(__file__))

from main import app
from database import SessionLocal
import models
import auth
from sqlalchemy import text, exc

client = TestClient(app)

@pytest.fixture(scope="module")
def admin_auth():
    """Authenticates as admin and returns (token, headers)."""
    resp = client.post("/auth/token", data={"username": "admin", "password": "admin"})
    assert resp.status_code == 200, f"Admin login failed: {resp.text}"
    token = resp.json()["access_token"]
    headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "1"
    }
    return token, headers

# ==============================================================================
# 1. AUTHENTICATION & HASH INTEGRITY TESTS
# ==============================================================================
def test_all_existing_users_use_bcrypt_hashes():
    """Verify that all users in the database have modern bcrypt password hashes."""
    db = SessionLocal()
    try:
        users = db.query(models.User).all()
        assert len(users) > 0, "No users found in database"
        for u in users:
            assert auth.is_bcrypt_or_modern_hash(u.hashed_password), (
                f"User {u.username} (id={u.id}) still has legacy/plaintext password hash: {u.hashed_password[:10]}..."
            )
    finally:
        db.close()

def test_login_success_and_modern_hash_verification(admin_auth):
    """Test standard login succeeds with modern bcrypt hash."""
    token, _ = admin_auth
    assert token is not None and len(token) > 20

def test_user_management_rbac_protection():
    """Verify unauthenticated requests to user CRUD endpoints are rejected with 401."""
    # Attempting to create user without auth header
    unauth_resp = client.post("/auth/users", json={
        "username": "unauth_attacker",
        "password": "Password123!",
        "role": "Admin",
        "company_id": 1
    })
    assert unauth_resp.status_code in (401, 403), f"Expected 401/403, got {unauth_resp.status_code}"

# ==============================================================================
# 2. MULTI-TENANT ISOLATION TESTS
# ==============================================================================
def test_cross_tenant_access_blocked(admin_auth):
    """Admin belonging to Company 1 must receive 403 when attempting to access Company 999."""
    token, _ = admin_auth
    foreign_headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "999"
    }
    resp = client.get("/ledger/accounts", headers=foreign_headers)
    assert resp.status_code == 403, f"Expected 403 for cross-company access, got {resp.status_code}: {resp.text}"

def test_inactive_tenant_access_blocked(admin_auth):
    """Accessing an Inactive tenant is strictly blocked."""
    token, _ = admin_auth
    inactive_headers = {
        "Authorization": f"Bearer {token}",
        "X-Company-ID": "999"
    }
    resp = client.get("/ledger/transactions", headers=inactive_headers)
    assert resp.status_code == 403

def test_wipe_user_data_permission_guard():
    """Verify unauthenticated or unauthorized access to wipe-user-data is rejected."""
    resp = client.post("/sync/wipe-user-data", headers={"X-Company-ID": "1"})
    assert resp.status_code in (401, 403)

# ==============================================================================
# 3. SYNC IDEMPOTENCY & CANONICAL ID MAPPINGS
# ==============================================================================
def test_sync_push_idempotency_and_mapping(admin_auth):
    """Verify repeated push of table records with same offline_id is idempotent and returns canonical ID mapping."""
    _, headers = admin_auth
    test_offline_id = "test_qa_vendor_offline_id_9999"
    
    payload = {
        "table_name": "vendors",
        "records": [
            {
                "offline_id": test_offline_id,
                "name": "QA Test Vendor Idempotency",
                "phone": "9999999999",
                "city": "TestCity",
                "vendor_type": "Raw Material"
            }
        ]
    }

    # 1. First Push
    resp1 = client.post("/sync/push-table", json=payload, headers=headers)
    assert resp1.status_code == 200, f"First push failed: {resp1.text}"
    data1 = resp1.json()
    assert "id_mappings" in data1
    server_id_1 = data1["id_mappings"].get(test_offline_id)
    assert server_id_1 is not None, f"Mapping missing for {test_offline_id}"

    # 2. Second Push (Duplicate with same offline_id)
    resp2 = client.post("/sync/push-table", json=payload, headers=headers)
    assert resp2.status_code == 200, f"Second push failed: {resp2.text}"
    data2 = resp2.json()
    assert "id_mappings" in data2
    server_id_2 = data2["id_mappings"].get(test_offline_id)
    assert server_id_2 == server_id_1, f"Expected idempotent server_id {server_id_1}, got {server_id_2}"

    # 3. Verify exactly one row in database
    db = SessionLocal()
    try:
        count = db.query(models.Vendor).filter(
            models.Vendor.company_id == 1,
            models.Vendor.offline_id == test_offline_id
        ).count()
        assert count == 1, f"Expected 1 vendor, found {count}"
    finally:
        # Cleanup test row
        db.query(models.Vendor).filter(
            models.Vendor.company_id == 1,
            models.Vendor.offline_id == test_offline_id
        ).delete()
        db.commit()
        db.close()

def test_ledger_transaction_sync_idempotency(admin_auth):
    """Verify ledger transaction upsert idempotency on offline_id."""
    _, headers = admin_auth
    test_offline_id = "test_qa_tx_idempotency_8888"

    txns = [
        {
            "offline_id": test_offline_id,
            "txn_date": "2026-10-21",
            "txn_type": "Expense",
            "module": "Purchases",
            "category": "Raw Material",
            "detail": "QA Idempotency Check",
            "amount": 250.0,
            "payment_account": "Petty Cash",
            "source_module": "RawMaterialPurchase",
            "source_record_id": 9999,
            "source_transaction_type": "PurchasePayment"
        }
    ]

    # First Post
    r1 = client.post("/ledger/transactions", json=txns, headers=headers)
    assert r1.status_code == 200
    res1 = r1.json()
    assert len(res1) == 1
    t1_id = res1[0]["id"]

    # Second Post (Repeat identical transaction)
    r2 = client.post("/ledger/transactions", json=txns, headers=headers)
    assert r2.status_code == 200
    res2 = r2.json()
    assert len(res2) == 1
    t2_id = res2[0]["id"]
    assert t1_id == t2_id, f"Transaction was duplicated: {t1_id} vs {t2_id}"

    # Verify database count
    db = SessionLocal()
    try:
        cnt = db.query(models.Transaction).filter(
            models.Transaction.company_id == 1,
            models.Transaction.offline_id == test_offline_id
        ).count()
        assert cnt == 1, f"Expected 1 transaction in DB, found {cnt}"
    finally:
        db.query(models.Transaction).filter(
            models.Transaction.company_id == 1,
            models.Transaction.offline_id == test_offline_id
        ).delete()
        db.commit()
        db.close()

# ==============================================================================
# 4. ATTENDANCE ABSENT VALIDATION INVARIANT
# ==============================================================================
def test_attendance_absent_resets_permission_and_hours(admin_auth):
    """Verify when status is 'Absent', permission_hours and hours_worked are forced to 0.0."""
    _, headers = admin_auth
    test_offline_id = "test_qa_att_absent_7777"

    payload = {
        "table_name": "attendances",
        "records": [
            {
                "offline_id": test_offline_id,
                "employee_id": 1,
                "date": "2026-10-21",
                "status": "Absent",
                "permission_hours": 2.5,  # Contradictory input from buggy client
                "hours_worked": 4.0
            }
        ]
    }

    resp = client.post("/sync/push-table", json=payload, headers=headers)
    assert resp.status_code == 200, f"Push attendance failed: {resp.text}"

    # Verify sanitized values in DB
    db = SessionLocal()
    try:
        att = db.query(models.Attendance).filter(
            models.Attendance.company_id == 1,
            models.Attendance.offline_id == test_offline_id
        ).first()
        assert att is not None
        assert att.status == "Absent"
        assert att.permission_hours == 0.0, f"Expected permission_hours=0.0, got {att.permission_hours}"
        assert att.hours_worked == 0.0, f"Expected hours_worked=0.0, got {att.hours_worked}"
    finally:
        db.query(models.Attendance).filter(
            models.Attendance.company_id == 1,
            models.Attendance.offline_id == test_offline_id
        ).delete()
        db.commit()
        db.close()

# ==============================================================================
# 5. FOREIGN KEY CONSTRAINTS INTEGRITY
# ==============================================================================
def test_foreign_key_rejects_orphan_child():
    """Verify MySQL foreign key constraint rejects inserting an orphan record with non-existent parent."""
    db = SessionLocal()
    try:
        # Attempt to insert raw_material_purchases pointing to non-existent vendor_id = 9999999
        with pytest.raises(exc.IntegrityError):
            db.execute(text("""
                INSERT INTO raw_material_purchases 
                (company_id, vendor_id, date, quantity_primary, price_per_unit, cost, offline_id)
                VALUES (1, 9999999, '2026-10-21 00:00:00', 100.0, 10.0, 1000.0, 'qa_orphan_test_rmp_fail')
            """))
            db.commit()
    finally:
        db.rollback()
        db.close()

# ==============================================================================
# 6. RECONCILED FINANCIAL BALANCES INTEGRITY
# ==============================================================================
def test_authoritative_account_balances():
    """Verify that authoritative company accounts match exact reconciled balances."""
    db = SessionLocal()
    try:
        accounts = {a.id: a for a in db.query(models.Account).filter(models.Account.company_id == 1).all()}
        
        # Petty Cash (id=2)
        assert 2 in accounts
        assert accounts[2].name == "Petty Cash"
        assert accounts[2].opening_balance == 50000.0
        assert accounts[2].current_balance == 46085.0

        # Saravanan (id=3)
        assert 3 in accounts
        assert accounts[3].name == "Saravanan"
        assert accounts[3].opening_balance == 60000.0
        assert accounts[3].current_balance == 55700.0

        # SS Coir Mill (id=4)
        assert 4 in accounts
        assert accounts[4].name == "SS Coir Mill"
        assert accounts[4].opening_balance == 70000.0
        assert accounts[4].current_balance == 70000.0
    finally:
        db.close()
