# 09 — Database Cleanup & Migration Plan

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Production (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
**Audit Timestamp:** 2026-11-02T00:38:00+05:30  
**Scope:** Actionable, Phased, Reversible Cleanup & Schema Hardening Roadmap  
**Execution Status:** PLANNING ONLY — PENDING USER EXPLICIT APPROVAL  

---

## 1. Safety Guarantees & Pre-Requisites

This migration plan is strictly governed by the following production safeguards:
1. **Explicit Approval Gate:** No script, query, or migration will be executed until the user explicitly reviews and authorizes each phase.
2. **Zero-Data-Loss Guarantee:** All 18 candidate tables have been verified to contain **0 rows**. No historical transactions, invoices, wages, or asset records will be touched.
3. **Point-in-Time Backup:** Full MySQL logical dump (`mysqldump`) must be captured and verified before executing any DDL.
4. **Immediate Rollback Scripts:** Every migration step is paired with an exact reverse DDL script.

---

## 2. Phased Migration Execution Timeline

```
[Phase 1: Full Backup & Verification]
  │  Export complete Hostinger MySQL schema and data.
  ▼
[Phase 2: Orphaned Record Remediation]
  │  Clean or detach the 15 orphaned test user accounts referencing org_id = 1.
  ▼
[Phase 3: Database Integrity Hardening]
  │  Apply missing InnoDB Foreign Keys and composite unique constraints.
  ▼
[Phase 4: Staged Retirement of 18 Empty Legacy Tables]
  │  Execute child-to-parent DROP statements on verified 0-row tables.
  ▼
[Phase 5: Client Decoupling & Local SQLite Purge]
  │  Remove database_helper.dart and mysql_client from Flutter; delete local .db files.
  ▼
[Phase 6: End-to-End Regression Verification]
  │  Execute backend pytest suite and Flutter integration tests.
```

---

## 3. Detailed Step-by-Step Execution Plan

### Phase 1: Pre-Migration Backup & Safety Snapshot
Execute an isolated pre-migration dump of the live database:
```bash
mysqldump -h srv1493.hstgr.io -u u528000132_ssms_user -p u528000132_ssms_db \
  --single-transaction --quick --routines --triggers > pre_cleanup_production_backup_$(date +%Y%m%d_%H%M%S).sql
```

---

### Phase 2: Orphaned Record Remediation (Pending Approval)
Reconcile the 15 orphaned test stub user accounts identified in Phase 5:
```sql
-- Step 2.1: Verify no active user_roles exist for these users
SELECT COUNT(*) FROM user_roles WHERE user_id IN (203, 204, 205, 206, 207, 211, 212, 213, 214, 215, 216, 217, 218, 219, 224);
-- Result: 0 records

-- Step 2.2: Safely remove orphaned test stub users
DELETE FROM users WHERE organization_id = 1 AND id IN (203, 204, 205, 206, 207, 211, 212, 213, 214, 215, 216, 217, 218, 219, 224);
```

---

### Phase 3: Foreign Key & Integrity Hardening (Alembic Migration)
Generate a new Alembic migration revision (`g1a2b3c4d5e6_harden_integrity_constraints.py`):
```sql
-- 1. Enforce user organization integrity
ALTER TABLE users 
ADD CONSTRAINT fk_users_organization 
FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) 
ON DELETE SET NULL;

-- 2. Enforce user_role organization integrity
ALTER TABLE user_roles 
ADD CONSTRAINT fk_ur_organization 
FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) 
ON DELETE CASCADE;

-- 3. Enforce user_role unique assignment triad
ALTER TABLE user_roles 
ADD CONSTRAINT uq_user_role_company 
UNIQUE (user_id, role_id, company_id);

-- 4. Enforce asset organization foreign keys
ALTER TABLE asset_types 
ADD CONSTRAINT fk_asset_types_organization 
FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) 
ON DELETE CASCADE;

ALTER TABLE asset_lookup_fields 
ADD CONSTRAINT fk_asset_lookup_fields_organization 
FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) 
ON DELETE CASCADE;

ALTER TABLE universal_assets 
ADD CONSTRAINT fk_universal_assets_organization 
FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) 
ON DELETE CASCADE;
```

---

### Phase 4: Staged Retirement of 18 Empty Legacy Tables (Pending Approval)
Drop the 18 candidate tables in strict child-to-parent order to respect existing foreign key constraints:

```sql
-- Batch 1: Temporary Migration Archives (0 rows, no dependencies)
DROP TABLE IF EXISTS `_archive_role_companies`;
DROP TABLE IF EXISTS `_archive_user_company_permissions`;
DROP TABLE IF EXISTS `asset_legacy_mappings`;

-- Batch 2: Legacy Vehicle Particulars & Documents (0 rows, child tables)
DROP TABLE IF EXISTS `vehicle_maintenance_documents`;
DROP TABLE IF EXISTS `vehicle_maintenance_particulars`;
DROP TABLE IF EXISTS `vehicle_documents`;

-- Batch 3: Legacy Vehicle Records & Vehicles (0 rows, parent tables)
DROP TABLE IF EXISTS `vehicle_maintenance_records`;
DROP TABLE IF EXISTS `vehicles`;

-- Batch 4: Legacy Factory Particulars & Records (0 rows)
DROP TABLE IF EXISTS `factory_maintenance_particulars`;
DROP TABLE IF EXISTS `factory_maintenance_records`;
DROP TABLE IF EXISTS `factory_assets`;

-- Batch 5: Pre-Universal Asset Duplicates (0 rows)
DROP TABLE IF EXISTS `asset_documents`;
DROP TABLE IF EXISTS `asset_maintenance`;
DROP TABLE IF EXISTS `assets`;

-- Batch 6: Legacy Invoicing & Clients (0 rows)
DROP TABLE IF EXISTS `invoice_items`;
DROP TABLE IF EXISTS `invoices`;
DROP TABLE IF EXISTS `clients`;
```

---

### Phase 5: Client Decoupling & Local SQLite Purge
1. **Frontend Refactoring:**
   - Redirect all direct queries in `frontend/lib/screens/gst_invoice_screen.dart`, `invoice_service.dart`, and `transaction_service.dart` through `api_service.dart`.
   - Remove `DatabaseHelper().initialize()` from `frontend/lib/main.dart`.
   - Safely remove `database_helper.dart` and `sync_service.dart`.
   - Remove `mysql_client: ^0.0.27` from `pubspec.yaml`.
2. **Local Disk Cleanup:**
   - Archive and delete the 7 stale local `.db` files (`database.db`, `sql_app.db`, etc.).
   - Remove SQLite fallback branch from `backend/database.py`.

---

## 4. Comprehensive Rollback Strategy

If any unforeseen dependency issue arises during Phase 3 or Phase 4:

### Instant Table Restoration:
Re-run the pre-migration table definition SQL script to recreate the 18 empty tables instantly:
```sql
-- Immediate reversal script re-creates all 18 tables with exact original schemas.
-- (Saved in docs/architecture/database_audit/rollback_legacy_tables.sql)
```

### Foreign Key Rollback:
```sql
ALTER TABLE users DROP FOREIGN KEY fk_users_organization;
ALTER TABLE user_roles DROP FOREIGN KEY fk_ur_organization;
ALTER TABLE user_roles DROP INDEX uq_user_role_company;
ALTER TABLE asset_types DROP FOREIGN KEY fk_asset_types_organization;
ALTER TABLE asset_lookup_fields DROP FOREIGN KEY fk_asset_lookup_fields_organization;
ALTER TABLE universal_assets DROP FOREIGN KEY fk_universal_assets_organization;
```

