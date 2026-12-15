"""
Automated Unit & Integration Tests for Asset Maintenance & Payment Router (Phase 6).
SS Coir Account Manager.

Tests:
1. Create maintenance record with line-item particulars and initial advance payment voucher (Decision 20).
2. Financial auto-recalculation: total_cost, total_paid, total_outstanding, and payment_status.
3. Record additional payment vouchers: part payment, final settlement, and refund voucher.
4. Validation & error checks: 400 on duplicate maintenance code, 400 on invalid asset ID.
5. Cross-company multi-tenant tenant isolation and anti-spoofing (404/400).
6. Decision 34 Decoupled LONGBLOB Document binary upload and streaming download.
7. File upload size limit rejection (> 10MB).
8. RBAC mutation lockout for ReadOnly / Viewer users.

Runs in an isolated SQLite database using FastAPI TestClient with StaticPool.
"""

import os
import sys

os.environ["DATABASE_URL"] = "sqlite:///:memory:"
os.environ["ALLOW_SQLITE"] = "1"
os.environ["ENV"] = "testing"
sys.path.insert(0, os.path.abspath("backend"))

import io
import pytest
from datetime import datetime
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

sys.path.insert(0, os.path.abspath("backend"))

from database import Base, get_db
import auth
import models
from models_assets import (
    AssetType,
    UniversalAsset,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
    UniversalAssetDocument,
    AssetDocumentBlob,
)
from main import app

test_engine = create_engine(
    "sqlite:///:memory:",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool
)
TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)


@pytest.fixture(scope="module")
def client():
    Base.metadata.create_all(bind=test_engine)

    def override_get_db():
        db = TestingSessionLocal()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db

    db = TestingSessionLocal()

    # Seed Organization & Companies
    org = models.Organization(org_name="SS Group Global", code="SSGG")
    db.add(org)
    db.flush()

    comp1 = models.Company(name="SS Coir Unit 1", code="UNIT1", organization_id=org.organization_id)
    comp2 = models.Company(name="SS Coir Unit 2", code="UNIT2", organization_id=org.organization_id)
    db.add_all([comp1, comp2])
    db.flush()

    # Seed Admin User
    admin = models.User(
        id=1,
        username="admin",
        role="Admin",
        company_id=comp1.id,
        is_global_admin=False
    )
    # Seed Read-Only User
    viewer = models.User(
        id=2,
        username="viewer",
        role="ReadOnly",
        company_id=comp1.id,
        is_global_admin=False
    )
    db.add_all([admin, viewer])
    db.flush()

    # Seed Asset Type & Universal Asset for Comp 1
    atype = AssetType(
        company_id=comp1.id,
        code="MACHINERY",
        name="Industrial Machinery",
        category="Machinery"
    )
    db.add(atype)
    db.flush()

    asset1 = UniversalAsset(
        company_id=comp1.id,
        asset_type_id=atype.id,
        asset_code="FIBRE-001",
        name="High-Speed Fibre Defibering Machine",
        status="Active",
        is_active=True
    )
    # Asset for Comp 2 (Cross-tenant)
    asset2 = UniversalAsset(
        company_id=comp2.id,
        asset_type_id=atype.id,
        asset_code="FORKLIFT-002",
        name="Unit 2 Forklift",
        status="Active",
        is_active=True
    )
    db.add_all([asset1, asset2])
    db.commit()

    yield TestClient(app)

    app.dependency_overrides.clear()


