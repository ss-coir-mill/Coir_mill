# Architecture Issues & Technical Debt Register – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, Security Auditor & Database Architect  
> **Verification Status:** All issues categorized below are based on direct source code inspection and verified database backup evidence.

---

## 1. Issue Classification Matrix

Issues are categorized by severity based on impact to security, multi-tenant isolation, financial integrity, and system stability:

- **Critical:** Poses immediate security vulnerability, unauthorized data access, database credential compromise, or unrecoverable financial corruption.
- **High:** Significant architectural defect, missing server-side authorization guard, race condition, or schema drift.
- **Medium:** Functional inconsistency, dead code, duplicate table/screen implementations, or missing relational constraints.
- **Low:** Code quality, styling, naming discrepancy, or minor refactoring opportunities.
- **Improvement:** Recommended enhancements for long-term scalability and maintainability.

---

## 2. Master Architecture Issue Register

| Issue ID | Architectural Area | Severity | Existing Issue Summary | Verified Evidence & File Path | Concrete Impact | Recommended Action |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **SEC-01** | Security / Auth | **Critical** | Database credentials compiled directly into Flutter mobile client. | `frontend/lib/services/database_helper.dart` (lines 13–21) defines `CloudDatabaseConfig` with hardcoded host, user, password, and db. | Any user with the compiled Android APK can decompile it, extract cloud MySQL credentials, and execute arbitrary SQL on production DB. | Remove direct MySQL connection from mobile client. Implement FastAPI endpoints for all database operations. |
| **SEC-02** | Multi-Tenancy | **Critical** | Direct MySQL connection bypasses backend tenant isolation and RBAC. | `frontend/lib/services/api_service.dart` (225 direct SQL calls) & `frontend/lib/services/transaction_service.dart`. | Asset, machinery, and daily ledger queries execute raw SQL directly without FastAPI `require_permission` or server-side tenant validation. | Route all asset, machinery, and transaction queries through FastAPI backend with `Depends(require_permission)`. |
| **SEC-03** | Security / Auth | **High** | Hardcoded User IDs bypass company authorization. | `backend/auth.py` (line 159): `if getattr(current_user, "id", None) in (1, 16, 101): return target_id`. | Hardcoded IDs automatically gain access to any requested company without verifying database role or tenant assignment. | Remove hardcoded user IDs. Base privilege resolution solely on database-driven `is_global_admin` and `user_roles`. |
| **SEC-04** | API / Network | **Medium** | Overly permissive CORS wildcard configuration. | `backend/main.py` (lines 98–104): `allow_origins=["*"]`. | Any malicious third-party website in a user's browser can make cross-origin requests to the API with user cookies/headers. | Restrict `allow_origins` to known production domains and mobile app schemes. |
| **FIN-01** | Financial Integrity | **High** | Race condition in account balance recalculation. | `frontend/lib/services/transaction_service.dart` (`recalculatePaymentAccountBalance` lines 270–305). | Computes balance in mobile client memory and writes back via `UPDATE accounts SET current_balance = ?`. Concurrent writes overwrite balances. | Implement atomic database balance updates using SQL transactions (`UPDATE accounts SET current_balance = current_balance + ?`) on backend. |
| **FIN-02** | Financial Integrity | **High** | Loose unconstrained foreign keys in financial tables. | `backend/models.py` (`gst_invoices`, `transactions`, `inventory_ledger`). | `transactions.related_record_id` and `source_record_id` are plain integers without `FOREIGN KEY` constraints. Hard deletes create orphan records. | Add relational constraints or enforce soft-deletion patterns across all financial parent entities. |
| **DAT-01** | Database Schema | **High** | Triplicate asset and maintenance table architecture. | `backend/models.py` & `live_database_backup_20261022.sql`: `assets` vs `vehicles` vs `factory_assets`; `vehicle_maintenance_records` vs `factory_maintenance_records` vs `asset_maintenance`. | Redundant schemas, inconsistent data storage (vehicles populate `assets` + `vehicles`, machines populate `factory_assets`), high maintenance cost. | Consolidate into a single dynamic asset table and unified maintenance schema during upcoming Asset Redesign. |
| **DAT-02** | Database Migrations| **High** | Synchronous DDL and migrations execute on FastAPI import / startup. | `backend/main.py` (lines 21–91): `init_db_safely()` calls `schema_reconciler.reconcile_schema()` and 6 migration scripts on import. | Multi-worker cloud deployments (e.g. Render with multiple workers) execute concurrent schema alters, causing lock timeouts and startup latency. | Move migrations into a dedicated pre-deploy release command (`alembic upgrade head`) outside application boot path. |
| **DAT-03** | Database Schema | **Medium** | Inconsistent British vs American table naming. | Database contains `organisations` table while `models.py` defines `organizations`. | Code requires hybrid property aliases (`Organisation = Organization`) to prevent query failures. | Standardize database table names and migrate historical references to a single convention. |
| **DAT-04** | Database Schema | **Medium** | Unmanaged ad-hoc repair tables in production database. | `live_database_backup_20261022.sql` contains `duplicate_repair_logs` (16 records), which is not in `models.py`. | Schema contains unmodeled tables created during manual repair scripts. | Document and archive or safely drop one-off repair tables after data verification. |
| **DAT-05** | Database Consistency| **Medium** | Divergence between Permission Registry and Database Records. | `backend/permission_registry.py` defines 236 master permissions; `live_database_backup_20261022.sql` contains only 35 permissions. | New features and granular permissions are not fully reflected in the database until startup sync executes against the live instance. | Execute database permission synchronization script to ensure production reflects all 236 registered permissions. |
| **APP-01** | Frontend Architecture| **High** | Monolithic `ApiService` violating Single Responsibility. | `frontend/lib/services/api_service.dart` is 17,182 lines long, containing 61 HTTP calls and 225 direct SQL database calls. | Codebase is difficult to maintain, test, or refactor; mixes network transport with database persistence. | Refactor `api_service.dart` into domain-specific clients (`HrApiClient`, `SalesApiClient`, `InventoryApiClient`) and deprecate direct SQL methods. |
| **APP-02** | Frontend Architecture| **Low** | Duplicate / obsolete screen implementations. | `frontend/lib/screens/access_specifier_screen.dart` duplicates functionality of `frontend/lib/screens/admin/role_permission_screen.dart`. | User confusion, potential drift in permission configuration between old and new screens. | Safely deprecate and archive `access_specifier_screen.dart`. |
| **APP-03** | API Architecture | **Low** | Redundant permission endpoints in backend routers. | `/permissions/sync` is implemented in `organisation_router.py` AND `/roles/permissions/sync` in `role_router.py`. | Duplicate route registrations performing identical operations. | Consolidate permission registry endpoints into `role_router.py` or a dedicated `system_router.py`. |

