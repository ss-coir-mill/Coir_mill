# Universal Asset Management Final Architecture Blueprint

> **Master Architecture Document:** SS Coir Account Manager  
> **Date:** October 31, 2026  
> **Auditor & Lead Architect:** Senior Software Architect, Flutter Architect, FastAPI Backend Architect, MySQL Database Architect & Security Auditor  
> **Project Scope:** Comprehensive Technical Blueprint for Universal Asset Management  
> **Status:** ARCHITECTURE & PLANNING BLUEPRINT ONLY. Zero source code or database records modified.

---

## 1. Executive Summary: Current vs. Proposed Architecture

### The Current State
The existing asset management system operates as two separate, hardcoded silos: **Vehicle Management** and **Factory Machinery**. Crucially, the entire asset module bypasses the FastAPI backend, relying on direct client-to-database TCP connections (`DatabaseHelper` $\rightarrow$ `mysql_client` over port 3306), compiling database credentials into the mobile binary and scattering records across three overlapping table generations (`assets`, `vehicles`, `factory_assets`).

### The Proposed Universal State
The proposed Universal Asset Management architecture consolidates all physical assets—logistics vehicles, coir manufacturing machinery, electrical infrastructure, plumbing/pipelines, agriculture implements, and IT equipment—into a **unified, metadata-driven system**.

```mermaid
flowchart TD
    subgraph Current["Current Fragmented Architecture"]
        C_UI["Siloed Screens (Vehicle vs Factory)"]
        C_SQL["Direct MySQL TCP (Port 3306) from Mobile App"]
        C_DB["Fragmented Tables (vehicles, factory_assets, assets)"]
        C_UI --> C_SQL --> C_DB
    end

    subgraph Proposed["Proposed Universal Architecture"]
        P_UI["UniversalAssetHomeScreen (Add Assets List, Maintenance, Reports)"]
        P_API["FastAPI AssetRouter (REST HTTPS + RBAC + Tenant Validation)"]
        P_DB["Normalized Hybrid Schema (assets + asset_field_values)"]
        P_CTE["Central Transaction Engine (transaction_service.dart)"]
        
        P_UI -->|HTTPS Bearer JWT| P_API
        P_API --> P_DB
        P_UI --> P_CTE
        P_CTE --> P_DB
    end
```

---

## 2. Component Comparison: Existing vs. Proposed

| Architectural Dimension | Existing Implementation | Proposed Universal Architecture | Strategic Benefit |
| :--- | :--- | :--- | :--- |
| **Communication Protocol** | Direct TCP MySQL connection from mobile client (port 3306). | Secure HTTPS REST APIs via FastAPI (`/assets`, `/asset-maintenance`). | Eliminates client-side DB credentials; protects database behind VPC/firewall. |
| **Asset Categories** | Hardcoded to Vehicles and Factory Machinery. | Universal metadata-driven engine supporting arbitrary categories. | Any new asset type can be added via UI in seconds without code changes or DDL alters. |
| **Primary Tables** | Split across `vehicles`, `factory_assets`, `assets`. | Unified `assets` core table + typed `asset_field_values`. | Single source of truth; zero duplicate rows or phantom records. |
| **Form Layout** | Hardcoded `.dart` dialogs with fixed text fields. | `DynamicFormRenderer` generating inputs from `asset_field_definitions`. | Form layouts adapt automatically to selected category with typed validations. |
| **Maintenance Tracking** | Partially split between `asset_maintenance` and legacy unused tables. | Unified `asset_maintenance` with line-item `particulars` and documents. | Standardized itemization (parts, labour, oil) across all asset types. |
| **Document Storage** | Fragmented across `vehicle_documents`, `vehicle_maintenance_documents`. | Unified `asset_documents` and `asset_maintenance_documents`. | Centralized document repository with automated statutory expiry reminders. |
| **Multi-Tenancy** | Client-side `company_id` filter in raw SQL strings. | Server-side dependency injection (`get_current_company_id`) and double-check. | Prevents horizontal privilege escalation and ID spoofing. |
| **Accounting Integration** | Direct call to `TransactionService` with hardcoded module names. | Central Transaction Engine integration with unified source signatures. | 100% financial integrity, zero duplicate debits, automatic account balance sync. |
| **Configuration** | Scattered across generic `app_configurations` categories. | Dedicated `Settings & Config → Asset Configuration` with 5 tabs. | Clear administrative boundary for types, sections, fields, and templates. |
| **Reporting** | Basic screen lists without unified cost rollups. | Comprehensive Reporting Tab with 11 specialized reports (TCO, CAPEX, Overdue). | Full visibility into asset lifecycle costs and statutory compliance. |

