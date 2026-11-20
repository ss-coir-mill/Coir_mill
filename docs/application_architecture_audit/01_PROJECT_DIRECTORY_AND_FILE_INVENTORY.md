# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 01. Project Directory & File Inventory

---

### 1. High-Level Repository Tree

```text
ssms_account_manager/
├── .env                                  # Active environment file (database credentials)
├── .env.prod.example                     # Production environment variable template
├── .gitignore                            # Git exclusion rules
├── docker-compose.yml                    # Local/VPS Docker Compose service definition
├── docker-compose.prod.yml               # Production multi-container Docker Compose (Nginx + API)
├── deploy_to_hostinger.ps1               # PowerShell automated deployment script for Hostinger VPS
├── run.bat                               # Windows developer startup batch script
├── SSMS_Account_Manager_v1.apk           # Compiled release Android binary (62.5 MB)
├── coir_mill_master_backup.sql           # MySQL master SQL dump backup
├── sql_app.db                            # Root legacy development SQLite database (585 KB)
│
├── nginx/
│   └── nginx.conf                        # Reverse proxy & SSL termination configuration
│
├── backend/                              # FastAPI Python Backend Application
│   ├── main.py                           # Application entry point, CORS, table creation, static mounts
│   ├── database.py                       # SQLAlchemy engine creation, sessionmaker, get_db dependency
│   ├── models.py                         # Complete SQLAlchemy ORM models (48 active domain tables)
│   ├── models2.py                        # Alternative/secondary model definitions for asset management
│   ├── schemas.py                        # Pydantic validation schemas for core business domains
│   ├── schemas2.py                       # Pydantic validation schemas for asset/vehicle management
│   ├── auth.py                           # JWT authentication, bcrypt hashing, token validation, user context
│   ├── crud.py                           # Core database query utilities and ORM helper functions
│   ├── alembic.ini                       # Alembic database migration configuration
│   ├── requirements.txt                  # Python package dependencies
│   ├── Dockerfile                        # Backend container image definition
│   │
│   ├── alembic/                          # Alembic schema migration versions
│   │   ├── env.py                        # Alembic migration runtime environment
│   │   └── versions/                     # Versioned migration revision files
│   │       ├── a1792f6ffacb_baseline.py
│   │       ├── 7f85de35e35e_multi_tenant_company_id.py
│   │       ├── 1685a197e064_add_offline_id.py
│   │       └── d3b19b35e35f_add_permission_rate.py
│   │
│   ├── routers/                          # FastAPI route modules
│   │   ├── auth_router.py                # User login, JWT token generation, user management
│   │   ├── config_router.py              # Company profile, logo upload, ratios, unit configs
│   │   ├── hr_router.py                  # Attendance, wage records, employee payroll, wage types
│   │   ├── inventory_router.py           # Raw material purchases, production runs, product stock
│   │   ├── ledger_router.py              # Direct account and financial transaction synchronization
│   │   ├── product_type_router.py        # Product type taxonomy definitions
│   │   ├── sales_router.py               # Clients and sales invoices
│   │   ├── sync_router.py                # Universal bidirectional client-server sync engine (push/pull/delete)
│   │   └── vendor_router.py              # Vendor master data management
│   │
│   ├── uploads/                          # Local server directory for uploaded company logos and files
│   └── [migration & maintenance scripts] # Standalone database maintenance scripts
│
└── frontend/                             # Flutter Client Application
    ├── pubspec.yaml                      # Dart dependencies, asset declarations, app metadata
    ├── analysis_options.yaml             # Dart static analysis linting rules
    │
    └── lib/
        ├── main.dart                     # App entry point, MultiProvider setup, theme, root router
        │
        ├── providers/
        │   └── company_provider.dart     # ChangeNotifier for global company profile state
        │
        ├── screens/                      # UI Screens (21 files)
        │   ├── login_screen.dart         # Authentication screen (online/offline credential check)
        │   ├── dashboard_screen.dart     # Main dashboard KPI screen, navigation drawer, metrics
        │   ├── billing_screen.dart       # Hub screen for GST Invoicing and Billing Operations
        │   ├── sales_screen.dart         # Sales order, client management, delivery tracking
        │   ├── purchase_screen.dart      # Raw material procurement, supplier billing, payment tracking
        │   ├── gst_invoice_screen.dart   # Complete GST Tax Invoice creation, editing, printing
        │   ├── hr_screen.dart            # Attendance logging, overtime, advances, and payroll generator
        │   ├── employees_screen.dart     # Employee master management, wage rate, permission rate
        │   ├── attendance_view_screen.dart # Read-only monthly/weekly attendance visualizer
        │   ├── inventory_screen.dart     # Raw material stock, finished goods inventory, ledger
        │   ├── product_screen.dart       # Product catalog, unit assignments
        │   ├── production_tab.dart       # Production entry screen with ratio-based material consumption
        │   ├── daily_ledger_screen.dart  # Financial cashbook, bank accounts, debit/credit ledger
        │   ├── payment_account_screen.dart # Bank/Cash account master, account details, sync trigger
        │   ├── config_screen.dart        # Multi-tab settings (company, units, ratios, app configurations)
        │   ├── factory_management_screen.dart # Industrial machine tracking and maintenance overview
        │   ├── asset_management_screen.dart # Unified hub for factory machines and fleet vehicles
        │   ├── asset_machine_detail_screen.dart # Machine service logs, spare parts usage, maintenance
        │   ├── asset_vehicle_detail_screen.dart # Fleet vehicle details, insurance, fitness, services
        │   ├── vehicle_management_screen.dart # Vehicle fleet master, document management
        │   └── spare_parts_management_screen.dart # Spare parts catalog, inventory categories
        │
        ├── services/                     # Business Logic and Data Access Services (9 files)
        │   ├── api_service.dart          # Central data service: SQLite CRUD + cloud REST operations
        │   ├── sync_service.dart         # Bidirectional sync engine: dirty tracking, pull, conflict resolution
        │   ├── database_helper.dart      # SQLite schema initializer, versioned migrations (v1-15), onOpen
        │   ├── transaction_service.dart  # Double-entry ledger engine, accounts balance recalculations
        │   ├── invoice_service.dart      # GST invoice number generator, tax calculations, ledger link
        │   ├── calculation_service.dart  # Pure static mathematical functions (payroll, taxes, invoices)
        │   ├── pdf_invoice_service.dart  # PDF rendering engine for formal GST invoices and delivery challans
        │   ├── spare_parts_catalog.dart  # Pre-seeded taxonomy of machine and vehicle spare parts
        │   └── vm_expense_service.dart   # Vehicle & machinery expense aggregation helper
        │
        ├── widgets/                      # Reusable UI Components & Modals (6 files)
        │   ├── custom_scaffold.dart      # Standard application layout with responsive navigation drawer
        │   ├── asset_dialogs.dart        # Large modal dialog collection for asset/vehicle operations
        │   ├── factory_asset_maintenance_dialog.dart # Maintenance recording modal for factory machines
        │   ├── invoice_success_dialog.dart # Modal displayed after invoice generation with PDF preview
        │   ├── vehicle_document_dialog.dart # Document upload/editing modal for vehicle fleet
        │   └── vehicle_maintenance_dialog.dart # Vehicle servicing modal with spare parts checklist
        │
        ├── templates/
        │   └── gst_invoice_template.dart # HTML/Layout template representation for tax invoices
        │
        └── test/                         # Frontend Test Suite (3 files)
            ├── widget_test.dart          # Basic widget smoke test
            ├── asset_management_test.dart # Unit tests for spare parts catalog and categories
            └── invoice_pdf_test.dart     # PDF generation assertions
```