---

## 3. Confirmed Issues vs. Potential Future Risks

### Confirmed Issues (Directly Verified in Source Code & Backup)
1. **Direct Cloud Database Exposure:** Verified in `frontend/lib/services/database_helper.dart` lines 13–21 and `api_service.dart`.
2. **Missing Backend Asset Routers:** Verified by inspecting all 13 router files; no asset endpoints exist in the backend.
3. **Triplicate Asset Tables:** Verified in `backend/models.py` lines 600–960 and live database backup table list.
4. **Startup DDL Execution on Import:** Verified in `backend/main.py` lines 21–91.
5. **Client-Side Authoritative Transaction Engine:** Verified in `frontend/lib/services/transaction_service.dart`.

### Potential Future Risks (If Unaddressed)
1. **Hostinger Remote MySQL Connection Exhaustion:** If more mobile devices connect simultaneously, Hostinger's max connection limit (typically 50–100 connections on shared plans) will be exhausted quickly because each mobile device holds 3–5 active connections in its pool.
2. **Data Inconsistency During Asset Redesign:** Transitioning from the current dual `vehicles`/`factory_assets` schema to a universal asset model could break historical links in `transactions.source_record_id` if not carefully mapped.
3. **Multi-Worker Cloud Startup Deadlocks:** As the database grows, running `schema_reconciler` synchronously during Uvicorn startup on Render will cause health-check timeouts and deployment rollbacks.

