# Current Application Architecture – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, Flutter Architect, Python/FastAPI Backend Architect, MySQL Database Architect & Security Auditor  
> **Repository:** `https://github.com/ss-coir-mill/Coir_mill.git` (Branch: `main`, Commit: `c7d43b7`)  
> **Audit Status:** STRICTLY READ-ONLY AUDIT COMPLETED. No source code modified. No database records changed. No migrations executed.

---

## 1. Executive Summary

**SS Coir Account Manager** is a multi-tenant enterprise management application designed for coir manufacturing mills. The system manages master configuration, human resources, attendance, piece-rate and hourly payroll, raw material procurement, finished goods production, inventory tracking, sales and GST invoicing, cash/bank accounts, a central transaction ledger, vehicle operations, and factory machinery maintenance.

### Key Architectural Discovery: The "Dual Data-Access" Model
The application presents a notable architectural duality:
1. **REST API Communication:** The Flutter client communicates with a containerized FastAPI backend (deployed on Render) for Authentication, SuperAdmin operations, Multi-tenant Organization/Company onboarding, RBAC Permission Synchronization, HR, Inventory, Sales, and GST invoicing.
2. **Direct Cloud Database Access:** The Flutter client also embeds direct Cloud MySQL credentials and establishes raw TCP database connections directly from the mobile app via `mysql_client` (`DatabaseHelper`). This bypasses the FastAPI backend entirely for Central Ledger transactions, Asset management, Machinery records, Vehicle maintenance, and certain configuration lookups.

While this hybrid approach provides low-latency local-like SQL execution for the client, it creates significant security and consistency challenges: database credentials are compiled into the client binary, database ports are exposed to public networks, and business logic is fragmented between Python (FastAPI) and Dart (Flutter).

---

## 2. Technology Stack & Runtime Specifications

| Layer | Technology | Version / Specification | Configuration / Manifest File |
| :--- | :--- | :--- | :--- |
| **Mobile Frontend** | Flutter SDK | `3.11.4` (Dart SDK `^3.11.4`) | `frontend/pubspec.yaml` |
| **UI Framework** | Material 3 | `useMaterial3: true` | `frontend/lib/main.dart` |
| **State Management** | Provider | `provider: ^6.1.5+1` | `frontend/lib/providers/company_provider.dart` |
| **Direct DB Client** | MySQL Client (Dart) | `mysql_client: ^0.0.27` | `frontend/lib/services/database_helper.dart` |
| **HTTP Client** | Dart HTTP | `http: ^1.6.0` | `frontend/lib/services/api_service.dart` |
| **Backend Framework** | FastAPI (Python) | `FastAPI`, Python `3.12.8` | `backend/requirements.txt`, `render.yaml` |
| **ORM / Data Access** | SQLAlchemy & PyMySQL | `SQLAlchemy`, `PyMySQL` | `backend/database.py`, `backend/models.py` |
| **ASGI Web Server** | Uvicorn | `uvicorn main:app --host 0.0.0.0 --port $PORT` | `render.yaml` |
| **Auth / Security** | JWT (python-jose), Passlib (Bcrypt) | Algorithm `HS256`, 7-day token expiry | `backend/auth.py` |
| **Database Engine** | MySQL (Hostinger Cloud) | Remote MySQL on `srv1493.hstgr.io:3306` | Hostinger Cloud Infrastructure |
| **Database Migrations**| Alembic & Python Scripts | 5 Alembic revisions + 20+ migration scripts | `backend/alembic/`, `backend/migrate_*.py` |
| **Cloud Hosting** | Render Web Service | Auto-deploy from GitHub `main` | `render.yaml` |
| **Local Offline DB** | SQLite / SharedPrefs | `shared_preferences: ^2.5.5` | `frontend/lib/services/sync_service.dart` |

---

## 3. Project Directory Structure