---

## 3. The 10 Technical Architecture Diagrams

### Diagram 1: Proposed Universal Asset Management Architecture
```mermaid
flowchart TD
    subgraph Client["Flutter Mobile Client (frontend)"]
        U_HOME["UniversalAssetHomeScreen\n(Add Assets List | Maintenance | Reports)"]
        U_FORM["AssetFormScreen (Dynamic Form Renderer)"]
        U_MNT["MaintenanceFormDialog (Particulars & Invoices)"]
        U_REP["AssetReportsTab (11 Exportable Reports)"]
        U_CONF["AssetConfigurationScreen (Settings & Config)"]
        U_TS["TransactionService (Financial Ledger Engine)"]
        
        U_HOME --> U_FORM
        U_HOME --> U_MNT
        U_HOME --> U_REP
    end

    subgraph Backend["FastAPI Cloud Backend (Render)"]
        ROUTER["backend/routers/asset_router.py"]
        AUTH_DEP["auth.get_current_user & get_current_company_id"]
        RBAC_DEP["rbac.require_permission('assets', 'action')"]
        SCHEMAS["Pydantic Data Contracts (AssetCreateIn, MaintenanceIn)"]
        
        ROUTER --> AUTH_DEP
        ROUTER --> RBAC_DEP
        ROUTER --> SCHEMAS
    end

    subgraph Database["Hostinger Cloud MySQL (u528000132_ssms_db)"]
        T_AST[("assets (Core Physical Registry)")]
        T_VAL[("asset_field_values (Dynamic Custom Specs)")]
        T_MNT[("asset_maintenance (Service Records)")]
        T_PART[("asset_maintenance_particulars (Line Costs)")]
        T_DOC[("asset_documents & maintenance_docs")]
        T_CONF[("asset_types, asset_sections, field_defs")]
        T_TXN[("transactions (Central Ledger)")]
        T_ACC[("accounts (Current Balances)")]
    end

    U_HOME -->|HTTPS REST| ROUTER
    U_FORM -->|HTTPS REST| ROUTER
    U_MNT -->|HTTPS REST| ROUTER
    U_REP -->|HTTPS REST| ROUTER
    U_CONF -->|HTTPS REST| ROUTER

    U_MNT -->|Financial Debit| U_TS
    U_TS -->|Recalculate Balance| T_TXN
    U_TS -->|Update Balance| T_ACC

    ROUTER --> T_AST
    ROUTER --> T_VAL
    ROUTER --> T_MNT
    ROUTER --> T_PART
    ROUTER --> T_DOC
    ROUTER --> T_CONF
```

---

### Diagram 2: Add Asset Registration Workflow
```mermaid
sequenceDiagram
    autonumber
    participant User as Plant Operator / Admin
    participant UI as AddAssetScreen
    participant API as FastAPI (/assets)
    participant DB as Cloud MySQL

    User->>UI: Selects Asset Category (e.g. 'Vehicle' or 'Factory Machine')
    UI->>API: GET /asset-types/{id}/form-schema
    API-->>UI: FormSchema (Sections, Typed Fields, Dropdown Lookups)
    UI->>UI: DynamicFormRenderer builds typed input widgets
    User->>UI: Fills core details + dynamic attributes + picks photos
    UI->>UI: Form validation (Regex, Mandatory checks, Positive numbers)
    User->>UI: Clicks "Save Asset"
    UI->>API: POST /assets (Payload: Core + FieldValues array)
    API->>API: Verify company_id & require_permission('assets', 'create')
    API->>DB: BEGIN TRANSACTION
    API->>DB: INSERT INTO assets (...) -> asset_id
    API->>DB: INSERT INTO asset_field_values (batch values)
    API->>DB: COMMIT TRANSACTION
    API-->>UI: Asset Created Successfully (AssetDetailOut)
    UI->>User: Displays Asset in Register with Status Badge
```

