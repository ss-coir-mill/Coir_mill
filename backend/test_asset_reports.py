"""
Automated Unit & Integration Tests for Asset Reports Router (Phase 8).
SS Coir Account Manager.

Tests:
1. Asset register report: total assets, active count, total valuation, and lifetime maintenance.
2. Category summary distribution.
3. Total Cost of Ownership (TCO) report: ranked by spend with parts, labour, and initial cost breakdown.
4. Maintenance and service due reminders: overdue service detection.
5. CSV Export streaming.
6. Multi-tenant company isolation.
"""

import os
import sys

os.environ["DATABASE_URL"] = "sqlite:///:memory:"
sys.path.insert(0, os.path.abspath("backend"))

import pytest
from datetime import datetime, timedelta
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from database import Base, get_db
import auth
import models
from models_assets import (
    AssetType,
    AssetSection,
    AssetFieldDefinition,
    AssetFieldValue,
    AssetDocumentRequirement,
    UniversalAsset,
    UniversalAssetDocument,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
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

    org = models.Organization(org_name="SS Group Global", code="SSGG")
    db.add(org)
    db.flush()

    comp1 = models.Company(name="SS Coir Unit 1", code="UNIT1", organization_id=org.organization_id)
    comp2 = models.Company(name="SS Coir Unit 2", code="UNIT2", organization_id=org.organization_id)
    db.add_all([comp1, comp2])
    db.flush()

    admin = models.User(
        id=1,
        username="admin",
        role="Admin",
        company_id=comp1.id,
        is_global_admin=False
    )
    db.add(admin)
    db.flush()

    # Seed Asset Types
    t_vehicle = AssetType(company_id=comp1.id, code="VEHICLE", name="Logistics Vehicle", category="Vehicle")
    t_machinery = AssetType(company_id=comp1.id, code="MACHINERY", name="Industrial Machinery", category="Machinery")
    db.add_all([t_vehicle, t_machinery])
    db.flush()

    # Seed Assets
    asset1 = UniversalAsset(
        company_id=comp1.id,
        asset_type_id=t_vehicle.id,
        asset_code="VEH-01",
        name="Tata Ace Gold Mini Truck",
        status="Active",
        purchase_cost=450000.0,
        purchase_date=datetime(2024, 1, 15),
        is_active=True
    )
    asset2 = UniversalAsset(
        company_id=comp1.id,
        asset_type_id=t_machinery.id,
        asset_code="MAC-01",
        name="High Speed Fibre Extractor",
        status="Under Maintenance",
        purchase_cost=800000.0,
        purchase_date=datetime(2023, 6, 10),
        is_active=True
    )
    db.add_all([asset1, asset2])
    db.flush()

    # Seed Maintenance Record with Particulars on Asset 2
    maint1 = AssetMaintenanceRecord(
        company_id=comp1.id,
        asset_id=asset2.id,
        maintenance_code="MNT-REP-001",
        maintenance_type="Breakdown",
        maintenance_date=datetime(2024, 2, 1),
        status="Completed",
        total_cost=25000.0,
        total_paid=25000.0,
        total_outstanding=0.0,
        payment_status="Fully Paid",
        next_service_date=datetime.utcnow() - timedelta(days=2)  # Overdue!
    )
    db.add(maint1)
    db.flush()

    p1 = AssetMaintenanceParticular(
        maintenance_id=maint1.id,
        particular_type="Spare Part",
        item_description="Main Roller Bearing Set",
        quantity=2,
        unit="Nos",
        unit_price=8000.0,
        amount=16000.0
    )
    p2 = AssetMaintenanceParticular(
        maintenance_id=maint1.id,
        particular_type="Labour",
        item_description="Dismantling & Precision Press Fitting",
        quantity=1,
        unit="Job",
        unit_price=6000.0,
        amount=6000.0
    )
    p3 = AssetMaintenanceParticular(
        maintenance_id=maint1.id,
        particular_type="Lubricant/Oil",
        item_description="Synthetic High-Temp Grease",
        quantity=3,
        unit="Kg",
        unit_price=1000.0,
        amount=3000.0
    )
    db.add_all([p1, p2, p3])
    db.commit()

    yield TestClient(app)

    app.dependency_overrides.clear()


def test_01_asset_register_report(client):
    """Test generating asset register report with valuation and maintenance totals."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    res = client.get("/api/v1/asset-reports/register")
    assert res.status_code == 200, res.text
    data = res.json()

    assert data["total_assets"] == 2
    assert data["active_assets"] == 1
    assert data["under_maintenance_assets"] == 1
    # Total valuation = 450,000 + 800,000 = 1,250,000.0
    assert data["total_valuation"] == 1250000.0
    # Lifetime maintenance = 25,000.0
    assert data["total_lifetime_maintenance"] == 25000.0
    assert data["category_summary"]["Vehicle"] == 1
    assert data["category_summary"]["Machinery"] == 1
    assert len(data["items"]) == 2


def test_02_asset_tco_report(client):
    """Test Total Cost of Ownership calculation and cost categorization."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    res = client.get("/api/v1/asset-reports/tco")
    assert res.status_code == 200, res.text
    items = res.json()

    assert len(items) == 2
    # Highest TCO should be Asset 2: 800,000 + 25,000 = 825,000.0
    top = items[0]
    assert top["asset_code"] == "MAC-01"
    assert top["purchase_cost"] == 800000.0
    assert top["total_maintenance_cost"] == 25000.0
    assert top["parts_cost"] == 16000.0
    assert top["labour_cost"] == 6000.0
    assert top["other_cost"] == 3000.0
    assert top["tco"] == 825000.0


def test_03_asset_reminders(client):
    """Test upcoming and overdue service date detection."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    res = client.get("/api/v1/asset-reports/reminders?days_ahead=30")
    assert res.status_code == 200, res.text
    reminders = res.json()

    assert len(reminders) == 1
    assert reminders[0]["asset_code"] == "MAC-01"
    assert reminders[0]["reminder_type"] == "Overdue Service"
    assert reminders[0]["days_remaining"] < 0


def test_04_export_asset_register_csv(client):
    """Test streaming CSV export of Universal Asset Register."""
    db = TestingSessionLocal()
    admin = db.query(models.User).filter(models.User.id == 1).first()

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: admin.company_id

    res = client.get("/api/v1/asset-reports/export/csv")
    assert res.status_code == 200
    assert res.headers["content-type"] == "text/csv; charset=utf-8"
    assert "VEH-01" in res.text
    assert "MAC-01" in res.text
    assert "Asset Code,Asset Name" in res.text


def test_05_dashboard_expiry_notifications_milestones(client):
    """
    Verify /expiry-notifications detects Documents + Default/Custom/Maintenance Date Fields
    across all milestone periods (1 month, 15d, 7d, 3d, 2d, 1d, expiry day, and expired).
    """
    import json
    db = TestingSessionLocal()
    try:
        admin = db.query(models.User).filter(models.User.id == 1).first()
        cid = admin.company_id

        # Reference anchor date so relative diffs are exact and timezone-independent
        ref_date = datetime(2026, 12, 6, 12, 0, 0)

        # Dedicated category with expiry-tracked core date, custom asset date, maint date & docs
        atype = AssetType(
            name="Expiry Monitor Rig",
            code="EXP_MON_RIG",
            category="Machinery",
            scope="company",
            company_id=cid,
            is_active=True,
        )
        db.add(atype)
        db.flush()

        sec = AssetSection(
            asset_type_id=atype.id,
            name="General",
            section_code="general",
            scope="organization",
            sort_order=1,
            is_active=True,
        )
        db.add(sec)
        db.flush()

        core_purchase_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Purchase / Acquisition Date",
            field_code="purchase_date",
            field_type="date",
            scope="organization",
            target="core",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_warranty_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Warranty Expiry",
            field_code="warranty_expiry",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_calibration_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Calibration Expiry",
            field_code="calibration_expiry",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_permit_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Annual Permit Date",
            field_code="annual_permit_date",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_inspect_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Boiler Inspection Date",
            field_code="boiler_inspection_date",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        non_expiry_date_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Installed Date",
            field_code="installed_date",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=None,  # NOT marked is_expiry_date -> must be ignored
            is_active=True,
        )
        maint_due_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Filter Replace Expiry",
            field_code="filter_replace_expiry",
            field_type="date",
            scope="organization",
            target="maintenance",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        db.add_all([
            core_purchase_def,
            custom_warranty_def,
            custom_calibration_def,
            custom_permit_def,
            custom_inspect_def,
            non_expiry_date_def,
            maint_due_def,
        ])
        db.flush()

        doc_req_tracked = AssetDocumentRequirement(
            asset_type_id=atype.id,
            document_name="Tracked Insurance",
            document_code="tracked_insurance",
            track_expiry=True,
            target="asset",
            is_active=True,
        )
        doc_req_untracked = AssetDocumentRequirement(
            asset_type_id=atype.id,
            document_name="Untracked Brochure",
            document_code="untracked_brochure",
            track_expiry=False,
            target="asset",
            is_active=True,
        )
        db.add_all([doc_req_tracked, doc_req_untracked])
        db.flush()

        # Core purchase_date expires on ref_date itself (0 days = expiry_day)
        asset_rig = UniversalAsset(
            company_id=cid,
            asset_type_id=atype.id,
            asset_code="RIG-EXP-01",
            name="Coir Dryer Rig",
            status="Active",
            purchase_date=ref_date,
            purchase_cost=120000.0,
            is_active=True,
        )
        db.add(asset_rig)
        db.flush()

        # Dynamic date field values covering 1 day, 2 days, 3 days, 7 days, and non-expiry +1 day
        db.add_all([
            AssetFieldValue(asset_id=asset_rig.id, field_def_id=custom_warranty_def.id, value_date=ref_date + timedelta(days=1)),
            AssetFieldValue(asset_id=asset_rig.id, field_def_id=custom_calibration_def.id, value_date=ref_date + timedelta(days=2)),
            AssetFieldValue(asset_id=asset_rig.id, field_def_id=custom_permit_def.id, value_date=ref_date + timedelta(days=3)),
            AssetFieldValue(asset_id=asset_rig.id, field_def_id=custom_inspect_def.id, value_date=ref_date + timedelta(days=7)),
            AssetFieldValue(asset_id=asset_rig.id, field_def_id=non_expiry_date_def.id, value_date=ref_date + timedelta(days=1)),
        ])

        # Maintenance date field expired 2 days ago (-2 days = expired)
        maint_rec = AssetMaintenanceRecord(
            company_id=cid,
            asset_id=asset_rig.id,
            maintenance_type="Preventive",
            service_date=ref_date - timedelta(days=10),
            status="Completed",
            custom_fields_json=json.dumps({
                "filter_replace_expiry": (ref_date - timedelta(days=2)).strftime("%Y-%m-%d"),
            }),
        )
        db.add(maint_rec)

        # Documents covering 15 days before, 1 month (30 days) before, beyond 1 month (+45 days), and track_expiry=False
        db.add_all([
            UniversalAssetDocument(
                company_id=cid,
                asset_id=asset_rig.id,
                requirement_id=doc_req_tracked.id,
                document_category="Insurance",
                title="Policy 15 Days",
                file_name="p15.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=15),
                is_current_version=True,
                is_active=True,
            ),
            UniversalAssetDocument(
                company_id=cid,
                asset_id=asset_rig.id,
                requirement_id=doc_req_tracked.id,
                document_category="Insurance",
                title="Policy 1 Month",
                file_name="p30.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=30),
                is_current_version=True,
                is_active=True,
            ),
            UniversalAssetDocument(
                company_id=cid,
                asset_id=asset_rig.id,
                requirement_id=doc_req_tracked.id,
                document_category="Insurance",
                title="Policy 45 Days",
                file_name="p45.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=45),
                is_current_version=True,
                is_active=True,
            ),
            UniversalAssetDocument(
                company_id=cid,
                asset_id=asset_rig.id,
                requirement_id=doc_req_untracked.id,
                document_category="Brochure",
                title="Ignored Brochure",
                file_name="b.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=1),
                is_current_version=True,
                is_active=True,
            ),
        ])
        db.commit()

        app.dependency_overrides[auth.get_current_user] = lambda: admin
        app.dependency_overrides[auth.get_current_company_id] = lambda: cid

        resp = client.get(
            "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06&max_days_ahead=31"
        )
        assert resp.status_code == 200, resp.text
        data = resp.json()

        counts = data["milestone_counts"]
        assert counts["expired"] == 1
        assert counts["expiry_day"] == 1
        assert counts["1_day"] == 1
        assert counts["2_days"] == 1
        assert counts["3_days"] == 1
        assert counts["7_days"] == 1
        assert counts["15_days"] == 1
        assert counts["1_month"] == 1
        assert data["total_alerts"] == 8

        titles = [it["title"] for it in data["items"]]
        assert "Installed Date" not in titles
        assert "Untracked Brochure" not in titles

        # Filter by 3_days milestone returns only the 3-days item
        f_resp = client.get(
            "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06&milestone=3_days"
        )
        assert f_resp.status_code == 200
        f_items = f_resp.json()["items"]
        assert len(f_items) == 1
        assert f_items[0]["title"] == "Annual Permit Date"
        assert f_items[0]["milestone_label"] == "3 Days Before Expiry"
        assert f_items[0]["is_exact_milestone"] is True
    finally:
        db.close()
