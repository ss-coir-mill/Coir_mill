"""
Verification test script for Payment Mode lookup and RBAC permissions.
"""
import sys
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from database import SessionLocal
import models
from routers.config_router import _ensure_payment_modes_seeded, DEFAULT_PAYMENT_MODES
from permission_registry import MASTER_PERMISSIONS

def test_rbac_permissions():
    print("=== Test 1: RBAC Permission Registration ===")
    required_perms = [
        "lookup.payment_mode.view",
        "lookup.payment_mode.create",
        "lookup.payment_mode.edit",
        "lookup.payment_mode.delete",
    ]
    all_codes = {p.code for p in MASTER_PERMISSIONS}
    all_registered = all(p in all_codes for p in required_perms)
    for p in required_perms:
        print(f"  {p}: {'REGISTERED' if p in all_codes else 'MISSING'}")
    assert all_registered, "Some Payment Mode permissions are not registered in MASTER_PERMISSIONS!"
    print("PASS: All Payment Mode permissions are registered.\n")

def test_payment_mode_seeding_and_idempotency():
    print("=== Test 2: Payment Mode Seeding & Idempotency ===")
    db = SessionLocal()
    try:
        # Pick or use company_id = 1
        company = db.query(models.Company).first()
        company_id = company.id if company else 1
        print(f"  Testing for company_id: {company_id}")

        # Seed payment modes
        _ensure_payment_modes_seeded(db, company_id)
        db.commit()

        modes = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.category == "Payment Mode",
            models.AppConfiguration.company_id == company_id
        ).order_by(models.AppConfiguration.sort_order).all()

        print(f"  Total Payment Modes found: {len(modes)}")
        for m in modes:
            print(f"    - [{m.sort_order}] {m.name} ({m.status}): {m.description}")

        assert len(modes) >= 10, f"Expected at least 10 payment modes, found {len(modes)}"
        mode_names = [m.name for m in modes]
        for default_m in DEFAULT_PAYMENT_MODES:
            assert default_m["name"] in mode_names, f"Default mode '{default_m['name']}' missing from seeded modes!"

        # Call seeding again to verify idempotency
        _ensure_payment_modes_seeded(db, company_id)
        db.commit()

        modes_after = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.category == "Payment Mode",
            models.AppConfiguration.company_id == company_id
        ).all()
        assert len(modes_after) == len(modes), f"Idempotency failed: expected {len(modes)} modes, got {len(modes_after)}"
        print("PASS: Seeding is idempotent with 0 duplicates created.\n")

    finally:
        db.close()

def test_duplicate_prevention():
    print("=== Test 3: Case-Insensitive Duplicate Prevention ===")
    from sqlalchemy import func
    db = SessionLocal()
    try:
        company = db.query(models.Company).first()
        company_id = company.id if company else 1

        test_names = ["cash", "CASH", "cAsH", "Upi", "bank transfer"]
        for test_name in test_names:
            dup = db.query(models.AppConfiguration).filter(
                models.AppConfiguration.company_id == company_id,
                models.AppConfiguration.category == "Payment Mode",
                func.lower(models.AppConfiguration.name) == test_name.lower().strip()
            ).first()
            assert dup is not None, f"Expected duplicate detection for '{test_name}', but found nothing!"
            print(f"  Verified duplicate detection for '{test_name}' -> matches existing '{dup.name}'")

        print("PASS: Case-insensitive duplicate checking functions correctly.\n")
    finally:
        db.close()

def test_payment_account_type_lookup():
    print("=== Test 4: Payment Account Type Lookup Inspection ===")
    db = SessionLocal()
    try:
        acc_types = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.category == "Payment Account Type"
        ).all()
        print(f"  Found {len(acc_types)} Payment Account Types in database:")
        for at in acc_types:
            print(f"    - {at.name} (Scope: {at.scope}, Company: {at.company_id})")
        assert len(acc_types) > 0, "Expected at least 1 Payment Account Type in database!"
        print("PASS: Payment Account Type lookup is active.\n")
    finally:
        db.close()

if __name__ == "__main__":
    try:
        test_rbac_permissions()
        test_payment_mode_seeding_and_idempotency()
        test_duplicate_prevention()
        test_payment_account_type_lookup()
        print("ALL TESTS PASSED SUCCESSFULLY!")
    except Exception as e:
        print(f"TEST FAILED: {e}")
        import traceback
        traceback.print_exc()
        sys.exit(1)