---

### Diagram 3: Dynamic Asset Form Generation
```mermaid
flowchart LR
    Schema["API Schema Response:\n[Section: 'Engine Specs']\n- field: 'motor_hp' (decimal)\n- field: 'fuel_type' (dropdown)\n- field: 'fc_expiry' (date)"] --> Parser["Flutter FormSchemaParser"]
    
    Parser --> S_Card["Render ExpansionTile('Engine Specs')"]
    S_Card --> W1["TextFormField(keyboardType: decimal) -> 'motor_hp'"]
    S_Card --> W2["ContextualLookupDropdown -> 'fuel_type'"]
    S_Card --> W3["DatePickerField -> 'fc_expiry'"]
    
    W1 --> FormState["FormState Map: {field_def_id: value}"]
    W2 --> FormState
    W3 --> FormState
```

---

### Diagram 4: Asset Maintenance Workflow
```mermaid
flowchart TD
    Start["User opens Maintenance Tab -> Clicks 'Log Service'"] --> SelectAsset["Select Asset from Searchable Dropdown"]
    SelectAsset --> Header["Enter Service Date, Workshop Vendor, Bill No, Status"]
    Header --> LineItems["Add Particulars Line Items:\n- Spare Part (from catalog)\n- Labour charges\n- Lubricants / Oil\n- Enter Quantities & Rates"]
    LineItems --> AutoSum["UI Computes Total Amount = Sum(Particulars)"]
    AutoSum --> PayDetails["Enter Paid Amount & Select Payment Account (Cash / Bank)"]
    PayDetails --> AttachDoc["Attach Workshop Bill / Tax Invoice (Upload to /documents)"]
    AttachDoc --> Submit["Click 'Save Maintenance Record'"]
    
    Submit --> PostAPI["POST /asset-maintenance (Saves Header, Particulars, Docs)"]
    PostAPI --> PostLedger{"paid_amount > 0 ?"}
    PostLedger -- Yes --> CTE["Invoke TransactionService.saveTransaction()\n- Debit from Payment Account\n- Post Journal Entry in transactions table\n- Recalculate Account Balance"]
    PostLedger -- No --> Done["Service Logged as Unpaid (No Ledger Debit)"]
    CTE --> Done
```

---

### Diagram 5: Asset Expense and Accounting Integration
```mermaid
flowchart TD
    subgraph Trigger["Operational Trigger Events"]
        E1["Asset Purchase (CAPEX)"]
        E2["Routine Service / Repairs (OPEX)"]
        E3["Vehicle Fuel / Diesel (OPEX)"]
        E4["Statutory Insurance / FC Renewal (Compliance)"]
        E5["Asset Scrap Sale (Capital Recovery)"]
    end

    subgraph Gateway["Transaction Integration Gateway"]
        CHK["findExistingAssetTransaction(recordId)"]
        VAL["Validate Amount > 0 & Account Exists"]
    end

    subgraph CTE["Central Transaction Engine (transaction_service.dart)"]
        ST["saveTransaction(...)"]
        RECALC["recalculatePaymentAccountBalance(accountName)"]
    end

    subgraph DB["Financial Tables"]
        T_TXN[("transactions table\n(source_module='ASSET_MANAGEMENT')")]
        T_ACC[("accounts table\n(current_balance)")]
    end

    E1 -->|Debit| VAL
    E2 -->|Debit| VAL
    E3 -->|Debit| VAL
    E4 -->|Debit| VAL
    E5 -->|Credit| VAL

    VAL --> CHK
    CHK --> ST
    ST --> T_TXN
    T_TXN --> RECALC
    RECALC --> T_ACC
```

---

### Diagram 6: Asset Reports Data Flow
```mermaid
flowchart LR
    Req["User selects Report (e.g. Total Cost of Ownership) & Filters"] --> FlutterUI["AssetReportsTab"]
    FlutterUI --> API["FastAPI /asset-reports/tco?company_id=1&type_id=2"]
    
    API --> SQL["Execute Optimized SQL Aggregate Join:\nassets + asset_maintenance + transactions"]
    SQL --> Res["JSON Response: Category Totals, Cost Breakdown, Asset Rows"]
    
    Res --> FlutterUI
    FlutterUI --> Grid["Interactive Data Table & KPI Cards"]
    Grid --> Export{"User clicks Export?"}
    Export -- PDF --> PDF_Gen["PdfInvoiceService (Generates Landscape A4 PDF)"]
    Export -- Excel --> CSV_Gen["CSV Exporter (Generates UTF-8 Spreadsheet)"]
```