```
c:\work\SampleApps\ssms_account_manager\
├── .github\                    # CI/CD workflows and GitHub templates
├── backend\                    # FastAPI Application Root
│   ├── alembic\                # Database migration scripts & env.py
│   │   └── versions\           # 5 historical version migration files
│   ├── routers\                # 13 modular FastAPI routers
│   │   ├── audit_router.py
│   │   ├── auth_router.py
│   │   ├── config_router.py
│   │   ├── document_router.py
│   │   ├── hr_router.py
│   │   ├── inventory_router.py
│   │   ├── ledger_router.py
│   │   ├── organisation_router.py
│   │   ├── product_type_router.py
│   │   ├── role_router.py
│   │   ├── sales_router.py
│   │   ├── sync_router.py
│   │   └── vendor_router.py
│   ├── audit_service.py        # Centralized audit logging
│   ├── auth.py                 # JWT token generation, OAuth2 password hashing
│   ├── crud.py                 # Core database queries
│   ├── database.py             # SQLAlchemy engine & session factory
│   ├── main.py                 # FastAPI application initialization & middleware
│   ├── models.py               # Canonical SQLAlchemy models (52 tables mapped)
│   ├── models2.py              # Extended/redundant SQLAlchemy models
│   ├── permission_registry.py  # Central Permission Catalog (236 permissions)
│   ├── provisioning_service.py # Tenant database & table seeding
│   ├── rbac.py                 # Role-Based Access Control service & decorators
│   ├── requirements.txt        # Backend dependencies
│   ├── schema_reconciler.py    # Auto-DDL synchronizer on startup
│   └── test_*.py               # Automated verification and RBAC test suites
├── docs\                       # Project documentation & architecture audits
│   ├── application_architecture_audit\ # Prior audit reports (Oct 13, 2026)
│   └── architecture\           # Current Comprehensive Technical Audit (Oct 31, 2026)
├── frontend\                   # Flutter Frontend Root
│   ├── android\                # Native Android gradle and manifests
│   ├── lib\
│   │   ├── main.dart           # Application entry point, error interceptor
│   │   ├── providers\          # ChangeNotifier state providers
│   │   │   └── company_provider.dart # Active Organization and Company scope
│   │   ├── screens\            # 33 Application UI screens
│   │   │   ├── admin\          # SuperAdmin, User, Role & Permission management
│   │   │   └── ...             # Business operational screens (HR, Sales, Inventory...)
│   │   ├── services\           # Business logic, API client, DB connection
│   │   │   ├── api_service.dart      # Hybrid service: 61 HTTP + 225 DB calls
│   │   │   ├── calculation_service.dart
│   │   │   ├── database_helper.dart  # Direct MySQL connection pool
│   │   │   ├── invoice_service.dart
│   │   │   ├── sync_service.dart
│   │   │   ├── transaction_service.dart # Central Transaction Engine
│   │   │   └── vm_expense_service.dart
│   │   ├── templates\          # PDF and document layout generators
│   │   └── widgets\            # Reusable dialogs, nav bars, scaffolding
│   └── pubspec.yaml            # Flutter dependencies & metadata
├── nginx\                      # Reverse proxy configuration
├── qa_reports\                 # QA logs and application inventories
├── uploads\                    # Uploaded assets, invoices, logos
├── docker-compose.yml          # Container configuration for local execution
├── render.yaml                 # Production deployment specification for Render
└── *.sql                       # Full production backups and schema baselines
```

---

## 4. Overall System Architecture Diagram

```mermaid
flowchart TD
    subgraph Client["Flutter Mobile & Desktop Client (frontend)"]
        UI["UI Screens & Widgets (33 Screens)"]
        CP["CompanyProvider (Active Org / Company State)"]
        TS["TransactionService (Financial Engine)"]
        AS["ApiService (Hybrid Monolith - 17,182 Lines)"]
        DH["DatabaseHelper (Direct MySQL Client Pool)"]
        
        UI --> CP
        UI --> AS
        UI --> TS
        TS --> DH
        AS --> DH
    end

    subgraph Network["Network & Transport Boundary"]
        HTTPS["HTTPS REST Calls (Bearer JWT + X-Company-Id)"]
        TCP3306["Direct Raw MySQL TCP (Port 3306)"]
    end

    subgraph CloudBackend["FastAPI Backend (Render Cloud Web Service)"]
        MAIN["main.py (Uvicorn ASGI)"]
        CORS["CORSMiddleware (allow_origins=['*'])"]
        SR["Startup Schema Reconciler & Migrations"]
        AUTH["auth.py (JWT HS256 Token Verification)"]
        RBAC["rbac.py (RBACService: Deny-by-Default Engine)"]
        ROUTERS["13 Modular Routers (143 Endpoints)"]
        SQLALCHEMY["SQLAlchemy ORM + Connection Pool (pool_recycle=60)"]
        
        MAIN --> CORS
        MAIN --> SR
        MAIN --> ROUTERS
        ROUTERS --> AUTH
        ROUTERS --> RBAC
        ROUTERS --> SQLALCHEMY
    end

    subgraph Storage["Cloud Infrastructure & Storage"]
        MYSQL[("Hostinger Cloud MySQL 8.0\nu528000132_ssms_db\n(55 Tables Verified)")]
        UPLOADS["Local Disk /uploads\n(StaticFiles Mount)"]
    end

    AS -->|HTTP REST| HTTPS --> MAIN
    DH -->|Direct MySQL Protocol| TCP3306 --> MYSQL
    SQLALCHEMY -->|PyMySQL Connection Pool| MYSQL
    ROUTERS -->|Multipart Upload| UPLOADS
```

