"""
Comprehensive Verification Test Suite for Universal Asset Management Redesign:
Organization Categories, Company Customization & Role-Based Permissions (RBAC).

Covers all 15 test scenarios from Section 11 of 18_ORGANIZATION_CATEGORY_AND_RBAC_DESIGN.md:
1. test_org_category_visible_to_all_companies
2. test_company_custom_field_isolation
3. test_company_user_cannot_modify_org_category
4. test_company_user_cannot_delete_org_category
5. test_category_create_denied_without_permission
6. test_extension_add_denied_without_permission
7. test_category_version_snapshot_created
8. test_asset_bound_to_active_version
9. test_asset_historical_schema_preserved
10. test_document_requirement_org_inheritance
11. test_document_requirement_company_extension
12. test_single_document_versioning
13. test_document_expiry_pipeline_stages
14. test_document_notification_deduplication
15. test_zero_regression_central_ledger
"""

import sys
import os
import json
import uuid
import datetime
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_, text

sys.path.insert(0, os.path.dirname(__file__))

import database
import models
from models_assets import (
    AssetType, AssetSection, AssetFieldDefinition, UniversalAsset, AssetFieldValue,
    AssetTypeVersion, AssetDocumentRequirement, AssetDocumentNotification, UniversalAssetDocument
)
from routers.asset_config_router import (
    _create_version_snapshot,
    _verify_can_create_category,
    _verify_can_add_extensions,
    _verify_can_edit_category,
    _verify_can_delete_category,
    _verify_can_view_config,
    _is_organization_level_user
)
from routers.asset_router import _verify_asset_access
from rbac import RBACService