---

### 2. Root Files & Deployment Configuration Inventory

| File Path | Primary Responsibility | Key Configuration / Dependencies | Used In |
| :--- | :--- | :--- | :--- |
| `.env` | Environment configuration for local backend | Contains `DATABASE_URL` pointing to Hostinger MySQL (`193.203.184.96:3306/u528000132_ssms_db`). Credentials redacted. | Local development & testing |
| `.env.prod.example` | Production environment template | Outlines required keys: `DB_PASSWORD`, `DB_NAME`, `JWT_SECRET`. | Documentation & VPS setup |
| `docker-compose.yml` | Development Docker Compose configuration | Defines `api` container building from `./backend`, exposing port `8000:8000`. Overrides `DATABASE_URL`. | Local containerized dev |
| `docker-compose.prod.yml` | Multi-container production stack | Defines `api` (`ssms_prod_fastapi`) and `nginx` (`ssms_prod_nginx`) on `backend_network`. Volume mounts `./backend/uploads` and `./nginx/nginx.conf`. | Production VPS |
| `deploy_to_hostinger.ps1` | PowerShell deployment automation | Compresses `./backend` into zip, transfers via SCP to `am.veininfotech.com`, runs remote Docker Compose down/build/up, Alembic migrations, and seed script. | Hostinger VPS deployment |
| `nginx/nginx.conf` | Web server and reverse proxy config | Listens on port 80 (redirects to 443) and port 443 with SSL. Proxies `/` to `http://api:8000` and aliases `/uploads/` to `/app/uploads/`. | Production Nginx |
| `run.bat` | Windows execution script | Launches local backend and frontend instances. | Local development |

