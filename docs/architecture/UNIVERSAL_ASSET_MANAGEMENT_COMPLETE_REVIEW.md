# Universal Asset Management Complete Architecture & Implementation Review
**SS Coir Account Manager**

> **Document Type:** Consolidated Technical Architecture, Audit Review & Implementation Blueprint  
> **Target Audience:** Senior Software Architects, Systems Designers & Reviewers (ChatGPT / Peer Review)  
> **Audit Date:** October 31, 2026  
> **Repository Baseline:** `https://github.com/ss-coir-mill/Coir_mill.git` (Branch: `main`, Commit: `c7d43b7`)  
> **Status:** Strictly Planning & Architecture Consolidation. Zero source code or database records modified.

---

## Table of Contents
1. [Executive Summary & Document Purpose](#1-executive-summary--document-purpose)
2. [Current Application Architecture & Integration Context](#2-current-application-architecture--integration-context)
3. [Deep-Dive Audit of Existing Asset Management Subsystem](#3-deep-dive-audit-of-existing-asset-management-subsystem)
4. [Proposed Universal Asset Management Architecture](#4-proposed-universal-asset-management-architecture)
5. [Dynamic Field Configuration & Metadata Engine](#5-dynamic-field-configuration--metadata-engine)
6. [Complete Database Architecture & Data Modeling](#6-complete-database-architecture--data-modeling)
7. [Existing Data Migration & Reconciliation Strategy](#7-existing-data-migration--reconciliation-strategy)
8. [Financial Accounting & Central Transaction Engine Integration](#8-financial-accounting--central-transaction-engine-integration)
9. [RBAC Security & Multi-Tenant Enforcement](#9-rbac-security--multi-tenant-enforcement)
10. [Flutter & FastAPI Implementation Blueprint](#10-flutter--fastapi-implementation-blueprint)
11. [Testing, Deployment & Startup Safety Strategy](#11-testing-deployment--startup-safety-strategy)
12. [Master Unresolved Architectural Decisions (For Review & Approval)](#12-master-unresolved-architectural-decisions-for-review--approval)
13. [Technical Risk Register & Conflict Resolution](#13-technical-risk-register--conflict-resolution)
14. [Final Verification & Inspection Evidence](#14-final-verification--inspection-evidence)

---

## 1. Executive Summary & Document Purpose

This document serves as the **authoritative single source of technical truth** synthesizing the findings of the 8 application architecture audit documents and the 11 Universal Asset Management design documents for **SS Coir Account Manager**. 

### Purpose of this Document
This consolidated review is prepared specifically to allow technical stakeholders and peer review systems (such as ChatGPT) to evaluate, question, stress-test, and approve the proposed architecture before any code changes or schema migrations are executed.

### Core Strategic Objectives
1. **Unify Fragmented Asset Silos:** Consolidate disparate Vehicle Management and Factory Machinery subsystems into a universal, dynamic asset model capable of supporting arbitrary physical asset categories (Vehicles, Machinery, Electrical Equipment, Pipelines, Buildings, IT Assets).
2. **Eliminate Client-Side Database Connections:** Migrate asset data operations from insecure client-side raw TCP MySQL queries (`DatabaseHelper` over port 3306) to secure, authenticated FastAPI REST endpoints (`asset_router.py`).
3. **Non-Destructive Metadata Customization:** Provide a dynamic field engine where users can configure custom fields and form sections without modifying physical MySQL table schemas or risking historical data loss.
4. **Preserve Financial & Relational Continuity:** Guarantee 100% data integrity with the existing client-side Central Transaction Engine (`TransactionService`), maintaining seamless account balance synchronization, Daily Ledger presentation, and zero duplicate entries.
5. **Lossless Migration Baseline:** Safely migrate existing verified production records (1 vehicle, 1 base asset, 2 documents, 1 expense) with dual-read fallback and zero-downtime rollback capability.

---

## 2. Current Application Architecture & Integration Context

### 2.1 Technology Stack & Runtime Specifications
- **Frontend:** Flutter SDK `3.11.4` (Dart SDK `^3.11.4`), Material 3 (`useMaterial3: true`), Provider `^6.1.5+1`.
- **Backend:** FastAPI (Python `3.12.8`), ASGI server via Uvicorn (`uvicorn main:app --host 0.0.0.0 --port $PORT`), deployed on **Render Web Services**.
- **ORM & Data Access:** SQLAlchemy ORM with PyMySQL driver (`pool_pre_ping=True`, `pool_recycle=60`).
- **Database Engine:** MySQL 8.0 hosted on **Hostinger Cloud Infrastructure** (`srv1493.hstgr.io:3306`, Database: `u528000132_ssms_db`).
- **Auth & Tokens:** OAuth2 Password Bearer, JWT via `python-jose` (Algorithm: `HS256`, Validity: 7 days / 10080 minutes), password hashing via Passlib (Bcrypt).
- **File Storage:** Local disk storage mounted at `/uploads` on Render, served via FastAPI `StaticFiles`.

### 2.2 The "Dual Data-Access" Architectural Reality
The application currently operates with two fundamentally different data communication paths:

```mermaid
flowchart LR
    subgraph Client["Flutter Mobile App (frontend)"]
        REST_CLIENT["ApiService (HTTP REST Client)"]
        SQL_CLIENT["DatabaseHelper (Direct MySQL Client Pool)"]
        CTE["TransactionService (Financial Ledger Engine)"]
    end

    subgraph Backend["FastAPI Backend (Render Cloud)"]
        ROUTERS["13 Routers / 147 Endpoints\n(Auth, HR, Sales, Inventory, RBAC)"]
    end

    subgraph Database["Hostinger Cloud MySQL 8.0"]
        DB[("u528000132_ssms_db\n(55 Verified Tables)")]
    end

    REST_CLIENT -->|HTTPS Port 443 (Bearer JWT)| ROUTERS
    ROUTERS -->|SQLAlchemy / PyMySQL| DB
    SQL_CLIENT -->|Raw TCP Port 3306 (Direct MySQL Protocol)| DB
    CTE --> SQL_CLIENT
```

- **REST Channel:** Used for Authentication, SuperAdmin, Organisations, Companies, RBAC Roles/Permissions, Documents, HR, Inventory, Sales, and GST Invoicing.
- **Direct MySQL Channel:** Used for Vehicle Management, Machinery records, Asset Maintenance, and the Central Transaction Ledger. In `frontend/lib/services/api_service.dart`, **225 methods execute raw SQL** via `_db.database`, while only **61 methods make HTTP REST requests**.
- **Impact on Universal Assets:** The new Universal Asset system will move all asset CRUD and maintenance operations to the FastAPI REST channel, while interacting with `TransactionService` via client-side method calls to preserve financial ledger compatibility.

### 2.3 Multi-Tenant & RBAC Architecture
- **Tenant Hierarchy:** `Organization` (1) $\rightarrow$ `Company` (N) $\rightarrow$ `User` (N) $\rightarrow$ `UserRole` (N) $\rightarrow$ `Role` (1) $\rightarrow$ `RolePermission` (N) $\rightarrow$ `Permission` (1).
- **Tenant Isolation:** Enforced via `X-Company-Id` HTTP header. The backend dependency `auth.get_current_company_id` verifies that the authenticated user holds an active role assignment for the requested company before executing queries.
- **Permission Enforcement:** Managed by `backend/rbac.py` using **Deny-by-Default**. Evaluates normalized `module:action` codes (e.g. `assets:create`, `assets:view`). Read-Only users (`ReadOnly` scope) are strictly prohibited from executing mutations (`POST`, `PUT`, `DELETE`).

---

## 3. Deep-Dive Audit of Existing Asset Management Subsystem

### 3.1 The Three Table Generations
The database currently contains three competing generations of asset structures:
1. **Generation A (Vehicle Silo):** `vehicles`, `vehicle_documents`, `vehicle_maintenance_records`, `vehicle_maintenance_particulars`, `vehicle_maintenance_documents`.
2. **Generation B (Factory Machinery Silo):** `factory_assets`, `factory_maintenance_records`, `factory_maintenance_particulars`.
3. **Generation C (Generalized Models):** `assets`, `asset_maintenance`, `asset_maintenance_parts`, `asset_expenses`, `asset_expense_parts`, `asset_documents`, `expenses`, `expense_cost_fields`.

### 3.2 Codebase Tracing & Component Inventory

| Component | File Path | Operations Executed | Tables Directly Touched |
| :--- | :--- | :--- | :--- |
| `AssetManagementScreen` | `frontend/lib/screens/asset_management_screen.dart` | Summary cards, alert counters, tab switching | `vehicles`, `assets`, `asset_maintenance` |
| `VehicleManagementScreen`| `frontend/lib/screens/vehicle_management_screen.dart` | Vehicle list, status filtering, FC/Insurance alerts | `vehicles`, `assets`, `vehicle_documents` |
| `FactoryManagementScreen`| `frontend/lib/screens/factory_management_screen.dart` | Machine directory, motor specs, breakdown logs | `factory_assets`, `assets` |
| `AssetVehicleDetailScreen`| `frontend/lib/screens/asset_vehicle_detail_screen.dart`| Vehicle profile, document viewer, service history | `vehicles`, `assets`, `asset_maintenance`, `vehicle_documents`|
| `AssetMachineDetailScreen`| `frontend/lib/screens/asset_machine_detail_screen.dart`| Machine history, replaced parts logs | `factory_assets`, `assets`, `asset_maintenance` |
| `SparePartsManagementScreen`| `frontend/lib/screens/spare_parts_management_screen.dart`| Spare parts taxonomy mapped to vehicles/machines | `spare_parts`, `spare_part_categories` |
| `ApiService` (Asset methods)| `frontend/lib/services/api_service.dart` | Dual inserts, manual cascade deletes, direct SQL | `assets`, `vehicles`, `factory_assets`, `asset_maintenance` |
| `VMExpenseService` | `frontend/lib/services/vm_expense_service.dart` | Raw CRUD on legacy expenses | `expenses`, `expense_types`, `expense_cost_fields` |

### 3.3 Critical Findings from Code Inspection
1. **Dual Insertion on Asset Creation:**
   - `ApiService.addVehicle()` initiates a client-side SQL transaction, inserts a base record into `assets` (`asset_type = 'Vehicle'`), and then inserts into `vehicles` storing `asset_id`.
   - `ApiService.addFactoryAsset()` inserts into `assets` (`asset_type = 'Factory Machinery'`), and then inserts into `factory_assets` storing `asset_id`.
2. **Maintenance Redirection:**
   - Both `saveVehicleMaintenance()` and `addFactoryAssetMaintenance()` write to **`asset_maintenance` and `asset_maintenance_parts`** (Generation C).
   - `vehicle_maintenance_records` and `factory_maintenance_records` contain **0 records** in the live database backup. They are completely bypassed by active code!
3. **Document Fragmentation:**
   - Statutory vehicle documents (FC, RC, Insurance) are written to `vehicle_documents` (referencing `vehicle_id`).
   - Vehicle maintenance invoice attachments are written to `vehicle_maintenance_documents` (referencing `maintenance_id`).
   - Machinery documents are written to `asset_documents` (referencing `asset_id`).
4. **Zero Backend Endpoints:** The FastAPI backend contains no routers, schemas, or controllers for vehicles or machinery. All logic resides in Dart.

---

## 4. Proposed Universal Asset Management Architecture

The new system consolidates all asset operations into a clean, modern architecture divided into three primary operational sections plus a dedicated administrative configuration hub:

```mermaid
graph TD
    Hub["UniversalAssetHomeScreen\n(Primary Operational Hub)"]
    
    Hub --> Tab1["1. Add Assets List (AssetListTab)\n- Category & Status Filters\n- Search & Dynamic Cards\n- Add Asset (Dynamic Form)"]
    Hub --> Tab2["2. Assets Maintenance (AssetMaintenanceTab)\n- Scheduled, Completed, Overdue\n- Particulars (Parts, Labour, Oil)\n- Invoices & CTE Integration"]
    Hub --> Tab3["3. Asset Reports (AssetReportsTab)\n- 11 Exportable Reports\n- TCO & Overdue Compliance\n- A4 Landscape PDF & CSV"]

    Config["Settings & Config → Asset Configuration\n(Administrative Metadata Hub)"]
    Config --> C1["Asset Types (Vehicles, Machinery, Electrical, IT...)"]
    Config --> C2["Asset Sections (Layout Groupings)"]
    Config --> C3["Asset Field Configuration (13 Typed Controls)"]
    Config --> C4["Maintenance Field Configuration"]
    Config --> C5["Predefined Field Templates"]
```

### 4.1 Section A: Add Assets List
- **Asset Registry:** Searchable, filterable list of all physical assets across all categories.
- **Multi-Dimensional Filters:** Filter by Asset Type (Vehicle, Machinery, Electrical), Operational Status (Active, Under Maintenance, Breakdown, Decommissioned), Acquisition Date, and Location.
- **Dynamic Form Entry (`AssetFormScreen`):** When creating or editing an asset, selecting an Asset Type triggers `DynamicFormRenderer`. The renderer fetches active form sections and field definitions, constructing typed input widgets on the fly.
- **Document & Image Gallery:** Direct document attachment (RC, invoice, warranty, photos) with full-screen preview and PDF streaming.
- **Asset Lifecycle Status:** Tracks operational states (`Active`, `Under Maintenance`, `Breakdown`, `Decommissioned`, `Disposed`).

### 4.2 Section B: Assets Maintenance
- **Universal Servicing Hub:** Single maintenance management view across all asset types.
- **Status Lifecycle Tabs:**
  - *Scheduled:* Planned future maintenance.
  - *Completed:* Finalized and invoiced maintenance.
  - *Overdue:* Automatically flagged when current date > due date, odometer > next service KM, or operating hours > next service hours.
- **Line-Item Particulars Breakdown (`asset_maintenance_particulars`):**
  - Itemized tracking of Spare Parts (linked to catalog), Labour charges, Outside workshop lathe work, and Lubricants/Consumables.
  - UI automatically computes total cost: $\sum (\text{Particulars}) + \text{Other Charges} - \text{Discount}$.
- **Invoice & Voucher Attachment:** Captures workshop tax invoices via camera or file picker, uploading to backend `/documents/upload` and attaching to `asset_maintenance_documents`.
- **Financial Synchronization:** Committing a service bill with `paid_amount > 0` automatically triggers `TransactionService.saveTransaction()`, recording a Debit in the Central Transaction Ledger and updating account balances.

### 4.3 Section C: Asset Reports
Provides **11 specialized reports** with date range, category, and company filters:
1. *Complete Asset Register:* Comprehensive physical ledger with capitalized acquisition cost, location, and custodian.
2. *Asset Type-wise Summary:* Valuation and counts grouped by category.
3. *Asset Status & Health Report:* Operational breakdown (Active vs Breakdown vs Maintenance).
4. *Asset 360° Life-Cycle Ledger:* Chronological timeline for a single asset (Acquisition $\rightarrow$ Services $\rightarrow$ Breakdown repairs $\rightarrow$ Total expenses).
5. *Itemized Maintenance Report:* Service batches itemized by Spare Parts, Labour, and Consumables.
6. *Maintenance History Log:* Chronological service events across the company.
7. *Upcoming Maintenance Schedule:* Preventive servicing due within 7, 15, or 30 days.
8. *Overdue Maintenance Audit:* Critical alerts for assets past due date or usage thresholds.
9. *Total Cost of Ownership (TCO):* $\text{Purchase Cost} + \sum \text{Maintenance} + \sum \text{Operating Expenses}$.
10. *Capital Acquisition (CAPEX):* Annual/quarterly asset additions for depreciation and balance sheet reporting.
11. *Statutory Compliance & Expiry:* Vehicle FC, Insurance, Pollution, and Boiler inspection tracking expiring within 30 days.

### 4.4 Section D: Settings & Config → Asset Configuration
Administrative hub isolated from daily operations, organized across 5 tabs:
1. *Asset Types:* Manage categories (Vehicles, Machinery, Electrical, IT, etc.).
2. *Asset Sections:* Manage form layout sections (General Specs, Operational Details, Statutory Compliance).
3. *Asset Field Configuration:* Add, reorder, and configure custom typed fields per asset type.
4. *Maintenance Field Configuration:* Define type-specific maintenance fields (e.g. Odometer at service, Engine hours).
5. *Predefined Templates:* One-click seeding of standardized industry templates.

---

## 5. Dynamic Field Configuration & Metadata Engine

### 5.1 Multi-Tenant Scope & Non-Destructive Inheritance

```mermaid
graph TD
    System["1. System Scope (Predefined Global Templates)\nStandard Vehicles, Coir Machinery, Electrical Equipment"] --> Org["2. Organisation Scope (Parent Organization Standards)\nInherits System Templates; defines org-wide standards"]
    Org --> Comp["3. Company Scope (Operating Factory Customizations)\nInherits Org/System; adds factory-specific custom fields & toggles"]
    Comp --> Client["4. Effective Form Schema in Mobile Client"]
```

1. **Inheritance Rules:**
   - Companies automatically inherit all System-level templates and Organisation-level custom types.
   - A Company cannot delete a System or Org-defined field, but it can toggle `is_active = FALSE` for its own tenant.
2. **The Non-Destructive Invariant:**
   > [!IMPORTANT]
   > Changing a field definition (e.g. marking a field inactive, modifying dropdown options, or reordering sections) **NEVER deletes or alters existing `asset_field_values`**. Historical records remain completely intact in the database and render in read-only audit views even if the field is no longer displayed on new creation forms.

### 5.2 Supported Field Types & UI Mapping

| Field Type Key | UI Form Component | Database Column in `asset_field_values` | Validation & Data Rules | Lookup Data Source |
| :--- | :--- | :--- | :--- | :--- |
| `text` | `TextFormField` (Single line) | `value_text` | String length, alphanumeric regex | Free text |
| `number` | `TextFormField` (Integer) | `value_number` | Integer bounds, non-negative | Numeric keypad |
| `decimal` | `TextFormField` (Decimal) | `value_number` | Precision, non-negative | Decimal keypad |
| `currency` | `TextFormField` (Currency INR) | `value_number` | Non-negative double (`₹ #,##,##0.00`)| Financial keypad |
| `date` | Date Picker dialog | `value_date` | Valid ISO date `YYYY-MM-DD` | Calendar dialog |
| `dropdown` | `ContextualLookupDropdown` | `value_text` | Selected value must match active options | `app_configurations` or `options_json` |
| `multi_select`| Chip multi-select dialog | `value_text` (JSON list) | At least 1 selection if required | Custom options JSON |
| `checkbox` | `CheckboxListTile` | `value_boolean` | `true` or `false` | Boolean toggle |
| `yes_no` | Segmented Button (Yes / No) | `value_boolean` | Binary choice | Boolean toggle |
| `multiline` | `TextFormField` (3-5 lines) | `value_text` | Text area, max 1000 characters | Free text |
| `employee_lookup`| Searchable Employee Dropdown| `value_number` (stores ID) | Active employee in company | REST `/hr/employees` |
| `account_lookup` | Searchable Account Dropdown | `value_text` (stores name) | Active cash/bank account | `accounts` table |
| `file_upload` | File/Image Picker | `value_text` (stores URL) | Extensions: `.pdf`, `.jpg`, `.png` | REST `/documents/upload` |

### 5.3 Predefined Industry Templates
- **Logistics Vehicle (`VEHICLE`):** Registration Number, Vehicle Type (Lorry, Tractor, Pickup), Fuel Type, Current Odometer KM, Assigned Driver, FC Expiry Date, Insurance Expiry Date, Pollution Expiry Date.
- **Coir Manufacturing Machinery (`MACHINERY`):** Asset Number, Machine Category (De-fibering, Bale Press, Decorticator, Curler), Motor Horsepower (HP), Phase/Voltage (3-Phase 415V), Installation Date, Physical Shed Location.
- **Electrical Equipment (`ELECTRICAL`):** Asset Code, Equipment Category (Transformer, Generator, Control Panel), Rated Capacity (kVA/kW), Operating Voltage, Last Inspection Date, Next Inspection Due Date.
- **IT & Electronics (`IT_EQUIPMENT`):** Asset Tag, Device Type (Laptop, Desktop, CCTV DVR, Biometric Scanner), Serial Number, IP/MAC Address, Operating System, Purchase Invoice Date, Warranty Expiry Date.

---

## 6. Complete Database Architecture & Data Modeling

### 6.1 The Hybrid Typed-Core Architecture
The system avoids both the rigid schema bloat of one-table-per-category and the query penalties of a pure un-typed key-value store:
1. **Core Table (`assets`):** Contains strictly typed, indexed columns universal to all physical capital assets (`id`, `company_id`, `organization_id`, `asset_type_id`, `asset_code`, `name`, `status`, `purchase_date`, `purchase_cost`, `location`, `assigned_to_id`).
2. **Dynamic Value Table (`asset_field_values`):** Stores category-specific and user-defined attributes mapped to `field_def_id`. Typed storage columns (`value_text`, `value_number`, `value_date`, `value_boolean`) preserve type safety and indexing.
3. **Relational Maintenance Tables (`asset_maintenance`, `asset_maintenance_particulars`, `asset_maintenance_documents`):** Extends the core table to record servicing events, line-item spare parts, and invoices.

### 6.2 Entity-Relationship Diagram (ERD)

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ ASSET_TYPES : "defines_global"
    COMPANIES ||--o{ ASSET_TYPES : "customizes"
    ASSET_TYPES ||--o{ ASSET_SECTIONS : "groups"
    ASSET_SECTIONS ||--o{ ASSET_FIELD_DEFINITIONS : "contains"
    ASSET_TYPES ||--o{ ASSET_FIELD_DEFINITIONS : "defines_fields"

    COMPANIES ||--o{ ASSETS : "owns"
    ASSET_TYPES ||--o{ ASSETS : "categorizes"
    EMPLOYEES ||--o{ ASSETS : "custody_of"

    ASSETS ||--o{ ASSET_FIELD_VALUES : "holds"
    ASSET_FIELD_DEFINITIONS ||--o{ ASSET_FIELD_VALUES : "defines_type_for"

    ASSETS ||--o{ ASSET_DOCUMENTS : "has_files"
    
    ASSETS ||--o{ ASSET_MAINTENANCE : "serviced_under"
    ACCOUNTS ||--o{ ASSET_MAINTENANCE : "debited_from"
    
    ASSET_MAINTENANCE ||--o{ ASSET_MAINTENANCE_PARTICULARS : "itemizes"
    SPARE_PARTS ||--o{ ASSET_MAINTENANCE_PARTICULARS : "references_spare"
    ASSET_MAINTENANCE ||--o{ ASSET_MAINTENANCE_DOCUMENTS : "attaches_invoices"
    
    ASSET_MAINTENANCE ||--o{ TRANSACTIONS : "posts_ledger_debit"
    ASSETS ||--o{ ASSET_LEGACY_MAPPINGS : "maps_historical"
```

### 6.3 Detailed Schema Specifications

#### 1. Table: `asset_types`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `company_id` INT NULL (FK -> `companies.id`, NULL = System/Org wide)
- `organization_id` INT NULL (FK -> `organizations.organization_id`)
- `code` VARCHAR(50) NOT NULL (e.g., `'VEHICLE'`, `'MACHINERY'`, `'ELECTRICAL'`)
- `name` VARCHAR(100) NOT NULL (e.g., `'Fleet Vehicle'`, `'Factory Machinery'`)
- `description` TEXT NULL
- `icon_name` VARCHAR(50) DEFAULT `'precision_manufacturing'`
- `is_active` BOOLEAN DEFAULT TRUE
- `scope` VARCHAR(50) DEFAULT `'company'` (`'system'`, `'organisation'`, `'company'`)
- `created_at` DATETIME DEFAULT CURRENT_TIMESTAMP
- *Constraints:* `UNIQUE KEY uq_asset_type_code (company_id, code)`

#### 2. Table: `asset_sections`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `asset_type_id` INT NOT NULL (FK -> `asset_types.id` ON DELETE CASCADE)
- `name` VARCHAR(100) NOT NULL (e.g., `'General Specifications'`, `'Statutory Compliance'`)
- `sort_order` INT DEFAULT 0
- *Constraints:* `UNIQUE KEY uq_section_name (asset_type_id, name)`

#### 3. Table: `asset_field_definitions`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `asset_type_id` INT NOT NULL (FK -> `asset_types.id` ON DELETE CASCADE)
- `section_id` INT NOT NULL (FK -> `asset_sections.id` ON DELETE CASCADE)
- `field_code` VARCHAR(100) NOT NULL (e.g., `'odometer_km'`, `'fc_expiry'`, `'motor_hp'`)
- `field_name` VARCHAR(150) NOT NULL (e.g., `'Current Odometer (KM)'`)
- `field_type` VARCHAR(50) NOT NULL (`'text'`, `'number'`, `'decimal'`, `'currency'`, `'date'`, `'dropdown'`, `'checkbox'`, `'multiline'`)
- `is_required` BOOLEAN DEFAULT FALSE
- `default_value` TEXT NULL
- `lookup_category` VARCHAR(100) NULL (Links to `app_configurations.category`)
- `options_json` JSON NULL (Inline options array)
- `validation_regex` VARCHAR(255) NULL
- `sort_order` INT DEFAULT 0
- `is_active` BOOLEAN DEFAULT TRUE
- `created_at` DATETIME DEFAULT CURRENT_TIMESTAMP
- *Constraints:* `UNIQUE KEY uq_field_code (asset_type_id, field_code)`

#### 4. Table: `assets` (Universal Core Table - Reused & Extended)
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `company_id` INT NOT NULL (FK -> `companies.id` ON DELETE RESTRICT)
- `organization_id` INT NULL (FK -> `organizations.organization_id` ON DELETE SET NULL)
- `asset_type_id` INT NOT NULL (FK -> `asset_types.id` ON DELETE RESTRICT)
- `asset_code` VARCHAR(100) NOT NULL (e.g., `'TN-33-AX-1234'`, `'MC-001'`)
- `name` VARCHAR(255) NOT NULL (e.g., `'Eicher Lorry 10T'`, `'Main Decorticator'`)
- `description` TEXT NULL
- `model` VARCHAR(255) NULL
- `serial_number` VARCHAR(255) NULL
- `location` VARCHAR(255) NULL (e.g., `'Mill Yard'`, `'Shed B - Line 1'`)
- `purchase_date` DATE NULL
- `purchase_cost` DECIMAL(15, 2) DEFAULT 0.00
- `status` VARCHAR(50) DEFAULT `'Active'` (`'Active'`, `'Under Maintenance'`, `'Breakdown'`, `'Decommissioned'`, `'Disposed'`)
- `assigned_to_id` INT NULL (FK -> `employees.id` ON DELETE SET NULL)
- `primary_image_url` VARCHAR(500) NULL
- `created_at` DATETIME DEFAULT CURRENT_TIMESTAMP
- `updated_at` DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
- *Constraints:* `UNIQUE KEY uq_assets_company_code (company_id, asset_code)`

#### 5. Table: `asset_field_values`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `asset_id` INT NOT NULL (FK -> `assets.id` ON DELETE CASCADE)
- `field_def_id` INT NOT NULL (FK -> `asset_field_definitions.id` ON DELETE CASCADE)
- `value_text` TEXT NULL
- `value_number` DECIMAL(15, 4) NULL
- `value_date` DATE NULL
- `value_boolean` BOOLEAN NULL
- `created_at` DATETIME DEFAULT CURRENT_TIMESTAMP
- `updated_at` DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
- *Constraints:* `UNIQUE KEY uq_asset_field (asset_id, field_def_id)`
- *Indexes:* `INDEX idx_afv_date (field_def_id, value_date)`

#### 6. Table: `asset_documents`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `company_id` INT NOT NULL (FK -> `companies.id` ON DELETE RESTRICT)
- `asset_id` INT NOT NULL (FK -> `assets.id` ON DELETE CASCADE)
- `document_type` VARCHAR(100) NOT NULL (e.g., `'RC'`, `'Insurance'`, `'FC'`, `'Warranty'`)
- `file_path` VARCHAR(500) NOT NULL
- `file_name` VARCHAR(255) NOT NULL
- `document_number` VARCHAR(100) NULL
- `expiry_date` DATE NULL
- `created_at` DATETIME DEFAULT CURRENT_TIMESTAMP
- *Indexes:* `INDEX idx_doc_expiry (company_id, expiry_date)`

#### 7. Table: `asset_maintenance`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `company_id` INT NOT NULL (FK -> `companies.id` ON DELETE RESTRICT)
- `asset_id` INT NOT NULL (FK -> `assets.id` ON DELETE RESTRICT)
- `maintenance_date` DATE NOT NULL
- `maintenance_type` VARCHAR(100) NOT NULL (`'Service'`, `'Repair'`, `'Inspection'`, `'Oil Change'`)
- `cost` DECIMAL(15, 2) NOT NULL DEFAULT 0.00
- `paid_amount` DECIMAL(15, 2) NOT NULL DEFAULT 0.00
- `unpaid_amount` DECIMAL(15, 2) NOT NULL DEFAULT 0.00
- `payment_account` VARCHAR(255) NULL (e.g., `'Petty Cash'`, `'IOB Current'`)
- `payment_account_type` VARCHAR(50) DEFAULT `'Cash'`
- `vendor_name` VARCHAR(255) NULL (Workshop / Contractor)
- `bill_number` VARCHAR(100) NULL
- `description` TEXT NULL
- `status` VARCHAR(50) DEFAULT `'Completed'` (`'Scheduled'`, `'In Progress'`, `'Completed'`, `'Overdue'`)
- `next_due_date` DATE NULL
- `next_due_km` DECIMAL(10, 2) NULL
- `next_due_hours` DECIMAL(10, 2) NULL
- `created_at` DATETIME DEFAULT CURRENT_TIMESTAMP
- `updated_at` DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
- *Indexes:* `INDEX idx_maint_date (company_id, maintenance_date)`

#### 8. Table: `asset_maintenance_particulars`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `maintenance_id` INT NOT NULL (FK -> `asset_maintenance.id` ON DELETE CASCADE)
- `category` VARCHAR(100) NOT NULL (`'Spare Part'`, `'Labour'`, `'Consumable'`, `'Outside Lathe'`)
- `spare_part_id` INT NULL (FK -> `spare_parts.id` ON DELETE SET NULL)
- `particular_name` VARCHAR(255) NOT NULL
- `unit` VARCHAR(50) NULL (e.g., `'Nos'`, `'Litre'`, `'Hours'`)
- `quantity` DECIMAL(10, 2) NOT NULL DEFAULT 1.00
- `unit_price` DECIMAL(15, 2) NOT NULL DEFAULT 0.00
- `total_cost` DECIMAL(15, 2) NOT NULL DEFAULT 0.00

#### 9. Table: `asset_maintenance_documents`
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `company_id` INT NOT NULL (FK -> `companies.id` ON DELETE RESTRICT)
- `maintenance_id` INT NOT NULL (FK -> `asset_maintenance.id` ON DELETE CASCADE)
- `file_path` VARCHAR(500) NOT NULL
- `file_name` VARCHAR(255) NOT NULL
- `upload_date` DATETIME DEFAULT CURRENT_TIMESTAMP

#### 10. Table: `asset_legacy_mappings` (Migration Cross-Reference)
- `id` INT AUTO_INCREMENT PRIMARY KEY
- `legacy_table` VARCHAR(50) NOT NULL (`'vehicles'`, `'factory_assets'`, `'asset_maintenance'`)
- `legacy_id` INT NOT NULL
- `new_asset_id` INT NOT NULL (FK -> `assets.id` ON DELETE CASCADE)
- `migrated_at` DATETIME DEFAULT CURRENT_TIMESTAMP
- *Constraints:* `UNIQUE KEY uq_legacy (legacy_table, legacy_id)`

---

## 7. Existing Data Migration & Reconciliation Strategy

### 7.1 Verified Production Database Baseline
From the verified production database backup (`live_database_backup_20261022.sql`), the exact records to be migrated are:
- `assets`: 1 live record (`id = 1`)
- `vehicles`: 1 live record (`id = 1`, `vehicle_number = 'TN-33-AX-1234'`, `vehicle_name = 'Eicher Lorry'`, `vehicle_type = 'Lorry'`, `asset_id = 1`, `current_km = 45000.0`, `driver = 'Murugan'`, `insurance_expiry = '2026-12-31'`, `fc_expiry = '2027-03-31'`)
- `vehicle_documents`: 2 live records (`vehicle_id = 1`, RC and Insurance files)
- `asset_expenses`: 1 live record (`asset_id = 1`, Diesel expense)
- `factory_assets`: 0 records
- `vehicle_maintenance_records`: 0 records
- `factory_maintenance_records`: 0 records
- `asset_maintenance`: 0 records

### 7.2 Field-by-Field Migration Mapping

```mermaid
flowchart LR
    V["vehicles (id=1, TN-33-AX-1234)"] -->|Core attributes| A_CORE["assets (id=1, asset_code='TN-33-AX-1234', name='Eicher Lorry')"]
    V -->|Dynamic attributes| A_VAL["asset_field_values (current_km=45000, fc_expiry='2027-03-31')"]
    VD["vehicle_documents (id=1,2)"] -->|File paths| A_DOC["asset_documents (asset_id=1, file_path, expiry_date)"]
    MAP["Cross-reference"] --> A_MAP["asset_legacy_mappings (legacy_table='vehicles', legacy_id=1, new_asset_id=1)"]
```

1. **Core Asset Entity Migration:**
   - `assets.id = 1` matches `vehicles.asset_id = 1`.
   - Update `assets.asset_code = 'TN-33-AX-1234'`, `assets.asset_type_id = (SELECT id FROM asset_types WHERE code = 'VEHICLE')`, `assets.name = 'Eicher Lorry'`.
2. **Dynamic Attributes Migration:**
   - Insert into `asset_field_values`:
     - `field_code = 'current_km'` $\rightarrow$ `value_number = 45000.00`
     - `field_code = 'fuel_type'` $\rightarrow$ `value_text = 'Diesel'`
     - `field_code = 'driver'` $\rightarrow$ `value_text = 'Murugan'`
     - `field_code = 'insurance_expiry'` $\rightarrow$ `value_date = '2026-12-31'`
     - `field_code = 'fc_expiry'` $\rightarrow$ `value_date = '2027-03-31'`
3. **Documents Migration:**
   - Migrate `vehicle_documents` rows into `asset_documents` setting `asset_id = 1`. Relative file paths on Render disk (`uploads/`) remain unchanged.
4. **Zero-Deletion & Rollback Guarantee:**
   - Legacy tables (`vehicles`, `factory_assets`, `vehicle_documents`) are **never deleted or dropped**.
   - If any issue arises, rolling back requires only dropping the new metadata tables and reverting frontend routing to legacy screens.

---

## 8. Financial Accounting & Central Transaction Engine Integration

### 8.1 The Financial Invariant: Non-Disruptive Integration
The application's single source of financial truth is the client-side [`TransactionService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart), which recalculates balances in `accounts` and posts journal records into `transactions`.
The Universal Asset Management system connects directly into `TransactionService` without modifying financial formulas or creating parallel ledger tables.

```mermaid
flowchart TD
    MNT_UI["MaintenanceFormDialog"] --> SAVE["Save Maintenance Event"]
    SAVE --> CHK_PAID{"paid_amount > 0 ?"}
    
    CHK_PAID -- Yes --> FIND_TXN["findExistingAssetTransaction(recordId)"]
    FIND_TXN -- Found --> UPD["UPDATE transactions (new amount & account)"]
    FIND_TXN -- Not Found --> INS["INSERT INTO transactions (source_module='ASSET_MANAGEMENT')"]
    
    UPD --> RECALC["recalculatePaymentAccountBalance(oldAccount & newAccount)"]
    INS --> RECALC
    
    RECALC --> ACC_DB[("accounts table (current_balance updated)")]
    RECALC --> TXN_DB[("transactions table (journal posted)")]
    
    ACC_DB --> DL["DailyLedgerScreen (Renders Debit Entry)"]
```

### 8.2 Backwards-Compatible Source Module Adapter
When editing maintenance records, the system must recognize transactions originating from legacy modules:
```dart
Future<Map<String, dynamic>?> findExistingAssetTransaction(int recordId) async {
  // 1. Universal signature
  var txn = await _txnService.getTransactionBySource('ASSET_MANAGEMENT', recordId, 'ASSET_MAINTENANCE');
  if (txn != null) return txn;
  
  // 2. Legacy Vehicle signature
  txn = await _txnService.getTransactionBySource('VEHICLE_MANAGEMENT', recordId, 'VEHICLE_MAINTENANCE');
  if (txn != null) return txn;

  // 3. Legacy Factory Machine signature
  txn = await _txnService.getTransactionBySource('FACTORY_MANAGEMENT', recordId, 'ASSET_MAINTENANCE');
  return txn;
}
```

### 8.3 Financial Safeguards
- **Zero-Payment Suppression:** Maintenance records saved as `Unpaid` or with `paid_amount == 0` do not post transactions.
- **Account Switch Balance Protection:** Switching a bill from `Petty Cash` to `SBI Bank` recalculates **both accounts**, preventing phantom balances.
- **Cascade Deletion Reversal:** Deleting a maintenance record deletes the linked `transactions` record and restores the deducted balance to the originating account.

---

## 9. RBAC Security & Multi-Tenant Enforcement

### 9.1 The 15 Universal Asset Permissions Catalog
Registered in `backend/permission_registry.py`:
1. `assets.view` (View Assets Registry)
2. `assets.create` (Register New Asset)
3. `assets.edit` (Edit Asset Information)
4. `assets.delete` (Delete / Decommission Asset)
5. `assets.details.view` (View Asset 360° Profile)
6. `assets.documents.manage` (Upload / Delete Asset Documents)
7. `assets.maintenance.view` (View Maintenance Schedules & Logs)
8. `assets.maintenance.create` (Log Service & Repairs)
9. `assets.maintenance.edit` (Modify Maintenance Record)
10. `assets.maintenance.delete` (Delete Maintenance Log)
11. `assets.types.manage` (Manage Asset Categories)
12. `assets.sections.configure` (Configure Form Layout Sections)
13. `assets.fields.configure` (Configure Dynamic Custom Fields)
14. `assets.reports.view` (View Asset & Compliance Reports)
15. `assets.reports.export` (Export Reports to PDF & CSV)

### 9.2 Scope Enforcement & Anti-ID Spoofing
- **Anti-Spoofing Rule:** Every query filters by `company_id == current_company.id`. If a user queries an `asset_id` belonging to a rival company, the API returns **`HTTP 404 Not Found`** (not `403`), preventing ID enumeration.
- **Read-Only Mutation Lockout:** Users with `ReadOnly` / `Viewer` role are intercepted by `RBACService.is_read_only_user()`: any `POST`, `PUT`, or `DELETE` request is rejected with `HTTP 403 Forbidden` even if wildcards are present.

---

## 10. Flutter & FastAPI Implementation Blueprint

### 10.1 Flutter Screen Architecture

```
frontend/lib/screens/assets/
├── universal_asset_home_screen.dart   # Primary Tabbed Scaffold (List, Maintenance, Reports)
├── asset_form_screen.dart             # Dynamic Form Renderer (Add/Edit Asset)
├── asset_detail_screen.dart           # 360° Asset Profile (Specs, History, Gallery)
├── maintenance_detail_screen.dart     # Service Particulars & Workshop Invoices
├── tabs/
│   ├── asset_list_tab.dart            # Searchable Registry with Category Chips
│   ├── asset_maintenance_tab.dart     # Scheduled, Completed, Overdue Tabs
│   └── asset_reports_tab.dart         # 11 Specialized Reports
├── dialogs/
│   ├── maintenance_form_dialog.dart   # Particulars Itemizer & Payment Account Selector
│   └── asset_document_dialog.dart     # Statutory Document & Photo Uploader
└── widgets/
    └── dynamic_form_renderer.dart     # Generic Parser rendering typed widgets from schema
```

### 10.2 Proposed FastAPI Endpoints Inventory (`asset_router.py`)

| Method | Endpoint Path | Function Name | Purpose | Required Permission |
| :--- | :--- | :--- | :--- | :--- |
| `GET` | `/assets` | `list_assets` | Query company assets with category and status filters | `assets.view` |
| `POST` | `/assets` | `create_asset` | Register new asset with core specs and dynamic field values | `assets.create` |
| `GET` | `/assets/{asset_id}` | `get_asset_detail` | Complete profile with custom field values | `assets.details.view` |
| `PUT` | `/assets/{asset_id}` | `update_asset` | Update core specifications and dynamic attributes | `assets.edit` |
| `DELETE`| `/assets/{asset_id}` | `delete_asset` | Soft-delete / decommission asset record | `assets.delete` |
| `POST` | `/assets/{asset_id}/documents` | `attach_document` | Attach RC, insurance, or contract file | `assets.documents.manage` |
| `DELETE`| `/assets/{asset_id}/documents/{doc_id}` | `delete_document`| Remove attached document | `assets.documents.manage` |
| `GET` | `/asset-maintenance` | `list_maintenance` | Query maintenance batches (Scheduled, Completed, Overdue)| `assets.maintenance.view` |
| `POST` | `/asset-maintenance` | `create_maintenance` | Record servicing, line-item particulars & invoice files | `assets.maintenance.create` |
| `GET` | `/asset-maintenance/{id}` | `get_maintenance` | Inspect line-item breakdown & linked workshop invoice | `assets.maintenance.view` |
| `PUT` | `/asset-maintenance/{id}` | `update_maintenance` | Edit particulars & synchronize ledger debit | `assets.maintenance.edit` |
| `DELETE`| `/asset-maintenance/{id}` | `delete_maintenance` | Delete service record & reverse financial debit | `assets.maintenance.delete` |
| `GET` | `/asset-types` | `list_asset_types` | Available asset categories (System + Org + Company) | `assets.view` |
| `POST` | `/asset-types` | `create_asset_type` | Create custom company/org category | `assets.types.manage` |
| `GET` | `/asset-types/{id}/form-schema`| `get_form_schema` | Returns sections and fields for dynamic UI form rendering | `assets.view` |
| `POST` | `/asset-types/{id}/fields` | `create_field_def` | Add custom typed field to asset type | `assets.fields.configure` |
| `GET` | `/asset-reports/register` | `report_register` | Multi-column asset register data | `assets.reports.view` |
| `GET` | `/asset-reports/overdue` | `report_overdue` | Overdue maintenance and compliance alerts | `assets.reports.view` |
| `GET` | `/asset-reports/tco` | `report_tco` | Total Cost of Ownership aggregated data | `assets.reports.view` |

---

## 11. Testing, Deployment & Startup Safety Strategy

### 11.1 Deployment & Startup Migration Safety
- **The Issue in `backend/main.py`:** Currently, `init_db_safely()` executes synchronous DDL and 6 migration scripts during module import. Under multi-worker cloud runners on Render, concurrent schema alters cause lock contention and container timeouts.
- **The Solution:** Move all asset DDL and schema migrations into Render's **Pre-Deploy Command**:
  ```yaml
  # render.yaml update
  services:
    - type: web
      name: ssms-account-manager-backend
      buildCommand: pip install -r requirements.txt
      preDeployCommand: python -m alembic upgrade head
      startCommand: uvicorn main:app --host 0.0.0.0 --port $PORT
  ```
  This guarantees database migrations execute once with exclusive locks before Uvicorn boots.

### 11.2 Structured 12-Phase Rollout
- **Phase 1:** Dependency Audit (Completed).
- **Phase 2:** Final Database Schema & Alembic Migration.
- **Phase 3:** Deployment Safety & Pre-Deploy Configuration.
- **Phase 4:** Asset Types & Dynamic Field Configuration (`Settings & Config`).
- **Phase 5:** Add Assets List & Dynamic Form Renderer.
- **Phase 6:** Assets Maintenance Hub (Particulars & Invoices).
- **Phase 7:** Accounting Integration (`TransactionService`).
- **Phase 8:** Asset Reports & PDF/CSV Export.
- **Phase 9:** RBAC Permission Sync & Scope Hardening.
- **Phase 10:** Legacy Data Migration (`migrate_to_universal_assets.py` with Dry-Run).
- **Phase 11:** Regression & Security Testing.
- **Phase 12:** Production Cutover & Sign-Off.

---

## 12. Master Unresolved Architectural Decisions (For Review & Approval)

Before implementation commences, the following 10 architectural decisions require explicit review and sign-off:

| ID | Topic | Current Proposal | Unresolved Question | Available Options | Recommendation | Risk |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **DEC-01** | Legacy Table Retirement | Retain `vehicles`, `factory_assets`, `vehicle_documents` as read-only historical tables indefinitely. | When, if ever, should legacy asset tables be formally dropped? | **A:** Keep permanently as read-only archives.<br>**B:** Drop 90 days after verified production rollout.<br>**C:** Rename with `_deprecated` suffix. | **Option C:** Rename to `vehicles_deprecated` after 30 days of verified stable operation. | Low. Preserves data while preventing accidental writes. |
| **DEC-02** | Configuration Permissions | Only System and Organisation admins can configure fields. | Should individual Company admins be permitted to create company-specific custom fields? | **A:** Org/System only (Centralized standardization).<br>**B:** Company admins can add company-specific fields.<br>**C:** Company admins can only toggle active/inactive. | **Option B:** Allow company admins to add custom fields, scoped to their `company_id`. | Low. Accommodates factory-specific machinery differences. |
| **DEC-03** | Maintenance Field Inheritance | Maintenance fields are configured per Asset Type. | Should maintenance fields inherit globally or strictly by category? | **A:** Global maintenance fields for all assets.<br>**B:** Strict category-specific fields (e.g. Odometer only on Vehicles).<br>**C:** Hybrid (Common core + category specifics). | **Option C:** Hybrid core (date, cost, account, vendor) + dynamic category extras. | Medium. Form complexity if over-engineered. |
| **DEC-04** | Historical Value Deactivation | Deactivating a field hides it from new forms but preserves all historical values. | How should deactivated fields be displayed on existing asset detail screens? | **A:** Hide completely on detail screen.<br>**B:** Display under separate 'Archived Attributes' section.<br>**C:** Display normally with '(Archived)' tag. | **Option C:** Display in place with subtle '(Archived)' badge. | Low. Guarantees audit transparency. |
| **DEC-05** | Maintenance Particulars vs Transactions | One consolidated financial Debit is posted per maintenance event. | Should individual particular line items (e.g. Spare Part vs Labour) post separate transactions? | **A:** Single consolidated transaction for bill total.<br>**B:** Separate debit per particular category.<br>**C:** Single transaction with line items stored in description. | **Option A:** Single consolidated debit matching the actual workshop payment voucher. | High if Option B chosen (ledger spam, difficult reconciliation). |
| **DEC-06** | Financial Engine Location | Keep `TransactionService` client-side in Dart for now. | Should financial processing move to FastAPI backend during this project? | **A:** Keep in Flutter (Current scope).<br>**B:** Rewrite financial engine in FastAPI now.<br>**C:** Create dual-write bridge. | **Option A:** Keep in Flutter. Treat backend accounting migration as a separate future project. | Critical if Option B chosen (huge regression risk across Purchases, Sales, Payroll). |
| **DEC-07** | Asset Disposal Accounting | Record disposal scrap sale as a Credit transaction. | Should asset disposal automatically calculate and book accounting depreciation or loss-on-sale? | **A:** Simple cash inflow Credit transaction.<br>**B:** Full depreciation & capital gain/loss calculation.<br>**C:** Manual adjustment entry. | **Option A:** Record cash receipt in cash book; leave tax depreciation to accountant. | Medium. Complex accounting rules if Option B selected. |
| **DEC-08** | Deletion with Financial History | Disallow hard deletion of assets with linked maintenance or transactions. | What should happen if an operator attempts to delete an asset that has historical maintenance debits? | **A:** Hard delete (cascades or orphans transactions).<br>**B:** Block deletion; require status change to 'Decommissioned'.<br>**C:** Soft-delete (`is_deleted = true`). | **Option B:** Block deletion if linked transactions exist; mandate 'Decommissioned' status. | High if Option A chosen (financial corruption). |
| **DEC-09** | Reporting Snapshot vs Dynamic | Reports join dynamic field values dynamically. | Should compliance reports (e.g. Insurance expiry) query current values or historical snapshots? | **A:** Always current active value.<br>**B:** Historical audit log snapshot.<br>**C:** Both (Current status + renewal history). | **Option C:** Current expiry on register; full renewal log under asset 360° profile. | Low. Provides optimal operational utility. |
| **DEC-10** | Offline Sync Support | Universal Assets will rely on online FastAPI REST. | Does the Universal Asset module require offline SQLite caching and sync? | **A:** Online-only (Requires internet connection).<br>**B:** Full offline sync with `SyncService` conflict resolution.<br>**C:** Offline read-only cache. | **Option A:** Online-only for Phase 1. Asset operations are factory-based where internet is present. | Medium. High engineering overhead if Option B chosen. |

---

## 13. Technical Risk Register & Conflict Resolution

| Risk ID | Architectural Area | Identified Conflict / Issue | Concrete Impact | Severity | Proposed Architectural Solution | Requires Approval |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **TR-01** | Dual Data-Access | Asset screens currently execute raw SQL while rest of system uses REST. | Security risk (credentials in mobile binary), no backend audit. | **Critical** | Build `asset_router.py` in FastAPI; route all asset CRUD through HTTPS REST. | Yes (DEC-06) |
| **TR-02** | Financial Integrity | Concurrent mobile devices recalculating account balances in client memory. | Race condition overwriting balances during simultaneous writes. | **High** | Implement atomic backend database updates in future; enforce optimistic locking. | No |
| **TR-03** | Startup DDL Lock | `backend/main.py` runs migrations synchronously on import. | Multi-worker Render deployments crash due to database lock timeouts. | **High** | Move migrations into Render Pre-Deploy command (`alembic upgrade head`). | Yes |
| **TR-04** | Table Inconsistencies| Database contains `organisations` table while `models.py` uses `organizations`. | Query crashes if table aliases mismatch. | **Medium** | Keep SQLAlchemy synonym alias `Organisation = Organization` in models. | No |
| **TR-05** | Missing Foreign Keys| Financial tables have loose integer IDs without database FK constraints. | Orphaned transactions if parent records are deleted directly in DB. | **High** | Block hard deletions in application logic; mandate soft-decommissioning. | Yes (DEC-08) |
| **TR-06** | Permission Divergence| Live database backup has 35 permissions; code registry defines 236. | Granular permissions missing in live database until sync script executes. | **Medium** | Run `permission_registry.sync_permissions(db)` during Phase 2 release. | No |
| **TR-07** | Document Storage | Documents stored on Render ephemeral disk instead of cloud bucket. | Files lost if Render disk re-provisions without persistent disk mount. | **High** | Ensure persistent disk mount is attached at `/uploads` on Render service. | Yes |

---

## 14. Final Verification & Inspection Evidence

### Codebase Verification Checklist
- [x] **All 19 Source Documents Inspected:** All 8 application audit documents and 11 Universal Asset design documents were reviewed and reconciled.
- [x] **Actual Source Code Cross-Checks Completed:**
  - `frontend/lib/services/api_service.dart` (Verified dual-write in `addVehicle` and `addFactoryAsset`; verified `saveVehicleMaintenance` writes to `asset_maintenance`).
  - `frontend/lib/services/transaction_service.dart` (Verified balance calculation: `openingBalance + totalCredit - totalDebit`; verified source module signatures).
  - `backend/main.py` (Verified synchronous `init_db_safely()` running DDL on import).
  - `backend/models.py` (Verified 52 SQLAlchemy tables; verified missing FKs on `transactions.source_record_id`).
  - `live_database_backup_20261022.sql` (Verified exact live records: 1 vehicle, 1 base asset, 2 documents, 1 expense, 0 machines).
- [x] **Zero Source Code Changes:** No application `.dart` or `.py` files were modified during this task.
- [x] **Zero Database Changes:** No database records, migrations, or DDL statements were executed.
- [x] **Zero File Overwrites:** All original 19 documents remain untouched in their respective directories.
- [x] **Location of Consolidated Document:** `c:\work\SampleApps\ssms_account_manager\docs\architecture\UNIVERSAL_ASSET_MANAGEMENT_COMPLETE_REVIEW.md`.

---
*End of Consolidated Review Document. Ready for stakeholder review and ChatGPT architectural discussion.*