---

### Diagram 7: Asset Configuration Inheritance
```mermaid
graph TD
    subgraph SystemLevel["1. System Scope (Predefined Global Templates)"]
        S_V["Vehicle Template (14 Standard Fields)"]
        S_M["Machinery Template (12 Standard Fields)"]
        S_E["Electrical Template (8 Standard Fields)"]
    end

    subgraph OrgLevel["2. Organisation Scope (Parent Organization Standards)"]
        O_V["Inherits S_V + Adds 'Fleet Route Zone'"]
        O_M["Inherits S_M + Adds 'Power Substation ID'"]
    end

    subgraph CompanyLevel["3. Company Scope (Operating Factory Customizations)"]
        C_V["Inherits O_V + Toggles 'Pollution Expiry' On/Off"]
        C_M["Inherits O_M + Adds 'Factory Shed Bay Number'"]
    end

    SystemLevel --> OrgLevel
    OrgLevel --> CompanyLevel
    CompanyLevel --> FormUI["Final Effective Form Schema in Mobile Client"]
```

---

### Diagram 8: Existing-to-New Database Migration
```mermaid
flowchart TD
    subgraph LegacyTables["Existing Production Tables"]
        L_VEH[("vehicles (1 record)\nEicher Lorry TN-33-AX-1234")]
        L_AST[("assets (1 record)\nBase Asset ID 1")]
        L_DOC[("vehicle_documents (2 records)\nRC & Insurance files")]
        L_EXP[("asset_expenses (1 record)\nDiesel expense")]
        L_TXN[("transactions (6 records)\nLinked Financial Debits")]
    end

    subgraph Script["Python Migration Script (backend/migrate_to_universal_assets.py)"]
        S1["1. Pre-Flight Verification & Dry Run"]
        S2["2. Seed System Asset Types (VEHICLE, MACHINERY)"]
        S3["3. Migrate Core Entity into 'assets' (Preserving ID=1)"]
        S4["4. Extract Dynamic Specs into 'asset_field_values'"]
        S5["5. Migrate Files into 'asset_documents'"]
        S6["6. Record Mapping in 'asset_legacy_mappings'"]
        S7["7. Post-Migration Parity Verification"]
    end

    subgraph UniversalTables["Target Universal Schema"]
        U_AST[("assets (id=1, asset_code='TN-33-AX-1234')")]
        U_VAL[("asset_field_values (current_km, fc_expiry)")]
        U_DOC[("asset_documents (file_path, expiry)")]
        U_MAP[("asset_legacy_mappings")]
    end

    L_VEH --> Script
    L_AST --> Script
    L_DOC --> Script
    L_EXP --> Script
    L_TXN --> Script

    Script --> U_AST
    Script --> U_VAL
    Script --> U_DOC
    Script --> U_MAP
```

---

### Diagram 9: RBAC and Company Isolation
```mermaid
flowchart TD
    ClientReq["Client Request: POST /asset-maintenance"] --> JWTExtract["Extract Bearer JWT -> User Account"]
    JWTExtract --> ActiveUser{"User Status == 'Active'?"}
    ActiveUser -- No --> E401["HTTP 401 Unauthorized"]
    ActiveUser -- Yes --> CompExtract["Extract 'X-Company-Id' Header"]
    
    CompExtract --> PermCheck{"RBACService.has_permission(user, company, 'assets.maintenance', 'create')?"}
    PermCheck -- No --> E403["HTTP 403 Forbidden"]
    PermCheck -- Yes --> ReadOnlyCheck{"Is User 'ReadOnly' Scope?"}
    ReadOnlyCheck -- Yes --> E403RO["HTTP 403 Forbidden: Read-Only users cannot execute mutations"]
    ReadOnlyCheck -- No --> ScopeCheck{"User authorized for Target Company?"}
    ScopeCheck -- No --> E403Comp["HTTP 403 Forbidden: Access Denied to Company"]
    ScopeCheck -- Yes --> DBExec["Execute Database Operation with company_id Filter"]
```

