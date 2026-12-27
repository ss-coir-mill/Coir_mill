import io
import json
import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, os.path.dirname(__file__))

SCRATCH_DB = Path(os.environ.get("TEST_AUDIT_RECYCLE_DB", Path(__file__).parent / ".pytest_audit_recycle.db"))
if SCRATCH_DB.exists():
    SCRATCH_DB.unlink()

os.environ.setdefault("DATABASE_URL", f"sqlite:///{SCRATCH_DB.as_posix()}")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("ENV", "testing")
os.environ.setdefault("SECRET_KEY", "test-secret-key-audit-recycle")

import auth
import database
import main as app_main
import models
import permission_registry
from services.schema_cache import invalidate_schema_cache
from tenant_db_manager import get_tenant_db

_eng = database.engine
_SessionLocal = database.SessionLocal


@pytest.fixture(scope="module")
def audit_client():
    prev_tenant = app_main.app.dependency_overrides.get(get_tenant_db)
    app_main.app.dependency_overrides[get_tenant_db] = database.get_db
    models.Base.metadata.create_all(bind=_eng)
    invalidate_schema_cache()

    db = _SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        if not db.query(models.Organisation).filter(models.Organisation.organization_id == 9501).first():
            db.add(models.Organisation(organization_id=9501, org_name="Audit Test Org", code="ATO95", is_active=True))
        if not db.query(models.Company).filter(models.Company.id == 950001).first():
            db.add(models.Company(id=950001, organisation_id=9501, organization_id=9501, name="Audit Test Co", status="Active", is_active=True))
        if not db.query(models.User).filter(models.User.id == 9501).first():
            db.add(models.User(
                id=9501,
                username="audit_super_95",
                name="Sreekumar Admin",
                email="auditsuper95@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="SuperAdmin",
                is_global_admin=True,
                is_active=True,
                status="Active",
                organization_id=9501,
                company_id=950001,
                profile_pic="uploads/avatars/super_95.png",
            ))
        if not db.query(models.User).filter(models.User.id == 9502).first():
            db.add(models.User(
                id=9502,
                username="audit_clerk_95",
                name="Ravi Clerk",
                email="auditclerk95@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="User",
                is_global_admin=False,
                is_active=True,
                status="Active",
                organization_id=9501,
                company_id=950001,
            ))
        # Give clerk a company role WITHOUT recycle_bin permissions
        role_clerk = db.query(models.Role).filter(models.Role.code == "CLERK_95").first()
        if not role_clerk:
            role_clerk = models.Role(
                name="Accounts Clerk",
                code="CLERK_95",
                scope="company",
                company_id=950001,
                organization_id=9501,
                is_system_role=False,
                is_active=True,
                status="Active",
            )
            db.add(role_clerk)
            db.flush()
        p_audit = db.query(models.Permission).filter(models.Permission.permission_code == "system.audit.view").first()
        if p_audit:
            exists_rp = db.query(models.RolePermission).filter(
                models.RolePermission.role_id == role_clerk.id,
                models.RolePermission.permission_id == p_audit.id,
            ).first()
            if not exists_rp:
                db.add(models.RolePermission(role_id=role_clerk.id, permission_id=p_audit.id))
        if not db.query(models.UserRole).filter(models.UserRole.user_id == 9502, models.UserRole.company_id == 950001).first():
            db.add(models.UserRole(
                organization_id=9501,
                company_id=950001,
                user_id=9502,
                role_id=role_clerk.id,
                is_active=True,
                status="Active",
            ))

        # Seed payment account + transaction for compensating reversal test
        if not db.query(models.Account).filter(models.Account.id == 95001).first():
            db.add(models.Account(
                id=95001,
                company_id=950001,
                name="Cash Drawer 95",
                type="Cash",
                opening_balance=1000.0,
                current_balance=1500.0,
                active=1,
            ))
        if not db.query(models.Transaction).filter(models.Transaction.id == 95001).first():
            db.add(models.Transaction(
                id=95001,
                company_id=950001,
                txn_date="2026-12-20",
                txn_type="Credit",
                module="Ledger",
                category="Sales Receipt",
                amount=500.0,
                payment_account="Cash Drawer 95",
                description="Receipt from coir customer",
            ))
        # Seed vendor + audit log entry with before/after diff
        if not db.query(models.Vendor).filter(models.Vendor.id == 95001).first():
            db.add(models.Vendor(
                id=95001,
                company_id=950001,
                name="Kaveri Fibre Suppliers",
                phone="9876543210",
            ))
        db.add(models.AuditLog(
            organisation_id=9501,
            company_id=950001,
            user_id=9501,
            username="audit_super_95",
            action="UPDATE",
            entity_type="vendors",
            entity_id="95001",
            details=json.dumps({
                "before": {"name": "Kaveri Fibre", "phone": "9000000000"},
                "after": {"name": "Kaveri Fibre Suppliers", "phone": "9876543210"},
                "summary": "Updated Vendor Kaveri Fibre Suppliers",
            }),
        ))
        db.commit()
    finally:
        db.close()

    client = TestClient(app_main.app)
    yield client

    if prev_tenant is not None:
        app_main.app.dependency_overrides[get_tenant_db] = prev_tenant
    else:
        app_main.app.dependency_overrides.pop(get_tenant_db, None)


