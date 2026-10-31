"""
Phase 10: Legacy Asset Migration Script
=======================================
Migrates legacy asset records from the three legacy tables into the Universal Asset schema:
  - vehicles          → universal_assets (type: VEHICLE)
  - factory_assets    → universal_assets (type: MACHINERY)
  - assets            → universal_assets (type inferred from asset_type column)

Decision compliance:
  - Decisions 01-11: Universal asset model, config hierarchy, inheritance
  - Zero destructive DDL: legacy tables are NEVER modified, dropped, or truncated
  - Idempotency: asset_legacy_mappings table is the deduplication key;
    records already migrated are skipped safely
  - Dry-run mode: prints a migration plan without writing anything

Usage:
  python migrate_to_universal_assets.py --dry-run
  python migrate_to_universal_assets.py --execute --company-id 1
  python migrate_to_universal_assets.py --execute  (migrates all companies)
  python migrate_to_universal_assets.py --dry-run --company-id 2

Safety guarantees:
  1. Never drops, truncates, or renames any legacy table
  2. Never deletes legacy records
  3. Never creates duplicate universal_assets (checked via asset_legacy_mappings)
  4. All writes are within a per-company transaction; rolled back on any error
  5. Legacy FK relationships (asset_expenses, asset_maintenance, etc.) remain intact
"""

import argparse
import sys
import os
from datetime import datetime
from typing import Optional, List, Dict, Any

# ── allow running from repo root ────────────────────────────────────────────────
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.dirname(__file__))

from database import get_db as get_db_session
from models import Asset, Vehicle, FactoryAsset
from models_assets import (
    AssetType,
    UniversalAsset,
    AssetLegacyMapping,
)
from sqlalchemy.orm import Session
from sqlalchemy import text


# ── Colour helpers (no dependency) ─────────────────────────────────────────────
def _green(s): return f"\033[92m{s}\033[0m"
def _yellow(s): return f"\033[93m{s}\033[0m"
def _red(s): return f"\033[91m{s}\033[0m"
def _cyan(s): return f"\033[96m{s}\033[0m"
def _bold(s): return f"\033[1m{s}\033[0m"


# ── Asset-type resolution ───────────────────────────────────────────────────────

_ASSET_TYPE_CACHE: Dict[str, Dict[int, Optional[int]]] = {}  # code → company_id → type_id

LEGACY_ASSET_TYPE_MAP = {
    # Legacy asset_type strings → preferred AssetType.code
    "vehicle": "VEHICLE",
    "vehicles": "VEHICLE",
    "truck": "VEHICLE",
    "lorry": "VEHICLE",
    "machinery": "MACHINERY",
    "machine": "MACHINERY",
    "factory machine": "MACHINERY",
    "factory asset": "MACHINERY",
    "electrical": "MACHINERY",
    "equipment": "MACHINERY",
    "general": "GENERAL",
    "it": "MACHINERY",
}


def _resolve_asset_type_id(db: Session, company_id: int, code: str) -> Optional[int]:
    """Return the asset_type.id for the given code scoped to company_id, or None."""
    cache_key = f"{company_id}:{code}"
    if cache_key in _ASSET_TYPE_CACHE:
        return _ASSET_TYPE_CACHE[cache_key]

    row = (
        db.query(AssetType)
        .filter(
            AssetType.company_id == company_id,
            AssetType.code == code,
            AssetType.is_active == True,
        )
        .first()
    )
    # Fallback: system-level type (company_id IS NULL)
    if row is None:
        row = (
            db.query(AssetType)
            .filter(
                AssetType.company_id == None,
                AssetType.code == code,
                AssetType.is_active == True,
            )
            .first()
        )

    result = row.id if row else None
    _ASSET_TYPE_CACHE[cache_key] = result
    return result


def _infer_code_from_legacy_type(legacy_type: Optional[str]) -> str:
    """Map a free-text legacy asset_type string to an AssetType code."""
    if not legacy_type:
        return "GENERAL"
    key = legacy_type.strip().lower()
    return LEGACY_ASSET_TYPE_MAP.get(key, "GENERAL")


def _already_migrated(db: Session, legacy_table: str, legacy_id: int) -> bool:
    """Return True if this legacy record already exists in asset_legacy_mappings."""
    return (
        db.query(AssetLegacyMapping)
        .filter(
            AssetLegacyMapping.legacy_table == legacy_table,
            AssetLegacyMapping.legacy_id == legacy_id,
        )
        .first()
        is not None
    )


def _parse_date(value: Any) -> Optional[datetime]:
    """Safely parse date from a string or datetime; return None on failure."""
    if value is None:
        return None
    if isinstance(value, datetime):
        return value
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%d", "%d-%m-%Y", "%d/%m/%Y"):
        try:
            return datetime.strptime(str(value).strip(), fmt)
        except ValueError:
            continue
    return None


