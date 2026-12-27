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


def test_extended_compensating_reversals_advance_payroll_invoice_and_double_guard(audit_client: TestClient):
    headers = _auth_headers("audit_super_95")
    db = _SessionLocal()
    try:
        emp = models.Employee(
            id=95011,
            company_id=950001,
            name="Muthu Operator",
            wage_type="Monthly",
            wage_rate=12000.0,
            is_active=True,
        )
        db.add(emp)
        db.flush()

        # 1. Employee Advance + original Debit transaction + audit log
        adv = models.WageRecord(
            id=95011,
            company_id=950001,
            employee_id=95011,
            description="Advance",
            amount=1000.0,
            is_paid=False,
            payroll_id=0,
            remarks="Festival advance",
        )
        db.add(adv)
        db.flush()
        adv_tx = models.Transaction(
            id=95011,
            company_id=950001,
            txn_date="2026-12-20",
            txn_type="Debit",
            module="HR",
            category="Advance",
            amount=1000.0,
            payment_account="Cash Drawer 95",
            related_record_id=95011,
            source_module="HR_PAYROLL",
            source_section="EMPLOYEE_ACCOUNT_LEDGER",
            source_record_id=95011,
            source_transaction_type="EMPLOYEE_ADVANCE",
            description="Employee Advance - Muthu Operator",
        )
        db.add(adv_tx)
        db.add(models.AuditLog(
            organisation_id=9501,
            company_id=950001,
            user_id=9501,
            username="audit_super_95",
            action="EMPLOYEE_ADVANCE_CREATED",
            entity_type="wage_records",
            entity_id="95011",
            details=json.dumps({"after": {"amount": 1000.0, "employee_id": 95011}}),
        ))

        # 2. Payroll Payment + original Debit transaction + audit log
        pay_row = models.Payroll(
            id=95012,
            company_id=950001,
            employee_id=95011,
            from_date="2026-12-01",
            to_date="2026-12-15",
            create_date="2026-12-16",
            wage_type="Monthly",
            gross_salary=5000.0,
            net_salary=5000.0,
            paid_amount=5000.0,
            balance=0.0,
            status="Paid",
            payment_account="Cash Drawer 95",
            payment_date="2026-12-16",
        )
        db.add(pay_row)
        db.flush()
        db.add(models.Transaction(
            id=95012,
            company_id=950001,
            txn_date="2026-12-16",
            txn_type="Debit",
            module="HR",
            category="Salary",
            amount=5000.0,
            payment_account="Cash Drawer 95",
            related_record_id=95012,
            source_module="HR_PAYROLL",
            source_section="PAYROLL",
            source_record_id=95012,
            source_transaction_type="PAYROLL_PAYMENT",
            description="Salary Payment - Muthu Operator",
        ))
        db.add(models.AuditLog(
            organisation_id=9501,
            company_id=950001,
            user_id=9501,
            username="audit_super_95",
            action="PAYROLL_PAYMENT_RECORDED",
            entity_type="payrolls",
            entity_id="95012",
            details=json.dumps({"after": {"paid_amount": 5000.0, "status": "Paid"}}),
        ))

        # 3. GST Invoice + InvoicePayment + AuditLog(PAYMENT)
        ginv = models.GstInvoice(
            id=95013,
            company_id=950001,
            invoice_no="INV-95013",
            date="2026-12-18",
            customer_id=1,
            customer_snapshot="Test Client 95",
            subtotal=2000.0,
            grand_total=2000.0,
            paid_amount=2000.0,
            discount=0.0,
            balance_amount=0.0,
            status="Paid",
            payment_account="Cash Drawer 95",
        )
        db.add(ginv)
        db.flush()
        ip = models.InvoicePayment(
            id=95013,
            company_id=950001,
            invoice_type="gst_invoice",
            invoice_id=95013,
            party_type="client",
            party_id=1,
            party_name="Test Client 95",
            invoice_no="INV-95013",
            payment_date="2026-12-19",
            amount=2000.0,
            discount_amount=0.0,
            payment_account="Cash Drawer 95",
        )
        db.add(ip)
        db.flush()
        inv_audit = models.AuditLog(
            organisation_id=9501,
            company_id=950001,
            user_id=9501,
            username="audit_super_95",
            action="PAYMENT",
            entity_type="gst_invoices",
            entity_id="95013",
            details=json.dumps({"after": {"paid_amount": 2000.0, "status": "Paid", "payment_id": 95013}}),
        )
        db.add(inv_audit)
        db.commit()
        inv_audit_id = inv_audit.id
    finally:
        db.close()

    # Check paginated audit logs show is_reversible=True and helpful reversibility_reason
    pg = audit_client.get("/audit-logs/paginated?company_id=950001&limit=50&offset=0", headers=headers)
    assert pg.status_code == 200
    items = pg.json()["items"]
    adv_item = next(x for x in items if x["entity_type"] == "wage_records" and x["entity_id"] == "95011")
    pay_item = next(x for x in items if x["entity_type"] == "payrolls" and x["entity_id"] == "95012")
    inv_item = next(x for x in items if x["entity_type"] == "gst_invoices" and x["entity_id"] == "95013")
    assert adv_item["is_reversible"] is True
    assert pay_item["is_reversible"] is True
    assert inv_item["is_reversible"] is True
    assert adv_item["reversibility_reason"]

    # Reverse all three
    r1 = audit_client.post(
        "/audit-logs/reverse?company_id=950001",
        json={"items": [
            {"entity_type": "wage_records", "entity_id": 95011, "reason": "Wrong advance entry"},
            {"entity_type": "payrolls", "entity_id": 95012, "reason": "Wrong bank account"},
            {"entity_type": "gst_invoices", "entity_id": 95013, "audit_log_id": inv_audit_id, "reason": "Cheque bounced"},
        ]},
        headers=headers,
    )
    assert r1.status_code == 200, r1.text
    assert r1.json()["reversed_count"] == 3

    # Verify DB effects + double-reversal block
    db = _SessionLocal()
    try:
        p_after = db.query(models.Payroll).filter(models.Payroll.id == 95012).first()
        assert p_after.status == "Unpaid"
        assert float(p_after.paid_amount) == 0.0
        assert float(p_after.balance) == 5000.0
        inv_after = db.query(models.GstInvoice).filter(models.GstInvoice.id == 95013).first()
        assert inv_after.status == "Unpaid"
        assert float(inv_after.balance_amount) == 2000.0
        ded_wr = db.query(models.WageRecord).filter(
            models.WageRecord.employee_id == 95011,
            models.WageRecord.description == "Advance Deduction",
        ).first()
        assert ded_wr is not None and float(ded_wr.amount) == 1000.0
    finally:
        db.close()

    # Re-fetch audit logs: previously reversible items are now non-reversible with explanation
    pg2 = audit_client.get("/audit-logs/paginated?company_id=950001&limit=50&offset=0", headers=headers)
    items2 = pg2.json()["items"]
    adv_item2 = next(x for x in items2 if x["entity_type"] == "wage_records" and x["entity_id"] == "95011" and x["action"] == "EMPLOYEE_ADVANCE_CREATED")
    assert adv_item2["is_reversible"] is False
    assert "already" in adv_item2["reversibility_reason"].lower()

    dup = audit_client.post(
        "/audit-logs/reverse?company_id=950001",
        json={"items": [{"entity_type": "wage_records", "entity_id": 95011, "reason": "Dup"}]},
        headers=headers,
    )
    assert dup.status_code == 400


