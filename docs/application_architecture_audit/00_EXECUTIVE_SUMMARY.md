# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 00. Executive Summary

**Audit Timestamp:** 2026-10-13  
**Target Repository:** `https://github.com/ss-coir-mill/Coir_mill`  
**Local Codebase Root:** `C:\work\SampleApps\ssms_account_manager`  
**Frontend Root:** `C:\work\SampleApps\ssms_account_manager\frontend`  
**Backend Root:** `C:\work\SampleApps\ssms_account_manager\backend`  
**Auditor Status:** Read-Only Source-Code Inspection (Zero code modifications, zero write operations)

---

### 1. System Overview

**SS Coir (SSMS Account Manager)** is an enterprise management, billing, human resources, asset tracking, and financial ledger platform developed for coir mill industrial operations. The platform operates on a **hybrid offline-first architecture**:

1. **Client Tier:** A cross-platform mobile and desktop application written in **Flutter (Dart 3 / Flutter 3)**. It maintains a fully functional local **SQLite database (`ssms.db`)** via `sqflite`, allowing full CRUD and financial calculations without network connectivity.
2. **Synchronization Tier:** A bidirectional background synchronization engine ([`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart)) that automatically pushes dirty records (`is_dirty = 1`), handles tombstones for deletions via `deleted_records`, and pulls incremental server updates from the cloud REST backend.
3. **Backend Service Tier:** A REST API developed using **FastAPI (Python 3.10+)** exposing 74 endpoints across 9 modular routers, handling JWT authentication, company-level data isolation, and database synchronization.
4. **Cloud Database Tier:** A managed **MySQL 8.0 database (`u528000132_ssms_db`)** hosted remotely on Hostinger infrastructure (`193.203.184.96:3306`), accessed via SQLAlchemy ORM with connection pooling and health-checks (`pool_pre_ping=True`).
5. **Runtime Hosting:** Active API hosted on **Render PaaS** at `https://coir-mill.onrender.com`. (A Docker Compose/Nginx deployment target for `am.veininfotech.com` also exists in configuration but is currently inactive/superseded by Render).

---

### 2. Audit Document Index

The comprehensive audit report is partitioned into the following 16 specialized chapters:

| Document | Title | Core Focus |
| :--- | :--- | :--- |
| [01_PROJECT_DIRECTORY_AND_FILE_INVENTORY.md](./01_PROJECT_DIRECTORY_AND_FILE_INVENTORY.md) | Project Directory & File Inventory | Complete directory tree, file classifications, responsibilities, line counts, and symbols. |
| [02_COMPLETE_SYSTEM_ARCHITECTURE.md](./02_COMPLETE_SYSTEM_ARCHITECTURE.md) | Complete System Architecture | End-to-end data lifecycle, offline-first hybrid pattern, and system-wide Mermaid diagrams. |
| [03_FRONTEND_SCREEN_AND_DATA_FLOW.md](./03_FRONTEND_SCREEN_AND_DATA_FLOW.md) | Frontend Screen & Data Flow | Audit of all 21 Flutter screens, forms, state management, validation, and user interaction. |
| [04_BACKEND_API_INVENTORY.md](./04_BACKEND_API_INVENTORY.md) | Backend API Inventory | Exhaustive inventory of all 74 FastAPI endpoints, HTTP methods, request/response models, and auth checks. |
| [05_DATABASE_CONNECTION_AND_CONFIGURATION.md](./05_DATABASE_CONNECTION_AND_CONFIGURATION.md) | Database Connection & Configuration | SQLAlchemy engine lifecycle, Hostinger MySQL connection, environment variables, and connection pooling. |
| [06_DATABASE_SCHEMA_AND_ER_DIAGRAM.md](./06_DATABASE_SCHEMA_AND_ER_DIAGRAM.md) | Database Schema & ER Diagrams | Complete inventory of all 48 backend models and 46 SQLite tables, domain ER diagrams, and constraints. |
| [07_COMPLETE_CRUD_MAPPING.md](./07_COMPLETE_CRUD_MAPPING.md) | Complete CRUD Operations Mapping | End-to-end trace from UI action -> Service -> SQLite -> Sync -> Router -> MySQL for all entities. |
| [08_BUSINESS_CALCULATIONS_AND_FORMULAS.md](./08_BUSINESS_CALCULATIONS_AND_FORMULAS.md) | Business Calculations & Formulas | Mathematical formulas for Payroll, Hourly/Daily Wages, Overtime, Permission Deduction, GST, and Ratios. |
| [09_DAILY_LEDGER_AND_ACCOUNTING_FLOW.md](./09_DAILY_LEDGER_AND_ACCOUNTING_FLOW.md) | Daily Ledger & Accounting Flow | Financial transaction lifecycle, double-entry Debit/Credit rules, accounts table balance recalculations. |
| [10_FILE_STORAGE_AND_ATTACHMENT_FLOW.md](./10_FILE_STORAGE_AND_ATTACHMENT_FLOW.md) | File Storage & Attachment Flow | Inspection of logo uploads, invoice PDFs, vehicle/asset attachments, and storage boundary analysis. |
| [11_OFFLINE_SYNC_AND_CONFLICT_HANDLING.md](./11_OFFLINE_SYNC_AND_CONFLICT_HANDLING.md) | Offline Sync & Conflict Handling | Deep-dive into `SyncService`, dirty flags, natural keys, tombstones, network reconnect, and multi-device sync. |
| [12_SECURITY_AND_DATA_INTEGRITY_AUDIT.md](./12_SECURITY_AND_DATA_INTEGRITY_AUDIT.md) | Security & Data Integrity Audit | Multi-tenant company isolation, JWT lifecycle, IDOR vulnerabilities, CORS, and password hashing audit. |
| [13_DEPLOYMENT_AND_RUNTIME_ARCHITECTURE.md](./13_DEPLOYMENT_AND_RUNTIME_ARCHITECTURE.md) | Deployment & Runtime Architecture | Render PaaS, Hostinger Remote MySQL, Docker Compose, Nginx SSL, and Android APK deployment review. |
| [14_TEST_COVERAGE_AND_VERIFICATION_CHECKLIST.md](./14_TEST_COVERAGE_AND_VERIFICATION_CHECKLIST.md) | Test Coverage & Verification Checklist | Audit of existing Pytest and Flutter tests, with a comprehensive manual/automated verification suite. |
| [15_MODULE_DEPENDENCY_AND_IMPACT_MATRIX.md](./15_MODULE_DEPENDENCY_AND_IMPACT_MATRIX.md) | Module Dependency & Impact Matrix | Cross-module relationships, foreign-key cascades, and side-effects of modifying core entities. |
| [16_UNVERIFIED_ITEMS_AND_KNOWN_GAPS.md](./16_UNVERIFIED_ITEMS_AND_KNOWN_GAPS.md) | Unverified Items & Known Gaps | Explicit documentation of untestable items, architectural discrepancies, and unverified edge cases. |

---

### 3. Key Findings & Architectural Verdict

#### Core Strengths
1. **True Offline Resilience:** All core business screens (Sales, Purchases, Production, HR, Invoicing, Vehicle/Asset Management) interact directly with local SQLite. A mobile device without internet can continue logging factory operations without crashing.
2. **Comprehensive Domain Coverage:** The codebase models an entire coir manufacturing lifecycle: raw material procurement, fiber/pith conversion ratios, inventory ledger, machine & vehicle maintenance with spare part catalogs, GST compliant tax invoicing, employee attendance, wage advances, and payroll.
3. **Synchronized Financial Accounting:** Every purchase payment, sales collection, wage payout, vehicle expense, and factory maintenance transaction automatically propagates to `transactions` and recalculates the balance in `accounts`.

#### High-Priority Architectural Risks
1. **Binary Attachment Synchronization Gap:** While document metadata (vehicle insurance, machine manuals, expense receipts) is synchronized in database tables (`vehicle_documents`, `asset_documents`), the actual underlying binary files are saved locally on the client file system. They are not uploaded to cloud blob storage or synchronized to other devices.
2. **Missing `Text` Import in Backend Model:** In [`backend/models.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py#L309), line 309 references `Text` on `Account.extra_data`, but `Text` is not imported from `sqlalchemy` on line 1. Direct Python imports of `models.py` trigger a `NameError` unless patched.
3. **Multi-Tenancy Isolation Discrepancies:** While company isolation is enforced via `X-Company-ID` and `company_id` on most endpoints, several legacy endpoints in [`backend/routers/sales_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py) and [`backend/routers/vendor_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py) lack company filters on `GET` and `DELETE` queries, risking cross-company leakage if multi-tenancy is activated.
4. **Hardcoded Credentials & Sensitive Defaults:** Default fallback connection strings and JWT development secrets are hardcoded in source code files as fallbacks when environment variables are absent.

---

### 4. Statement of Non-Destructive Audit
In strict accordance with the audit guidelines:
- No application source code was modified, created, or deleted (except for the creation of documentation files in `docs/application_architecture_audit/`).
- No database migrations, writes, alters, seeds, or deletions were performed against production MySQL or local SQLite.
- All configuration values, passwords, and tokens cited in this audit have been fully redacted.