---

### Diagram 10: Deployment and API Communication
```mermaid
flowchart TD
    subgraph MobileDevice["Flutter Mobile App (Android / Desktop)"]
        UI_APP["SS Coir Account Manager"]
        SEC_STORE["Encrypted SharedPreferences (JWT Token Only - NO DB Credentials)"]
    end

    subgraph Internet["Public Internet"]
        HTTPS_TRAFFIC["HTTPS (Port 443) Bearer Token + X-Company-Id"]
    end

    subgraph RenderCloud["Render Web Service (FastAPI Backend)"]
        UVICORN["Uvicorn ASGI Runner (Port $PORT)"]
        PRE_DEPLOY["Pre-Deploy Command: alembic upgrade head (Safe Migration)"]
        APP_CODE["FastAPI Application (asset_router.py)"]
        UPLOADS_VOL["Persistent Disk Mount (/uploads)"]
        
        PRE_DEPLOY -.->|Executes Prior to Boot| UVICORN
        UVICORN --> APP_CODE
        APP_CODE --> UPLOADS_VOL
    end

    subgraph HostingerVPC["Hostinger Cloud MySQL Infrastructure"]
        MYSQL_DB[("MySQL 8.0 Database (srv1493.hstgr.io:3306)\nStrict IP / Backend Firewall Access")]
    end

    UI_APP --> HTTPS_TRAFFIC
    HTTPS_TRAFFIC --> UVICORN
    APP_CODE -->|SQLAlchemy Connection Pool (pool_recycle=60)| MYSQL_DB
```

---

## 4. Master Implementation Risk Register

| Risk ID | Risk Description | Affected Subsystem | Business Impact | Severity | Prevention Strategy | Validation & Acceptance Test |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **RSK-01** | Duplicate asset counts in reports due to legacy table overlap. | Asset Reports | Inflated company asset valuations and incorrect balance sheets. | **High** | Reports query the unified `assets` table as the sole source of truth; no legacy table unions. | Generate Asset Register; verify count matches physical assets exactly. |
| **RSK-02** | Disconnected ledger transactions during maintenance edit. | Central Transaction Engine | Phantom balances or duplicate debits in Petty Cash / Bank. | **High** | `findExistingAssetTransaction()` checks universal and legacy source signatures before upserting. | Edit a maintenance bill amount; verify existing transaction updates without creating a second row. |
| **RSK-03** | Broken document references after file migration. | Asset Documents | Inability to retrieve uploaded RC or workshop invoice PDFs. | **Medium** | Migration script copies exact relative file paths without altering server storage. | Click document preview on migrated vehicle; verify file opens immediately. |
| **RSK-04** | Cross-tenant asset leakage via URL manipulation. | Multi-Tenancy | Company A user views Company B machinery details. | **Critical** | Backend dependency strictly enforces `company_id == current_company.id` on all queries. | Attempt to fetch Company B asset ID from Company A session; confirm `404 Not Found`. |
| **RSK-05** | Loss of historical custom field values upon configuration change. | Dynamic Fields | Previously saved vehicle KM or machine HP vanishes from UI. | **High** | Non-destructive metadata rule: deactivating a field hides it from new forms but preserves `asset_field_values`. | Deactivate a field in Settings; open existing asset and verify historical value still renders. |
| **RSK-06** | Synchronous startup DDL deadlocks on Render deployment. | Cloud Deployment | Backend service crash during autoscaling or container restart. | **High** | Move all DDL and schema migrations into Render's Pre-Deploy command (`alembic upgrade head`). | Deploy update to Render; verify Uvicorn starts in under 3 seconds without running DDL. |
| **RSK-07** | Read-Only users mutating asset records via direct API calls. | Security / RBAC | Unauthorized staff modifying machinery or vehicle status. | **High** | `RBACService.is_read_only_user()` interceptor strictly denies any `POST`, `PUT`, `DELETE` request. | Send `PUT /assets/1` with Viewer token; confirm `403 Forbidden` response. |