---

## 5. Inter-Process & Network Communication

### A. Client-to-Backend REST Flow
1. Client initializes base URL from `SharedPreferences` (defaults to Render cloud URL or local development server).
2. Client logs in via `/auth/token`, receiving a JWT containing `sub` (username) and expiration (7 days).
3. Subsequent requests pass `Authorization: Bearer <token>` and `X-Company-Id: <id>`.
4. The backend dependency `get_current_company_id` verifies that the authenticated user holds valid access to the target company.
5. The `require_permission(module, action)` dependency evaluates user roles against `permissions` and `role_permissions` in the database.

### B. Client-to-Database Direct TCP Flow
1. `DatabaseHelper` initializes a persistent connection pool via `mysql_client` directly targeting `srv1493.hstgr.io:3306`.
2. Raw SQL statements (`SELECT`, `INSERT`, `UPDATE`, `DELETE`) are executed directly from Dart.
3. Transactions (`db.transaction()`) are handled client-side for complex multi-table mutations (such as creating an asset and its linked vehicle or factory record simultaneously).
4. If a connection drop occurs (e.g., mobile device sleeping or IP address switching), an error interceptor in `main.dart` catches the socket error and triggers `DatabaseHelper.resetPool()`.

---

## 6. Environment Variables and Configuration Matrix

*(Note: In accordance with security instructions, actual credential values are omitted).*

| Variable Name | Component | Usage / Purpose |
| :--- | :--- | :--- |
| `DATABASE_URL` | Backend | SQLAlchemy database connection string (MySQL driver) |
| `SECRET_KEY` | Backend | Cryptographic secret for signing JWT access tokens |
| `ALGORITHM` | Backend | Token signing algorithm (`HS256`) |
| `ACCESS_TOKEN_EXPIRE_MINUTES` | Backend | JWT validity window (10080 minutes / 7 days) |
| `PYTHON_VERSION` | Backend | Python interpreter version specification (`3.12.8`) |
| `PORT` | Backend | Dynamic port injected by Render cloud runner |
| `DB_HOST` | Frontend | Cloud database host address |
| `DB_PORT` | Frontend | Cloud database port (`3306`) |
| `DB_USER` | Frontend | Cloud database username |
| `DB_PASS` | Frontend | Cloud database password |
| `DB_NAME` | Frontend | Cloud database schema name |

---

## 7. Audit Verification Status

- [x] **Repository & Branch:** Verified (`main`, commit `c7d43b7`).
- [x] **Project Directory Structure:** Fully scanned and documented.
- [x] **FastAPI Routers & Endpoints:** 143 endpoints inspected and inventoried.
- [x] **Frontend Screens & Services:** 33 screens, 9 services, 1 provider, 7 custom widgets inspected.
- [x] **SQLAlchemy Models:** 52 tables mapped in `models.py`.
- [x] **Live Database Backup:** 55 tables verified from `live_database_backup_20261022.sql`.
- [!] **Live Remote DB TCP Querying:** Marked **INTERMITTENTLY VERIFIED**. Due to remote Hostinger firewall and idle connection timeouts, live runtime queries intermittently timed out during inspection; schema and table counts are verified against canonical ORM models, migration scripts, and verified live backups.

