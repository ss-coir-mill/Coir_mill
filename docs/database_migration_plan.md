# Trakly Phased Database Migration & Hardening Plan

**Target Environment:** `u528000132_ssms_db` (Hostinger MariaDB)  
**Precondition:** **Zero production DDL/DML executes until explicit Phase 5 approval.** All changes must first pass against a restored working copy (`c:\ssms\db_full_backup_20261230\working_copy\u528000132_ssms_db_full.sql`) and automated test suite.

---

## Phase 1 — Approved Test-Data Cleanup (Pre-Validated, Zero Genuine Data Impact)

**Goal:** Remove verified automated-test organisations (`Granular Test Org`, `OrgA 976a2e`, `OrgB 976a2e`, `OrgC f33ee0`) and their child config/RBAC rows without affecting `SS Group` (`100000`), `SS Coir Mill` (`company_id = 100008`), or `SS Exports` (`company_id = 100009`).

1. **Snapshot verification pre-check:** Re-confirm `organizations` count = `5`, `SS Group` business rows unchanged, `FOREIGN_KEY_CHECKS = 1` enabled (NEVER disable FK checks!).
2. **Execute Tier A Transaction (strict child-to-parent SQL inside single transaction):**
   - `DELETE FROM app_configurations WHERE company_id IN (301, 302);` (expected `15` rows)
   - `DELETE FROM user_roles WHERE user_role_id IN (103369, 103370, 103371, 103372, 103373) AND company_id IN (301, 302);` (expected `5` rows)
   - `DELETE FROM role_permissions WHERE role_id IN (100120, 100121, 100122, 100123, 100124, 100125, 100126);` (expected `2` rows)
   - `DELETE FROM users WHERE id IN (1000060, 1000061, 1000062, 1000063, 1000064, 1000065, 1000066) AND organization_id = 301;` (expected `7` rows)
   - `DELETE FROM roles WHERE id IN (100120, 100121, 100122, 100123, 100124, 100125, 100126) AND organization_id = 301;` (expected `7` rows)
   - `DELETE FROM companies WHERE id IN (301, 302) AND organization_id = 301;` (expected `2` rows)
   - `DELETE FROM organizations WHERE organization_id IN (301, 100008, 100009, 100015);` (expected `4` rows — note **primary key `organization_id`, NOT `companies.id`!**)
3. **Optional Tier B / Tier C (ONLY if separately authorized):**
   - Export all `100` test-artifact `audit_logs` rows (`3` test org/user + `70` orphan org IDs `100002..100102` + `27` automated EUR format test toggles) to immutable JSON archive before any optional deletion.
   - Decide on `users.id IN (1000028, 1000029)` (`test_company_staff`, `test_read_only_user` inside `SS Coir Mill` `100008`) — prefer `UPDATE users SET is_active = 0, status = 'Inactive'` first, or explicit delete if confirmed.
   - Decide on `roles.id = 100119` (`ROLE_SYS_UNASSIGNED` + `187` `role_permissions` rows, `0` users).
4. **Post-Cleanup Verification:** Verify `SS Group` (`100000`), `SS Coir Mill` (`100008`), `SS Exports` (`100009`), all `5,562` remaining operational rows, `transactions`, `payrolls`, `invoices`, `gst_invoices`, and blobs are 100% intact.

---

## Phase 2 — Multi-Organisation Isolation & Authorization Fixes (Code + Non-Destructive Schema Sync)

**Goal:** Eliminate cross-organisation authorization bypasses and shared-DB query leaks while preserving all existing endpoints and IDs.

1. **Fix `auth.get_current_company_id` & `tenant_db_manager.py`:**
   - Remove `current_user.role in ("SuperAdmin", "Owner")` global bypass for `"Owner"` and remove hardcoded IDs `(1, 16, 101)` in favor of authoritative `is_global_admin == True` + system-scoped `user_roles` check.
2. **Harden `/sync/query`, `/sync/raw-query`, `/sync/insert`, `/sync/update`, `/sync/delete`:**
   - Enforce table allowlist (`SYNC_TABLES` + explicit read-only metadata views), block cross-tenant SQL injection / unconstrained `SELECT` in `/sync/raw-query` (or restrict `/sync/raw-query` to Global SuperAdmin / rewrite all Flutter calls to typed REST endpoints + auto-injected `company_id = :comp`).
3. **Eliminate unintended `OR company_id IS NULL` fallbacks:**
   - Remove `OR company_id IS NULL` from all operational/master queries (`clients`, `vendors`, `other_parties`, `employees`, `invoices`, `transactions`, `products`, `gst_customers`, `payrolls`), keeping it ONLY where explicitly documented for `scope = 'system'` lookups (`app_configurations`, `asset_types`, `asset_lookup_fields`).