def test_recycle_bin_historical_sync_partial_snapshot_and_other_party_delete(audit_client: TestClient):
    headers = _auth_headers("audit_super_95")
    from models_assets import AssetType, UniversalAsset

    db = _SessionLocal()
    try:
        atype = db.query(AssetType).filter(AssetType.company_id == 950001).first()
        if not atype:
            atype = AssetType(company_id=950001, name="Machinery95", code="MCH95")
            db.add(atype)
            db.flush()
        if not db.query(UniversalAsset).filter(UniversalAsset.id == 95020).first():
            db.add(UniversalAsset(
                id=95020,
                company_id=950001,
                organization_id=9501,
                asset_type_id=atype.id,
                asset_code="AST-95020",
                name="Decommissioned Motor 95",
                status="Decommissioned",
                is_active=False,
            ))
        # Partial pre-Recycle-Bin deletion audit log wrapped in live GovernanceAuditHook state_diff envelope
        db.add(models.AuditLog(
            organisation_id=9501,
            company_id=950001,
            user_id=9501,
            username="audit_super_95",
            action="PAYROLL_DELETED",
            entity_type="payrolls",
            entity_id="95999",
            details=json.dumps({
                "action": "PAYROLL_DELETED",
                "actor": {"id": 9501, "username": "audit_super_95"},
                "entity": {"id": "95999", "type": "payrolls"},
                "state_diff": {
                    "after": None,
                    "before": {"employee_id": 95011, "from_date": "2026-11-01", "to_date": "2026-11-15", "net_salary": 4500.0},
                },
            }),
        ))
        db.commit()
    finally:
        db.close()

    sync_resp = audit_client.post("/audit-logs/recycle-bin/sync-historical?company_id=950001", headers=headers)
    assert sync_resp.status_code == 200, sync_resp.text
    stats = sync_resp.json()
    assert stats["soft_deleted_assets_indexed"] >= 1
    assert stats["historical_snapshot_only_indexed"] >= 1

    # Also test live Other Party deletion archives cleanly & restores
    op_create = audit_client.post("/parties/other?company_id=950001", json={"name": "Recycle Bin Party 95", "phone": "9998887776"}, headers=headers)
    assert op_create.status_code == 200, op_create.text
    op_id = op_create.json()["id"]
    op_del = audit_client.delete(f"/parties/other/{op_id}?company_id=950001", headers=headers)
    assert op_del.status_code == 200, op_del.text

    rb = audit_client.get("/audit-logs/recycle-bin?company_id=950001&status=BINNED&limit=100", headers=headers)
    assert rb.status_code == 200, rb.text
    r_items = rb.json()["items"]

    asset_item = next((x for x in r_items if x["entity_type"] == "universal_assets" and str(x["entity_id"]) == "95020"), None)
    assert asset_item is not None
    assert asset_item["can_restore"] is True
    assert asset_item["restore_strategy"] == "reactivate"

    partial_item = next((x for x in r_items if x["entity_type"] == "payrolls" and str(x["entity_id"]) == "95999"), None)
    assert partial_item is not None
    assert partial_item["entity_label"] == "Payroll #95999"
    assert "state_diff" not in (partial_item.get("snapshot_preview") or {})
    assert partial_item["can_restore"] is False
    assert partial_item["restore_strategy"] == "unsupported_partial_snapshot"
    assert partial_item["non_restorable_reason"]

    # Partial snapshot restore must return clear 400 error
    bad_rest = audit_client.post(f"/audit-logs/recycle-bin/{partial_item['id']}/restore?company_id=950001", headers=headers)
    assert bad_rest.status_code == 400

    # Other party restore succeeds
    op_bin = next(x for x in r_items if x["entity_type"] == "other_parties" and str(x["entity_id"]) == str(op_id))
    assert op_bin["can_restore"] is True
    good_rest = audit_client.post(f"/audit-logs/recycle-bin/{op_bin['id']}/restore?company_id=950001", headers=headers)
    assert good_rest.status_code == 200, good_rest.text
    rb_op = audit_client.get("/parties/other?company_id=950001", headers=headers)
    assert any(p["name"] == "Recycle Bin Party 95" for p in rb_op.json())

    # Verify reversible_only=true returns only reversible items & restorable_only filters cleanly
    rev_only = audit_client.get("/audit-logs/paginated?company_id=950001&reversible_only=true&limit=50", headers=headers)
    assert rev_only.status_code == 200
    assert all(x["is_reversible"] is True for x in rev_only.json()["items"])

    rb_rest_only = audit_client.get("/audit-logs/recycle-bin?company_id=950001&status=BINNED&restorable_only=true", headers=headers)
    assert rb_rest_only.status_code == 200
    assert rb_rest_only.json()["restorable_count"] >= 1
    assert rb_rest_only.json()["snapshot_only_count"] >= 1
    assert all(x["can_restore"] is True for x in rb_rest_only.json()["items"])

    # Verify historical stringified Transaction snapshot (missing company_id in parent) restores cleanly
    db = _SessionLocal()
    try:
        str_tx_bin = models.RecycleBinItem(
            organisation_id=9501,
            company_id=950001,
            module="Financial Ledger",
            entity_type="transactions",
            entity_id="95888",
            entity_label="Historical Receipt 95888",
            action="LEDGER_TRANSACTION_DELETED",
            record_kind="hard_deleted_archived",
            restore_strategy="restore_record",
            status="BINNED",
            summary="Historical deleted receipt",
            snapshot_json=json.dumps({
                "parent": {
                    "id": 95888,
                    "amount": "250.50",
                    "category": "Sales Receipt",
                    "module": "Daily Ledger",
                    "payment_account": "Cash Drawer 95",
                    "txn_date": "2026-12-20",
                    "txn_type": "Credit",
                },
                "children": {},
            }),
        )
        db.add(str_tx_bin)
        db.commit()
        str_bin_id = str_tx_bin.id
    finally:
        db.close()

    str_rest = audit_client.post(f"/audit-logs/recycle-bin/{str_bin_id}/restore?company_id=950001", headers=headers)
    assert str_rest.status_code == 200, str_rest.text
    db = _SessionLocal()
    try:
        restored_tx = db.query(models.Transaction).filter(models.Transaction.reference == "RESTORE-95888").first()
        assert restored_tx is not None
        assert restored_tx.company_id == 950001
        assert abs(float(restored_tx.amount) - 250.50) < 1e-6
    finally:
        db.close()