def _safe_float(value: Any) -> float:
    """Return float or 0.0 on error."""
    try:
        return float(value) if value is not None else 0.0
    except (ValueError, TypeError):
        return 0.0


def _generate_asset_code(db: Session, company_id: int, prefix: str) -> str:
    """Generate a unique asset_code like UA-VEH-0042 for the given company."""
    # Count how many universal_assets this company already has for this prefix
    count = (
        db.query(UniversalAsset)
        .filter(
            UniversalAsset.company_id == company_id,
            UniversalAsset.asset_code.like(f"UA-{prefix}-%"),
        )
        .count()
    )
    return f"UA-{prefix}-{(count + 1):04d}"


# ── Per-table migration functions ───────────────────────────────────────────────

def _migrate_vehicles(
    db: Session,
    company_id: int,
    dry_run: bool,
    stats: Dict[str, int],
) -> List[str]:
    """Migrate records from the `vehicles` table."""
    messages = []
    vehicles = (
        db.query(Vehicle)
        .filter(Vehicle.company_id == company_id)
        .all()
    )

    vehicle_type_id = _resolve_asset_type_id(db, company_id, "VEHICLE")
    if vehicle_type_id is None:
        msg = _yellow(
            f"  [SKIP vehicles] No VEHICLE asset type found for company {company_id}. "
            "Seed asset types first via the Asset Configuration screen."
        )
        messages.append(msg)
        stats["skipped"] += len(vehicles)
        return messages

    for v in vehicles:
        if _already_migrated(db, "vehicles", v.id):
            stats["already_migrated"] += 1
            messages.append(f"  [SKIP] vehicles.id={v.id} ({v.vehicle_name}) — already migrated")
            continue

        name = v.vehicle_name or v.vehicle_number or f"Vehicle #{v.id}"
        code = _generate_asset_code(db, company_id, "VEH") if not dry_run else f"UA-VEH-XXXX"

        note_parts = []
        if v.vehicle_type:
            note_parts.append(f"Type: {v.vehicle_type}")
        if v.fuel_type:
            note_parts.append(f"Fuel: {v.fuel_type}")
        if v.driver:
            note_parts.append(f"Driver: {v.driver}")
        if v.insurance_expiry:
            note_parts.append(f"Insurance: {v.insurance_expiry}")
        if v.fc_expiry:
            note_parts.append(f"FC: {v.fc_expiry}")
        if v.pollution_expiry:
            note_parts.append(f"Pollution: {v.pollution_expiry}")
        if v.current_km:
            note_parts.append(f"KM: {v.current_km}")

        if dry_run:
            messages.append(
                _cyan(f"  [DRY-RUN] Would migrate vehicles.id={v.id} → "
                      f"UniversalAsset(code=UA-VEH-XXXX, name='{name}', "
                      f"status='{v.status or 'Active'}', type_id={vehicle_type_id})")
            )
            stats["would_migrate"] += 1
        else:
            ua = UniversalAsset(
                company_id=company_id,
                organization_id=None,
                asset_type_id=vehicle_type_id,
                asset_code=code,
                name=name,
                description=v.notes,
                serial_number=v.vehicle_number,
                location=None,
                purchase_cost=0.0,
                status=v.status or "Active",
                notes="; ".join(note_parts) if note_parts else None,
            )
            db.add(ua)
            db.flush()  # get ua.id

            mapping = AssetLegacyMapping(
                universal_asset_id=ua.id,
                legacy_module="vehicles",
                legacy_table="vehicles",
                legacy_id=v.id,
            )
            db.add(mapping)
            messages.append(
                _green(f"  [OK] vehicles.id={v.id} → universal_assets.id={ua.id} "
                       f"({code}, '{name}')")
            )
            stats["migrated"] += 1

    return messages


