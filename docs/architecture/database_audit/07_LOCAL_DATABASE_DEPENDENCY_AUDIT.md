# 07 — Local Database Dependency & Client Connection Audit

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Production (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
**Audit Timestamp:** 2026-11-02T00:32:00+05:30  
**Scope:** Elimination of SQLite, Direct Flutter Database Connections, Local Fallbacks, and Sync Redundancies  
**Target Architecture:** `Flutter App → FastAPI Backend (REST API) → Hostinger MySQL`  
**Mode:** READ-ONLY Non-Destructive Inspection  

---

## 1. Executive Summary

The project requirement is absolute and unequivocal:
> *"The application must use ONLY the online Hostinger MySQL database. There must be no local SQLite database, no local database fallback, no independent local data storage for business records, and no duplicate database ownership."*

Our source-code and filesystem audit across Flutter, FastAPI, and environment configs identified **4 major areas of legacy local database artifacts and direct database connections**:

1. **Direct Flutter Database Connection (`database_helper.dart`):**  
   Flutter directly imports `mysql_client` and maintains a parallel database connection pool to Hostinger MySQL, bypassing the FastAPI backend for certain invoice and transaction queries.
2. **Local SQLite File Artifacts on Disk (7 Files):**  
   Found 7 stale `.db` SQLite files lingering in root and backend test directories.
3. **Legacy Sync Service (`sync_service.dart` / `sync_router.py`):**  
   Maintains two-way sync queues designed for offline SQLite, which are obsolete in a cloud-first architecture.
4. **Backend SQLite Fallback Branch (`backend/database.py`):**  
   Contains `if SQLALCHEMY_DATABASE_URL.startswith("sqlite")` initialization logic.

---

## 2. Granular Findings & Code Manifest

### A. Direct Flutter Database Helper (`frontend/lib/services/database_helper.dart`)
- **Nature:** 930 lines of client-side database management code.
- **Mechanism:** Direct TCP socket connection from the client app to Hostinger MySQL on port 3306 using `mysql_client: ^0.0.27`.
- **Hardcoded Credentials:** Contains `CloudDatabaseConfig` with default database host, port, user, and password embedded in client source code.
- **Architectural Violation:** Bypasses FastAPI backend authentication, JWT validation, and RBAC middleware.
- **Current Active Usages (8 Flutter Files):**
  1. `frontend/lib/main.dart` — Calls `DatabaseHelper().initialize()` on app startup.
  2. `frontend/lib/screens/gst_invoice_screen.dart` — Direct SQL queries for invoice sequence numbering.
  3. `frontend/lib/services/api_service.dart` — Secondary fallback for connectivity checks.
  4. `frontend/lib/services/database_helper.dart` — Self-definition.
  5. `frontend/lib/services/invoice_service.dart` — Direct queries for invoice drafts.
  6. `frontend/lib/services/sync_service.dart` — Bidirectional sync orchestrator.
  7. `frontend/lib/services/transaction_service.dart` — Direct insert fallback for cash vouchers.
  8. `frontend/lib/services/vm_expense_service.dart` — Direct queries for vehicle expense logs.

---

### B. Local SQLite Database Files on Disk (7 Files)
Inspection of the filesystem identified 7 stale `.db` files:

| File Path | Size | Origin / Purpose | Risk |
| :--- | :---: | :--- | :--- |
| `.\database.db` | ~12 KB | Stale legacy development SQLite file | Zero (not connected) |
| `.\sql_app.db` | ~8 KB | Stale FastAPI tutorial SQLite default | Zero (not connected) |
| `.\backend\database.db` | ~12 KB | Stale local backend SQLite file | Zero (not connected) |
| `.\backend\sql_app.db` | ~8 KB | Stale local backend SQLite file | Zero (not connected) |
| `.\backend\test_org_cred_suite.db` | ~24 KB | Ephemeral test runner database | Safe to archive |
| `.\backend\test_registry_suite.db` | ~48 KB | Ephemeral test runner database | Safe to archive |
| `.\backend\tenant_dbs\u528000132_ssms_db.db` | ~16 KB | Obsolete tenant provisioning prototype | Safe to archive |

*Finding:* None of these local files are actively read or written by production users. All live business records reside exclusively on Hostinger MySQL.

---

### C. Permissible vs. Impermissible Client Storage

To avoid disrupting essential user experience while adhering strictly to zero-local-business-storage rules, client-side storage is differentiated as follows:

| Client Storage Mechanism | Content Stored | Classification | Architectural Verdict |
| :--- | :--- | :---: | :--- |
| **`SharedPreferences`** | User JWT Auth Token, Refresh Token | Session Preference | **PERMISSIBLE & REQUIRED** |
| **`SharedPreferences`** | Selected Active Company ID & Name | UI State | **PERMISSIBLE & REQUIRED** |
| **`SharedPreferences`** | Dark / Light Theme Preference | UI State | **PERMISSIBLE** |
| **`SharedPreferences`** | Collapsed sidebar / table column prefs | UI State | **PERMISSIBLE** |
| **`mysql_client` / `DatabaseHelper`** | Business invoices, vouchers, transactions | Business Data | **IMPERMISSIBLE — ELIMINATE** |
| **`SQLite` / `.db` files** | Business records, offline caches | Business Data | **IMPERMISSIBLE — ELIMINATE** |
| **Sync Queues (`sync_service.dart`)** | Offline transaction queue | Business Data | **IMPERMISSIBLE — ELIMINATE** |

---

## 3. Road-map for Complete Local Database Elimination

```
[CURRENT STATE (DUAL-PATH)]
  Flutter App ───(Direct MySQL Connection via DatabaseHelper)────► Hostinger MySQL
       │                                                                  ▲
       └───(REST HTTP API via ApiService)───► FastAPI Backend ────────────┘

[TARGET STATE (STRICT CLOUD-FIRST ARCHITECTURE)]
  Flutter App ──────(REST HTTP API via ApiService)──────► FastAPI Backend ──────► Hostinger MySQL
```

### 3-Step Decoupling Strategy (For Future Approved Implementation):

#### Step 1: Migrate Remaining Direct Queries to FastAPI Endpoints
- In `gst_invoice_screen.dart` and `invoice_service.dart`: Route invoice sequence generation and draft saves through `POST /api/v1/invoices` and `GET /api/v1/invoices/next-number`.
- In `transaction_service.dart`: Route all voucher operations exclusively through `POST /api/v1/transactions`.
- In `vm_expense_service.dart`: Route through `asset_maintenance_router.py`.

#### Step 2: Remove `DatabaseHelper` and `mysql_client`
- Remove `DatabaseHelper().initialize()` from `frontend/lib/main.dart`.
- Deprecate and remove `frontend/lib/services/database_helper.dart` and `frontend/lib/services/sync_service.dart`.
- Remove `mysql_client: ^0.0.27` from `frontend/pubspec.yaml`.

#### Step 3: Clean Stale Backend SQLite Artifacts
- Remove `if SQLALCHEMY_DATABASE_URL.startswith("sqlite"):` from `backend/database.py`. Enforce MySQL-only database URL.
- Archive and delete the 7 stale `.db` files from disk.

