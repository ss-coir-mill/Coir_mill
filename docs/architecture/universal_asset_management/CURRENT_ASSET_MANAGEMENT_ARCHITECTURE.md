# Universal Asset Management – Complete Current Application Format & Architecture Documentation

> **Status:** Comprehensive Read-Only Architectural Assessment  
> **Target System:** SS Coir Account Manager (Universal Asset Management)  
> **Environment:** Hostinger Cloud MySQL (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
> **Date:** November 2026  
> **Mode:** STRICT READ-ONLY INSPECTION (Zero source code or database modifications)

---

## 1. Executive Summary

This document provides a comprehensive, read-only architectural assessment of the current **Asset Management** implementation across the Flutter frontend, FastAPI backend, and Hostinger Cloud MySQL database of the SS Coir Account Manager application.

### Key Architectural Findings:
1. **Co-existence of Two Architectural Eras:**
   - **Legacy Asset Architecture (Dual Silo System):** Hardcoded for two silos—**Vehicles** and **Factory Machinery**. Operates via legacy screens ([`AssetManagementScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_management_screen.dart), [`VehicleManagementScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/vehicle_management_screen.dart), [`FactoryManagementScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/factory_management_screen.dart)) that directly query MySQL using raw SQL through [`DatabaseHelper`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart) and [`ApiService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart).
   - **Universal Asset Architecture (Decisions 01–11, 20, 33, 34):** A unified, 3-tier, schema-driven metadata system. Operates via modern REST endpoints ([`UniversalAssetHomeScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart), [`AssetFormScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_form_screen.dart), [`AssetDetailScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_detail_screen.dart), and [`AssetConfigurationScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart)) connecting to 4 FastAPI REST routers (`asset_router`, `asset_config_router`, `asset_maintenance_router`, `asset_report_router`).
2. **Current Navigation & Entry Points:**
   - Both the main sidebar ([`CustomScaffold`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/custom_scaffold.dart#L561)) and the home dashboard ([`DashboardScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/dashboard_screen.dart#L84)) navigate directly to the new **[`UniversalAssetHomeScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart)**.
   - The [`AssetConfigurationScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart) is accessible from the top AppBar action icon in [`UniversalAssetHomeScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart) and as an independent configuration card outside the "System" section in [`ConfigScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config_screen.dart#L240).
3. **Database State in Production (`u528000132_ssms_db`):**
   - **Configuration tables are fully populated and active:** `asset_types` (96 rows), `asset_sections` (276 rows), `asset_field_definitions` (1,344 rows), `asset_lookup_fields` (94 rows).
   - **Operational business records:** `universal_assets` (0 rows), `vehicles` (0 rows), `factory_assets` (0 rows), `asset_maintenance_records` (0 rows). All live operational asset tables are clean, awaiting business registration.
4. **Maintenance & Financial Ledger Integration:**
   - Follows **Decision 20** ($1 \rightarrow N$ normalized payment vouchers per maintenance record).
   - Backend persists vouchers with `is_settled=True` and recalculates `total_cost`, `total_paid`, and `total_outstanding`.
   - Frontend [`AssetMaintenanceService._syncVoucherToCentralLedger`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_maintenance_service.dart#L147) immediately forwards payment vouchers to [`TransactionService.saveTransaction`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L18), updating company accounts, creating transactions under module `ASSETS`, and reflecting in the `DailyLedgerScreen`.

---

## 2. PHASE 1 – Asset Management Navigation & UI Structure

The application contains two navigation trees: the **Universal Asset Navigation Tree** (currently active) and the **Legacy Asset Navigation Tree** (preserved in codebase).

```mermaid
graph TD
    Dashboard["Dashboard Screen<br/>(dashboard_screen.dart)"] -->|Card Click| UAH["Universal Asset Home<br/>(universal_asset_home_screen.dart)"]
    Sidebar["Sidebar Navigation<br/>(custom_scaffold.dart)"] -->|Nav Item| UAH
    ConfigScreen["Settings & Configuration<br/>(config_screen.dart)"] -->|Config Card| ACS["Asset Configuration Screen<br/>(asset_configuration_screen.dart)"]

    subgraph "Universal Asset Module"
        UAH -->|AppBar Tune Icon| ACS
        UAH -->|Tab 0: FAB 'Register Asset'| AFS["Asset Form Screen<br/>(asset_form_screen.dart)"]
        UAH -->|Tab 0: Tap Asset Card| ADS["Asset Detail Screen<br/>(asset_detail_screen.dart)"]
        ADS -->|AppBar Edit Icon| AFS
        ADS -->|AppBar Delete Icon| DecomDialog["Decommission Dialog"]
        
        UAH -->|Tab 1: FAB 'Log Maintenance'| MFD["Maintenance Form Dialog<br/>(maintenance_form_dialog.dart)"]
        UAH -->|Tab 1: 'Vouchers' Button| MPD["Payment Vouchers Dialog<br/>(maintenance_payment_dialog.dart)"]
        UAH -->|Tab 1: 'Docs' Button| MDD["Maintenance Docs Dialog<br/>(maintenance_document_dialog.dart)"]
        
        UAH -->|Tab 2: Segmented Switch| UAR["Asset Reports Sub-views<br/>(Register, TCO, Reminders)"]
        UAH -->|Tab 2: Download Icon| CSVExport["CSV Export Endpoint"]
    end

    subgraph "Asset Configuration Module"
        ACS -->|Tab 0| TabCats["Asset Categories & Scopes"]
        ACS -->|Tab 1| TabForm["Form Builder & Field Defs"]
        ACS -->|Tab 2| TabLookup["Central Lookup Library"]
        ACS -->|Tab 3| TabTemplates["12 Predefined Templates"]
    end

    subgraph "Legacy Asset Module (Secondary/Standby)"
        LegacyHome["Asset Management Screen<br/>(asset_management_screen.dart)"]
        LegacyHome -->|Toggle 'Vehicles'| VMS["Vehicle Management Screen<br/>(vehicle_management_screen.dart)"]
        LegacyHome -->|Toggle 'Machinery'| FMS["Factory Management Screen<br/>(factory_management_screen.dart)"]
        VMS --> AVDS["Asset Vehicle Detail Screen<br/>(asset_vehicle_detail_screen.dart)"]
        FMS --> AMDS["Asset Machine Detail Screen<br/>(asset_machine_detail_screen.dart)"]
    end
```

### Detailed Screen-by-Screen Inventory

#### 1. Universal Asset Home Screen
* **Screen Name:** `UniversalAssetHomeScreen`
* **File:** [`frontend/lib/screens/assets/universal_asset_home_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart)
* **Purpose:** Central operational portal for Universal Asset Management, providing 3 core functional tabs: Assets Registry, Maintenance Hub, and Analytical Reports.
* **Available Actions & Buttons:**
  - `AppBar Tune Action (Icons.tune)`: Pushes to `AssetConfigurationScreen`.
  - `AppBar Refresh Action (Icons.refresh)`: Re-fetches categories, assets, maintenance, and reports.
  - `Tab 0 Search & Filter Bar`: Search input with clear button, category choice chips (`All Categories`, `Vehicles`, `Machinery`, etc.).
  - `Tab 0 FAB 'Register Asset'`: Pushes to `AssetFormScreen` in Create mode.
  - `Tab 0 Asset Card Tap`: Pushes to `AssetDetailScreen` with asset ID.
  - `Tab 1 Search & Filter Bar`: Filter by maintenance status (`Scheduled`, `In Progress`, `Completed`, `Cancelled`) and payment status (`Unpaid`, `Partially Paid`, `Fully Paid`, `Advance Paid`).
  - `Tab 1 FAB 'Log Maintenance'`: Opens `MaintenanceFormDialog`.
  - `Tab 1 Card 'Docs (N)' Button`: Opens `MaintenanceDocumentDialog`.
  - `Tab 1 Card 'Vouchers (N)' Button`: Opens `MaintenancePaymentDialog`.
  - `Tab 2 SegmentedButton`: Toggles between `Register`, `TCO`, and `Reminders`.
  - `Tab 2 CSV Download Button`: Launches external URL for backend CSV export.
* **Displayed Information:**
  - Asset summary chips, status badges, location, purchase cost formatted in ₹ INR.
  - Maintenance code, asset code, service center, maintenance date, total cost, total paid, outstanding balance, payment status badge.
  - 4 KPI cards: Total Assets, Asset Valuation (in ₹ Lakhs), Lifetime Maintenance (in ₹ Lakhs), Overdue Reminders count.
* **Navigation Destinations:** `AssetConfigurationScreen`, `AssetFormScreen`, `AssetDetailScreen`, `MaintenanceFormDialog`, `MaintenancePaymentDialog`, `MaintenanceDocumentDialog`.
* **Status:** **VERIFIED**

#### 2. Asset Form Screen (Create & Edit)
* **Screen Name:** `AssetFormScreen`
* **File:** [`frontend/lib/screens/assets/asset_form_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_form_screen.dart)
* **Purpose:** Unified registration and update screen for any physical asset, combining standard core metadata with category-specific dynamic fields.
* **Available Actions & Buttons:**
  - `AppBar SAVE Button`: Validates form and saves asset via REST API (`POST /api/v1/assets` or `PUT /api/v1/assets/{id}`).
  - `Category Dropdown`: Selects asset category (triggers dynamic schema reload).
  - `Date Picker`: Date selector for purchase date.
  - `Status Dropdown`: Active, Under Maintenance, Breakdown, Decommissioned, Disposed.
* **Displayed Information:**
  - Standard fields: Asset Code, Asset Name, Model/Make, Serial/Chassis Number, Physical Location, Purchase Cost, Purchase Date, Status, Remarks.
  - Dynamic Sections & Fields: Rendered by [`DynamicFormRenderer`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/dynamic_form_renderer.dart) based on selected category schema.
* **Navigation Destinations:** Returns `true` to `UniversalAssetHomeScreen` or `AssetDetailScreen` upon successful save.
* **Status:** **VERIFIED**

#### 3. Asset Detail Screen
* **Screen Name:** `AssetDetailScreen`
* **File:** [`frontend/lib/screens/assets/asset_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_detail_screen.dart)
* **Purpose:** Single source of truth profile for a registered asset, displaying core metrics, category specifications, service logs count, and audit info.
* **Available Actions & Buttons:**
  - `AppBar Edit Action (Icons.edit_outlined)`: Navigates to `AssetFormScreen` with asset map in Edit mode.
  - `AppBar Decommission Action (Icons.delete_outline)`: Opens confirmation dialog to safely decommission asset under Decision 08 safeguards.
* **Displayed Information:**
  - Asset name, code, category badge, status badge, description.
  - Metrics row: Acquisition Cost (₹), Service Logs count.
  - Core Specifications: Model/Make, Serial Number, Location, Purchase Date, Assigned Custodian.
  - Dynamic Category Attributes: Key-value rows for all filled dynamic custom attributes.
  - Notes and remarks card.
* **Navigation Destinations:** `AssetFormScreen`, pops back to `UniversalAssetHomeScreen`.
* **Status:** **VERIFIED**

#### 4. Asset Configuration Screen
* **Screen Name:** `AssetConfigurationScreen`
* **File:** [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart)
* **Purpose:** Administrative console for managing asset types, layout sections, field definitions, central lookup library, and industry templates.
* **Available Actions & Tabs:**
  - `Tab 0 (Asset Categories)`: Create new asset type, edit type name/icon/category, toggle active/inactive status, delete category.
  - `Tab 1 (Form Builder & Fields)`: Category selector, add section dialog, add custom field dialog, add from lookup library dialog, restore defaults, reorder fields, toggle field visibility, delete field definition.
  - `Tab 2 (Field Lookup Library)`: Search lookup fields, filter by category/subtype/data type, preview default options badges, create custom lookup field, add field directly to selected asset type.
  - `Tab 3 (Templates Overview)`: Previews 12 predefined industry templates, 'Seed All 12 Templates' button.
* **Navigation Destinations:** Back to caller (`UniversalAssetHomeScreen` or `ConfigScreen`).
* **Status:** **VERIFIED**

#### 5. Maintenance Form Dialog
* **Screen Name:** `MaintenanceFormDialog`
* **File:** [`frontend/lib/widgets/maintenance_form_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/maintenance_form_dialog.dart)
* **Purpose:** Modal dialog to log a new maintenance event, work order, line particulars, and optional initial payment.
* **Available Actions & Buttons:**
  - Asset picker dropdown.
  - Code generator (auto-formats `MNT-YYYYMMDD-HHMM`).
  - Maintenance Type dropdown (`Periodic Service`, `Preventive`, `Breakdown`, `Inspection`, `Overhaul`).
  - Add line particular button (Item Description, Type, Qty, Unit Price, Amount, Notes).
  - Include Initial Payment checkbox (expands Advance/Deposit payment fields).
  - Submit Button: Sends payload to `POST /api/v1/asset-maintenance`.
* **Status:** **VERIFIED**

#### 6. Maintenance Payment Dialog (Payment Vouchers)
* **Screen Name:** `MaintenancePaymentDialog`
* **File:** [`frontend/lib/widgets/maintenance_payment_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/maintenance_payment_dialog.dart)
* **Purpose:** Records normalized multi-payment vouchers (Advance, Part Payment, Final Settlement, Refund) and lists existing payment history for a maintenance event.
* **Available Actions & Buttons:**
  - Input Payment Type (`Advance`, `Part Payment`, `Final Settlement`, `Refund`, `Adjustment`).
  - Input Payment Mode (`Bank Transfer`, `UPI`, `Cash`, `Cheque`).
  - Payment Account (text/dropdown targeting company accounts).
  - Amount input (prefilled with outstanding balance).
  - Reference number (cheque / UTR / transaction ID).
  - Record Payment button: Calls `POST /api/v1/asset-maintenance/{id}/payments`, then syncs to Central Ledger.
* **Status:** **VERIFIED**

#### 7. Maintenance Document Dialog
* **Screen Name:** `MaintenanceDocumentDialog`
* **File:** [`frontend/lib/widgets/maintenance_document_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/maintenance_document_dialog.dart)
* **Purpose:** File uploader and viewer for workshop bills, job cards, and replacement parts photos.
* **Available Actions & Buttons:**
  - Document Title input.
  - Category selector (`Invoice`, `Workshop Bill`, `Job Card`, `Replaced Parts Photo`, `Warranty Certificate`, `Inspection Report`, `Other`).
  - File picker button (enforces 10 MB limit under Decision 34).
  - Upload Button: Multipart upload to `POST /api/v1/asset-maintenance/{id}/documents`.
  - View/Download action for existing documents.
* **Status:** **VERIFIED**

#### 8. Legacy Asset Screens (Preserved)
* **Files:**
  - [`frontend/lib/screens/asset_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_management_screen.dart)
  - [`frontend/lib/screens/vehicle_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/vehicle_management_screen.dart)
  - [`frontend/lib/screens/factory_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/factory_management_screen.dart)
  - [`frontend/lib/screens/asset_vehicle_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_vehicle_detail_screen.dart)
  - [`frontend/lib/screens/asset_machine_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_machine_detail_screen.dart)
* **Status:** **VERIFIED** (Present in codebase, replaced by Universal Asset screens in main navigation).

---

## 3. PHASE 2 – Current UI Format & User Journey

### UI Components & Layout Guidelines
1. **Scaffolding & Navigation:** Standard Material 3 design with responsive viewports. Mobile view (<680px) stacks cards and actions; desktop view expands tables and split-pane controls.
2. **Cards & Badges:**
   - Status indicators utilize translucent pill badges (`Active` = Green, `Under Maintenance` = Orange, `Breakdown` = Red, `Decommissioned` = Grey).
   - Financial summaries highlight amounts using ₹ INR locale formatting (`en_IN`).
3. **Form Rendering (`DynamicFormRenderer`):**
   - Supports expandable `ExpansionTile` sections (collapsible) and flat `Card` containers.
   - Text inputs, numeric inputs, date pickers, dropdown selects, and toggle switches adapt dynamically according to field specifications.
4. **Dialogs & Bottom Sheets:** Form dialogs are wrapped in `ConstrainedBox(maxWidth: 720, maxHeight: 750)` with `SingleChildScrollView` to prevent keyboard overflow.

### The Actual User Journey

```mermaid
sequenceDiagram
    autonumber
    actor User as Factory Operator / Admin
    participant Home as UniversalAssetHomeScreen
    participant Form as AssetFormScreen
    participant Renderer as DynamicFormRenderer
    participant Backend as FastAPI Asset API
    participant DB as Hostinger MySQL

    User->>Home: Open Asset Management (from Sidebar or Dashboard)
    Home->>Backend: GET /api/v1/asset-config/types
    Home->>Backend: GET /api/v1/assets
    Backend->>DB: Query asset_types & universal_assets
    DB-->>Backend: Records returned
    Backend-->>Home: Return 200 OK
    Home-->>User: Display Assets Tab with category chips & cards

    User->>Home: Click "Register Asset" FAB
    Home->>Form: Navigate to AssetFormScreen
    Form->>Backend: GET /api/v1/asset-config/types/{id}/schema
    Backend-->>Form: Return consolidated layout JSON
    Form->>Renderer: Render Sections & Dynamic Fields
    Renderer-->>User: Render Category Form with Validation

    User->>Form: Fill specifications & click "SAVE"
    Form->>Backend: POST /api/v1/assets (payload with field_values)
    Backend->>DB: INSERT universal_assets & INSERT asset_field_values
    DB-->>Backend: Commit successful
    Backend-->>Form: Return 201 Created (AssetDetailOut)
    Form-->>Home: Pop with result=true
    Home->>Backend: Refresh asset list
    Home-->>User: Show updated asset list & success snackbar
```

---

## 4. PHASE 3 – Asset Configuration Architecture

Asset Configuration is built on a 4-tier hierarchical schema structure:
1. **Asset Type (Category):** Top-level classification (e.g., `VEHICLE`, `MACHINERY`, `ELECTRICAL`).
2. **Asset Section:** Visual grouping within a type (e.g., `General Information`, `Technical Specs`, `Compliance`).
3. **Asset Field Definition:** Specific data point assigned to a section (e.g., `Registration Number`, `Engine HP`, `FC Expiry Date`).
4. **Asset Field Value:** Strongly-typed EAV (Entity-Attribute-Value) storage per asset record.

```mermaid
erDiagram
    ASSET_TYPE ||--o{ ASSET_SECTION : "has layout sections"
    ASSET_TYPE ||--o{ ASSET_FIELD_DEFINITION : "defines fields"
    ASSET_SECTION ||--o{ ASSET_FIELD_DEFINITION : "groups fields"
    ASSET_LOOKUP_FIELD ||--o{ ASSET_FIELD_DEFINITION : "instantiates from"
    UNIVERSAL_ASSET ||--o{ ASSET_FIELD_VALUE : "stores values for"
    ASSET_FIELD_DEFINITION ||--o{ ASSET_FIELD_VALUE : "defines data type for"

    ASSET_TYPE {
        int id PK
        int company_id FK
        string code
        string name
        string category
        string scope
        boolean is_active
    }
    ASSET_SECTION {
        int id PK
        int asset_type_id FK
        string name
        string section_code
        int sort_order
        boolean is_collapsible
    }
    ASSET_LOOKUP_FIELD {
        int id PK
        string category
        string field_name
        string field_code
        string data_type
        string input_control
        text options_json
        string scope
    }
    ASSET_FIELD_DEFINITION {
        int id PK
        int asset_type_id FK
        int section_id FK
        int lookup_field_id FK
        string field_name
        string field_code
        string field_type
        text options_json
        boolean is_required
        boolean is_active
    }
    UNIVERSAL_ASSET {
        int id PK
        int company_id FK
        int asset_type_id FK
        string asset_code
        string name
        float purchase_cost
        string status
    }
    ASSET_FIELD_VALUE {
        int id PK
        int asset_id FK
        int field_def_id FK
        text value_text
        float value_number
        datetime value_date
        boolean value_boolean
    }
```

### Supported Data Types & Input Controls
The dynamic engine handles **23 distinct data types**:
* `short_text`, `long_text` / `multiline`, `integer`, `decimal`, `currency`, `percentage`
* `date`, `datetime`, `time`
* `dropdown`, `select`, `lookup`, `multi_select`, `radio`, `checkbox`, `yes_no`
* `email`, `phone`, `url`
* `employee_lookup`, `account_lookup`
* `measurement`, `duration`, `formula`

### Predefined Industry Templates (12 Categories)
The backend seeder in [`asset_config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py#L988) defines 12 pre-built industrial templates for coir manufacturing:
1. `VEHICLE`: Logistics & Transport Vehicles
2. `MACHINERY`: Factory & Manufacturing Machinery (De-fibering units, Bale presses, Decorticators)
3. `ELECTRONIC`: Electronics, IT & Surveillance (Weighbridge indicators, CCTV, UPS)
4. `PIPELINE`: Pipelines, Pumps & Utility Networks (Borewells, ETP discharge)
5. `REAL_ESTATE`: Real Estate, Land & Facilities (Concrete drying yards, Sheds, Godowns)
6. `AGRICULTURE`: Agriculture & Coconut Plantation (Palm groves, Drip irrigation)
7. `ELECTRICAL`: Electrical & Power Equipment (Transformers, DG Sets, Capacitor panels)
8. `FURNITURE_FIXTURES`: Furniture, Tools & Yard Equipment (Weighbridge platforms, Lathe machines)
9. `SAFETY`: Safety, Fire & Security Equipment (Hydrants, Extinguishers)
10. `MATERIAL_HANDLING`: Material Handling & Storage Equipment (Forklifts, Pallet trucks, Conveyors)
11. `LAB_QC`: Laboratory & Quality Control Equipment (Moisture meters, Testing ovens)
12. `ENVIRONMENTAL`: Water, Waste & Environmental Equipment (ETP, STP, Dust collectors)

---

## 5. PHASE 4 – Asset Registration & Lifecycle

### Asset Lifecycle Stages
1. **Creation / Registration:** User inputs standard fields (Code, Name, Cost, Date) + dynamic attributes. Handled by `POST /api/v1/assets`.
2. **Active Operation:** Asset status is marked `Active`. Displayed with green badge.
3. **Under Maintenance / Breakdown:** Transitioned when maintenance work orders are opened or flagged by operator.
4. **Decommissioned:** Under **Decision 08 Safeguards**, historical assets with maintenance or financial records are never hard-deleted; instead, `status = 'Decommissioned'` and `is_active = False` are set to protect financial audit trails.
5. **Disposal / Sale:** Final disposition state preserving all historical ledger records.

### Comparison: Universal Assets vs. Legacy Vehicles & Machinery

| Feature | Universal Assets (`universal_assets`) | Legacy Vehicles (`vehicles`) | Legacy Machinery (`factory_assets`) |
| :--- | :--- | :--- | :--- |
| **API Architecture** | Dedicated FastAPI REST API | Direct Raw SQL in Flutter | Direct Raw SQL in Flutter |
| **Category Scope** | Any (12 Predefined + Custom) | Vehicle only | Machinery only |
| **Custom Fields** | Fully Dynamic via EAV Engine | Hardcoded columns only | Hardcoded columns only |
| **Sections** | Configurable layout sections | Fixed Flutter Form | Fixed Flutter Form |
| **Document Storage** | Decoupled MySQL LONGBLOB | Local file path / Blob | Local file path / Blob |
| **Maintenance** | Normalized 1-to-N Vouchers | Single-cost table row | Single-cost table row |
| **Production Rows** | 0 rows (Ready for use) | 0 rows | 0 rows |

---

## 6. PHASE 5 – Maintenance & Financial Integration

Universal Asset Management incorporates a complete maintenance accounting workflow following **Decision 20** ($1 \rightarrow N$ Multi-Payment & Advance Vouchers).

```mermaid
sequenceDiagram
    autonumber
    actor User as Accounts / Maintenance Officer
    participant Dialog as MaintenancePaymentDialog
    participant MaintService as AssetMaintenanceService
    participant Backend as FastAPI Maintenance API
    participant TxnService as TransactionService
    participant DB as Hostinger MySQL (DB)
    participant Ledger as DailyLedgerScreen

    User->>Dialog: Select Payment Type (Advance/Part/Settlement/Refund)
    User->>Dialog: Enter Amount, Account (e.g. Bank), and Reference
    User->>Dialog: Click "Record Payment"
    Dialog->>MaintService: recordPayment(maintId, payload)
    MaintService->>Backend: POST /api/v1/asset-maintenance/{id}/payments
    Backend->>DB: INSERT INTO asset_maintenance_payments
    Backend->>DB: Recalculate maint.total_paid & total_outstanding
    Backend->>DB: Update maint.payment_status (Unpaid/Partially/Fully Paid)
    DB-->>Backend: Commit
    Backend-->>MaintService: Return 201 Created with PaymentVoucherOut

    critical Post to Central Transaction Ledger
        MaintService->>TxnService: saveTransaction(...)
        TxnService->>DB: Look up or create account in 'accounts' table
        TxnService->>DB: INSERT INTO transactions (module='ASSETS', category='Asset Maintenance')
        TxnService->>DB: Update account balance
        TxnService->>Ledger: Notify dataChangeNotifier
    end

    MaintService-->>Dialog: Return success
    Dialog-->>User: Show voucher recorded snackbar
    Ledger-->>User: Voucher immediately reflects in Daily Ledger
```

### Financial Flow Details
1. **Particulars Calculation:** Total maintenance cost is dynamically computed as:
   $$\text{Total Cost} = \sum (\text{Particular Quantity} \times \text{Unit Price})$$
2. **Payment Allocation:**
   $$\text{Total Paid} = \sum (\text{Voucher Amount}) - \sum (\text{Refund Amount})$$
   $$\text{Outstanding Balance} = \max(0, \text{Total Cost} - \text{Total Paid})$$
3. **Ledger Posting:** Every voucher created in the UI calls [`TransactionService.saveTransaction`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L18):
   - `module`: `'ASSETS'`
   - `category`: `'Asset Maintenance'`
   - `subcategory`: `'Advance'` | `'Part Payment'` | `'Final Settlement'` | `'Refund'`
   - `txn_type`: `'Debit'` (or `'Credit'` for refunds)
   - `source_module`: `'ASSET_MAINTENANCE_PAYMENT'`
   - `source_record_id`: `voucher.id`

---

## 7. PHASE 6 – Backend & API Architecture

FastAPI implements 4 dedicated routers registered in [`backend/main.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py#L123-L126):

```
FastAPI Application
 ├── /api/v1/asset-config       (asset_config_router.py)
 ├── /api/v1/assets             (asset_router.py)
 ├── /api/v1/asset-maintenance  (asset_maintenance_router.py)
 └── /api/v1/asset-reports      (asset_report_router.py)
```

### Complete API Endpoint Inventory

| Method | Endpoint | Router | Purpose |
| :--- | :--- | :--- | :--- |
| `GET` | `/api/v1/asset-config/types` | `asset_config_router` | List all active asset categories accessible to company. |
| `POST` | `/api/v1/asset-config/types` | `asset_config_router` | Create a new custom asset category. |
| `PUT` | `/api/v1/asset-config/types/{id}` | `asset_config_router` | Update asset category metadata. |
| `DELETE` | `/api/v1/asset-config/types/{id}` | `asset_config_router` | Delete an asset category. |
| `GET` | `/api/v1/asset-config/types/{id}/sections` | `asset_config_router` | List layout sections for an asset type. |
| `POST` | `/api/v1/asset-config/types/{id}/sections` | `asset_config_router` | Add a new layout section to an asset type. |
| `PUT` | `/api/v1/asset-config/sections/{id}` | `asset_config_router` | Update section title, order, or collapsibility. |
| `DELETE` | `/api/v1/asset-config/sections/{id}` | `asset_config_router` | Remove a layout section. |
| `GET` | `/api/v1/asset-config/types/{id}/fields` | `asset_config_router` | List all field definitions for an asset type. |
| `POST` | `/api/v1/asset-config/types/{id}/fields` | `asset_config_router` | Add a new field definition to an asset type. |
| `PUT` | `/api/v1/asset-config/fields/{id}` | `asset_config_router` | Update field label, type, options, or validation. |
| `DELETE` | `/api/v1/asset-config/fields/{id}` | `asset_config_router` | Delete a dynamic field definition. |
| `PUT` | `/api/v1/asset-config/fields/{id}/toggle-visibility` | `asset_config_router` | Toggle field visibility (active/inactive). |
| `PUT` | `/api/v1/asset-config/fields/reorder` | `asset_config_router` | Bulk update field sort order. |
| `GET` | `/api/v1/asset-config/lookup-library` | `asset_config_router` | Search and filter the Master Field Lookup Library. |
| `POST` | `/api/v1/asset-config/lookup-library/custom` | `asset_config_router` | Add a company-specific custom lookup field. |
| `POST` | `/api/v1/asset-config/types/{id}/add-from-lookup` | `asset_config_router` | Instantiate a lookup field into an asset type. |
| `POST` | `/api/v1/asset-config/types/{id}/restore-defaults` | `asset_config_router` | Reset category fields to system default template. |
| `GET` | `/api/v1/asset-config/types/{id}/schema` | `asset_config_router` | Consolidated schema for `DynamicFormRenderer`. |
| `POST` | `/api/v1/asset-config/seed-templates` | `asset_config_router` | Seed all 12 predefined industrial templates. |
| `GET` | `/api/v1/assets` | `asset_router` | List assets with search and category filter. |
| `POST` | `/api/v1/assets` | `asset_router` | Register a new asset with dynamic field values. |
| `GET` | `/api/v1/assets/{id}` | `asset_router` | Get complete asset details and dynamic specifications. |
| `PUT` | `/api/v1/assets/{id}` | `asset_router` | Update asset core fields and dynamic specifications. |
| `DELETE` | `/api/v1/assets/{id}` | `asset_router` | Safely decommission an asset. |
| `GET` | `/api/v1/asset-maintenance` | `asset_maintenance_router` | List maintenance records with status/payment filters. |
| `POST` | `/api/v1/asset-maintenance` | `asset_maintenance_router` | Create maintenance record with particulars & initial pay. |
| `GET` | `/api/v1/asset-maintenance/{id}` | `asset_maintenance_router` | Get maintenance details, particulars, and vouchers. |
| `POST` | `/api/v1/asset-maintenance/{id}/payments` | `asset_maintenance_router` | Record payment voucher against maintenance. |
| `POST` | `/api/v1/asset-maintenance/{id}/documents` | `asset_maintenance_router` | Upload workshop invoice/bill (LONGBLOB decoupled). |
| `GET` | `/api/v1/asset-maintenance/documents/{id}/download` | `asset_maintenance_router` | Stream document binary from database. |
| `GET` | `/api/v1/asset-reports/register` | `asset_report_router` | Asset Register summary report and valuation KPIs. |
| `GET` | `/api/v1/asset-reports/tco` | `asset_report_router` | Total Cost of Ownership (TCO) leaderboard report. |
| `GET` | `/api/v1/asset-reports/reminders` | `asset_report_router` | Maintenance and statutory compliance reminders. |
| `GET` | `/api/v1/asset-reports/export/csv` | `asset_report_router` | Export full asset register to CSV stream. |

---

## 8. PHASE 7 – Production Database Structure

All models reside in [`backend/models_assets.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models_assets.py). Verified against the live Hostinger MySQL database (`u528000132_ssms_db`):

| Table Name | Primary Key | Foreign Keys | Key Columns | Scope / Ownership | Exact Live Rows |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `asset_types` | `id` | `company_id`, `organization_id` | `code`, `name`, `category`, `scope`, `is_active` | Company / System | **96** |
| `asset_sections` | `id` | `asset_type_id` | `name`, `section_code`, `sort_order`, `is_collapsible` | Type-owned | **276** |
| `asset_lookup_fields` | `id` | `company_id`, `organization_id` | `field_name`, `field_code`, `data_type`, `input_control`, `options_json` | Company / System | **94** |
| `asset_field_definitions` | `id` | `asset_type_id`, `section_id`, `lookup_field_id` | `field_name`, `field_code`, `field_type`, `options_json`, `is_required` | Type-owned | **1,344** |
| `universal_assets` | `id` | `company_id`, `asset_type_id`, `assigned_to_id` | `asset_code`, `name`, `purchase_cost`, `purchase_date`, `status` | Company | **0** |
| `asset_field_values` | `id` | `asset_id`, `field_def_id` | `value_text`, `value_number`, `value_date`, `value_boolean` | Asset-owned | **0** |
| `asset_maintenance_records` | `id` | `company_id`, `asset_id` | `maintenance_code`, `maintenance_type`, `total_cost`, `total_paid`, `status` | Company | **0** |
| `asset_maintenance_particulars` | `id` | `maintenance_id`, `spare_part_id` | `particular_type`, `item_description`, `quantity`, `unit_price`, `amount` | Maintenance-owned | **0** |
| `asset_maintenance_payments` | `id` | `company_id`, `maintenance_id` | `voucher_number`, `payment_type`, `payment_mode`, `amount`, `is_settled` | Company | **0** |
| `universal_asset_documents` | `id` | `company_id`, `asset_id` | `document_category`, `title`, `file_name`, `file_size`, `mime_type` | Company | **0** |
| `asset_document_blobs` | `id` | `document_id` | `blob_data` (LONGBLOB), `chunk_count`, `is_compressed` | Document-owned | **0** |
| `asset_legacy_mappings` | `id` | `universal_asset_id` | `legacy_module`, `legacy_table`, `legacy_id`, `migrated_at` | Asset-owned | **0** |

---

## 9. PHASE 8 – Multi-Tenancy & Isolation Architecture

### Hierarchy Model

```
System Level (scope = 'system', company_id = NULL)
 └── Organization Level (organization_id = X) [Schema-ready, query-dormant]
      └── Company Level (company_id = Y, e.g. 1031, 1032)
```

1. **System Scope Defaults:**
   - Predefined templates and the 94 master lookup fields are marked `scope = 'system'`.
   - Any company can read system-level lookup fields and seed them into company-owned asset types.
2. **Company Isolation:**
   - Every physical asset (`universal_assets`), maintenance record (`asset_maintenance_records`), and payment voucher (`asset_maintenance_payments`) enforces strict foreign-key binding to `companies.id`.
   - APIs extract `company_id` using `auth.get_current_company_id`, which prioritizes the `X-Company-ID` HTTP header, verified against the authenticated user's permissions.
3. **Company Switching:**
   - Switching companies in Flutter updates `SharedPreferences ('selected_company_id')`.
   - Services re-issue requests with the updated `X-Company-ID`, reloading company-specific assets, maintenance records, and customized form definitions.

---

## 10. PHASE 9 – Current Implementation Issues & Risks

### Confirmed Architectural Disconnects
1. **Frontend-Driven Central Transaction Posting:**
   - **Finding:** When a maintenance payment voucher is recorded, the FastAPI backend inserts into `asset_maintenance_payments` but leaves `financial_transaction_id = NULL`.
   - **Mechanism:** The insertion into `transactions` and debit of company bank/cash accounts is currently executed client-side via Flutter's [`AssetMaintenanceService._syncVoucherToCentralLedger`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_maintenance_service.dart#L147) calling [`TransactionService.saveTransaction`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L18).
   - **Risk:** If a network interruption occurs between the backend payment response and the client-side transaction save, a maintenance voucher could exist without a corresponding ledger entry.
2. **Unused `organization_id` in API Query Filters:**
   - **Finding:** While `organization_id` exists on `asset_types`, `asset_lookup_fields`, and `universal_assets`, backend query endpoints filter strictly on `or_(scope == 'system', company_id == company_id)` without checking `organization_id`.
   - **Impact:** Multi-company organizations cannot currently share a custom template at the organization level without duplicating it per company.
3. **Dual Legacy Screens Remaining in Project:**
   - **Finding:** Legacy screens ([`AssetManagementScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_management_screen.dart), [`VehicleManagementScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/vehicle_management_screen.dart), [`FactoryManagementScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/factory_management_screen.dart)) remain in the project and use legacy raw-SQL `DatabaseHelper` queries.
   - **Mitigation:** Main navigation links (sidebar and dashboard) have been routed to `UniversalAssetHomeScreen`.

---

## 11. PHASE 10 – Source Code Inventory

### Frontend Source Files
* **Screens:**
  - [`frontend/lib/screens/assets/universal_asset_home_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart): Universal asset dashboard, asset list, maintenance hub, reports.
  - [`frontend/lib/screens/assets/asset_form_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_form_screen.dart): Create/Edit asset screen with dynamic form integration.
  - [`frontend/lib/screens/assets/asset_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_detail_screen.dart): Asset profile, technical specifications, decommission action.
  - [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart): Asset types, form builder, lookup library, template seeder.
  - [`frontend/lib/screens/config_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config_screen.dart): System settings containing independent Assets Configuration card.
* **Widgets:**
  - [`frontend/lib/widgets/dynamic_form_renderer.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/dynamic_form_renderer.dart): Schema-driven form engine supporting 23 field types.
  - [`frontend/lib/widgets/maintenance_form_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/maintenance_form_dialog.dart): Maintenance event creation dialog with particulars.
  - [`frontend/lib/widgets/maintenance_payment_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/maintenance_payment_dialog.dart): Multi-payment voucher dialog (Decision 20).
  - [`frontend/lib/widgets/maintenance_document_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/maintenance_document_dialog.dart): 10MB capped LONGBLOB document uploader (Decision 34).
* **Services:**
  - [`frontend/lib/services/asset_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_service.dart): REST client for `/api/v1/assets`.
  - [`frontend/lib/services/asset_config_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_config_service.dart): REST client for `/api/v1/asset-config`.
  - [`frontend/lib/services/asset_maintenance_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_maintenance_service.dart): REST client for maintenance, vouchers, and ledger posting.
  - [`frontend/lib/services/asset_report_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_report_service.dart): REST client for reports, TCO, reminders, and CSV exports.

### Backend Source Files
* **Routers:**
  - [`backend/routers/asset_config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py): Categories, sections, field definitions, lookup library, template seeder.
  - [`backend/routers/asset_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_router.py): Core asset CRUD, dynamic attributes, safe decommission.
  - [`backend/routers/asset_maintenance_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_maintenance_router.py): Maintenance records, line particulars, payment vouchers, decoupled blobs.
  - [`backend/routers/asset_report_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_report_router.py): Asset valuation, TCO leaderboard, service reminders, CSV export.
* **Models & Libraries:**
  - [`backend/models_assets.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models_assets.py): SQLAlchemy models for universal assets.
  - [`backend/asset_lookup_library.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/asset_lookup_library.py): Static library of 94 predefined industry fields.
  - [`backend/models.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py): Core users, companies, accounts, transactions, legacy assets.

---

## 12. PHASE 11 – Current Workflow Diagrams

### Diagram 1: Maintenance $\rightarrow$ Payment $\rightarrow$ Central Ledger Integration

```mermaid
sequenceDiagram
    autonumber
    participant UI as Flutter UI (MaintenancePaymentDialog)
    participant MaintSvc as AssetMaintenanceService
    participant Backend as FastAPI Backend
    participant TxnSvc as TransactionService
    participant MySQL as Hostinger Cloud MySQL

    UI->>MaintSvc: recordPayment(maintId, voucherData)
    MaintSvc->>Backend: POST /api/v1/asset-maintenance/{id}/payments
    Backend->>MySQL: INSERT INTO asset_maintenance_payments (is_settled=True)
    Backend->>MySQL: UPDATE asset_maintenance_records (recalculate paid/outstanding)
    MySQL-->>Backend: OK
    Backend-->>MaintSvc: HTTP 201 Created (voucher JSON)

    MaintSvc->>TxnSvc: saveTransaction(module='ASSETS', category='Asset Maintenance')
    TxnSvc->>MySQL: SELECT/INSERT account in 'accounts'
    TxnSvc->>MySQL: INSERT INTO transactions (source_record_id=voucherId)
    TxnSvc->>MySQL: UPDATE accounts (adjust cash/bank balance)
    MySQL-->>TxnSvc: OK
    TxnSvc-->>UI: Notify Data Change
```

### Diagram 2: Configuration $\rightarrow$ Dynamic Form $\rightarrow$ Asset Registration

```mermaid
flowchart TD
    ConfigDB[("asset_types<br/>asset_sections<br/>asset_field_definitions")] -->|GET /api/v1/asset-config/types/{id}/schema| BackendRouter["asset_config_router.py<br/>(get_form_schema)"]
    BackendRouter -->|JSON Layout Schema| FlutterForm["AssetFormScreen<br/>(asset_form_screen.dart)"]
    FlutterForm -->|Parses Sections & Fields| DynRenderer["DynamicFormRenderer<br/>(dynamic_form_renderer.dart)"]
    
    subgraph "DynamicFormRenderer"
        DynRenderer --> Field1["Text/Numeric Fields"]
        DynRenderer --> Field2["Dropdown Selects (Parsed options_json)"]
        DynRenderer --> Field3["Date/Time Pickers"]
        DynRenderer --> Field4["Checkboxes & Toggles"]
    end

    DynRenderer -->|getFormattedValues| Payload["Payload: Core Fields + dynamic field_values"]
    Payload -->|POST /api/v1/assets| AssetRouter["asset_router.py<br/>(create_asset)"]
    AssetRouter -->|Insert Core| UATable[("universal_assets")]
    AssetRouter -->|Insert EAV Values| ValTable[("asset_field_values")]
```

---

## 13. Implementation Status Summary

| Capability / Module | Status | Verification Source |
| :--- | :--- | :--- |
| **Independent Asset Config Navigation** | **VERIFIED** | Present outside System in [`ConfigScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config_screen.dart#L240). |
| **Direct Tab Deep Linking** | **VERIFIED** | Tabs 0, 1, 2, 3 open directly via `initialTabIndex`. |
| **Responsive UI & Overflow Prevention** | **VERIFIED** | Automated tests pass at 320px, 360px, 768px, and 1280px. |
| **12 Predefined Industrial Templates** | **VERIFIED** | Seedable via backend router; verified in production database. |
| **Central Field Lookup Library** | **VERIFIED** | 94 predefined fields seeded and searchable. |
| **Dynamic Form Renderer** | **VERIFIED** | Supports 23 typed controls, JSON parsing, and collapsible sections. |
| **1-to-N Maintenance Payment Vouchers** | **VERIFIED** | Multi-payment vouchers recorded with immutable numbers. |
| **Decoupled 10MB Document Storage** | **VERIFIED** | Uses `asset_document_blobs` with strict 10MB limit. |
| **Central Ledger Sync** | **VERIFIED** | Payments post to `TransactionService` and appear in `DailyLedgerScreen`. |
| **Multi-Company Data Isolation** | **VERIFIED** | Enforced by `X-Company-ID` and foreign keys. |
| **Organization-Scope Sharing** | **PARTIALLY VERIFIED** | `organization_id` exists in schema, but dormant in queries. |
| **Backend-Automated Ledger Posting** | **NOT IMPLEMENTED** | Ledger posting is triggered client-side by Flutter service. |

---

## 14. Concise Current-State Summary

Today, the **SS Coir Account Manager** features a functioning **Universal Asset Management** system that has superseded the legacy two-silo vehicle/machinery setup in primary navigation:

1. **User Experience:** Users access the module via the sidebar or home dashboard. The interface offers an Asset Registry (with category chips and full-text search), a Maintenance Hub (with line-item particulars and payment vouchers), and Analytical Reports (with Total Cost of Ownership and compliance reminders).
2. **Dynamic Form System:** Physical asset forms are generated on-the-fly from database metadata schemas. Administrators can customize layout sections, add fields from the 94-field Lookup Library, or create custom company fields in the dedicated Asset Configuration screen.
3. **Accounting & Payments:** Maintenance events support advance payments, partial installments, final settlements, and refunds. When a payment voucher is recorded, the application immediately updates maintenance balances and syncs the debit to the Central Transaction Engine, updating company accounts and the Daily Ledger.
4. **Data Safety:** Deleting an asset decommissions it instead of purging historical records, preserving financial integrity. Document uploads decouple binary blobs into a separate table to safeguard database performance.

