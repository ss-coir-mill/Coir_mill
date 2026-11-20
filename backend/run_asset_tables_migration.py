"""
Universal Asset Management Database Migration Runner.
SS Coir Account Manager - Phase 2 Additive Rollout.

Safely creates the 11 new Universal Asset Management tables using SQLAlchemy:
- asset_types
- asset_sections
- asset_field_definitions
- universal_assets
- asset_field_values
- universal_asset_documents
- asset_document_blobs
- asset_maintenance_records
- asset_maintenance_particulars
- asset_maintenance_payments
- asset_legacy_mappings

Guarantees:
- Strictly additive (CREATE TABLE IF NOT EXISTS via SQLAlchemy).
- Legacy tables (assets, vehicles, factory_assets) are 100% untouched.
- Dry-run mode inspection without mutating the database.
"""

import sys
import os
import argparse

sys.path.insert(0, os.path.abspath(os.path.dirname(__file__)))

from database import engine, Base
from models import Organization, Company, Employee, SparePart
import models_assets

TARGET_TABLES = [
    models_assets.AssetType.__table__,
    models_assets.AssetSection.__table__,
    models_assets.AssetLookupField.__table__,
    models_assets.AssetFieldDefinition.__table__,
    models_assets.UniversalAsset.__table__,
    models_assets.AssetFieldValue.__table__,
    models_assets.UniversalAssetDocument.__table__,
    models_assets.AssetDocumentBlob.__table__,
    models_assets.AssetMaintenanceRecord.__table__,
    models_assets.AssetMaintenanceParticular.__table__,
    models_assets.AssetMaintenancePayment.__table__,
    models_assets.AssetLegacyMapping.__table__,
]


def inspect_and_patch_columns(conn, dry_run: bool = True):
    """Check and safely add missing columns to asset_field_definitions if table already exists."""
    from sqlalchemy import text
    try:
        res = conn.execute(text("DESCRIBE asset_field_definitions"))
        existing_cols = {r[0] for r in res}
    except Exception:
        # Table doesn't exist yet, create_all will create it with all columns
        return

    if "lookup_field_id" not in existing_cols:
        print("  Column asset_field_definitions.lookup_field_id: PENDING ADDITION")
        if not dry_run:
            conn.execute(text("ALTER TABLE asset_field_definitions ADD COLUMN lookup_field_id INT NULL, ADD INDEX idx_afd_lookup_field_id (lookup_field_id)"))
            print("  Column asset_field_definitions.lookup_field_id: ADDED")
    else:
        print("  Column asset_field_definitions.lookup_field_id: EXISTS")

    if "unit" not in existing_cols:
        print("  Column asset_field_definitions.unit: PENDING ADDITION")
        if not dry_run:
            conn.execute(text("ALTER TABLE asset_field_definitions ADD COLUMN unit VARCHAR(50) NULL"))
            print("  Column asset_field_definitions.unit: ADDED")
    else:
        print("  Column asset_field_definitions.unit: EXISTS")


def inspect_tables():
    """Check existence of target tables in the configured database."""
    from sqlalchemy import text
    with engine.connect() as conn:
        res = conn.execute(text("SHOW TABLES"))
        existing_tables = {r[0] for r in res}

        print("\n--- Current Universal Asset Table Status ---")
        all_exist = True
        for t in TARGET_TABLES:
            status = "EXISTS" if t.name in existing_tables else "PENDING CREATION"
            if status == "PENDING CREATION":
                all_exist = False
            print(f"  {t.name:<32}: {status}")
        
        print("\n--- Column Checks for asset_field_definitions ---")
        inspect_and_patch_columns(conn, dry_run=True)
        print("-------------------------------------------\n")
    return all_exist


def execute_migration(dry_run: bool = True):
    """Create target tables if dry_run is False."""
    print(f"Running Universal Asset Migration (dry_run={dry_run})...")
    inspect_tables()

    if dry_run:
        print("[DRY-RUN] No tables were created. Pass --execute to create tables in database.")
        return

    print("Creating Universal Asset Management tables...")
    Base.metadata.create_all(bind=engine, tables=TARGET_TABLES)
    print("Tables created successfully.")
    
    with engine.begin() as conn:
        inspect_and_patch_columns(conn, dry_run=False)
        
    inspect_tables()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Universal Asset Management Table Migration Runner")
    parser.add_argument("--execute", action="store_true", help="Execute table creation on configured database")
    args = parser.parse_args()

    execute_migration(dry_run=not args.execute)

