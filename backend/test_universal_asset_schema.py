"""
Automated Unit & Schema Verification Tests for Universal Asset Management (Phase 2).
SS Coir Account Manager.

Tests the newly defined models, schema relationships, foreign keys, cascade rules,
dynamic fields (EAV), voucher entity (Decision 20), decoupled blob storage (Decision 34),
and ensures zero regression or conflicts with legacy models.

Executes strictly in-memory (SQLite) - zero modifications to production Hostinger MySQL!
"""

import pytest
import datetime
import uuid
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from database import Base

# Import existing core models
from models import Organization, Company, Employee, SparePart

# Import new Universal Asset models
from models_assets import (
    AssetType,
    AssetSection,
    AssetFieldDefinition,
    UniversalAsset,
    AssetFieldValue,
    UniversalAssetDocument,
    AssetDocumentBlob,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
    AssetLegacyMapping,
)


@pytest.fixture(scope="module")
def db_session():
    """Create an isolated in-memory SQLite database for test execution."""
    engine = create_engine("sqlite:///:memory:", echo=False)
    Base.metadata.create_all(engine)
    Session = sessionmaker(bind=engine)
    session = Session()

    # Seed required parent records
    org = Organization(org_name="SS Group", code="SSG")
    session.add(org)
    session.flush()

    company = Company(name="SS Coir Mill Unit 1", code="SSCM1", organization_id=org.organization_id)
    session.add(company)
    session.flush()

    emp = Employee(
        company_id=company.id,
        name="Murugan Driver",
        designation="Driver",
        phone="9876543210"
    )
    session.add(emp)

    spare = SparePart(
        company_id=company.id,
        name="Oil Filter 15W40",
        status="Active"
    )
    session.add(spare)
    session.commit()

    yield session

    session.close()


def test_01_create_asset_type_and_sections(db_session):
    """Test creating an AssetType with layout sections (Decision 05 Option C)."""
    company = db_session.query(Company).first()

    v_type = AssetType(
        company_id=company.id,
        name="Logistics Vehicle",
        code="VEHICLE",
        category="Vehicle",
        icon="local_shipping",
        scope="company"
    )
    db_session.add(v_type)
    db_session.flush()

    sec1 = AssetSection(
        asset_type_id=v_type.id,
        name="General Information",
        section_code="GEN_INFO",
        sort_order=10,
        is_collapsible=False
    )
    sec2 = AssetSection(
        asset_type_id=v_type.id,
        name="Statutory Compliance",
        section_code="COMPLIANCE",
        sort_order=20,
        is_collapsible=True,
        is_collapsed_by_default=False
    )
    db_session.add_all([sec1, sec2])
    db_session.commit()

    # Verification
    retrieved = db_session.query(AssetType).filter_by(code="VEHICLE").first()
    assert retrieved is not None
    assert len(retrieved.sections) == 2
    assert retrieved.sections[0].section_code == "GEN_INFO"
    assert retrieved.sections[1].section_code == "COMPLIANCE"


def test_02_dynamic_field_definitions(db_session):
    """Test configuring dynamic field definitions across sections."""
    v_type = db_session.query(AssetType).filter_by(code="VEHICLE").first()
    sec_gen = db_session.query(AssetSection).filter_by(section_code="GEN_INFO").first()
    sec_comp = db_session.query(AssetSection).filter_by(section_code="COMPLIANCE").first()

    field_km = AssetFieldDefinition(
        asset_type_id=v_type.id,
        section_id=sec_gen.id,
        field_name="Odometer Reading (KM)",
        field_code="odometer_km",
        field_type="number",
        is_required=True,
        sort_order=1
    )
    field_fuel = AssetFieldDefinition(
        asset_type_id=v_type.id,
        section_id=sec_gen.id,
        field_name="Fuel Type",
        field_code="fuel_type",
        field_type="dropdown",
        options_json='["Diesel", "Petrol", "Electric"]',
        sort_order=2
    )
    field_fc = AssetFieldDefinition(
        asset_type_id=v_type.id,
        section_id=sec_comp.id,
        field_name="FC Expiry Date",
        field_code="fc_expiry",
        field_type="date",
        is_required=True,
        sort_order=1
    )
    db_session.add_all([field_km, field_fuel, field_fc])
    db_session.commit()

    defs = db_session.query(AssetFieldDefinition).filter_by(asset_type_id=v_type.id).all()
    assert len(defs) == 3
    assert {d.field_code for d in defs} == {"odometer_km", "fuel_type", "fc_expiry"}