def _migrate_factory_assets(
    db: Session,
    company_id: int,
    dry_run: bool,
    stats: Dict[str, int],
) -> List[str]:
    """Migrate records from the `factory_assets` table."""
    messages = []
    factory_assets = (
        db.query(FactoryAsset)
        .filter(FactoryAsset.company_id == company_id)
        .all()
    )

    machinery_type_id = _resolve_asset_type_id(db, company_id, "MACHINERY")
    if machinery_type_id is None:
        msg = _yellow(
            f"  [SKIP factory_assets] No MACHINERY asset type found for company {company_id}. "
            "Seed asset types first."
        )
        messages.append(msg)
        stats["skipped"] += len(factory_assets)
        return messages

    for fa in factory_assets:
        if _already_migrated(db, "factory_assets", fa.id):
            stats["already_migrated"] += 1
            messages.append(f"  [SKIP] factory_assets.id={fa.id} ({fa.name}) — already migrated")
            continue

        name = fa.name or fa.asset_number or f"Machine #{fa.id}"
        code = _generate_asset_code(db, company_id, "MACH") if not dry_run else "UA-MACH-XXXX"

        note_parts = []
        if fa.asset_type:
            note_parts.append(f"Type: {fa.asset_type}")
        if fa.category:
            note_parts.append(f"Category: {fa.category}")
        if fa.particulars:
            note_parts.append(f"Particulars: {fa.particulars}")
        if fa.current_hours:
            note_parts.append(f"Hours: {fa.current_hours}")

        if dry_run:
            messages.append(
                _cyan(f"  [DRY-RUN] Would migrate factory_assets.id={fa.id} → "
                      f"UniversalAsset(code=UA-MACH-XXXX, name='{name}', "
                      f"serial='{fa.serial_number}', type_id={machinery_type_id})")
            )
            stats["would_migrate"] += 1
        else:
            ua = UniversalAsset(
                company_id=company_id,
                organization_id=None,
                asset_type_id=machinery_type_id,
                asset_code=code,
                name=name,
                description=fa.particulars,
                serial_number=fa.serial_number,
                location=None,
                purchase_date=_parse_date(fa.installation_date),
                purchase_cost=0.0,
                status=fa.status or "Active",
                notes="; ".join(note_parts) if note_parts else None,
            )
            db.add(ua)
            db.flush()

            mapping = AssetLegacyMapping(
                universal_asset_id=ua.id,
                legacy_module="factory_assets",
                legacy_table="factory_assets",
                legacy_id=fa.id,
            )
            db.add(mapping)
            messages.append(
                _green(f"  [OK] factory_assets.id={fa.id} → universal_assets.id={ua.id} "
                       f"({code}, '{name}')")
            )
            stats["migrated"] += 1

    return messages


def _migrate_assets(
    db: Session,
    company_id: int,
    dry_run: bool,
    stats: Dict[str, int],
) -> List[str]:
    """Migrate records from the generic `assets` table."""
    messages = []
    legacy_assets = (
        db.query(Asset)
        .filter(Asset.company_id == company_id)
        .all()
    )

    for la in legacy_assets:
        if _already_migrated(db, "assets", la.id):
            stats["already_migrated"] += 1
            messages.append(f"  [SKIP] assets.id={la.id} ({la.name}) — already migrated")
            continue

        # Infer asset type code
        type_code = _infer_code_from_legacy_type(la.asset_type)
        type_id = _resolve_asset_type_id(db, company_id, type_code)
        if type_id is None:
            # Try GENERAL as absolute fallback
            type_id = _resolve_asset_type_id(db, company_id, "GENERAL")
        if type_id is None:
            messages.append(
                _yellow(f"  [SKIP] assets.id={la.id} ({la.name}) — "
                        f"no matching asset type for '{la.asset_type}' or GENERAL")
            )
            stats["skipped"] += 1
            continue

        prefix = "VEH" if type_code == "VEHICLE" else "MACH" if type_code == "MACHINERY" else "GEN"
        code = _generate_asset_code(db, company_id, prefix) if not dry_run else f"UA-{prefix}-XXXX"

        if dry_run:
            messages.append(
                _cyan(f"  [DRY-RUN] Would migrate assets.id={la.id} → "
                      f"UniversalAsset(code=UA-{prefix}-XXXX, name='{la.name}', "
                      f"type_code={type_code}, cost={la.purchase_cost})")
            )
            stats["would_migrate"] += 1
        else:
            ua = UniversalAsset(
                company_id=company_id,
                organization_id=None,
                asset_type_id=type_id,
                asset_code=code,
                name=la.name or f"Asset #{la.id}",
                description=la.description,
                model=la.model,
                serial_number=la.asset_code,  # legacy asset_code stored as serial ref
                location=la.location,
                purchase_date=_parse_date(la.purchase_date),
                purchase_cost=_safe_float(la.purchase_cost),
                status=la.status or "Active",
                notes=None,
            )
            db.add(ua)
            db.flush()

            mapping = AssetLegacyMapping(
                universal_asset_id=ua.id,
                legacy_module="assets",
                legacy_table="assets",
                legacy_id=la.id,
            )
            db.add(mapping)
            messages.append(
                _green(f"  [OK] assets.id={la.id} → universal_assets.id={ua.id} "
                       f"({code}, '{la.name}')")
            )
            stats["migrated"] += 1

    return messages


# ── Main migration orchestrator ─────────────────────────────────────────────────