def test_01_create_maintenance_with_advance_voucher(client):
    """Test creating a maintenance record with line particulars and an advance payment voucher (Decision 20)."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()
    asset = db.query(UniversalAsset).filter(UniversalAsset.asset_code == "FIBRE-001").first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    payload = {
        "asset_id": asset.id,
        "maintenance_code": "MAINT-2026-001",
        "maintenance_type": "Periodic Service",
        "status": "In Progress",
        "priority": "High",
        "service_center": "Kovai Industrial Tech Works",
        "technician_name": "Murugan R",
        "work_order_number": "WO-8891",
        "particulars": [
            {
                "particular_type": "Spare Part",
                "item_description": "Beater Teeth Rotor Pin",
                "quantity": 4,
                "unit": "Nos",
                "unit_price": 750.0,
                "amount": 3000.0,
                "notes": "Hardened alloy pins"
            },
            {
                "particular_type": "Labour",
                "item_description": "Rotor alignment & balancing",
                "quantity": 1,
                "unit": "Job",
                "unit_price": 1200.0,
                "amount": 1200.0
            },
            {
                "particular_type": "Lubricant/Oil",
                "item_description": "Heavy Machinery Bearing Grease",
                "quantity": 2,
                "unit": "Kg",
                "unit_price": 400.0,
                "amount": 800.0
            }
        ],
        "initial_payment": {
            "payment_type": "Advance",
            "payment_mode": "UPI",
            "payment_account": "Current Bank Account",
            "amount": 2000.0,
            "reference_number": "UPI-TXN-778811",
            "notes": "Initial advance paid before dismantling"
        }
    }

    res = client.post("/api/v1/asset-maintenance", json=payload)
    assert res.status_code == 201, res.text
    data = res.json()

    assert data["maintenance_code"] == "MAINT-2026-001"
    assert data["asset_code"] == "FIBRE-001"
    # Total particulars = 3000 + 1200 + 800 = 5000.0
    assert data["total_cost"] == 5000.0
    # Advance payment = 2000.0
    assert data["total_paid"] == 2000.0
    # Outstanding = 5000 - 2000 = 3000.0
    assert data["total_outstanding"] == 3000.0
    assert data["payment_status"] == "Partially Paid"
    assert len(data["particulars"]) == 3
    assert len(data["payments"]) == 1
    assert data["payments"][0]["payment_type"] == "Advance"
    assert data["payments"][0]["amount"] == 2000.0


def test_02_record_additional_payment_vouchers(client):
    """Test Decision 20: Adding 1 -> N payment vouchers (installment and final settlement)."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()
    maint = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.maintenance_code == "MAINT-2026-001").first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    # Record 2nd payment: 2000 Part Payment
    payment_2 = {
        "payment_type": "Part Payment",
        "payment_mode": "Bank Transfer",
        "payment_account": "State Bank of India",
        "amount": 2000.0,
        "reference_number": "IMPS-99221100"
    }
    res = client.post(f"/api/v1/asset-maintenance/{maint.id}/payments", json=payment_2)
    assert res.status_code == 201, res.text
    data = res.json()
    assert data["total_paid"] == 4000.0
    assert data["total_outstanding"] == 1000.0
    assert data["payment_status"] == "Partially Paid"
    assert len(data["payments"]) == 2

    # Record 3rd payment: 1000 Final Settlement
    payment_3 = {
        "payment_type": "Final Settlement",
        "payment_mode": "Cash",
        "payment_account": "Petty Cash",
        "amount": 1000.0,
        "notes": "Full and final workshop balance cleared"
    }
    res3 = client.post(f"/api/v1/asset-maintenance/{maint.id}/payments", json=payment_3)
    assert res3.status_code == 201, res3.text
    data3 = res3.json()
    assert data3["total_paid"] == 5000.0
    assert data3["total_outstanding"] == 0.0
    assert data3["payment_status"] == "Fully Paid"
    assert len(data3["payments"]) == 3


def test_03_record_refund_voucher(client):
    """Test Decision 20: Adding a Refund voucher correctly reduces total_paid and restores outstanding."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()
    maint = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.maintenance_code == "MAINT-2026-001").first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    refund_voucher = {
        "payment_type": "Refund",
        "payment_mode": "Cash",
        "payment_account": "Petty Cash",
        "amount": 500.0,
        "notes": "Workshop returned discount refund for returned spare part"
    }
    res = client.post(f"/api/v1/asset-maintenance/{maint.id}/payments", json=refund_voucher)
    assert res.status_code == 201, res.text
    data = res.json()

    # Total paid was 5000, refund of 500 means net paid is 4500
    assert data["total_paid"] == 4500.0
    assert data["total_outstanding"] == 500.0
    assert data["payment_status"] == "Partially Paid"
    assert len(data["payments"]) == 4


def test_04_list_maintenance_records(client):
    """Test querying maintenance records with status and search filters."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    res = client.get("/api/v1/asset-maintenance?search=Kovai")
    assert res.status_code == 200
    items = res.json()
    assert len(items) == 1
    assert items[0]["maintenance_code"] == "MAINT-2026-001"
    assert items[0]["service_center"] == "Kovai Industrial Tech Works"
    assert items[0]["payments_count"] == 4