---

### 3. Backend Source File Inventory (`backend/`)

| File Path | Lines | Primary Responsibility | Important Symbols / Classes | Upstream / Downstream Links |
| :--- | :--- | :--- | :--- | :--- |
| [`backend/main.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py) | 55 | FastAPI app entry point; registers CORS, static directories, startup migrations, and routers. | `app = FastAPI()`, `read_root()` | Mounts `database.py`, all 9 routers in `routers/`, `migrate_wage_payroll`, `migrate_purchase_payment`. |
| [`backend/database.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/database.py) | 30 | Database connection and SQLAlchemy session factory. | `engine`, `SessionLocal`, `Base`, `get_db()` | Consumed by all routers and models; reads `DATABASE_URL` environment variable. |
| [`backend/models.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py) | 782 | Comprehensive SQLAlchemy ORM models for 48 tables. | `Company`, `User`, `Employee`, `RawMaterialPurchase`, `Product`, `Transaction`, `Account`, etc. | Bound to `database.Base`. Used by `crud.py`, `routers/`, Alembic migrations. |
| [`backend/models2.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models2.py) | 430 | Secondary ORM models focused on asset and vehicle management. | `Asset`, `Vehicle`, `FactoryAsset`, `AssetExpense`, `SparePart` | Auxiliary model definitions for asset management subsystem. |
| [`backend/schemas.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/schemas.py) | 370 | Pydantic data validation schemas for core business domains. | `UserCreate`, `EmployeeBase`, `RawMaterialPurchaseBase`, `InvoiceCreate`, `AccountBase` | Used by FastAPI routers for request validation and serialization. |
| [`backend/schemas2.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/schemas2.py) | 510 | Pydantic validation schemas for asset, machine, and vehicle tracking. | `AssetCreate`, `VehicleMaintenanceCreate`, `SparePartCreate` | Consumed by asset management endpoints. |
| [`backend/auth.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/auth.py) | 79 | Authentication engine; password hashing, JWT creation and validation, company tenancy checks. | `get_password_hash()`, `verify_password()`, `create_access_token()`, `get_current_user()`, `get_current_company_id()` | Used by `auth_router.py` and as dependency across all routers. |
| [`backend/crud.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/crud.py) | 260 | Standalone CRUD helper functions for legacy database access. | `create_company()`, `create_user()`, `get_employees()`, `create_raw_material()` | Invoked by selected router endpoints. |
| [`backend/routers/auth_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/auth_router.py) | 100 | Routes for login authentication, user creation, user listing, editing, deletion. | `/auth/token`, `/auth/users` | Uses `auth.py`, `models.User`, `schemas.User`. |
| [`backend/routers/config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py) | 160 | Company profile endpoints, logo image uploads, production ratio configs, unit definitions. | `/config/company`, `/config/company/logo`, `/config/ratios`, `/config/units` | Writes to `models.CompanyProfile`, uploads to `uploads/`. |
| [`backend/routers/hr_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py) | 480 | Human resource management: employee master, attendance logs, wage advances, payroll generation. | `/hr/employees`, `/hr/attendance`, `/hr/wages`, `/hr/payroll/calculate` | Reads/writes `models.Employee`, `Attendance`, `WageRecord`, `Payroll`. |
| [`backend/routers/inventory_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py) | 275 | Raw material purchases, production runs, finished goods inventory, stock tracking at date. | `/inventory/raw_materials`, `/inventory/production`, `/inventory/products`, `/inventory/stock_at_date` | Updates `models.RawMaterialPurchase`, `ProductEntry`, `Product`. |
| [`backend/routers/ledger_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/ledger_router.py) | 90 | Financial accounts and double-entry transaction synchronization routes. | `/ledger/accounts`, `/ledger/transactions` | Operates on `models.Account`, `models.Transaction`. |
| [`backend/routers/product_type_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/product_type_router.py) | 75 | CRUD operations for product classification taxonomy. | `/config/product_types/` | Operates on `models.ProductType`. |
| [`backend/routers/sales_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py) | 75 | Client master records and legacy sales invoices. | `/sales/clients`, `/sales/invoices` | Operates on `models.Client`, `models.Invoice`. |
| [`backend/routers/sync_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py) | 410 | Universal bidirectional sync engine supporting 45 tables; natural-key matching, tombstone deletion. | `/sync/tables`, `/sync/stats`, `/sync/push/{table}`, `/sync/pull/{table}`, `/sync/delete/{table}` | Dynamic SQL table inspection against all 45 sync tables. |
| [`backend/routers/vendor_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py) | 60 | Raw material vendor and supplier directory CRUD. | `/vendors/` | Operates on `models.Vendor`. |

---

### 4. Frontend Source File Inventory (`frontend/lib/`)

#### Core & Services (`frontend/lib/services/` & `providers/`)

| File Path | Lines | Primary Responsibility | Important Symbols / Classes | Connected Files |
| :--- | :--- | :--- | :--- | :--- |
| [`frontend/lib/main.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/main.dart) | 52 | Flutter entry point; initializes base URL, token, auto-sync, MultiProvider, Material theme. | `main()`, `MyApp` | Consumes `ApiService`, `SyncService`, `CompanyProvider`, routes to `LoginScreen` or `DashboardScreen`. |
| [`frontend/lib/providers/company_provider.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/providers/company_provider.dart) | 22 | Provider holding company name, profile info, notifying UI when company profile changes. | `CompanyProvider` | Listened to by `main.dart` and `custom_scaffold.dart`. |
| [`frontend/lib/services/api_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart) | 4,873 | Central data access service. Manages SQLite queries for all entities, offline tokens, dirty flags, auto-sync triggers. | `ApiService`, `login()`, `getAppConfigurations()`, `getEmployees()`, `calculatePayroll()`, `getProducts()` | Core engine used by all 21 screens; relies on `DatabaseHelper`, `TransactionService`, `SyncService`. |
| [`frontend/lib/services/sync_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart) | 817 | Background sync manager. Detects connectivity, polls cloud, pushes dirty records, pulls cloud rows, resolves conflicts. | `SyncService`, `initAutoSync()`, `triggerAutoSync()`, `syncAllDetailed()`, `syncTable()`, `dataChangeNotifier` | Interacts with `http`, `sqflite`, `database_helper.dart`, called across all edit/create dialogs. |
| [`frontend/lib/services/database_helper.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart) | 1,698 | SQLite database manager. Creates 46 tables, executes schema upgrades (v1 to v15), manages column safety and indexes. | `DatabaseHelper`, `database`, `_onCreate()`, `_onUpgrade()`, `_onOpen()` | Manages local `ssms.db`; consumed by `ApiService`, `SyncService`, `TransactionService`, `InvoiceService`. |
| [`frontend/lib/services/transaction_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart) | 267 | Accounting ledger engine. Manages double-entry credit/debit records, recalculates bank & petty cash balances. | `TransactionService`, `saveTransaction()`, `deleteTransaction()`, `recalculatePaymentAccountBalance()` | Writes to `transactions` & `accounts`; triggers `SyncService`. Used by `DailyLedgerScreen`, `InvoiceService`. |
| [`frontend/lib/services/invoice_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart) | 519 | GST Tax invoice business logic; invoice sequencing, tax and freight calculations, ledger transaction links. | `InvoiceService`, `generateInvoiceNo()`, `calculateGst()`, `saveGstInvoice()`, `_syncGstInvoiceToLedger()` | Consumed by `GstInvoiceScreen`, interacts with `TransactionService`. |
| [`frontend/lib/services/calculation_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/calculation_service.dart) | 93 | Pure static calculation utility for invoice subtotals, GST distributions, gross/net salaries, and maintenance sums. | `CalculationService`, `calculateInvoiceTotal()`, `calculateNetSalary()`, `calculateGST()` | Reused across `ApiService`, `InvoiceService`, and HR screens. |
| [`frontend/lib/services/pdf_invoice_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/pdf_invoice_service.dart) | 1,320 | High-fidelity PDF document builder for formal GST Invoices, delivery challans, and customer receipts. | `PdfInvoiceService`, `generateInvoicePdf()`, `generateDeliveryChallan()` | Uses `pdf` and `printing` packages; invoked from `GstInvoiceScreen` and `InvoiceSuccessDialog`. |
| [`frontend/lib/services/spare_parts_catalog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/spare_parts_catalog.dart) | 460 | Static repository of machinery and vehicle spare part categories, parts lists, and unit types. | `SparePartsCatalog`, `vehicleTypes`, `machineTypes`, `getVehicleParts()` | Used by maintenance dialogs and `SparePartsManagementScreen`. |
| [`frontend/lib/services/vm_expense_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/vm_expense_service.dart) | 110 | Aggregation service for vehicle and machinery operational expenses. | `VmExpenseService`, `getVehicleExpenses()`, `getMachineExpenses()` | Consumed by asset and vehicle management screens. |

