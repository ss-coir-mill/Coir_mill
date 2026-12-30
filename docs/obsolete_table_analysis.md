# Obsolete & Complete 97-Object Classification Report

**Methodology:** Every single object (`96` base tables + `1` SQL view `organisations` = `97` objects) in `u528000132_ssms_db` was cross-checked against:
1. Live row counts (`2026-12-30T05:29:29Z` audit & `2026-12-30T07:19:22Z` dump).
2. SQLAlchemy definitions (`backend/models.py` 80 tables, unused `backend/models2.py` 29 tables, `backend/models_assets.py` 15 tables).
3. Alembic versions (`backend/alembic/versions/*.py`, notably `c9d3e5f2a1b4` and `e2f3a4b5c6d7`) & `backend/schema_reconciler.py`.
4. All runtime backend files (`routers/*.py`, `services/*.py`, `crud.py`, `auth.py`, `rbac.py`) and Flutter client references (`frontend/lib/**/*.dart`).

> [!IMPORTANT]
> Why did previously "retired" tables come back after `c9d3e5f2a1b4` (`2026-11-02`)? Because `models.py` retained the legacy ORM classes and `schema_reconciler.py` executes `models.Base.metadata.create_all(bind=engine)`, automatically recreating any dropped table whose ORM model remains in `models.py`! Dropping legacy tables WITHOUT first removing their dead ORM classes from `models.py` + `models2.py` + `SYNC_TABLES` will simply cause them to be recreated again.

---

## Summary Counts Across All 97 Database Objects

| Classification | Count | Row Count Sum | Action Posture |
|---|---:|---:|---|
| **ACTIVE** | 50 | 5,598 | **KEEP — Actively used in production** |
| **SHARED SYSTEM** | 4 | 449 | **KEEP — Global RBAC / migrations / view** (`alembic_version`, `organisations` view, `permissions`, `audit_logs` mixed) |
| **PLANNED** | 12 | 0 | **KEEP — Implemented models/services awaiting runtime usage or Alembic head catch-up** |
| **LEGACY** | 7 | 0 | **HOLD / RETIRE AFTER CODE DETACH** — Still referenced by active `SYNC_TABLES` / `dashboard_router` / Flutter offline SQLite |
| **OBSOLETE CANDIDATE** | 23 | 0 | **RETIRE IN PHASED CLEANUP** — Superseded by `universal_assets` / `user_roles`; `0` rows everywhere |
| **UNUSED / UNCONFIRMED** | 1 | 0 | **INSPECT WITH OWNER** (`unit_configs` — `0` rows, `5` backend refs, `1` Flutter ref) |
| **Total Objects** | **97** | *(5,602 audit / 5,609 dump)* | *(Note: `organisations` is a 5-row VIEW over `organizations`, excluded from base row total)* |

---

## Complete Object-by-Object Audit (All 97 Objects)