def _auth_headers(username: str, company_id: int = 950001):
    token = auth.create_access_token(data={"sub": username})
    return {
        "Authorization": f"Bearer {token}",
        "X-Company-Id": str(company_id),
    }


def test_audit_logs_paginated_humanized_diff_and_csv(audit_client: TestClient):
    headers = _auth_headers("audit_super_95")
    resp = audit_client.get("/audit-logs/paginated?company_id=950001&limit=20&offset=0", headers=headers)
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert data["total"] >= 1
    assert "filter_options" in data
    item = next((x for x in data["items"] if x["entity_type"] == "vendors" and str(x["entity_id"]) == "95001"), None)
    assert item is not None
    assert item["actor_name"] == "Sreekumar Admin"
    assert item["actor_profile_pic"] == "uploads/avatars/super_95.png"
    assert item["action_label"] == "Updated"
    assert item["module"] == "Billing & Operations"
    assert item["entity_name"] == "Vendor"
    assert len(item["changes"]) == 2
    fields = {c["field_key"]: c for c in item["changes"]}
    assert fields["phone"]["field"] == "Phone"
    assert fields["phone"]["before"] == "9000000000"
    assert fields["phone"]["after"] == "9876543210"

    csv_resp = audit_client.get("/audit-logs/export?company_id=950001", headers=headers)
    assert csv_resp.status_code == 200
    assert "text/csv" in csv_resp.headers.get("content-type", "")
    assert "Sreekumar Admin" in csv_resp.text


def test_recycle_bin_archive_single_and_bulk_restore_and_caps(audit_client: TestClient):
    headers = _auth_headers("audit_super_95")
    # Delete vendor via vendor router so it archives to recycle bin
    del_resp = audit_client.delete("/vendors/95001?company_id=950001", headers=headers)
    assert del_resp.status_code == 200, del_resp.text

    # List recycle bin
    bin_resp = audit_client.get("/audit-logs/recycle-bin?company_id=950001&status=BINNED", headers=headers)
    assert bin_resp.status_code == 200, bin_resp.text
    bin_items = bin_resp.json()["items"]
    v_item = next((x for x in bin_items if x["entity_type"] == "vendors" and str(x["entity_id"]) == "95001"), None)
    assert v_item is not None
    assert v_item["restore_strategy"] == "restore_record"

    # Non-permitted clerk cannot restore
    clerk_headers = _auth_headers("audit_clerk_95")
    forbidden_resp = audit_client.post(f"/audit-logs/recycle-bin/{v_item['id']}/restore?company_id=950001", headers=clerk_headers)
    assert forbidden_resp.status_code == 403

    # Bulk restore cap (>50 rejected)
    cap_resp = audit_client.post(
        "/audit-logs/recycle-bin/bulk-restore?company_id=950001",
        json={"ids": list(range(1, 55))},
        headers=headers,
    )
    assert cap_resp.status_code == 400

    # SuperAdmin single restore succeeds and vendor comes back with original ID
    rest_resp = audit_client.post(f"/audit-logs/recycle-bin/{v_item['id']}/restore?company_id=950001", headers=headers)
    assert rest_resp.status_code == 200, rest_resp.text
    db = _SessionLocal()
    try:
        restored_v = db.query(models.Vendor).filter(models.Vendor.id == 95001).first()
        assert restored_v is not None
        assert restored_v.name == "Kaveri Fibre Suppliers"
    finally:
        db.close()


