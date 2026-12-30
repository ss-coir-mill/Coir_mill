# Multi-Organisation Architecture & Isolation Review

**Objective:** Ensure Trakly safely supports multiple independent Organisations, each with multiple Companies, shared or isolated databases, strict RBAC, isolated files/reports/notifications, and zero cross-tenant leakage.

---

## 1. Dual Schema Pattern: `organizations` Table vs `organisations` View & Dual Columns

- `organizations` (base table): PK `organization_id`, name `org_name`, `is_active` (`0/1`), format settings JSON.
- `organisations` (SQL `VIEW`): Aliases `organization_id AS id`, `org_name AS name`, `is_active` CASE `'Active'/'Inactive'`, **omits `date_format`, `currency_symbol`, `currency_code`, `format_preferences_json`**, and is read-only / non-insertable for complex operations if SQLite vs MySQL differs.
- **`companies` dual column bug:** `companies` defines BOTH `organization_id` (`INT`, populated with `301`, `100000`, FK to `organizations.organization_id`) AND `organisation_id` (`INT`, **`NULL` on all 4 live rows**!).
  - *Real bug verified in code:* Multiple routers filter strictly on `Company.organisation_id` without checking `Company.organization_id` (`routers/audit_router.py L62`, `routers/role_router.py L1269`, `routers/dashboard_router.py`), causing org-scoped queries to return empty company lists when `companies.organisation_id` is `NULL`!

---

## 2. CRITICAL Multi-Organisation Isolation & Authorization Gaps Found

### Finding 1 — Cross-Organisation Privilege Escalation in `auth.get_current_company_id` (`backend/auth.py L209`)
`get_current_company_id` grants unrestricted access to ANY `X-Company-ID` when:
```python
(current_user.role in ("SuperAdmin", "Owner")) or (current_user.id in (1, 16, 101))
```
- **Risk:** An **Organisation-level `Owner`** (or any user whose legacy `users.role` string is `'Owner'`) from Organisation B can send header `X-Company-ID: 100008` and read/write Organisation A's (`SS Group`'s) financial ledger, payroll, and invoices! *(In contrast, `tenant_db_manager.py L286` was tightened to allow only `is_global_admin + SuperAdmin/Admin`, though it still retains hardcoded IDs `(1, 16)`.)*
- **Fix:** Remove `Owner` from global bypass in `auth.py`, eliminate hardcoded IDs `(1, 16, 101)` once DB roles are verified, and unify `auth.get_current_company_id` to delegate company access checks to `tenant_db_manager.get_current_company`.

### Finding 2 — Unscoped Shared-DB Arbitrary SQL Endpoints (`/sync/query` & `/sync/raw-query` in `sync_router.py`)
- Both `/sync/query` (`L1045`) and `/sync/raw-query` (`L1102`) authenticate `current_user` and open a session via `X-Company-ID`, which resolves to the **shared central MariaDB** (`u528000132_ssms_db`) containing **ALL organisations and companies**.
- Neither endpoint enforces `WHERE company_id = :resolved_comp_id` or table/column RBAC! Any authenticated user can query `employees`, `transactions`, `invoices`, `users`, `stored_media_blobs`, or `organizations` across ALL tenants!
- Additionally, `/sync/insert`, `/sync/update`, `/sync/delete` allow client-supplied SQL `where` clauses where `company_id` is only filtered if passed or via client payloads unless strictly injected.

### Finding 3 — Widespread `OR company_id IS NULL` Data Leakage (100+ Occurrences Across 9 Routers)
Scanned across routers: `inventory_router.py` (`36`), `hr_router.py` (`27`), `product_type_router.py` (`15`), `ledger_router.py` (`9`), `sales_router.py` (`8`), `config_router.py` (`7`), `party_router.py` (`6`), `sync_router.py` (`5`), `vendor_router.py` (`3`), `governance_router.py` (`2`), `inapp_notification_router.py` (`2`).
- **Risk:** If any operational or config record (`employees`, `clients`, `vendors`, `products`, `transactions`, `app_configurations`) ever lands with `company_id IS NULL` in the shared DB, **every company in every organisation** can read and mutate it (`PUT /clients/{id}`, `GET /vendors/`, `GET /parties/other`).
- Only legitimate **System-level** templates (e.g., global `Product Type` / system `asset_types`) should ever use NULL company scoping, explicitly guarded by `scope = 'system'` rather than open `OR company_id IS NULL` on transactional/master tables!