| # | Object Name | Type | Rows | SQLAlchemy Model | Backend Refs | Frontend Refs | Classification | Notes & Dependency Evidence |
|---:|---|---|---:|---:|---:|---:|---|---|
| 1 | `accounts` | TABLE | 6 | `models.py` | 48 | 27 | **ACTIVE** | Payment accounts (`Petty Cash`, `Indian Bank`, etc.) |
| 2 | `alembic_version` | TABLE | 1 | *(Alembic)* | 2 | 0 | **SHARED SYSTEM** | Schema migration version tracker (`d1e2f3a4b5c6`) |
| 3 | `app_configurations` | TABLE | 191 | `models.py` | 21 | 5 | **ACTIVE** | Global format settings, Payment Modes, Designations, Employee Types, Ledger Categories |
| 4 | `assets` | TABLE | 0 | `models.py` *(dup in `models2`)* | 29 | 31 | **LEGACY** | Legacy asset master superseded by `universal_assets`; still referenced in Flutter offline DB & sync |
| 5 | `asset_documents` | TABLE | 0 | `models.py` | 3 | 2 | **OBSOLETE CANDIDATE** | Superseded by `universal_asset_documents`; 0 rows; only legacy sync/cascade refs |
| 6 | `asset_document_blobs` | TABLE | 4 | `models_assets.py` | 7 | 1 | **ACTIVE** | Binary storage for `universal_asset_documents` (`document_id` FK) |
| 7 | `asset_document_notifications` | TABLE | 0 | `models_assets.py` | 3 | 0 | **PLANNED** | Document expiry notification tracking in Universal Assets |
| 8 | `asset_document_requirements` | TABLE | 34 | `models_assets.py` | 4 | 2 | **ACTIVE** | Configurable document requirements per asset category |
| 9 | `asset_expenses` | TABLE | 0 | `models.py` | 4 | 2 | **OBSOLETE CANDIDATE** | Superseded by `asset_maintenance_records` (`models_assets.py`) |
| 10 | `asset_expense_parts` | TABLE | 0 | `models.py` | 3 | 2 | **OBSOLETE CANDIDATE** | Child of obsolete `asset_expenses` |
| 11 | `asset_field_definitions` | TABLE | 117 | `models_assets.py` | 9 | 0 | **ACTIVE** | Universal Asset custom fields per category |
| 12 | `asset_field_values` | TABLE | 0 | `models_assets.py` | 9 | 0 | **PLANNED** | Active schema for per-asset custom EAV values (`universal_assets.custom_fields_json` / EAV) |
| 13 | `asset_legacy_mappings` | TABLE | 0 | `models_assets.py` | 2 | 0 | **OBSOLETE CANDIDATE** | One-time migration map (`migrate_to_universal_assets.py`); 0 legacy assets exist |
| 14 | `asset_lookup_fields` | TABLE | 110 | `models_assets.py` | 7 | 0 | **ACTIVE** | Central field lookup library (`106` global + `4` Org `100000`) |
| 15 | `asset_maintenance` | TABLE | 0 | `models.py` | 6 | 3 | **OBSOLETE CANDIDATE** | Old pre-universal maintenance table (superseded by `asset_maintenance_records`) |
| 16 | `asset_maintenance_particulars` | TABLE | 4 | `models_assets.py` | 7 | 0 | **ACTIVE** | *(Reused name!)* Actively stores Universal Asset maintenance line items |
| 17 | `asset_maintenance_parts` | TABLE | 0 | `models.py` | 3 | 2 | **OBSOLETE CANDIDATE** | Old child of `asset_maintenance` (note `asset_maintenance_particulars` replaced it) |
| 18 | `asset_maintenance_payments` | TABLE | 4 | `models_assets.py` | 9 | 0 | **ACTIVE** | *(Reused name!)* Actively stores Universal Asset maintenance payment vouchers |
| 19 | `asset_maintenance_records` | TABLE | 4 | `models_assets.py` | 12 | 0 | **ACTIVE** | *(Reused name!)* Actively stores Universal Asset maintenance headers |
| 20 | `asset_sections` | TABLE | 30 | `models_assets.py` | 6 | 0 | **ACTIVE** | Universal Asset form sections |
| 21 | `asset_types` | TABLE | 12 | `models_assets.py` | 13 | 0 | **ACTIVE** | Asset categories (`8` system + `4` Org `100000`) |
| 22 | `asset_type_versions` | TABLE | 25 | `models_assets.py` | 3 | 0 | **ACTIVE** | Category schema versioning |
| 23 | `attendances` | TABLE | 490 | `models.py` | 19 | 5 | **ACTIVE** | Daily attendance log (`SS Coir Mill`) |
| 24 | `audit_chain_heads` | TABLE | 0 | `models.py` | 4 | 0 | **PLANNED** | Phase 2 SHA-256 tamper-evident log anchor (Alembic `e2f3a4b5c6d7` governance sealing script) |
| 25 | `audit_logs` | TABLE | 866 | `models.py` | 12 | 2 | **ACTIVE** | Activity History & System Audit Trail (`742` SS Group + `24` system/SS Coir + `100` test artifacts) |
| 26 | `clients` | TABLE | 13 | `models.py` | 20 | 6 | **ACTIVE** | Party Management customer master linked to `invoices.client_id` |
| 27 | `companies` | TABLE | 4 | `models.py` | 49 | 24 | **ACTIVE** | Tenant company registry (`100008, 100009` prod; `301, 302` test) |
| 28 | `daily_ledger_balances` | TABLE | 0 | `models.py` | 5 | 0 | **PLANNED** | Level-5 daily lock & closing snapshot cache (`common_account_service` FK check active) |
| 29 | `employees` | TABLE | 29 | `models.py` | 30 | 17 | **ACTIVE** | Employee master (`SS Coir Mill`) |
| 30 | `expenses` | TABLE | 0 | `models.py` | 12 | 13 | **LEGACY** | Legacy standalone Expenses module replaced by Daily Ledger + Maintenance; still in `SYNC_TABLES` / Flutter |
| 31 | `expense_attachments` | TABLE | 0 | `models.py` | 4 | 1 | **OBSOLETE CANDIDATE** | Child of legacy `expenses` |
| 32 | `expense_cost_fields` | TABLE | 0 | `models.py` | 3 | 2 | **OBSOLETE CANDIDATE** | Child config of legacy `expenses` |
| 33 | `expense_cost_items` | TABLE | 0 | `models.py` | 4 | 1 | **OBSOLETE CANDIDATE** | Child items of legacy `expenses` |
| 34 | `expense_types` | TABLE | 0 | `models.py` | 3 | 2 | **OBSOLETE CANDIDATE** | Master categories for legacy `expenses` |
| 35 | `factory_assets` | TABLE | 0 | `models.py` | 6 | 2 | **OBSOLETE CANDIDATE** | Legacy factory asset register superseded by `universal_assets` |
| 36 | `factory_maintenance_particulars` | TABLE | 0 | `models.py` | 3 | 1 | **OBSOLETE CANDIDATE** | Child of legacy `factory_assets` |
| 37 | `factory_maintenance_records` | TABLE | 0 | `models.py` | 4 | 2 | **OBSOLETE CANDIDATE** | Child of legacy `factory_assets` |
| 38 | `financial_periods` | TABLE | 1 | `models.py` | 4 | 0 | **ACTIVE** | Financial Periods & Balances (`company_id = 100008`) |
| 39 | `gst_customers` | TABLE | 26 | `models.py` | 7 | 3 | **ACTIVE** | GST customer snapshot/master (`14` in Coir Mill, `12` in SS Exports) |
| 40 | `gst_invoices` | TABLE | 13 | `models.py` | 19 | 7 | **ACTIVE** | Production GST Sales Invoices (`INV/2612/...`, linked via `sale_id` to `invoices`) |
| 41 | `gst_invoice_items` | TABLE | 13 | `models.py` | 11 | 2 | **ACTIVE** | GST invoice line items |
| 42 | `holidays` | TABLE | 0 | `models.py` | 7 | 3 | **PLANNED** | Active HR Holidays feature (`hr_router.py`); company currently has 0 holidays entered |
| 43 | `idempotency_keys` | TABLE | 0 | `models.py` | 1 | 0 | **PLANNED** | Phase 2 API replay guard (`governance_guard.py`; currently relies mostly on app cache/table) |
| 44 | `inventory_ledger` | TABLE | 161 | `models.py` | 10 | 2 | **ACTIVE** | Stock movement audit ledger (`SS Coir Mill`) |
| 45 | `invoices` | TABLE | 13 | `models.py` | 29 | 21 | **ACTIVE** | Sales Orders / Invoices paired with `gst_invoices` |
| 46 | `invoice_items` | TABLE | 13 | `models.py` | 16 | 2 | **ACTIVE** | Sales Order line items |
| 47 | `invoice_payments` | TABLE | 17 | `models.py` | 5 | 2 | **ACTIVE** | Unified Purchase & Sales invoice payments ledger |
| 48 | `in_app_notifications` | TABLE | 37 | `models.py` | 2 | 0 | **ACTIVE** | Redesigned Trakly Notification Center (`inapp_notification_service.py`) |
| 49 | `in_app_notification_user_states` | TABLE | 5 | `models.py` | 2 | 0 | **ACTIVE** | Per-user read/archived state for `in_app_notifications` |
| 50 | `in_app_notification_watermarks` | TABLE | 1 | `models.py` | 2 | 0 | **ACTIVE** | Per-user unseen count watermark |
| 51 | `job_types` | TABLE | 20 | `models.py` | 9 | 2 | **ACTIVE** | Piece-rate job work types (`13` Coir Mill, `7` SS Exports) |
| 52 | `job_work_entries` | TABLE | 25 | `models.py` | 11 | 3 | **ACTIVE** | Logged job work records (`SS Coir Mill`) |
| 53 | `notifications` | TABLE | 0 | `models.py` | 10 | 15 | **LEGACY** | Older multi-channel dispatch/push table (`notification_router.py`); superseded for UI by `in_app_notifications`, kept active for external dispatch hooks |
| 54 | `notification_action_configs` | TABLE | 40 | `models.py` | 1 | 0 | **ACTIVE** | Admin toggles controlling which module actions fire notifications (`Org 100000`) |
| 55 | `notification_delivery_attempts` | TABLE | 0 | `models.py` | 2 | 0 | **PLANNED** | External push/email/SMS delivery retry log (`notification_provider_service.py`) |
| 56 | `notification_providers` | TABLE | 0 | `models.py` | 2 | 0 | **PLANNED** | Configured external provider credentials (`notification_router.py`) |
| 57 | `notification_provider_audits` | TABLE | 0 | `models.py` | 2 | 0 | **PLANNED** | Provider configuration change audit log |
| 58 | `notification_provider_health` | TABLE | 0 | `models.py` | 1 | 0 | **PLANNED** | Background health-check state (`SSMS_ENABLE_NOTIFICATION_SCHEDULER`) |
| 59 | `notification_provider_outage_logs` | TABLE | 0 | `models.py` | 1 | 0 | **PLANNED** | Provider outage incident history |
| 60 | `organisations` | **VIEW** | *(5)* | *(SQL View)* | 8 | 9 | **SHARED SYSTEM** | Compatibility view over `organizations` exposing `id, name, status` |
| 61 | `organizations` | TABLE | 5 | `models.py` | 28 | 9 | **ACTIVE** | Master Tenant Organisation registry (`SS Group` + 4 test orgs) |
| 62 | `other_parties` | TABLE | 1 | `models.py` | 7 | 0 | **ACTIVE** | Party Management → Other Parties (`Mrs.V M` in `100008`) |
| 63 | `payrolls` | TABLE | 44 | `models.py` | 28 | 7 | **ACTIVE** | Employee payroll settlements (`SS Coir Mill`) |
| 64 | `period_closing_snapshots` | TABLE | 0 | `models.py` | 1 | 0 | **PLANNED** | Populated when closing a Financial Period (`financial_periods` 1st period still `Open`) |
| 65 | `period_opening_balances` | TABLE | 31 | `models.py` | 5 | 0 | **ACTIVE** | Party/Account opening balances for Financial Period `1` |
| 66 | `period_opening_balance_audits` | TABLE | 42 | `models.py` | 2 | 0 | **ACTIVE** | Change audit history for Financial Period opening balances |
| 67 | `permissions` | TABLE | 443 | `models.py` | 36 | 20 | **SHARED SYSTEM** | Central RBAC permission catalog (`permission_registry.py`) |
| 68 | `products` | TABLE | 7 | `models.py` | 23 | 12 | **ACTIVE** | Inventory product catalog (`SS Coir Mill`) |
| 69 | `product_entries` | TABLE | 12 | `models.py` | 14 | 2 | **ACTIVE** | Production output entries (`SS Coir Mill`) |
| 70 | `product_sub_types` | TABLE | 2 | `models.py` | 6 | 2 | **ACTIVE** | Product sub-categories (`SS Coir Mill`) |
| 71 | `product_types` | TABLE | 8 | `models.py` | 10 | 3 | **ACTIVE** | Product categories (`4` Coir Mill, `4` SS Exports) |
| 72 | `purchase_invoices` | TABLE | 0 | `models.py` | 11 | 3 | **ACTIVE** | Modern Purchase Invoices module (`audit_logs` proves `6..9` existed before deletion; currently 0 live rows) |
| 73 | `purchase_invoice_items` | TABLE | 0 | `models.py` | 6 | 1 | **ACTIVE** | Line items for `purchase_invoices` |
| 74 | `ratio_configs` | TABLE | 4 | `models.py` | 10 | 2 | **ACTIVE** | Production conversion ratio rules |
| 75 | `raw_material_purchases` | TABLE | 0 | `models.py` | 24 | 4 | **LEGACY** | Earlier purchase table; still referenced by `dashboard_router` & `purchase_invoices.purchase_id` FK |
| 76 | `recycle_bin_items` | TABLE | 160 | `models.py` | 2 | 0 | **ACTIVE** | Soft-delete recovery & undo store (`159` Coir Mill, `1` SS Exports) |
| 77 | `roles` | TABLE | 18 | `models.py` | 32 | 14 | **ACTIVE** | System/Org/Company RBAC roles (`11` system/SS Group + `7` Org `301`) |
| 78 | `role_permissions` | TABLE | 1842 | `models.py` | 16 | 2 | **ACTIVE** | Role-to-permission assignments |
| 79 | `spare_parts` | TABLE | 0 | `models.py` | 7 | 2 | **LEGACY** | Legacy inventory spare parts (`asset_maintenance_particulars.spare_part_id` FK still points here!) |
| 80 | `spare_part_categories` | TABLE | 0 | `models.py` | 3 | 2 | **OBSOLETE CANDIDATE** | Legacy spare part categories (`0` rows, no active router workflow) |
| 81 | `stock_adjustments` | TABLE | 1 | `models.py` | 5 | 2 | **ACTIVE** | Inventory adjustment & reversal records (`SS Coir Mill`) |
| 82 | `stored_media_blobs` | TABLE | 5 | `models.py` | 2 | 0 | **ACTIVE** | Persistent DB BLOB store for avatars, logos, ledger attachments (`11` rows at `07:19Z`) |
| 83 | `transactions` | TABLE | 184 | `models.py` | 38 | 18 | **ACTIVE** | Core Daily Ledger journal (`179` Coir Mill, `5` SS Exports) |
| 84 | `unit_configs` | TABLE | 0 | `models.py` | 5 | 1 | **UNUSED / UNCONFIRMED** | Unit conversion config table (`0` rows, legacy `SYNC_TABLES`; `app_configurations` holds `Unit of Measurement` instead). Verify before retiring. |
| 85 | `universal_assets` | TABLE | 11 | `models_assets.py` | 19 | 4 | **ACTIVE** | Modern Universal Asset Register (`SS Coir Mill`) |
| 86 | `universal_asset_documents` | TABLE | 4 | `models_assets.py` | 12 | 0 | **ACTIVE** | Asset document metadata (`SS Coir Mill`) |
| 87 | `users` | TABLE | 13 | `models.py` | 57 | 25 | **ACTIVE** | Platform user accounts (`4` System/SS Group + `2` test users in SS Group + `7` Org `301` test users) |
| 88 | `user_mfa_credentials` | TABLE | 0 | `models.py` | 0 | 0 | **PLANNED** | Alembic `e2f3a4b5c6d7` TOTP MFA storage (`services/mfa_service.py` built; router wiring pending) |
| 89 | `user_permission_overrides` | TABLE | 0 | `models.py` | 3 | 0 | **PLANNED** | Per-user allow/deny RBAC overrides (`rbac.py`, `role_router.py`) |
| 90 | `user_roles` | TABLE | 11 | `models.py` | 23 | 4 | **ACTIVE** | User-to-role org/company scoped assignments |
| 91 | `vehicles` | TABLE | 0 | `models.py` | 16 | 7 | **LEGACY** | Legacy vehicle master superseded by `universal_assets`; still in `SYNC_TABLES` / Flutter |
| 92 | `vehicle_documents` | TABLE | 0 | `models.py` | 5 | 2 | **OBSOLETE CANDIDATE** | Child of legacy `vehicles` |
| 93 | `vehicle_maintenance_documents` | TABLE | 0 | `models.py` | 3 | 2 | **OBSOLETE CANDIDATE** | Child of legacy `vehicles` |
| 94 | `vehicle_maintenance_particulars` | TABLE | 0 | `models.py` | 3 | 1 | **OBSOLETE CANDIDATE** | Child of legacy `vehicles` |
| 95 | `vehicle_maintenance_records` | TABLE | 0 | `models.py` | 4 | 3 | **OBSOLETE CANDIDATE** | Child of legacy `vehicles` |
| 96 | `vendors` | TABLE | 2 | `models.py` | 26 | 10 | **ACTIVE** | Supplier master (`VM`, `VKS` in `SS Coir Mill`) |
| 97 | `wage_records` | TABLE | 423 | `models.py` | 21 | 3 | **ACTIVE** | Advances & daily salary adjustment ledger (`SS Coir Mill`) |

*(Also verified: **3 Alembic `e2f3a4b5c6d7` governance tables** — `record_verifications`, `record_unlock_grants`, `financial_amendments` — exist in Alembic migration `e2f3a4b5c6d7` and are queried defensively by `services/governance_guard.py`, `services/governance_state.py`, and `routers/governance_router.py`, yet are **NOT present** in live MariaDB because `alembic_version` is still `d1e2f3a4b5c6` and they lack SQLAlchemy models in `models.py`!)*