def test_compensating_reversal_preserves_original_transaction(audit_client: TestClient):
    headers = _auth_headers("audit_super_95")
    # Cap >25 rejected
    cap_resp = audit_client.post(
        "/audit-logs/reverse?company_id=950001",
        json={"items": [{"entity_type": "transactions", "entity_id": i} for i in range(1, 28)]},
        headers=headers,
    )
    assert cap_resp.status_code == 400

    rev_resp = audit_client.post(
        "/audit-logs/reverse?company_id=950001",
        json={"items": [{"entity_type": "transactions", "entity_id": 95001, "reason": "Wrong receipt entry"}]},
        headers=headers,
    )
    assert rev_resp.status_code == 200, rev_resp.text
    data = rev_resp.json()
    assert data["reversed_count"] == 1
    db = _SessionLocal()
    try:
        orig_tx = db.query(models.Transaction).filter(models.Transaction.id == 95001).first()
        assert orig_tx is not None
        rev_ref = data["results"][0]["reversal_ref"]
        assert rev_ref.startswith("TXN-")
        contra_id = int(rev_ref.split("-", 1)[1])
        contra_tx = db.query(models.Transaction).filter(models.Transaction.id == contra_id).first()
        assert contra_tx is not None
        assert contra_tx.txn_type == "Debit"
        assert float(contra_tx.amount) == 500.0
    finally:
        db.close()


def test_target_user_avatar_and_effective_capabilities_report(audit_client: TestClient):
    headers = _auth_headers("audit_super_95")
    # Tiny valid 1x1 PNG header bytes
    png_bytes = (
        b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
        b"\x08\x06\x00\x00\x00\x1f\x15c4\x00\x00\x00\nIDATx\x9cc\x00\x01\x00"
        b"\x00\x05\x00\x01\r\n-\xb4\x00\x00\x00\x00IEND\xaeB`\x82"
    )
    up = audit_client.post(
        "/auth/users/9502/picture",
        files={"file": ("avatar.png", io.BytesIO(png_bytes), "image/png")},
        headers=headers,
    )
    assert up.status_code == 200, up.text
    assert up.json().get("profile_pic")

    eff = audit_client.get("/users/9502/effective-permissions?company_id=950001", headers=headers)
    assert eff.status_code == 200, eff.text
    body = eff.json()
    assert body["role_name"] == "Accounts Clerk"
    assert body["assigned_role_name"] == "Accounts Clerk"
    assert len(body["assigned_roles"]) >= 1
    assert any(c["code"] == "system.audit.view" and c["name"] for c in body["capabilities"])

    dl_del = audit_client.delete("/auth/users/9502/picture", headers=headers)
    assert dl_del.status_code == 200, dl_del.text


def test_daily_ledger_and_sales_invoices_perf_endpoints(audit_client: TestClient):
    headers = _auth_headers("audit_super_95")
    sales_resp = audit_client.get("/sales/invoices?company_id=950001&skip=0&limit=50", headers=headers)
    assert sales_resp.status_code == 200, sales_resp.text
    assert isinstance(sales_resp.json(), list)

    dl_resp = audit_client.get("/financial-periods/daily-ledger?company_id=950001", headers=headers)
    assert dl_resp.status_code == 200, dl_resp.text
    dl = dl_resp.json()
    assert "transactions" in dl