def migrate_company(
    db: Session,
    company_id: int,
    dry_run: bool,
) -> Dict[str, Any]:
    """
    Migrate all legacy assets for one company.
    Returns a summary dict.
    """
    stats = {
        "migrated": 0,
        "would_migrate": 0,
        "already_migrated": 0,
        "skipped": 0,
        "errors": 0,
    }
    all_messages = []

    print(_bold(f"\n{'[DRY-RUN] ' if dry_run else ''}Company ID: {company_id}"))
    print("  " + "-" * 60)

    for migrate_fn, table_label in [
        (_migrate_vehicles, "vehicles"),
        (_migrate_factory_assets, "factory_assets"),
        (_migrate_assets, "assets"),
    ]:
        print(f"  [*] Migrating from `{table_label}`...")
        try:
            msgs = migrate_fn(db, company_id, dry_run, stats)
            all_messages.extend(msgs)
            for msg in msgs:
                print(msg)
        except Exception as exc:
            stats["errors"] += 1
            print(_red(f"  [ERROR] Migration failed for {table_label}: {exc}"))
            raise  # re-raise so the outer transaction rolls back

    return {
        "company_id": company_id,
        "stats": stats,
        "messages": all_messages,
    }


def run_migration(
    company_id: Optional[int],
    dry_run: bool,
) -> None:
    """Entry point: run migration for one company or all companies."""
    print(_bold("\n" + "=" * 70))
    print(_bold("  SS Coir Account Manager -- Universal Asset Migration (Phase 10)"))
    print(_bold("=" * 70))
    if dry_run:
        print(_yellow("  MODE: DRY-RUN — No data will be written to the database."))
    else:
        print(_red("  MODE: EXECUTE — Data will be written to the database."))
    print()

    db: Session = next(get_db_session())

    try:
        # Determine which companies to migrate
        if company_id is not None:
            company_ids = [company_id]
        else:
            rows = db.execute(text("SELECT id FROM companies ORDER BY id")).fetchall()
            company_ids = [row[0] for row in rows]

        if not company_ids:
            print(_yellow("No companies found. Nothing to migrate."))
            return

        print(f"  Companies to process: {company_ids}")

        grand_stats = {
            "migrated": 0,
            "would_migrate": 0,
            "already_migrated": 0,
            "skipped": 0,
            "errors": 0,
        }

        for cid in company_ids:
            try:
                result = migrate_company(db, cid, dry_run)
                for key in grand_stats:
                    grand_stats[key] += result["stats"].get(key, 0)

                if not dry_run:
                    db.commit()
                    print(_green(f"\n  [OK] Company {cid} committed successfully."))
                else:
                    db.rollback()
                    print(_cyan(f"\n  [INFO] Company {cid} dry-run complete - no changes committed."))

            except Exception as exc:
                db.rollback()
                grand_stats["errors"] += 1
                print(_red(f"\n  ❌ Company {cid} FAILED: {exc}"))
                print(_red("     Transaction rolled back. Continuing with next company..."))

        # Summary
        print("\n" + "=" * 70)
        print(_bold("  MIGRATION SUMMARY"))
        print("=" * 70)
        if dry_run:
            print(f"  Would migrate  : {grand_stats['would_migrate']}")
        else:
            print(f"  Migrated       : {_green(str(grand_stats['migrated']))}")
        print(f"  Already done   : {grand_stats['already_migrated']}  (skipped — idempotent)")
        print(f"  Skipped        : {grand_stats['skipped']}  (no matching asset type)")
        print(f"  Errors         : {_red(str(grand_stats['errors'])) if grand_stats['errors'] else '0'}")
        print("=" * 70 + "\n")

        if grand_stats["errors"] > 0:
            sys.exit(1)

    finally:
        db.close()


# ── CLI entry point ─────────────────────────────────────────────────────────────

def main():
    parser = argparse.ArgumentParser(
        description="Migrate legacy asset records to the Universal Asset schema (Phase 10).",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  python migrate_to_universal_assets.py --dry-run
  python migrate_to_universal_assets.py --dry-run --company-id 1
  python migrate_to_universal_assets.py --execute
  python migrate_to_universal_assets.py --execute --company-id 2
        """,
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--dry-run",
        action="store_true",
        help="Preview migration without writing any data. Safe to run anytime.",
    )
    mode.add_argument(
        "--execute",
        action="store_true",
        help="Perform the actual migration. Each company is committed independently.",
    )
    parser.add_argument(
        "--company-id",
        type=int,
        default=None,
        metavar="ID",
        help="Migrate only this company (optional; default: all companies).",
    )

    args = parser.parse_args()
    run_migration(
        company_id=args.company_id,
        dry_run=args.dry_run,
    )


if __name__ == "__main__":
    main()