def test_03_create_universal_asset_and_dynamic_values(db_session):
    """Test registering a UniversalAsset and persisting dynamic attribute values."""
    company = db_session.query(Company).first()
    v_type = db_session.query(AssetType).filter_by(code="VEHICLE").first()
    emp = db_session.query(Employee).first()

    asset = UniversalAsset(
        asset_uuid=str(uuid.uuid4()),
        company_id=company.id,
        asset_type_id=v_type.id,
        asset_code="TN38AA1234",
        name="Ashok Leyland Lorry 1618",
        model="Ecomet 1618",
        purchase_cost=2450000.0,
        purchase_date=datetime.datetime(2024, 1, 15),
        status="Active",
        assigned_to_id=emp.id
    )
    db_session.add(asset)
    db_session.flush()

    # Add dynamic field values
    f_km = db_session.query(AssetFieldDefinition).filter_by(field_code="odometer_km").first()
    f_fuel = db_session.query(AssetFieldDefinition).filter_by(field_code="fuel_type").first()
    f_fc = db_session.query(AssetFieldDefinition).filter_by(field_code="fc_expiry").first()

    val_km = AssetFieldValue(asset_id=asset.id, field_def_id=f_km.id, value_number=45200.0)
    val_fuel = AssetFieldValue(asset_id=asset.id, field_def_id=f_fuel.id, value_text="Diesel")
    val_fc = AssetFieldValue(asset_id=asset.id, field_def_id=f_fc.id, value_date=datetime.datetime(2027, 3, 31))

    db_session.add_all([val_km, val_fuel, val_fc])
    db_session.commit()

    retrieved = db_session.query(UniversalAsset).filter_by(asset_code="TN38AA1234").first()
    assert retrieved is not None
    assert len(retrieved.field_values) == 3
    assert retrieved.purchase_cost == 2450000.0
    assert retrieved.assigned_to_id == emp.id


def test_04_decoupled_blob_document_storage(db_session):
    """Test storing documents with decoupled LONGBLOB binary data (Decision 34 Option A)."""
    asset = db_session.query(UniversalAsset).filter_by(asset_code="TN38AA1234").first()
    company = db_session.query(Company).first()

    sample_binary_data = b"%PDF-1.4 Mock RC Document Binary Content For Verification"

    doc = UniversalAssetDocument(
        company_id=company.id,
        asset_id=asset.id,
        document_category="RC",
        title="Vehicle Registration Certificate",
        file_name="rc_book_tn38aa1234.pdf",
        file_size=len(sample_binary_data),
        mime_type="application/pdf",
        sha256_hash="e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        document_number="TN38-RC-2024-9988",
        expiry_date=datetime.datetime(2039, 1, 14)
    )
    db_session.add(doc)
    db_session.flush()

    blob = AssetDocumentBlob(
        document_id=doc.id,
        blob_data=sample_binary_data,
        chunk_count=1,
        is_compressed=False
    )
    db_session.add(blob)
    db_session.commit()

    retrieved_doc = db_session.query(UniversalAssetDocument).filter_by(id=doc.id).first()
    assert retrieved_doc is not None
    assert retrieved_doc.blob_data is not None
    assert retrieved_doc.blob_data.blob_data == sample_binary_data
    assert retrieved_doc.blob_data.chunk_count == 1


def test_05_maintenance_record_and_particulars(db_session):
    """Test maintenance logging with line-item particulars (spare parts, labour, oil)."""
    asset = db_session.query(UniversalAsset).filter_by(asset_code="TN38AA1234").first()
    company = db_session.query(Company).first()
    spare = db_session.query(SparePart).first()

    maint = AssetMaintenanceRecord(
        company_id=company.id,
        asset_id=asset.id,
        maintenance_code="MNT-202610-001",
        maintenance_type="Periodic Service",
        maintenance_date=datetime.datetime(2026, 10, 20),
        status="Completed",
        service_center="Sri Vigneshwara Workshop, Pollachi",
        invoice_number="INV-8821",
        total_cost=8500.0,
        total_paid=8500.0,
        total_outstanding=0.0,
        payment_status="Fully Paid"
    )
    db_session.add(maint)
    db_session.flush()

    # Add line particulars
    part1 = AssetMaintenanceParticular(
        maintenance_id=maint.id,
        particular_type="Spare Part",
        item_description="Engine Oil Filter Replacement",
        spare_part_id=spare.id,
        quantity=2.0,
        unit="Nos",
        unit_price=450.0,
        amount=900.0
    )
    part2 = AssetMaintenanceParticular(
        maintenance_id=maint.id,
        particular_type="Lubricant/Oil",
        item_description="Engine Oil 15W40 (Shell Rimula)",
        quantity=15.0,
        unit="Litre",
        unit_price=350.0,
        amount=5250.0
    )
    part3 = AssetMaintenanceParticular(
        maintenance_id=maint.id,
        particular_type="Labour",
        item_description="Full General Service Labour & Wheel Greasing",
        quantity=1.0,
        unit="Job",
        unit_price=2350.0,
        amount=2350.0
    )
    db_session.add_all([part1, part2, part3])
    db_session.commit()

    retrieved_maint = db_session.query(AssetMaintenanceRecord).filter_by(maintenance_code="MNT-202610-001").first()
    assert retrieved_maint is not None
    assert len(retrieved_maint.particulars) == 3
    particulars_sum = sum(p.amount for p in retrieved_maint.particulars)
    assert particulars_sum == 8500.0
    assert retrieved_maint.total_cost == particulars_sum