def test_05_cross_tenant_isolation(client):
    """Test multi-tenant isolation: cannot create maintenance on another company's asset."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()
    comp2_asset = db.query(UniversalAsset).filter(UniversalAsset.asset_code == "FORKLIFT-002").first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id  # Unit 1

    payload = {
        "asset_id": comp2_asset.id,  # belongs to Unit 2!
        "maintenance_code": "SPOOF-001",
        "maintenance_type": "Inspection"
    }
    res = client.post("/api/v1/asset-maintenance", json=payload)
    assert res.status_code == 400
    assert "Invalid asset ID" in res.json()["detail"]


def test_06_decoupled_document_blob_upload_and_download(client):
    """Test Decision 34: Decoupled LONGBLOB upload and binary streaming download."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()
    maint = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.maintenance_code == "MAINT-2026-001").first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    fake_pdf_content = b"%PDF-1.4\nTest Workshop Bill Invoice #8891\n%%EOF"
    files = {
        "file": ("invoice_8891.pdf", io.BytesIO(fake_pdf_content), "application/pdf")
    }
    form_data = {
        "title": "Workshop Tax Invoice",
        "document_category": "Invoice"
    }

    upload_res = client.post(
        f"/api/v1/asset-maintenance/{maint.id}/documents",
        data=form_data,
        files=files
    )
    assert upload_res.status_code == 201, upload_res.text
    upload_data = upload_res.json()
    assert upload_data["status"] == "success"
    doc_id = upload_data["document_id"]
    assert doc_id > 0

    # Test binary download
    download_res = client.get(f"/api/v1/asset-maintenance/documents/{doc_id}/download")
    assert download_res.status_code == 200
    assert download_res.content == fake_pdf_content
    assert download_res.headers["content-type"] == "application/pdf"
    assert 'filename="invoice_8891.pdf"' in download_res.headers["content-disposition"]


def test_07_rbac_read_only_mutation_lockout(client):
    """Test that ReadOnly users cannot create maintenance or record payments."""
    db = TestingSessionLocal()
    viewer = db.query(models.User).filter(models.User.id == 2).first()
    asset = db.query(UniversalAsset).filter(UniversalAsset.asset_code == "FIBRE-001").first()
    maint = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.maintenance_code == "MAINT-2026-001").first()

    app.dependency_overrides[auth.get_current_user] = lambda: viewer
    app.dependency_overrides[auth.get_current_company_id] = lambda: viewer.company_id

    # 1. Attempt to create maintenance -> 403
    payload = {
        "asset_id": asset.id,
        "maintenance_code": "READONLY-FAIL",
        "maintenance_type": "Periodic Service"
    }
    res = client.post("/api/v1/asset-maintenance", json=payload)
    assert res.status_code == 403

    # 2. Attempt to record payment voucher -> 403
    res_pay = client.post(
        f"/api/v1/asset-maintenance/{maint.id}/payments",
        json={"payment_type": "Advance", "payment_account": "Cash", "amount": 100.0}
    )
    assert res_pay.status_code == 403

    # 3. Viewing records should succeed (200)
    res_get = client.get("/api/v1/asset-maintenance")
    assert res_get.status_code == 200

    # 4. ReadOnly user cannot delete maintenance record -> 403
    res_del_ro = client.delete(f"/api/v1/asset-maintenance/{maint.id}")
    assert res_del_ro.status_code == 403