4. **Normalize `companies.organisation_id` vs `companies.organization_id` safely (zero column drop yet):**
   - Backfill `UPDATE companies SET organisation_id = organization_id WHERE organisation_id IS NULL AND organization_id IS NOT NULL;` so dual-column queries (`audit_router`, `role_router`) never miss rows, and standardize backend queries to resolve `organization_id` consistently.
5. **Convert direct `database.get_db` tenant routers to `get_tenant_db` / `get_registry_db`:**
   - `asset_config_router.py`, `asset_router.py`, `asset_maintenance_router.py`, `asset_report_router.py`, `dashboard_router.py`, `inapp_notification_router.py`, `notification_router.py`.
6. **Fix `_execute_company_cascade_deletion` (`organisation_router.py`)** to match actual table names (`asset_maintenance_records`, `asset_field_values`) and cover newer Phase 2/Financial Period/Party/Notification/Blob child tables.

---

## Phase 3 — Reconcile Alembic Head & Code Cleanup (Before Retiring Dead Tables)

**Goal:** Resolve why `models2.py` and dead ORM models keep recreating retired tables, and align `alembic_version` safely (`d1e2f3a4b5c6` -> unified head).

1. **Quarantine/remove `backend/models2.py`** (0 imports anywhere in repository; pure duplicate of subset of `models.py`).
2. **Detach `LEGACY` references from runtime code (`SYNC_TABLES` & `frontend/lib/services/database_helper.dart` & `dashboard_router.py`):**
   - Keep `raw_material_purchases`, `purchase_invoices`, `notifications`, `unit_configs`, `holidays` untouched.
   - Audit `assets`, `vehicles`, `expenses`, `spare_parts` usage in offline SQLite (`database_helper.dart`) and remove unused legacy sync entries before touching DB tables.
3. **Create a safe, idempotent Alembic baseline sync migration** that reconciles `e2f3a4b5c6d7` (`record_verifications`, `record_unlock_grants`, `financial_amendments`) without dropping any non-empty tables, and stops `schema_reconciler.py` from auto-recreating retired tables on production (`SSMS_SKIP_STARTUP_DB_MUTATIONS=1` already protects prod).

---

## Phase 4 — Phased Obsolete Table Retirement (Only After Phase 3 Code Detach & Verification)

1. Remove dead ORM classes from `models.py` & `models_assets.py` for the **23 `OBSOLETE CANDIDATE`** tables (`asset_legacy_mappings`, `asset_documents`, `asset_expenses`, `asset_expense_parts`, `asset_maintenance`, `asset_maintenance_parts`, `factory_*` x3, `vehicle_*` x5, `expense_*` x4, `spare_part_categories`) AFTER verifying `SELECT COUNT(*) = 0` live and ZERO active imports/routes remain.
2. Rename/archive first (`RENAME TABLE old_tbl TO _retired_20261230_old_tbl`) for 1 release window **before** executing `DROP TABLE` (`0`-downtime compatibility guard).
3. Keep `clients`, `invoices`, `invoice_items`, `gst_customers`, `gst_invoices`, `gst_invoice_items`, `asset_maintenance_records`, `asset_maintenance_particulars`, `asset_maintenance_payments`, and `organisations` view **100% intact**.

---

## Phase 5 — Future Schema Standardization (Long-Term, Additive Compatibility)

1. **Composite Tenant Indexing:** Add `(company_id, created_at)` / `(organization_id, company_id)` indexes on high-growth tables (`transactions`, `attendances`, `wage_records`, `inventory_ledger`, `audit_logs`, `in_app_notifications`).
2. **Financial Precision & Date Types:** Add `DECIMAL(15,2)` / `DATE` shadow columns or execute batched maintenance-window conversion for `float` currency columns (`150` cols) and `varchar` date columns (`74` cols) after parsing and validating all existing formats (`dd/MM/yyyy` vs ISO timestamps in `gst_invoices.date` vs `invoices.date`).
3. **Orphan History Policy (`attendances` 45 rows, `wage_records` 12 rows):** Preserve intact as historical SS Coir Mill (`100008`) records; if a future FK audit requires valid employee parent rows, create archived placeholder employee stubs `[Archived Emp 88909..88927]` marked `is_active = 0` rather than deleting historical payroll/attendance evidence.

---

## Rollback & Verification Protocol

- **Pre-change gate:** Capture fresh `mysqldump --single-transaction` on VPS + verify SHA-256 checksums immediately before any migration.
- **Staging dry-run:** Execute Phases 1–4 against `c:\ssms\db_full_backup_20261230\working_copy\u528000132_ssms_db_full.sql` loaded in an isolated disposable test DB, then run full `pytest` + row-count & trial-balance diff.
- **Instant Rollback:** Every step uses either additive schema changes, table-rename staging (`_retired_*`), or single-transaction reversible `INSERT`/`mysqldump` restore from `immutable_original/u528000132_ssms_db_full.sql` (`7,806,530` bytes).