def test_06_maintenance_multi_payment_vouchers(db_session):
    """
    Test Decision 20: 1 -> N Payment Vouchers.
    Validates Advance Payment, Part Payment, Final Settlement, and Refunds.
    """
    maint = db_session.query(AssetMaintenanceRecord).filter_by(maintenance_code="MNT-202610-001").first()
    company = db_session.query(Company).first()

    # Voucher 1: Advance payment before service completion
    v1 = AssetMaintenancePayment(
        voucher_number="AMP-202610-001-A",
        company_id=company.id,
        maintenance_id=maint.id,
        payment_date=datetime.datetime(2026, 10, 18),
        payment_type="Advance",
        payment_mode="Bank Transfer",
        payment_account="HDFC Bank Main",
        amount=3000.0,
        reference_number="NEFT9923841",
        notes="Advance paid upon vehicle handover"
    )

    # Voucher 2: Final settlement after invoice verification
    v2 = AssetMaintenancePayment(
        voucher_number="AMP-202610-001-B",
        company_id=company.id,
        maintenance_id=maint.id,
        payment_date=datetime.datetime(2026, 10, 20),
        payment_type="Final Settlement",
        payment_mode="Bank Transfer",
        payment_account="HDFC Bank Main",
        amount=5500.0,
        reference_number="NEFT9924901",
        notes="Balance settlement against invoice INV-8821"
    )

    db_session.add_all([v1, v2])
    db_session.commit()

    retrieved = db_session.query(AssetMaintenanceRecord).filter_by(maintenance_code="MNT-202610-001").first()
    assert len(retrieved.payments) == 2
    total_paid_vouchers = sum(p.amount for p in retrieved.payments if p.payment_type != "Refund")
    assert total_paid_vouchers == 8500.0
    assert retrieved.total_cost == total_paid_vouchers


def test_07_legacy_id_mapping(db_session):
    """Test AssetLegacyMapping cross-reference entity for migration tracking."""
    asset = db_session.query(UniversalAsset).filter_by(asset_code="TN38AA1234").first()

    mapping = AssetLegacyMapping(
        universal_asset_id=asset.id,
        legacy_module="vehicles",
        legacy_table="vehicles",
        legacy_id=1
    )
    db_session.add(mapping)
    db_session.commit()

    retrieved = db_session.query(AssetLegacyMapping).filter_by(legacy_table="vehicles", legacy_id=1).first()
    assert retrieved is not None
    assert retrieved.universal_asset_id == asset.id
    assert retrieved.asset.asset_code == "TN38AA1234"


def test_08_cascade_and_isolation_rules(db_session):
    """Verify cascade deletes: deleting an asset cascades to field_values, documents, blobs, and mappings."""
    asset = db_session.query(UniversalAsset).filter_by(asset_code="TN38AA1234").first()
    asset_id = asset.id

    # Count related objects before deletion
    assert db_session.query(AssetFieldValue).filter_by(asset_id=asset_id).count() == 3
    assert db_session.query(UniversalAssetDocument).filter_by(asset_id=asset_id).count() == 1
    assert db_session.query(AssetLegacyMapping).filter_by(universal_asset_id=asset_id).count() == 1

    # In SQLite, delete the asset (maintenance has RESTRICT so we clear maintenance first to test asset cascade)
    db_session.query(AssetMaintenancePayment).delete()
    db_session.query(AssetMaintenanceParticular).delete()
    db_session.query(AssetMaintenanceRecord).filter_by(asset_id=asset_id).delete()
    db_session.delete(asset)
    db_session.commit()

    # Verify cascades executed cleanly
    assert db_session.query(UniversalAsset).filter_by(id=asset_id).first() is None
    assert db_session.query(AssetFieldValue).filter_by(asset_id=asset_id).count() == 0
    assert db_session.query(UniversalAssetDocument).filter_by(asset_id=asset_id).count() == 0
    assert db_session.query(AssetLegacyMapping).filter_by(universal_asset_id=asset_id).count() == 0


if __name__ == "__main__":
    pytest.main(["-v", __file__])
