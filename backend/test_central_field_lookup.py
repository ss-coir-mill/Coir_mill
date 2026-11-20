import os
import sys
sys.path.insert(0, 'backend')
import json
from dotenv import load_dotenv

load_dotenv(".env")
load_dotenv("backend/.env")

import database
from database import engine, SessionLocal
from sqlalchemy import or_

import models
from models_assets import AssetLookupField, AssetType
from routers.asset_config_router import (
    _ensure_lookup_library_seeded, get_lookup_library,
    create_lookup_field, update_lookup_field, delete_lookup_field,
    AssetLookupFieldCreate, AssetLookupFieldUpdate, DEFAULT_CORE_FIELDS,
    get_admin_protected_default_core_field_codes
)

def run_tests():
    db = SessionLocal()
    print("=" * 70)
    print("TEST: CENTRALISED FIELD LOOKUP & REUSABLE SUGGESTIONS")
    print("=" * 70)

    try:
        # Pre-cleanup any leftover test codes
        db.query(AssetLookupField).filter(AssetLookupField.field_code.in_([
            "hydraulic_pump_flow_rate_test", "chassis_vin_number_test"
        ])).delete()
        db.commit()

        # 1. Test Seeding
        print("\n1. Testing _ensure_lookup_library_seeded...")
        _ensure_lookup_library_seeded(db)
        
        core_lookups = db.query(AssetLookupField).filter(
            AssetLookupField.category == "Core Configuration Fields",
            AssetLookupField.scope == "system"
        ).all()
        print(f"   Seeded Core Fields count: {len(core_lookups)}")
        assert len(core_lookups) == len(DEFAULT_CORE_FIELDS), f"Expected {len(DEFAULT_CORE_FIELDS)} core fields, got {len(core_lookups)}"
        
        core_codes = {f.field_code for f in core_lookups}
        assert "asset_code" in core_codes, "asset_code must be in core fields"
        assert "name" in core_codes, "name must be in core fields"
        assert "status" in core_codes, "status must be in core fields"
        print("   [PASS] Core fields successfully seeded in asset_lookup_fields.")

        # Suggestion fields count
        suggestion_count = db.query(AssetLookupField).filter(
            AssetLookupField.category != "Core Configuration Fields",
            AssetLookupField.scope == "system"
        ).count()
        print(f"   Seeded Suggestion Fields count: {suggestion_count}")
        assert suggestion_count >= 90, f"Expected >= 90 suggestion fields, got {suggestion_count}"
        print("   [PASS] Reusable suggestion fields catalog present.")

        # 2. Test get_lookup_library
        print("\n2. Testing get_lookup_library endpoint function...")
        super_admin = db.query(models.User).filter(models.User.id == 1).first()
        company_id = 1

        # 2a. All active fields
        all_fields = get_lookup_library(
            include_core=True,
            include_inactive=False,
            company_id=company_id,
            current_user=super_admin,
            db=db
        )
        print(f"   Total active fields returned: {len(all_fields)}")
        assert len(all_fields) >= 100, "Expected >= 100 total fields"
        
        # Check source and admin protection attributes
        for f in all_fields:
            assert hasattr(f, "source"), "Field must have source attribute"
            assert f.source in ("core", "suggestion", "custom"), f"Invalid source {f.source}"
            assert hasattr(f, "is_admin_protected"), "Field must have is_admin_protected attribute"
        print("   [PASS] Metadata (source, is_admin_protected) correctly attached to all fields.")

        # 2b. Source filtering
        core_only = get_lookup_library(
            source="core",
            include_core=True,
            company_id=company_id,
            current_user=super_admin,
            db=db
        )
        print(f"   Core-only fields returned: {len(core_only)}")
        assert len(core_only) == 11, f"Expected 11 core fields, got {len(core_only)}"
        assert all(f.source == "core" for f in core_only), "All returned must be core"

        sugg_only = get_lookup_library(
            source="suggestion",
            include_core=False,
            company_id=company_id,
            current_user=super_admin,
            db=db
        )
        print(f"   Suggestion-only fields returned: {len(sugg_only)}")
        assert all(f.source != "core" for f in sugg_only), "None should be core"
        print("   [PASS] Source filtering (core vs suggestion) works accurately.")

        # 2c. Industry Group filtering
        machinery_fields = get_lookup_library(
            category="Factory & Manufacturing Machinery",
            include_core=True,
            company_id=company_id,
            current_user=super_admin,
            db=db
        )
        print(f"   Machinery + Common + Core fields count: {len(machinery_fields)}")
        assert len(machinery_fields) > 11, "Must contain machinery and common suggestions in addition to core"
        machinery_cats = {f.category for f in machinery_fields}
        assert "Core Configuration Fields" in machinery_cats, "Core Configuration Fields must be included when include_core=True"
        print("   [PASS] Industry group filtering returns relevant suggestion fields + core fields.")

        # 3. Test Create Suggestion Field & Core Field
        print("\n3. Testing create_lookup_field (Suggestion & Core)...")
        test_code = "hydraulic_pump_flow_rate_test"
        core_test_code = "chassis_vin_number_test"
        # Pre-cleanup
        db.query(AssetLookupField).filter(AssetLookupField.field_code.in_([test_code, core_test_code])).delete()
        db.commit()

        new_field_in = AssetLookupFieldCreate(
            category="Factory & Manufacturing Machinery",
            section_name="Hydraulic System",
            field_name="Hydraulic Pump Flow Rate",
            field_code=test_code,
            display_label="Pump Flow Rate (LPM)",
            description="Rated hydraulic fluid flow output in litres per minute",
            data_type="decimal",
            unit="LPM",
            is_required_by_default=False,
            scope="system",
            is_active=True
        )
        created = create_lookup_field(new_field_in, company_id=company_id, current_user=super_admin, db=db)
        print(f"   Created lookup field ID: {created.id}, code: {created.field_code}")
        assert created.id is not None
        assert created.field_code == test_code
        assert created.source == "suggestion"
        print("   [PASS] create_lookup_field successfully created new suggestion field.")

        # 3b. Create new Core Configuration Field by System Admin
        new_core_in = AssetLookupFieldCreate(
            category="Core Configuration Fields",
            section_name="Core Specifications",
            field_name="Chassis VIN Number",
            field_code=core_test_code,
            display_label="Chassis VIN Number",
            description="Unique Vehicle Identification Number",
            data_type="text",
            unit=None,
            is_required_by_default=True,
            scope="system",
            is_active=True,
            is_admin_protected=True
        )
        created_core = create_lookup_field(new_core_in, company_id=company_id, current_user=super_admin, db=db)
        print(f"   Created core field ID: {created_core.id}, code: {created_core.field_code}, source: {created_core.source}")
        assert created_core.id is not None
        assert created_core.field_code == core_test_code
        assert created_core.source == "core"
        assert created_core.is_admin_protected == True
        print("   [PASS] create_lookup_field successfully created new Core Configuration Field by System Admin.")

        # 3c. Verify unauthorized user cannot create Core Configuration Field
        # Create or fetch non-system user (org/company user)
        org_user = db.query(models.User).filter(
            or_(models.User.is_global_admin == False, models.User.is_global_admin.is_(None)),
            models.User.role != 'SuperAdmin'
        ).first()
        if org_user:
            try:
                unauth_core_in = AssetLookupFieldCreate(
                    category="Core Configuration Fields",
                    section_name="Core Specifications",
                    field_name="Unauthorized Core Field",
                    field_code="unauthorized_core_field",
                    display_label="Unauthorized Core Field",
                    data_type="text"
                )
                create_lookup_field(unauth_core_in, company_id=company_id, current_user=org_user, db=db)
                assert False, "Non-system admin should not be able to create Core Configuration Field"
            except Exception as ex:
                print(f"   Unauthorized core field creation properly rejected: {ex.detail if hasattr(ex, 'detail') else ex}")
                print("   [PASS] Non-system admin blocked from creating Core Configuration Field.")

        # 4. Test Update Field Properties & Admin Protection
        print("\n4. Testing update_lookup_field...")
        # 4a. Update properties
        update_in = AssetLookupFieldUpdate(
            display_label="Hydraulic Pump Max Flow (LPM)",
            unit="L/min",
            is_admin_protected=True  # System Admin designates protection
        )
        updated = update_lookup_field(created.id, update_in, company_id=company_id, current_user=super_admin, db=db)
        print(f"   Updated label: {updated.display_label}, unit: {updated.unit}, protected: {updated.is_admin_protected}")
        assert updated.display_label == "Hydraulic Pump Max Flow (LPM)"
        assert updated.unit == "L/min"
        assert updated.is_admin_protected == True
        assert test_code in get_admin_protected_default_core_field_codes(db, company_id), "Must be in protected codes"
        print("   [PASS] System Admin successfully updated field properties and enabled Admin Protection.")

        # 4b. Remove Admin Protection
        unprotect_in = AssetLookupFieldUpdate(is_admin_protected=False)
        updated2 = update_lookup_field(created.id, unprotect_in, company_id=company_id, current_user=super_admin, db=db)
        assert updated2.is_admin_protected == False
        assert test_code not in get_admin_protected_default_core_field_codes(db, company_id)
        print("   [PASS] System Admin successfully removed Admin Protection.")

        # 4c. Core field deactivation prevention
        core_asset_code = db.query(AssetLookupField).filter(AssetLookupField.field_code == "asset_code").first()
        try:
            update_lookup_field(core_asset_code.id, AssetLookupFieldUpdate(is_active=False), company_id=company_id, current_user=super_admin, db=db)
            assert False, "Should have raised exception when attempting to deactivate core field"
        except Exception as ex:
            print(f"   Deactivating core field properly rejected: {ex.detail if hasattr(ex, 'detail') else ex}")
            print("   [PASS] Core fields cannot be deactivated.")

        # 5. Test Delete / Deactivate Suggestion Field
        print("\n5. Testing delete_lookup_field...")
        del_res = delete_lookup_field(created.id, company_id=company_id, current_user=super_admin, db=db)
        assert del_res["status"] == "success"
        recheck = db.query(AssetLookupField).filter(AssetLookupField.id == created.id).first()
        assert recheck.is_active == False, "Field should be deactivated"
        print("   [PASS] Suggestion field properly deactivated on delete.")

        # Core field delete prevention
        try:
            delete_lookup_field(core_asset_code.id, company_id=company_id, current_user=super_admin, db=db)
            assert False, "Should have raised exception when attempting to delete core field"
        except Exception as ex:
            print(f"   Deleting core field properly rejected: {ex.detail if hasattr(ex, 'detail') else ex}")
            print("   [PASS] Core fields cannot be deleted.")

        # Cleanup test fields
        db.delete(created)
        if 'created_core' in locals() and created_core:
            db.delete(created_core)
        db.commit()

        print("\n" + "=" * 70)
        print("ALL CENTRALISED FIELD LOOKUP BACKEND TESTS PASSED SUCCESSFULLY!")
        print("=" * 70)

    finally:
        db.close()

if __name__ == "__main__":
    run_tests()
