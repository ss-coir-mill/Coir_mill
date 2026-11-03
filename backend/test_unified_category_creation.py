import os
import sys
import json
from dotenv import load_dotenv

load_dotenv(".env")
load_dotenv("backend/.env")

from sqlalchemy import create_engine, text
from sqlalchemy.orm import sessionmaker

DATABASE_URL = os.getenv("DATABASE_URL")
if not DATABASE_URL:
    print("ERROR: DATABASE_URL not set")
    sys.exit(1)

engine = create_engine(DATABASE_URL)
SessionLocal = sessionmaker(bind=engine)

import models
from models_assets import (
    AssetType, AssetSection, AssetFieldDefinition,
    AssetDocumentRequirement, AssetTypeVersion
)
from routers.asset_config_router import (
    create_unified_asset_category, UnifiedCategoryCreate,
    UnifiedFieldInput, UnifiedDocReqInput
)

def run_unified_category_tests():
    db = SessionLocal()
    print("======================================================================")
    print("STARTING UNIFIED ASSET CATEGORY CREATION ATOMIC WORKFLOW TESTS")
    print("======================================================================")

    test_cat_name = "Heavy Earth Movers AutoTest"
    test_cat_code = "HEAVY_EARTH_MOVERS_AUTOTEST"

    try:
        # Pre-cleanup in case of leftovers
        existing = db.query(AssetType).filter(AssetType.code == test_cat_code).all()
        for e in existing:
            db.delete(e)
        db.commit()

        # Mock authenticated user (SuperAdmin, Org 1)
        user = db.query(models.User).filter(models.User.id == 1).first()
        company_id = 1

        payload = UnifiedCategoryCreate(
            name=test_cat_name,
            code=test_cat_code,
            category="Machinery",
            icon="precision_manufacturing",
            description="Heavy machinery, bulldozers, excavators, and earthmoving loaders.",
            scope="organization",
            fields=[
                UnifiedFieldInput(
                    field_name="Engine Number",
                    field_code="engine_no",
                    field_type="text",
                    is_required=True,
                    sort_order=0
                ),
                UnifiedFieldInput(
                    field_name="Operating Weight",
                    field_code="operating_weight_tonnes",
                    field_type="decimal",
                    unit="Tonnes",
                    is_required=True,
                    sort_order=1
                ),
                UnifiedFieldInput(
                    field_name="Fuel Type",
                    field_code="fuel_type",
                    field_type="dropdown",
                    options_json=json.dumps(["Diesel", "Electric", "Hybrid"]),
                    is_required=False,
                    sort_order=2
                ),
            ],
            document_requirements=[
                UnifiedDocReqInput(
                    document_name="Registration Certificate (RC)",
                    document_code="rc_copy",
                    is_required=True,
                    allow_multiple=False,
                    track_expiry=True,
                    lead_days_critical=7,
                    lead_days_warning=30,
                    sort_order=0
                ),
                UnifiedDocReqInput(
                    document_name="Commercial Insurance Policy",
                    document_code="commercial_insurance",
                    is_required=True,
                    allow_multiple=False,
                    track_expiry=True,
                    lead_days_critical=10,
                    lead_days_warning=45,
                    sort_order=1
                ),
                UnifiedDocReqInput(
                    document_name="Annual Safety Inspection Certificate",
                    document_code="annual_safety_inspection",
                    is_required=False,
                    allow_multiple=True,
                    track_expiry=False,
                    sort_order=2
                ),
            ]
        )

        print("\n[TEST 1] Testing Unified Atomic Creation (Category + Fields + Documents + V1 Snapshot)...")
        res = create_unified_asset_category(payload, company_id=company_id, current_user=user, db=db)

        assert res.id is not None, "Created category ID is None"
        assert res.name == test_cat_name, f"Expected name {test_cat_name}, got {res.name}"
        assert res.code == test_cat_code, f"Expected code {test_cat_code}, got {res.code}"
        assert res.scope == "organization", f"Expected scope 'organization', got {res.scope}"
        assert res.current_version == 1, f"Expected version 1, got {res.current_version}"
        assert res.fields_count == 3, f"Expected 3 fields, got {res.fields_count}"
        assert res.doc_requirements_count == 3, f"Expected 3 document requirements, got {res.doc_requirements_count}"
        assert res.version_id is not None, "Version snapshot ID is None"
        print(f"  [OK] PASS: Unified Category created with ID={res.id}, Version={res.current_version}, VersionSnapshotID={res.version_id}")

        print("\n[TEST 2] Verifying Database Persistence & Relational Integrity...")
        db_type = db.query(AssetType).filter(AssetType.id == res.id).first()
        assert db_type is not None
        assert db_type.organization_id is not None
        assert db_type.company_id is None, "Organization-level category must have company_id=None"

        # Check sections
        db_sections = db.query(AssetSection).filter(AssetSection.asset_type_id == res.id).all()
        assert len(db_sections) >= 1, "Default section was not created"
        print(f"  [OK] PASS: Default section verified: '{db_sections[0].name}' (ID={db_sections[0].id})")

        # Check fields
        db_fields = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.asset_type_id == res.id).all()
        assert len(db_fields) == 3, f"Expected 3 fields in DB, got {len(db_fields)}"
        field_codes = {f.field_code for f in db_fields}
        assert "engine_no" in field_codes
        assert "operating_weight_tonnes" in field_codes
        assert "fuel_type" in field_codes
        print(f"  [OK] PASS: 3 Field definitions verified: {field_codes}")

        # Check document requirements
        db_docs = db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.asset_type_id == res.id).all()
        assert len(db_docs) == 3, f"Expected 3 document requirements in DB, got {len(db_docs)}"
        doc_codes = {d.document_code for d in db_docs}
        assert "rc_copy" in doc_codes
        assert "commercial_insurance" in doc_codes
        assert "annual_safety_inspection" in doc_codes
        print(f"  [OK] PASS: 3 Document requirements verified: {doc_codes}")

        # Check version snapshot
        db_version = db.query(AssetTypeVersion).filter(AssetTypeVersion.asset_type_id == res.id).first()
        assert db_version is not None
        assert db_version.version_number == 1
        snapshot = json.loads(db_version.schema_snapshot_json)
        assert len(snapshot["fields"]) == 3
        assert len(snapshot["document_requirements"]) == 3
        print(f"  [OK] PASS: Immutable Version 1 snapshot verified: {len(snapshot['fields'])} fields, {len(snapshot['document_requirements'])} doc requirements")

        print("\n[TEST 3] Testing Duplicate Category Prevention...")
        try:
            create_unified_asset_category(payload, company_id=company_id, current_user=user, db=db)
            assert False, "Expected duplicate category validation exception"
        except Exception as e:
            assert "already exists" in str(e).lower() or "400" in str(e)
            print("  [OK] PASS: Duplicate category correctly rejected with HTTP 400")

        # Cleanup
        db.delete(db_type)
        db.commit()
        print("\n  [OK] Test Category cleaned up successfully.")

        print("\n======================================================================")
        print("ALL UNIFIED CATEGORY ATOMIC WORKFLOW TESTS PASSED!")
        print("======================================================================")

    finally:
        db.close()

if __name__ == "__main__":
    run_unified_category_tests()