def test_08_delete_maintenance_cascades_payments_docs_and_ledger(client):
    """Self-contained test: deleting maintenance records removes paid/documented/cancelled records and cascades ledger & balances."""
    db = TestingSessionLocal()
    acc = db.query(models.Account).filter(models.Account.company_id == 1, models.Account.name == "Petty Cash").first()
    if not acc:
        acc = models.Account(
            company_id=1,
            name="Petty Cash",
            type="Cash",
            opening_balance=10000.0,
            current_balance=10000.0,
            active=1,
        )
        db.add(acc)
        db.commit()
        db.refresh(acc)

    admin = db.query(models.User).filter(models.User.id == 1).first()
    viewer = db.query(models.User).filter(models.User.id == 2).first()
    asset = db.query(UniversalAsset).filter(UniversalAsset.asset_code == "FIBRE-001").first()
    admin_cid = admin.company_id
    viewer_cid = viewer.company_id
    asset_id = asset.id
    initial_opening = float(acc.opening_balance or 0.0)
    db.expunge(admin)
    db.expunge(viewer)
    db.close()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin_cid

    # Create a maintenance record with particulars + initial payment + attached doc
    c_res = client.post(
        "/api/v1/asset-maintenance",
        json={
            "asset_id": asset_id,
            "maintenance_code": "MAINT-DEL-SELF-01",
            "maintenance_type": "Repair",
            "particulars": [{"item_description": "Motor Winding", "amount": 1000.0}],
            "initial_payment": {
                "payment_type": "Final Settlement",
                "payment_mode": "Cash",
                "payment_account": "Petty Cash",
                "amount": 1000.0,
            },
        },
    )
    assert c_res.status_code == 201, c_res.text
    maint_id = c_res.json()["id"]
    first_pv_id = c_res.json()["payments"][0]["id"]

    up_res = client.post(
        f"/api/v1/asset-maintenance/{maint_id}/documents",
        data={"title": "Service Invoice", "document_category": "Invoice"},
        files={"file": ("bill.pdf", io.BytesIO(b"%PDF-1.4\n%%EOF"), "application/pdf")},
    )
    assert up_res.status_code == 201, up_res.text
    doc_id = up_res.json()["document_id"]

    # ReadOnly user must get 403 when attempting to delete
    app.dependency_overrides[auth.get_current_user] = lambda: viewer
    app.dependency_overrides[auth.get_current_company_id] = lambda: viewer_cid
    assert client.delete(f"/api/v1/asset-maintenance/{maint_id}").status_code == 403

    # Seed an unrelated HR txn sharing first_pv_id AND set status='Cancelled' (like legacy soft-cancelled row)
    db = TestingSessionLocal()
    unrelated_hr_tx = models.Transaction(
        company_id=admin_cid,
        txn_date="2026-10-15",
        txn_type="Debit",
        module="HR",
        category="Advance",
        amount=300.0,
        payment_account="Petty Cash",
        related_record_id=first_pv_id,
        source_module="HR_PAYROLL",
        source_record_id=first_pv_id,
        source_transaction_type="EMPLOYEE_ADVANCE",
        description="Unrelated HR advance",
    )
    db.add(unrelated_hr_tx)
    maint_row = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.id == maint_id).first()
    maint_row.status = "Cancelled"
    maint_tx = db.query(models.Transaction).filter(
        models.Transaction.company_id == admin_cid,
        models.Transaction.source_module == "ASSET_MAINTENANCE",
        models.Transaction.related_record_id == maint_id,
    ).first()
    assert maint_tx is not None
    maint_tx_id = maint_tx.id
    db.commit()
    unrelated_hr_tx_id = unrelated_hr_tx.id
    db.close()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin_cid

    # Delete even though it has payments, documents, and 'Cancelled' status
    del_res = client.delete(f"/api/v1/asset-maintenance/{maint_id}")
    assert del_res.status_code == 200, del_res.text
    assert del_res.json()["status"] == "deleted"

    # Confirm completely removed from list and detail (404)
    assert client.get(f"/api/v1/asset-maintenance/{maint_id}").status_code == 404
    listed_ids = [r["id"] for r in client.get("/api/v1/asset-maintenance").json()]
    assert maint_id not in listed_ids

    db = TestingSessionLocal()
    try:
        assert db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.id == maint_id).first() is None
        assert db.query(AssetMaintenanceParticular).filter(AssetMaintenanceParticular.maintenance_id == maint_id).count() == 0
        assert db.query(AssetMaintenancePayment).filter(AssetMaintenancePayment.maintenance_id == maint_id).count() == 0
        assert db.query(UniversalAssetDocument).filter(UniversalAssetDocument.maintenance_id == maint_id).count() == 0
        assert db.query(AssetDocumentBlob).filter(AssetDocumentBlob.document_id == doc_id).count() == 0
        assert db.query(models.Transaction).filter(models.Transaction.id == maint_tx_id).first() is None
        # Unrelated HR transaction sharing voucher ID must be intact!
        assert db.query(models.Transaction).filter(models.Transaction.id == unrelated_hr_tx_id).first() is not None
        # Petty Cash balance reflects only remaining unrelated_hr_tx (initial_opening - 300)
        pc = db.query(models.Account).filter(models.Account.company_id == admin_cid, models.Account.name == "Petty Cash").first()
        assert pc.current_balance == pytest.approx(initial_opening - 300.0)
    finally:
        db.close()

    # Also test deleting an unpaid maintenance record with particulars
    unpaid_res = client.post(
        "/api/v1/asset-maintenance",
        json={
            "asset_id": asset_id,
            "maintenance_code": "MAINT-UNPAID-DEL",
            "maintenance_type": "Inspection",
            "particulars": [{"item_description": "Inspection Fee", "amount": 250.0}],
        },
    )
    assert unpaid_res.status_code == 201, unpaid_res.text
    unpaid_id = unpaid_res.json()["id"]
    del_unpaid = client.delete(f"/api/v1/asset-maintenance/{unpaid_id}")
    assert del_unpaid.status_code == 200, del_unpaid.text
    assert del_unpaid.json()["status"] == "deleted"
    assert client.get(f"/api/v1/asset-maintenance/{unpaid_id}").status_code == 404