#### Screens (`frontend/lib/screens/`)

| Screen File Path | Lines | Core Responsibilities & Features |
| :--- | :--- | :--- |
| [`login_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/login_screen.dart) | 280 | User authentication, cloud login with SQLite fallback, custom server URL configuration dialog. |
| [`dashboard_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/dashboard_screen.dart) | 340 | High-level operations overview, KPI summary cards (sales, purchases, inventory, cash), quick-access navigation grid. |
| [`billing_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/billing_screen.dart) | 65 | Sub-navigation container for Billing & Operations, linking to Sales, Purchases, GST Invoices. |
| [`sales_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/sales_screen.dart) | 2,750 | Customer orders, commercial invoices, delivery status, customer payment collection, receipt history. |
| [`purchase_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/purchase_screen.dart) | 1,820 | Raw material procurement from vendors, purchase orders, payment status, unit conversion, vendor ledger. |
| [`gst_invoice_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/gst_invoice_screen.dart) | 2,050 | Full GST-compliant tax invoicing; multi-item forms, HSN codes, IGST/CGST/SGST, buyer/company freight, PDF exports. |
| [`hr_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/hr_screen.dart) | 2,150 | Employee attendance marking, overtime/permission logging, salary advance payments, payroll generation & payslips. |
| [`employees_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/employees_screen.dart) | 1,850 | Employee master directory, personal information, wage type (Hourly/Daily/Monthly), base rate, permission rate. |
| [`attendance_view_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/attendance_view_screen.dart) | 80 | Visual monthly calendar overview of employee attendance (Present, Absent, Overtime, Permission). |
| [`inventory_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/inventory_screen.dart) | 190 | Real-time stock levels of raw materials and finished products, conversion ratios, inventory ledger audit. |
| [`product_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/product_screen.dart) | 380 | Product taxonomy definition, primary/secondary unit bindings, conversion multiplier configuration. |
| [`production_tab.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/production_tab.dart) | 730 | Factory production logging; records finished goods produced and automatically deducts raw materials based on ratios. |
| [`daily_ledger_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/daily_ledger_screen.dart) | 959 | Financial transaction log; filters by account, module, date range; displays debit, credit, and running balances. |
| [`payment_account_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/payment_account_screen.dart) | 460 | Bank accounts & cash desks; bank details (IFSC, A/C, branch), opening balances, live sync trigger. |
| [`config_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config_screen.dart) | 1,890 | Global configuration tabs: Company Profile, Logo, Product Types, Units, Ratios, Expense Types, Spare Parts. |
| [`factory_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/factory_management_screen.dart) | 680 | Factory machinery hub; motor specs, machine operational state, maintenance schedules, breakdown history. |
| [`asset_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_management_screen.dart) | 740 | Consolidated asset registry; tabbed interface switching between Factory Machines and Fleet Vehicles. |
| [`asset_machine_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_machine_detail_screen.dart) | 1,450 | In-depth machine log: service history, spare parts consumption, breakdown records, maintenance costs. |
| [`asset_vehicle_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_vehicle_detail_screen.dart) | 880 | Vehicle details, service history, spare parts usage, maintenance costs, driver allocation. |
| [`vehicle_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/vehicle_management_screen.dart) | 1,940 | Fleet vehicle registry; registration numbers, document expiries (Insurance, Fitness, Tax, Pollution), service logs. |
| [`spare_parts_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/spare_parts_management_screen.dart) | 990 | Spare parts inventory management; stock on hand, min stock thresholds, category assignment for machines/vehicles. |

#### Widgets (`frontend/lib/widgets/`)

| Widget File Path | Lines | Core Responsibilities |
| :--- | :--- | :--- |
| [`custom_scaffold.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/custom_scaffold.dart) | 390 | Master shell with navigation drawer, user profile header, company badge, and sync status indicator. |
| [`asset_dialogs.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/asset_dialogs.dart) | 4,600 | Comprehensive collection of modal dialogs for asset registration, document uploads, and expense tracking. |
| [`factory_asset_maintenance_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/factory_asset_maintenance_dialog.dart) | 620 | Dialog for entering machine maintenance, servicing particulars, spare parts used, and labor charges. |
| [`invoice_success_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/invoice_success_dialog.dart) | 380 | Post-creation invoice modal offering instant PDF viewing, printing, sharing, and payment registration. |
| [`vehicle_document_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/vehicle_document_dialog.dart) | 240 | Modal dialog for attaching and updating vehicle compliance documents (RC, Insurance, FC, Permit). |
| [`vehicle_maintenance_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/vehicle_maintenance_dialog.dart) | 660 | Detailed vehicle service entry modal with category-filtered spare parts selection and workshop expenses. |