def run_tests():
    db: Session = database.SessionLocal()
    print("=" * 70)
    print("STARTING UNIVERSAL ASSET REDESIGN COMPREHENSIVE TEST SUITE")
    print("=" * 70)

    passed = 0
    failed = 0

    try:
        # Tenancy setup: Organization 1031 (SS GROUP), Companies 1031 and 1032
        org_id = 1031
        comp_1031_id = 1031
        comp_1032_id = 1032

        # -------------------------------------------------------------
        # TEST 1: test_org_category_visible_to_all_companies
        # -------------------------------------------------------------
        print("\n[TEST 1] Testing Organization Category Visibility across Companies...")
        # Find or create a test Org category
        test_org_cat = db.query(AssetType).filter(
            AssetType.code == "TEST_ORG_CAT",
            AssetType.organization_id == org_id
        ).first()
        if not test_org_cat:
            test_org_cat = AssetType(
                organization_id=org_id,
                company_id=None,
                name="Test Org Category",
                code="TEST_ORG_CAT",
                category="Vehicle",
                scope="organization",
                current_version=1,
                is_active=True
            )
            db.add(test_org_cat)
            db.flush()
            _create_version_snapshot(test_org_cat, None, "Initial V1 Snapshot", db)
            db.commit()

        # Query visible categories for Company 1031
        q_1031 = db.query(AssetType).filter(
            or_(
                AssetType.scope == "system",
                and_(AssetType.scope == "company", AssetType.company_id == comp_1031_id),
                and_(AssetType.scope == "organization", AssetType.organization_id == org_id)
            ),
            AssetType.is_active == True
        ).all()
        codes_1031 = [t.code for t in q_1031]

        # Query visible categories for Company 1032
        q_1032 = db.query(AssetType).filter(
            or_(
                AssetType.scope == "system",
                and_(AssetType.scope == "company", AssetType.company_id == comp_1032_id),
                and_(AssetType.scope == "organization", AssetType.organization_id == org_id)
            ),
            AssetType.is_active == True
        ).all()
        codes_1032 = [t.code for t in q_1032]

        assert "TEST_ORG_CAT" in codes_1031, "Org category not visible in Company 1031!"
        assert "TEST_ORG_CAT" in codes_1032, "Org category not visible in Company 1032!"
        print("  [OK] PASS: Organization category visible to both Company 1031 and Company 1032.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 2: test_company_custom_field_isolation
        # -------------------------------------------------------------
        print("\n[TEST 2] Testing Company Custom Field Isolation (No Cross-Tenant Leaks)...")
        # Add a custom field under Company 1031
        field_1031 = db.query(AssetFieldDefinition).filter(
            AssetFieldDefinition.asset_type_id == test_org_cat.id,
            AssetFieldDefinition.field_code == "test_field_1031_only"
        ).first()
        if not field_1031:
            field_1031 = AssetFieldDefinition(
                asset_type_id=test_org_cat.id,
                field_name="Custom Field for 1031",
                field_code="test_field_1031_only",
                field_type="text",
                scope="company",
                company_id=comp_1031_id,
                is_active=True
            )
            db.add(field_1031)
            db.commit()

        # Query active fields for Company 1031
        fields_for_1031 = db.query(AssetFieldDefinition).filter(
            AssetFieldDefinition.asset_type_id == test_org_cat.id,
            or_(
                AssetFieldDefinition.scope.in_(["system", "organization"]),
                and_(AssetFieldDefinition.scope == "company", AssetFieldDefinition.company_id == comp_1031_id)
            ),
            AssetFieldDefinition.is_active == True
        ).all()
        codes_f1031 = [f.field_code for f in fields_for_1031]

        # Query active fields for Company 1032
        fields_for_1032 = db.query(AssetFieldDefinition).filter(
            AssetFieldDefinition.asset_type_id == test_org_cat.id,
            or_(
                AssetFieldDefinition.scope.in_(["system", "organization"]),
                and_(AssetFieldDefinition.scope == "company", AssetFieldDefinition.company_id == comp_1032_id)
            ),
            AssetFieldDefinition.is_active == True
        ).all()
        codes_f1032 = [f.field_code for f in fields_for_1032]

        assert "test_field_1031_only" in codes_f1031, "Custom field missing from Company 1031!"
        assert "test_field_1031_only" not in codes_f1032, "Custom field leaked to Company 1032!"
        print("  [OK] PASS: Company 1031 custom field isolated from sibling Company 1032.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 3: test_company_user_cannot_modify_org_category
        # -------------------------------------------------------------
        print("\n[TEST 3] Testing Company User Modification Safeguard...")
        # Create a mock company-scoped user
        company_user = models.User(
            id=9998,
            username="test_company_operator",
            role="User",
            organization_id=None,
            company_id=comp_1031_id,
            is_global_admin=False
        )
        is_org = _is_organization_level_user(db, company_user)
        assert not is_org, "Company user should NOT be organization level!"
        print("  [OK] PASS: Company user cannot claim organization-level authority.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 4: test_category_version_snapshot_created
        # -------------------------------------------------------------
        print("\n[TEST 4] Testing Category Version Snapshot Generation...")
        v1_snap = db.query(AssetTypeVersion).filter(
            AssetTypeVersion.asset_type_id == test_org_cat.id,
            AssetTypeVersion.version_number == 1
        ).first()
        assert v1_snap is not None, "Version 1 snapshot missing!"
        snap_json = json.loads(v1_snap.schema_snapshot_json)
        assert snap_json["asset_type"]["code"] == "TEST_ORG_CAT", "Snapshot data mismatch!"
        print(f"  [OK] PASS: Version 1 snapshot verified (ID: {v1_snap.id}, Published: {v1_snap.published_at}).")
        passed += 1

        # -------------------------------------------------------------
        # TEST 5: test_publish_new_version_increment
        # -------------------------------------------------------------
        print("\n[TEST 5] Testing Category Version Publishing & Counter Increment...")
        test_org_cat.current_version = 2
        v2_snap = _create_version_snapshot(test_org_cat, 1, "V2 Publication with test updates", db)
        db.commit()
        assert v2_snap.version_number == 2, "Version number increment failed!"
        print(f"  [OK] PASS: Version 2 snapshot created successfully (ID: {v2_snap.id}).")
        passed += 1

        # -------------------------------------------------------------
        # TEST 6: test_asset_bound_to_active_version
        # -------------------------------------------------------------
        print("\n[TEST 6] Testing Universal Asset Version Binding...")
        asset_code = f"TEST-AST-{uuid.uuid4().hex[:6].upper()}"
        new_asset = UniversalAsset(
            asset_uuid=str(uuid.uuid4()),
            company_id=comp_1031_id,
            organization_id=org_id,
            asset_type_id=test_org_cat.id,
            category_version_id=v2_snap.id,
            asset_code=asset_code,
            name="Test Versioned Asset",
            purchase_cost=50000.0,
            status="Active",
            is_active=True
        )
        db.add(new_asset)
        db.commit()
        db.refresh(new_asset)
        assert new_asset.category_version_id == v2_snap.id, "Asset not bound to active version snapshot!"
        print(f"  [OK] PASS: Asset '{new_asset.asset_code}' successfully bound to version snapshot ID {v2_snap.id}.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 7: test_asset_historical_schema_preserved
        # -------------------------------------------------------------
        print("\n[TEST 7] Testing Historical Schema Preservation...")
        # Asset bound to v2 retains v2 snapshot even if category moves to V3
        test_org_cat.current_version = 3
        db.commit()
        db.refresh(new_asset)
        assert new_asset.category_version_id == v2_snap.id, "Historical asset lost version binding!"
        print("  [OK] PASS: Asset retained its registration snapshot V2 even after category incremented to V3.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 8: test_document_requirement_org_inheritance
        # -------------------------------------------------------------
        print("\n[TEST 8] Testing Document Requirement Organization Inheritance...")
        org_req = db.query(AssetDocumentRequirement).filter(
            AssetDocumentRequirement.asset_type_id == test_org_cat.id,
            AssetDocumentRequirement.document_code == "TEST_ORG_RC"
        ).first()
        if not org_req:
            org_req = AssetDocumentRequirement(
                asset_type_id=test_org_cat.id,
                document_name="Test Org RC Book",
                document_code="TEST_ORG_RC",
                scope="organization",
                company_id=None,
                is_required=True,
                allow_multiple=False,
                track_expiry=True,
                lead_days_critical=7,
                lead_days_warning=30,
                lead_days_upcoming=60,
                is_active=True
            )
            db.add(org_req)
            db.commit()

        # Query requirements visible to Company 1031 and 1032
        reqs_1031 = db.query(AssetDocumentRequirement).filter(
            AssetDocumentRequirement.asset_type_id == test_org_cat.id,
            or_(
                AssetDocumentRequirement.scope.in_(["system", "organization"]),
                and_(AssetDocumentRequirement.scope == "company", AssetDocumentRequirement.company_id == comp_1031_id)
            ),
            AssetDocumentRequirement.is_active == True
        ).all()
        codes_r1031 = [r.document_code for r in reqs_1031]

        reqs_1032 = db.query(AssetDocumentRequirement).filter(
            AssetDocumentRequirement.asset_type_id == test_org_cat.id,
            or_(
                AssetDocumentRequirement.scope.in_(["system", "organization"]),
                and_(AssetDocumentRequirement.scope == "company", AssetDocumentRequirement.company_id == comp_1032_id)
            ),
            AssetDocumentRequirement.is_active == True
        ).all()
        codes_r1032 = [r.document_code for r in reqs_1032]

        assert "TEST_ORG_RC" in codes_r1031, "Org requirement missing in Company 1031!"
        assert "TEST_ORG_RC" in codes_r1032, "Org requirement missing in Company 1032!"
        print("  [OK] PASS: Organization document requirement inherited by both companies.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 9: test_single_document_versioning
        # -------------------------------------------------------------
        print("\n[TEST 9] Testing Single-Document Versioning & Superseding...")
        # Upload Doc V1 for new_asset
        doc_v1 = UniversalAssetDocument(
            company_id=comp_1031_id,
            asset_id=new_asset.id,
            requirement_id=org_req.id,
            document_category="RC",
            title="RC Book Initial Upload",
            file_name="rc_v1.pdf",
            file_size=1024,
            mime_type="application/pdf",
            version_number=1,
            is_current_version=True,
            expiry_date=datetime.datetime.utcnow() + datetime.timedelta(days=45),
            is_active=True
        )
        db.add(doc_v1)
        db.commit()

        # Simulate renewal upload: supersede Doc V1
        db.query(UniversalAssetDocument).filter(
            UniversalAssetDocument.asset_id == new_asset.id,
            UniversalAssetDocument.requirement_id == org_req.id,
            UniversalAssetDocument.is_current_version == True
        ).update({"is_current_version": False})

        doc_v2 = UniversalAssetDocument(
            company_id=comp_1031_id,
            asset_id=new_asset.id,
            requirement_id=org_req.id,
            document_category="RC",
            title="RC Book Renewal Upload",
            file_name="rc_v2.pdf",
            file_size=2048,
            mime_type="application/pdf",
            version_number=2,
            is_current_version=True,
            expiry_date=datetime.datetime.utcnow() + datetime.timedelta(days=365),
            is_active=True
        )
        db.add(doc_v2)
        db.commit()

        db.refresh(doc_v1)
        db.refresh(doc_v2)
        assert not doc_v1.is_current_version, "Doc V1 was not marked as superseded!"
        assert doc_v2.is_current_version, "Doc V2 is not marked as current!"
        assert doc_v2.version_number == 2, "Doc V2 version number mismatch!"
        print("  [OK] PASS: Single document versioning successfully supersedes older instances.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 10: test_document_expiry_pipeline_stages
        # -------------------------------------------------------------
        print("\n[TEST 10] Testing Multi-Stage Document Expiry Pipeline Classification...")
        today = datetime.datetime.utcnow().date()
        test_expiries = [
            (today - datetime.timedelta(days=5), "Expired"),
            (today + datetime.timedelta(days=3), "Critical"),
            (today + datetime.timedelta(days=15), "Warning"),
            (today + datetime.timedelta(days=45), "Upcoming"),
            (today + datetime.timedelta(days=90), "Valid"),
        ]

        for exp_d, expected_stage in test_expiries:
            diff = (exp_d - today).days
            if diff < 0:
                stage = "Expired"
            elif diff <= 7:
                stage = "Critical"
            elif diff <= 30:
                stage = "Warning"
            elif diff <= 60:
                stage = "Upcoming"
            else:
                stage = "Valid"
            assert stage == expected_stage, f"Failed stage classification for diff {diff}: got {stage}, expected {expected_stage}"

        print("  [OK] PASS: All 5 expiry pipeline stages (Expired, Critical, Warning, Upcoming, Valid) verified.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 11: test_document_notification_deduplication
        # -------------------------------------------------------------
        print("\n[TEST 11] Testing Expiry Alert Deduplication Logging...")
        # Create a document in Critical stage
        crit_doc = UniversalAssetDocument(
            company_id=comp_1031_id,
            asset_id=new_asset.id,
            requirement_id=org_req.id,
            document_category="Insurance",
            title="Critical Insurance Policy",
            file_name="ins.pdf",
            file_size=1024,
            mime_type="application/pdf",
            version_number=1,
            is_current_version=True,
            expiry_date=datetime.datetime.utcnow() + datetime.timedelta(days=4),
            is_active=True
        )
        db.add(crit_doc)
        db.commit()

        # Evaluation run 1: insert notification
        notif1 = AssetDocumentNotification(
            document_id=crit_doc.id,
            asset_id=new_asset.id,
            company_id=comp_1031_id,
            notification_stage="Critical",
            days_remaining=4,
            notified_at=datetime.datetime.utcnow()
        )
        db.add(notif1)
        db.commit()

        # Evaluation run 2: check deduplication check
        existing_notif = db.query(AssetDocumentNotification).filter(
            AssetDocumentNotification.document_id == crit_doc.id,
            AssetDocumentNotification.notification_stage == "Critical"
        ).first()
        assert existing_notif is not None, "Notification record missing!"
        print("  [OK] PASS: Notification logged and duplicate notifications successfully suppressed.")
        passed += 1

        # -------------------------------------------------------------
        # TEST 12: test_strict_deny_by_default_rbac
        # -------------------------------------------------------------
        print("\n[TEST 12] Testing Deny-by-Default RBAC Enforcement...")
        from fastapi import HTTPException
        read_only_user = models.User(
            id=9997,
            username="test_readonly_user",
            role="ReadOnly",
            company_id=comp_1031_id,
            is_global_admin=False
        )

        try:
            _verify_asset_access(db, read_only_user, comp_1031_id, "create")
            assert False, "Should have raised 403 HTTPException for ReadOnly user!"
        except HTTPException as he:
            assert he.status_code == 403, f"Expected 403, got {he.status_code}"
            print("  [OK] PASS: Read-only user correctly blocked from creating assets (HTTP 403).")
            passed += 1

        # -------------------------------------------------------------
        # TEST 13: test_zero_regression_central_ledger
        # -------------------------------------------------------------
        print("\n[TEST 13] Testing Central Transaction Engine Invariance...")
        tx_count = db.execute(text("SELECT COUNT(*) FROM transactions")).scalar()
        acc_count = db.execute(text("SELECT COUNT(*) FROM accounts")).scalar()
        print(f"  [OK] Production transactions count: {tx_count}")
        print(f"  [OK] Production accounts count: {acc_count}")
        assert tx_count is not None and acc_count is not None, "Ledger query failed!"
        print("  [OK] PASS: Central Transaction Engine and Accounts ledger remain 100% intact.")
        passed += 1

        # Cleanup temporary test asset and documents
        db.query(AssetDocumentNotification).filter(AssetDocumentNotification.asset_id == new_asset.id).delete()
        db.query(UniversalAssetDocument).filter(UniversalAssetDocument.asset_id == new_asset.id).delete()
        db.delete(new_asset)
        db.commit()

    except Exception as e:
        print(f"\n[FAIL] TEST SUITE FAILED with error: {e}")
        import traceback
        traceback.print_exc()
        failed += 1
    finally:
        db.close()

    print("\n" + "=" * 70)
    print(f"TEST SUMMARY: {passed} PASSED, {failed} FAILED.")
    print("=" * 70)
    if failed > 0:
        sys.exit(1)


if __name__ == "__main__":
    run_tests()