### Finding 4 — Routers Bypassing `TenantDatabaseManager` via Direct `database.get_db`
| Router | Route Count | Uses `get_tenant_db` | Uses Direct `database.get_db` | Multi-DB Tenant Impact |
|---|---:|---:|---:|---|
| `asset_config_router.py` | 37 | 0 | **36** | **Broken if Org uses separate tenant DB** (queries central DB while assets/docs/maint belong to tenant DB!) |
| `asset_router.py` | 14 | 0 | **14** | Broken for separate tenant DBs |
| `asset_maintenance_router.py` | 9 | 0 | **9** | Broken for separate tenant DBs |
| `asset_report_router.py` | 6 | 0 | **6** | Broken for separate tenant DBs |
| `dashboard_router.py` | 3 | 0 | **3** | Broken for separate tenant DBs (`company-summary` reads central DB!) |
| `inapp_notification_router.py` | 10 | 0 | **10** | Queries `in_app_notifications` in central DB; note `asset_types`/`stored_media_blobs` org/company scoping |
| `notification_router.py` | 14 | 0 | **14** | Provider config & dispatch notifications bypass tenant DB scoping |
| `app_update_router.py` | 8 | 0 | **9** | Global system/audit log reads central DB (acceptable for system updates) |
| `auth_router.py` | 12 | 0 | **12** | Registry DB expected (`users`/`roles`), though `get_registry_db` is clearer |

### Finding 5 — Partial `organisation_id` Coverage Across Shared Tables & Cascade Deletion Bugs
- **`69` tenant tables** carry `company_id` only (`NO organisation_id`); only **`20` tables** store `organisation_id`/`organization_id`. In shared-DB mode (`u528000132_ssms_db`), adding `organisation_id` (or enforcing `JOIN companies` + composite `(organisation_id, company_id)` indexes) strengthens query isolation and prevents cross-org orphan leaks (`audit_logs` already had `70` orphaned `organisation_id` rows + `53` `NULL` rows).
- **`asset_document_blobs` (`0` tenant columns):** Contains `blob_data` with only `document_id` -> `universal_asset_documents`; relies entirely on `universal_asset_documents` join for company isolation. `stored_media_blobs` has `organisation_id` + `company_id`, currently `NULL` on 2 system/org avatars and `100000`/`100008` on employee photos.
- **`document_router.py` disk fallback:** If DB BLOB lookup misses, `download_document` falls back to `uploads/documents/{filename}` and `uploads/{filename}` (non-company-scoped folders!) — legacy path risk across tenants.
- **`_execute_company_cascade_deletion` (`organisation_router.py L1481`)** is incomplete and silently swallows errors (`except Exception: pass`): deletes non-existent `universal_asset_maintenance_records` and `universal_asset_field_values`, while omitting `financial_periods`, `period_opening_balances`, `period_closing_snapshots`, `other_parties`, `invoice_payments`, `stock_adjustments`, `product_sub_types`, `recycle_bin_items`, `stored_media_blobs`, `in_app_notifications`, `asset_document_blobs`, `asset_document_requirements`, and `asset_type_versions`.
- **Single-Connection Pool vs Separate Tenant DBs (`tenant_db_manager.py`):** Central shared DB wisely shares `database.engine` (`pool_size=5, max_overflow=2` = max `7` connections for Hostinger's `500 new connections/hour` quota). Provisioning separate MariaDB databases per org under Hostinger's `500 conn/hr` quota creates an extra `5+2` pool per separate DB — therefore **shared central DB with strict logical `(organization_id, company_id)` isolation + composite indexes is the safest primary architecture on Hostinger**, reserving separate tenant DBs only for dedicated enterprise hosts.

### Finding 6 — Background Jobs & Cross-Org Leakage Risks
- `background_notification_health_loop` (`main.py L294`) loops over ALL active `Company.id` rows (`InAppNotificationService.sync_asset_expiry_notifications(db, cid)`); only runs in `SessionLocal()` (central DB), meaning companies on separate tenant DBs are never scanned unless iterated through `TenantDatabaseManager`.
- `common_account_service.py` shares payment accounts across sibling companies within the SAME `organisation_id` via `get_company_org_id(company)`, checking both `organization_id` and `organisation_id` safely. Must ensure `common_account_service` never resolves `org_id = None` across orgs.
