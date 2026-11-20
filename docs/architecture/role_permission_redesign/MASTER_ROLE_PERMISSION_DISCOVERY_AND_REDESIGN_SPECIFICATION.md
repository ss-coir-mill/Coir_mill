# SS Coir Account Manager
## Master Role & Permission System Architecture: Complete Discovery, Audit & Redesign Specification (Phase 1 & Phase 2)

**Author:** System Architecture Team  
**Date:** November 16, 2026  
**Status:** Approved for Implementation  
**Target Repository:** `c:\ssms\Coir_mill-main`  
**Scope:** Complete Application Discovery, Security Audit, Business Process Mapping, Database Migration, Backend RBAC Hardening, and Frontend UI/UX Overhaul.

---

## Table of Contents
1. [Executive Summary & Core Objectives](#1-executive-summary--core-objectives)
2. [Complete Application Module Inventory & Architecture](#2-complete-application-module-inventory--architecture)
3. [End-to-End Business Process Workflows](#3-end-to-end-business-process-workflows)
4. [Master Screen, Feature & Action Inventory](#4-master-screen-feature--action-inventory)
5. [Cross-Module Dependencies & Central Transaction Engine (CTE)](#5-cross-module-dependencies--central-transaction-engine-cte)
6. [Audit of Existing Roles, Permissions & User Accounts](#6-audit-of-existing-roles-permissions--user-accounts)
7. [Structural Defects, Duplicate Modules & Security Gaps](#7-structural-defects-duplicate-modules--security-gaps)
8. [Multi-Tenant Scoping & Company Isolation Analysis](#8-multi-tenant-scoping--company-isolation-analysis)
9. [Frontend Role Permissions UI/UX Usability Audit](#9-frontend-role-permissions-uiux-usability-audit)
10. [Backend Authorization Enforcement & Security Evaluation](#10-backend-authorization-enforcement--security-evaluation)
11. [Phase 2: Redesigned Permission Schema & Taxonomy (78 Keys)](#11-phase-2-redesigned-permission-schema--taxonomy-78-keys)
12. [Phase 2: Standard Role Definitions & Default Permission Presets](#12-phase-2-standard-role-definitions--default-permission-presets)
13. [Phase 2: Zero-Downtime Database Migration & Cleanup Plan](#13-phase-2-zero-downtime-database-migration--cleanup-plan)
14. [Phase 2: Backend Security Enforcement & Permission Caching](#14-phase-2-backend-security-enforcement--permission-caching)
15. [Phase 2: Frontend UI/UX Modernization Specification](#15-phase-2-frontend-uiux-modernization-specification)
16. [Phase 2: Step-by-Step Execution Plan & Verification Criteria](#16-phase-2-step-by-step-execution-plan--verification-criteria)

---

## 1. Executive Summary & Core Objectives

### 1.1 The Problem
In **SS Coir Account Manager**, the role-permission system under **Settings & Config → System → Role Permissions** has grown fragile, bloated, and difficult to administer:
- **Matrix Bloat**: The database contains **380 permissions**, of which **92 permissions** (24.2%) belong solely to dropdown lookup categories, and **47 permissions** are legacy coarse remnants from early migrations.
- **Cognitive Overload**: Mill administrators are forced to navigate hundreds of cryptic checkboxes without clear explanations of what business capabilities are granted.
- **Broken & Duplicate Roles**: The role `CEO` is duplicated in the database (`id=100010` with 268 permissions, and `id=100011` with 0 permissions). Standard operational roles like `Worker` and `Read Only` have 0 permissions assigned, causing complete access lockout.
- **Critical Backend Security Gaps**: Out of **198 API endpoints**, **only 45 endpoints (22.7%)** enforce granular RBAC via `@require_permission`. 10 endpoints (including measurement units, conversion ratios, and document management) lack user authentication dependencies entirely.
- **Frontend Fragility**: `frontend/lib/screens/settings/role_permission_screen.dart` spans **3,279 lines** and contains 70 lines of custom string manipulation hacks to hide legacy tags and remap lookup dropdowns.

### 1.2 Core Objectives
This master document consolidates the complete discovery (Phase 1) and full architectural redesign (Phase 2 & 2.1) to:
1. Streamline the 380 cluttered permissions down to **88 atomic, human-readable, business-capability permissions** across 9 modules ($16 + 8 + 8 + 7 + 5 + 13 + 10 + 14 + 7 = 88$).
2. Standardize all operations under a clean action architecture: 5 standard CRUD verbs (`view`, `create`, `edit`, `delete`, `manage`) plus 4 domain-specific verbs (`calculate`, `disburse`, `reconcile`, `export`).
3. Replace the 92 lookup dropdown permissions with a clean permission pair under Settings (`settings.lookups.view`, `settings.lookups.manage`), allowing standard users to read dropdown options freely.
4. Eliminate all 47 legacy coarse permissions and purge string-munging fallback bridges in `backend/rbac.py`.
5. Provide **8 production-ready role presets** as proposed reviewable defaults without auto-forcing them on existing users.
6. Refactor the Flutter screen into a **Vertical Module Accordion** with instant search, module master toggles, and unsaved changes confirmation guards.
7. Secure 100% of backend endpoints with strict JWT authentication and granular `@require_permission` annotations.

---

## 2. Complete Application Module Inventory & Architecture

### 2.1 High-Level Architecture

```mermaid
graph TD
    subgraph Client_Layer [Flutter Cross-Platform Frontend]
        AUTH_UI[Auth & Navigation Screens]
        OPS_UI[Operations: HR, Purchases, Sales, Production, Assets]
        FIN_UI[Treasury & Daily Ledger Screens]
        CFG_UI[Settings, Roles & System Configuration]
    end

    subgraph API_Layer [FastAPI REST Backend]
        AUTH_ROUTER[auth_router.py]
        RBAC_MW[rbac.py & Security Middleware]
        DOMAIN_ROUTERS[19 Domain Routers: hr, purchases, sales, assets, ledger...]
    end

    subgraph Core_Engine [Business Logic & Data Layer]
        CTE[Central Transaction Engine / sync_router.py]
        DB[(Database: SQLite / PostgreSQL)]
        DOC_STORE[Local Asset Document Storage]
    end

    Client_Layer -->|Bearer JWT + REST JSON| API_Layer
    API_Layer --> RBAC_MW
    RBAC_MW --> DOMAIN_ROUTERS
    DOMAIN_ROUTERS --> CTE
    DOMAIN_ROUTERS --> DB
    DOMAIN_ROUTERS --> DOC_STORE
```

### 2.2 Functional Hierarchy Tree
```
SS Coir Account Manager
├── 1. Authentication & Multi-Tenant Scoping
│   ├── LoginScreen (/auth/login)
│   ├── CompanySelectScreen (/auth/company-select)
│   └── SuperAdminLandingScreen (/admin/landing)
├── 2. Core Navigation & Dashboard
│   ├── DashboardScreen (/dashboard)
│   └── Navigation Drawer / Sidebar
├── 3. Human Resources & Labor Management
│   ├── EmployeeScreen (/hr/employees) -> EmployeeFormDialog
│   ├── AttendanceScreen (/hr/attendance) -> Overtime & Muster Roll
│   ├── JobWorkScreen (/hr/job-work) -> Piece-Rate Work Tickets
│   ├── AdvanceScreen (/hr/advances) -> Worker Loans & Repayments
│   └── PayrollScreen (/hr/payroll) -> Salary Calculation, Slips & Disbursement
├── 4. Raw Material Procurement
│   ├── PurchaseScreen (/purchases) -> PurchaseFormDialog
│   └── VendorScreen (/purchases/vendors) -> Vendor Ledger & Balances
├── 5. Coir Production & Processing
│   ├── ProductionScreen (/production) -> ProductionFormDialog
│   └── Yield & Wastage Analytics
├── 6. Sales, Dispatch & Customer Invoicing
│   ├── SalesScreen (/sales) -> SalesInvoiceFormDialog
│   └── CustomerScreen (/sales/customers) -> Receivables & Statements
├── 7. Inventory & Warehouse Management
│   ├── InventoryScreen (/inventory) -> Real-Time Stock Summary
│   ├── StockAdjustmentDialog -> Physical Count Reconciliation
│   └── Inter-Mill Transfers
├── 8. Universal Asset Management
│   ├── AssetScreen (/universal-assets/register) -> Dynamic Asset Master
│   ├── AssetConfigScreen (/universal-assets/config) -> Dynamic Field Schema
│   ├── AssetMaintenanceScreen (/universal-assets/maintenance) -> LogMaintenanceForm
│   └── DocumentScreen (/documents) -> Asset Documents & Compliance
├── 9. Treasury & Daily Ledger
│   ├── DailyLedgerScreen (/ledger/daily) -> Cash Book & Chronological Journal
│   ├── PaymentAccountScreen (/ledger/accounts) -> Banks, Petty Cash, Wallets
│   └── VoucherEntryDialog -> Expense, Income & Contra Transfers
├── 10. Settings & Master Configuration
│   ├── OrganizationScreen (/settings/organization)
│   ├── CompanyScreen (/settings/company)
│   ├── RolePermissionScreen (/settings/roles)
│   ├── UserScreen (/settings/users)
│   └── ConfigScreen (/settings/config) -> Units, Ratios & Lookups
└── 11. System Administration & Compliance
    ├── ReportScreen (/reports)
    └── AuditLogScreen (/audit/logs)
```

---

## 3. End-to-End Business Process Workflows

### 3.1 HR & Payroll Processing Workflow
1. **Employee Onboarding**: Worker master records are established in `EmployeeScreen`, recording pay type (`Monthly`, `Daily`, `PieceRate`) and bank details.
2. **Attendance & Piece-Rate Tracking**: Supervisors log daily attendance in `AttendanceScreen` and output units (coir bundles, pith blocks) in `JobWorkScreen`.
3. **Salary Advance Issuance**: Cash loans disbursed to workers in `AdvanceScreen` immediately call the Central Transaction Engine, creating a Daily Ledger expense entry and debiting the chosen Payment Account.
4. **Payroll Calculation**: Monthly wages are compiled:
   $$\text{Gross Pay} = (\text{Base Wage} \times \text{Days}) + \text{Overtime} + \text{JobWork Total} + \text{Allowances}$$
   $$\text{Net Pay} = \text{Gross Pay} - \text{Advance Deductions} - \text{Taxes}$$
5. **Salary Disbursement**: Approving payroll in `PayrollScreen` atomically triggers bank debits, settles advance deduction balances, and logs an expense voucher in the Daily Ledger.

### 3.2 Purchases & Raw Material Inward Workflow
1. **Procurement**: Raw husk truckloads and chemicals are logged in `PurchaseScreen` referencing active suppliers in `VendorScreen`.
2. **Inventory Stock Increment**: Incoming materials automatically increment raw stock in `InventoryScreen`.
3. **Financial Settlement**: Immediate cash/bank disbursements trigger Daily Ledger expense debits and decrement Payment Account balances. Unpaid amounts update accounts payable.

### 3.3 Coir Production & Processing Workflow
1. **Batch Entry**: Plant operators log daily husk consumption and output yield in `ProductionScreen`.
2. **Stock Conversion**: Raw husk inventory decrements; finished goods (fiber bales, pith blocks) increment; process scrap and dust percentages are recorded. Non-financial operational record.

### 3.4 Sales & Customer Billing Workflow
1. **Invoicing**: Orders are generated in `SalesScreen` referencing registered buyers in `CustomerScreen`.
2. **Stock Deduction**: Finished goods inventory decrements upon dispatch.
3. **Payment Receipt**: Cash or NEFT collections trigger CTE income transactions, crediting Payment Accounts and logging income entries in the Daily Ledger.

### 3.5 Universal Asset Lifecycle & Maintenance Workflow
1. **Dynamic Category Configuration**: Admins configure custom fields in `AssetConfigScreen` (e.g., motor rating, grease type, belt size).
2. **Asset Registration**: Machinery and vehicles are onboarded in `AssetScreen` dynamically rendering the category schema.
3. **Maintenance Logging**: Servicing is logged in `LogMaintenanceForm` combining service items, spare parts, and incidentals.
4. **Expense Settlement**: Disbursing maintenance bills calls CTE, creating a Daily Ledger expense voucher and debiting the selected Payment Account.

---

## 4. Master Screen, Feature & Action Inventory

The table below catalogs all 42 screens and interactive modals discovered across the system:

| Module | Submodule | Screen Name | Data Displayed / Managed | User Actions | API Endpoints | Existing Permission Keys |
|---|---|---|---|---|---|---|
| **Auth** | Login | `LoginScreen` | Username, password, JWT | Authenticate, toggle visibility | `POST /auth/token`, `GET /auth/me` | Public |
| **Auth** | Scoping | `CompanySelectScreen` | Mill companies assigned to user | Switch active mill branch | `GET /companies/my` | Authenticated |
| **Auth** | SuperAdmin | `SuperAdminLandingScreen`| All enterprise tenants & mills | Select organization, add company | `GET /organisations/` | `organisation.read` |
| **Core** | Dashboard | `DashboardScreen` | Sales, expenses, cash in hand | Date filtering, refresh KPIs | `GET /reports/dashboard-summary`| `sales.read`, `ledger.read`|
| **HR** | Employees | `EmployeeScreen` | Worker directory, wage rates | Add, edit, view, delete worker | `GET /hr/employees`, `POST /hr/employees`| `hr.employees.*` |
| **HR** | Form | `EmployeeFormDialog` | Personal, pay rate, bank details | Save employee record | `POST /hr/employees`, `PUT /hr/employees/{id}`| `hr.employees.create`, `edit`|
| **HR** | Attendance | `AttendanceScreen` | Muster roll, overtime hours | Mark attendance, bulk save | `GET /hr/attendance`, `POST /hr/attendance/bulk`| `hr.attendance.*` |
| **HR** | Job Work | `JobWorkScreen` | Piece-rate production logs | Add, edit, delete work ticket | `GET /hr/job-work`, `POST /hr/job-work`| `hr.job_work.*` |
| **HR** | Advances | `AdvanceScreen` | Worker loans and balances | Issue advance loan, edit terms | `GET /hr/advances`, `POST /hr/advances`| `hr.advances.*` |
| **HR** | Payroll | `PayrollScreen` | Draft salary runs, net payable | Calculate wages, disburse pay | `GET /hr/payroll`, `POST /hr/payroll/disburse`| `hr.payroll.*` |
| **HR** | Salary Slip | `SalarySlipDialog` | Individual payslip breakdown | Print slip, export PDF | `GET /hr/payroll/slip/{id}` | `hr.payroll.view` |
| **Purchases** | Inward | `PurchaseScreen` | Husk purchase orders, trucks | Log purchase, view invoices | `GET /purchases/`, `POST /purchases/`| `purchases.*` |
| **Purchases** | Form | `PurchaseFormDialog` | Vendor, quantity, rate, account | Save purchase, post payment | `POST /purchases/` | `purchases.create` |
| **Purchases** | Vendors | `VendorScreen` | Supplier master, payables | Add vendor, view statement | `GET /vendors/`, `POST /vendors/` | `purchases.vendors.*` |
| **Sales** | Billing | `SalesScreen` | Customer invoices, dispatch | Generate invoice, mark paid | `GET /sales/invoices`, `POST /sales/invoices`| `sales.*` |
| **Sales** | Form | `SalesInvoiceFormDialog` | Customer, items, tax, account | Save invoice, deduct stock | `POST /sales/invoices` | `sales.create` |
| **Sales** | Customers | `CustomerScreen` | Customer directory, receivables | Add customer, edit terms | `GET /sales/customers`, `POST /sales/customers`| `sales.customers.*` |
| **Production** | Processing | `ProductionScreen` | Daily defibering & pith batches | Add batch run, inspect yields | `GET /production/logs`, `POST /production/logs`| `production.*` |
| **Production** | Form | `ProductionFormDialog` | Input husks, output bales | Save batch log, update stock | `POST /production/logs` | `production.create` |
| **Inventory** | Warehouse | `InventoryScreen` | Real-time stock quantities | Inspect stocks, export sheet | `GET /inventory/items` | `inventory.*` |
| **Inventory** | Adjustment | `StockAdjustmentDialog` | Physical count discrepancies | Record shrinkage/damage | `POST /inventory/adjustments` | `inventory.manage` |
| **Assets** | Register | `AssetScreen` | Plant machinery, vehicles | Register, edit, retire asset | `GET /universal-assets/`, `POST /universal-assets/`| `assets.*`, `universal_assets.*`|
| **Assets** | Schema | `AssetConfigScreen` | Dynamic field builder | Add field, configure types | `GET /universal-assets/config` | `assets.config.*` |
| **Assets** | Maintenance | `AssetMaintenanceScreen` | Preventive logs, repair bills | Log maintenance, pay service | `GET /universal-assets/maintenance`| `assets.maintenance.*` |
| **Assets** | Form | `LogMaintenanceForm` | Service items + Incidentals | Calculate total, post payment | `POST /universal-assets/maintenance`| `assets.maintenance.create`|
| **Assets** | Documents | `DocumentScreen` | Asset warranties, RC books | Upload, download, delete file | `GET /documents/asset/{id}`, `POST /documents/upload`| `documents.*` |
| **Treasury** | Ledger | `DailyLedgerScreen` | Chronological cash/bank book | Filter account, post voucher | `GET /ledger/daily`, `POST /ledger/transactions`| `ledger.daily.*` |
| **Treasury** | Accounts | `PaymentAccountScreen` | Banks, cash registers, wallets | Create account, sync balance | `GET /ledger/accounts`, `POST /ledger/accounts`| `ledger.accounts.*` |
| **Treasury** | Voucher | `VoucherEntryDialog` | Expense, Income, Contra voucher | Save voucher, recalculate CTE | `POST /ledger/transactions` | `ledger.daily.create` |
| **Settings** | Organization | `OrganizationScreen` | Corporate legal profile | Update profile, logo | `GET /organisations/`, `PUT /organisations/{id}`| `organisation.*` |
| **Settings** | Companies | `CompanyScreen` | Operating mill branches | Provision mill, edit GSTIN | `GET /companies/`, `POST /companies/` | `company.*` |
| **Settings** | Roles | `RolePermissionScreen` | Roles and permission matrix | Toggle permissions, save role | `GET /roles/`, `POST /roles/{id}/permissions` | `roles.*`, `permissions.*` |
| **Settings** | Users | `UserScreen` | User credentials, assignments | Add user, reset password | `GET /users/`, `POST /users/`, `PUT /users/{id}`| `users.*` |
| **Settings** | Config | `ConfigScreen` | Units, ratios, lookup tables | Add unit, update conversion | `GET /config/units`, `POST /config/ratios` | `config.*` |
| **System** | Reports | `ReportScreen` | Financial and operational KPIs | Generate report, export PDF | `GET /reports/{type}` | `reports.*` |
| **System** | Audit | `AuditLogScreen` | Security and modification logs | Audit user activities | `GET /audit/logs` | `audit.*` |

---

## 5. Cross-Module Dependencies & Central Transaction Engine (CTE)

### 5.1 Central Transaction Engine Integration Flow

```mermaid
sequenceDiagram
    participant UI as Source Module (HR/Purchases/Assets)
    participant API as Domain Router
    participant CTE as Central Transaction Engine (sync_router.py)
    participant DL as Daily Ledger Table
    participant ACCT as Payment Accounts Table

    UI->>API: Submit Financial Action (e.g. Disburse Salary, Pay Bill)
    API->>CTE: Call _recalculate_account_balance_sync(account_id)
    CTE->>DL: Insert GeneralTransaction (EXPENSE / INCOME / TRANSFER)
    CTE->>DL: Sum all posted Credits and Debits for account_id
    CTE->>ACCT: Update current_balance = opening_balance + Credits - Debits
    ACCT-->>CTE: Balance Updated Atomically
    CTE-->>API: Transaction Confirmed
    API-->>UI: 200 OK + Updated Balances
```

### 5.2 Dependency Matrix & Failure Modes

| Upstream Action | Downstream Impact | Impacted Tables | Consequence if Downstream Access Fails |
|---|---|---|---|
| **Disburse Salary** (`hr.payroll.disburse`) | Creates Ledger Expense Voucher; Decrements Payment Account | `general_transactions`, `payment_accounts`, `salary_advances` | Cash moves in database via service context, but user without ledger permissions cannot view the voucher in Daily Ledger. |
| **Issue Worker Advance** (`hr.advances.manage`) | Creates Ledger Expense Voucher; Decrements Payment Account | `salary_advances`, `general_transactions`, `payment_accounts` | Advance recorded; Payment Account decremented. |
| **Raw Material Inward** (`purchases.orders.create`) | Increments Raw Stock; Debits Payment Account if paid | `raw_material_purchases`, `inventory_items`, `payment_accounts` | Raw inventory updates immediately; financial debit triggers via CTE. |
| **Asset Maintenance Pay** (`assets.maintenance.pay`) | Creates Ledger Expense Voucher; Decrements Payment Account | `asset_maintenance_logs`, `general_transactions`, `payment_accounts` | Machine service recorded; Payment Account decremented. |

---

## 6. Audit of Existing Roles, Permissions & User Accounts

### 6.1 Database Metrics Breakdown
- **Total Permissions**: **380**
- **Total Registered Roles**: **9**
- **Total User Accounts**: **9**

### 6.2 Existing Roles Audit

| Role ID | Role Name | Display Name | Hierarchy Level | Permissions Count | Assigned Users | Evaluation / Status |
|---|---|---|---|:---:|:---:|---|
| **1** | `SuperAdmin` | Super Administrator | Global Platform | 380 | 1 | Full system bypass. |
| **100006** | `Admin` | Mill Administrator | Company Level | 68 | 2 | Primary branch administrator. |
| **100007** | `Accountant` | Chief Accountant | Company Level | 102 | 1 | Financial core. |
| **100008** | `Manager` | Operations Manager | Company Level | 62 | 2 | Operations supervisor. |
| **100009** | `Supervisor` | Plant Supervisor | Company Level | 39 | 2 | Shop-floor muster & maintenance. |
| **100010** | `CEO` | Chief Executive Officer | Organization Level | 268 | 1 | Executive oversight across mills. |
| **100011** | `CEO` | Chief Executive Officer | Organization Level | **0** | **0** | ❌ **CRITICAL BUG**: Duplicate role with 0 permissions. |
| **100012** | `Worker` | Plant Worker | Company Level | **0** | **0** | ⚠️ Broken empty role (causes lockout). |
| **100013** | `Read Only` | Auditor / Inspector | Company Level | **0** | **0** | ⚠️ Broken empty role (causes lockout). |

### 6.3 Distribution of the 380 Existing Permissions
```
├── lookup: 92 permissions (24.2% - Dropdown categories)
├── assets: 75 permissions + universal_assets: 15 permissions (Duplicate module!)
├── ledger: 31 permissions
├── hr: 28 permissions + payroll: 9 permissions
├── sales: 18 permissions
├── purchases: 16 permissions
├── inventory: 15 permissions
├── users: 15 permissions + roles: 12 + permissions: 3
├── company: 13 permissions + organisation: 8 permissions
└── Other (config: 7, production: 6, documents: 4, database: 3, audit: 3, notifications: 3, sync: 2, lookups: 2)
```

---

## 7. Structural Defects, Duplicate Modules & Security Gaps

### 7.1 The 47 Legacy Coarse Permissions (`scope: None`)
- 47 records in `permissions` have `scope = NULL` and `name = NULL` (e.g., `hr.create`, `sales.read`, `ledger.update`).
- `backend/rbac.py` uses lines 275-320 (a 45-line regex/string fallback bridge) to translate between coarse keys and granular keys.
- `role_permission_screen.dart` uses lines 1361-1430 to hide them from the UI grid.

### 7.2 The 92 Lookup Dropdown Permissions
- 23 dropdown categories were given 4 permissions each (`view`, `create`, `edit`, `delete`), generating 92 permissions.
- In `permission_registry.py`, these were artificially assigned to `screen="Machinery"` or `screen="Vehicles"`, causing the Machinery card to show 45 checkboxes for lookup dropdown items.

### 7.3 Duplicate Namespaces
- `assets` (75 permissions) and `universal_assets` (15 permissions) coexist.
- `lookup` (92 permissions) and `lookups` (2 permissions) coexist.

### 7.4 Inconsistent Action Verbs
- Over 15 action variations exist: `read`, `view`, `details_view`, `companies_view`, `summary_view`, `update`, `edit`, `manage`, `configure`, `add`, `register`.

### 7.5 Unprotected API Endpoints (Security Vulnerability)
Out of 198 endpoints, **only 45 endpoints (22.7%)** enforce `@require_permission`.
- Critical unauthenticated endpoints:
  - `POST /config/units` & `POST /config/ratios` (No JWT required).
  - `GET /config/lookups/*` & `POST /config/lookups/*` (No JWT required).
  - `POST /documents/upload` & `DELETE /documents/{id}` (No JWT required).

---

## 8. Multi-Tenant Scoping & Company Isolation Analysis

### 8.1 3-Tier Multi-Tenant Structure
```
[Global SuperAdmin] ──> [Organisation: Enterprise Entity] ──> [Companies: Operational Mills]
```

### 8.2 Discovered Tenancy Leaks & Bugs
1. **Cross-Tenant Mill Leakage**: In `company_router.py:get_all_companies`, organization-level users were not filtered by `current_user.organisation_id`, displaying companies belonging to other enterprises.
2. **Company Provisioning Lockout**: The frontend hardcoded "Add Company" exclusively to `role == 'SuperAdmin'`, preventing Organization Admins from provisioning new mill branches even when holding `company.create`.
3. **Unscoped Master Tables**: `measurement_units`, `unit_conversion_ratios`, and `lookups` lack tenant keys and are globally shared.
4. **Parameter Tampering**: Several `POST`/`PUT` endpoints accept `company_id` without verifying that it matches `current_user.company_id`.

---

## 9. Frontend Role Permissions UI/UX Usability Audit

Inspection of `frontend/lib/screens/settings/role_permission_screen.dart` (3,279 lines):
1. **Horizontal Scroll Arrows**: Roles and module tabs are trapped inside horizontal scroll views with manual arrow buttons (`_scrollNav`, `_scrollRoles`) that overflow and clip.
2. **Missing Search & Filter**: No keyword search exists to quickly locate permissions like "attendance" or "voucher".
3. **No Batch Selection**: No "Select All / Deselect All" per module; requires clicking 30+ individual checkboxes one by one.
4. **Unsaved Changes Hazard**: Switching between role cards before saving silently discards pending edits without confirmation.
5. **String Remapping Hack**: 70 lines of custom Dart code dynamically re-categorize `lookup.*` permissions on every render.

---

## 10. Backend Authorization Enforcement & Security Evaluation

### 10.1 Inefficient Permission Querying
In `backend/rbac.py`:
- For every HTTP request, a SQL query joins `users`, `roles`, and `role_permissions` to resolve user permissions.
- This creates hundreds of redundant queries per minute under normal mill operation.
- **Solution**: Implement an in-memory user permission cache with instant invalidation upon role updates.

### 10.2 Role String Hardcoding Anti-Pattern
Multiple routers use `if current_user.role not in ['SuperAdmin', 'Admin']`. This bypasses dynamic database role permissions and prevents custom roles (e.g., "Financial Auditor") from functioning.

---

## 11. Phase 2 & 2.1: Redesigned Permission Schema & Taxonomy (88 Atomic Keys)

The 380 fragmented permissions are replaced by **88 atomic, human-readable permissions** grouped into 9 core business modules ($16 + 8 + 8 + 7 + 5 + 13 + 10 + 14 + 7 = 88$):

### Module 1: HR & Labor Management (`hr`) — 16 Permissions
1. `hr.employees.view` — View Employee Directory
2. `hr.employees.create` — Add Employee
3. `hr.employees.edit` — Edit Employee Details
4. `hr.employees.delete` — Delete / Deactivate Employee
5. `hr.attendance.view` — View Attendance Calendar
6. `hr.attendance.mark` — Mark Daily Attendance & Overtime
7. `hr.job_work.view` — View Job Work Logs
8. `hr.job_work.create` — Record Job Work Entry (Piece-rate units)
9. `hr.job_work.edit` — Edit Job Work Entry
10. `hr.job_work.delete` — Delete Job Work Entry
11. `hr.advances.view` — View Salary Advances
12. `hr.advances.create` — Record Advance Request
13. `hr.advances.disburse` — Disburse Salary Advance (Financial CTE Debit)
14. `hr.payroll.view` — View Payroll Runs & Slips
15. `hr.payroll.calculate` — Calculate Monthly Payroll
16. `hr.payroll.disburse` — Disburse Salary Payments (Financial CTE Debit)

### Module 2: Purchases & Raw Materials (`purchases`) — 8 Permissions
17. `purchases.vendors.view` — View Vendor Directory
18. `purchases.vendors.create` — Add Supplier
19. `purchases.vendors.edit` — Edit Supplier Details & Terms
20. `purchases.orders.view` — View Purchase Inward Orders
21. `purchases.orders.create` — Record Raw Material Purchase (Stock Addition)
22. `purchases.orders.edit` — Edit Purchase Order
23. `purchases.orders.cancel` — Cancel / Reverse Purchase Order
24. `purchases.payments.disburse` — Disburse Vendor Payment (Financial CTE Debit)

### Module 3: Sales, Dispatch & Billing (`sales`) — 8 Permissions
25. `sales.customers.view` — View Customer Directory
26. `sales.customers.create` — Add Customer
27. `sales.customers.edit` — Edit Customer Details & Credit Limits
28. `sales.invoices.view` — View Sales Invoices & Orders
29. `sales.invoices.create` — Create Sales Invoice (Stock Deduction)
30. `sales.invoices.edit` — Edit Sales Invoice
31. `sales.invoices.cancel` — Cancel Sales Invoice / Credit Note
32. `sales.receipts.collect` — Collect Customer Payment (Financial CTE Credit)

### Module 4: Inventory & Warehouse (`inventory`) — 7 Permissions
33. `inventory.stock.view` — View Real-Time Stock Balances
34. `inventory.items.manage` — Manage Inventory Item Master
35. `inventory.movements.view` — View Stock Movement Ledger
36. `inventory.adjustments.view` — View Stock Adjustment History
37. `inventory.adjustments.create` — Record Stock Adjustment (Shrinkage/Damage)
38. `inventory.transfers.manage` — Manage Inter-Mill Transfers
39. `inventory.valuation.view` — View Financial Stock Valuation

### Module 5: Coir Production & Processing (`production`) — 5 Permissions
40. `production.logs.view` — View Daily Production Yield Logs
41. `production.logs.create` — Record Daily Processing Batch
42. `production.logs.edit` — Edit Production Batch Entry
43. `production.logs.delete` — Delete Production Batch Entry
44. `production.reports.view` — View Yield & Wastage Analytics

### Module 6: Universal Asset Management (`assets`) — 13 Permissions
45. `assets.registry.view` — View Plant Asset Register
46. `assets.registry.create` — Register New Machinery or Vehicle
47. `assets.registry.edit` — Edit Asset Master & Dynamic Fields
48. `assets.registry.delete` — Decommission / Retire Asset
49. `assets.config.view` — View Dynamic Category Attribute Schemas
50. `assets.config.manage` — Configure Dynamic Category Schemas
51. `assets.maintenance.view` — View Maintenance Records & History
52. `assets.maintenance.create` — Log Maintenance Ticket & Services
53. `assets.maintenance.edit` — Edit Maintenance Ticket
54. `assets.maintenance.pay` — Pay Maintenance Bills (Financial CTE Debit)
55. `assets.documents.view` — View Asset Documents & Bills
56. `assets.documents.upload` — Upload Compliance / Service Document
57. `assets.documents.delete` — Delete Asset Document

### Module 7: Treasury & Daily Ledger (`ledger`) — 10 Permissions
58. `ledger.daily.view` — View Daily Ledger & Cash Book
59. `ledger.vouchers.create` — Post Financial Voucher (Expense/Income)
60. `ledger.vouchers.edit` — Edit Financial Voucher
61. `ledger.vouchers.reverse` — Reverse Financial Voucher (Contra Transaction)
62. `ledger.accounts.view` — View Payment Accounts & Balances
63. `ledger.accounts.manage` — Manage Bank Accounts & Opening Balances
64. `ledger.transfers.create` — Transfer Liquidity Between Accounts
65. `ledger.reconciliation.perform` — Reconcile Daily Cash & Bank Books
66. `ledger.balance.recalculate` — Force Balance Synchronization (CTE)
67. `ledger.reports.export` — Export Ledger & Cash Books to PDF/Excel

### Module 8: Settings & Master Configuration (`settings`) — 14 Permissions
68. `settings.organisation.view` — View Organization Profile
69. `settings.organisation.manage` — Manage Organization Settings
70. `settings.companies.view` — View Mill Branches
71. `settings.companies.create` — Provision New Mill Company
72. `settings.companies.manage` — Manage Mill Company Profile
73. `settings.users.view` — View User Accounts Directory
74. `settings.users.create` — Add New System User
75. `settings.users.edit` — Edit User Credentials & Reset Password
76. `settings.users.assign_role` — Assign or Change User Roles
77. `settings.users.delete` — Deactivate / Delete User
78. `settings.roles.view` — View Roles & Permission Matrix
79. `settings.roles.manage` — Manage Roles & Permission Toggles
80. `settings.lookups.view` — View Dropdown Lookups & Units
81. `settings.lookups.manage` — Manage Lookups & Conversion Ratios

### Module 9: Analytics & System Administration (`system`) — 7 Permissions
82. `system.dashboard.view` — View Executive Dashboard & KPIs
83. `system.reports.view` — View Analytical Business Reports
84. `system.reports.export` — Export Management Reports to PDF/Excel
85. `system.audit.view` — View System Audit Logs
86. `system.audit.export` — Export Security Audit Trail
87. `system.database.backup` — Create Database Snapshot Backup
88. `system.database.restore` — Restore Database Snapshot

---

## 12. Phase 2 & 2.1: Standard Role Definitions & Default Permission Presets

### 12.1 Proposed Role Presets (Reviewable Defaults)
The following 8 roles serve as proposed standard blueprints. They will not be auto-forced onto existing users:

1. **`SuperAdmin`** (**88** / 88 Permissions): Global cloud platform administrator.
2. **`CEO` / `OrgAdmin`** (**42** / 88 Permissions): Multi-company executive oversight, company provisioning, report auditing, financial approvals.
3. **`Admin`** (**73** / 88 Permissions): Single mill general manager with full branch operational control.
4. **`Accountant`** (**32** / 88 Permissions): Financial core (Ledger, Accounts, Payroll Disbursement, Vendor Payments, Customer Receipts, Vouchers).
5. **`Manager`** (**38** / 88 Permissions): Operations director (Procurement, Sales, Inventory, Production, Maintenance).
6. **`Supervisor`** (**14** / 88 Permissions): Shop-floor shift foreman (Attendance marking, Job Work logging, Production batches, Maintenance tickets).
7. **`Auditor` / `ReadOnly`** (**24** / 88 Permissions): View-only inspection and export across all operational and financial books (Zero write/delete).
8. **`Worker`** (**2** / 88 Permissions): Self-service portal (view personal attendance, view personal salary slips).

---

## 13. Phase 2 & 2.1: MariaDB Cloud Zero-Downtime Migration Safety

### 13.1 Production Database Environment
- **Engine**: Hostinger Cloud MySQL / MariaDB via InnoDB engine.
- **Foreign Key Integrity**: Strict ACID validation across `roles`, `permissions`, `role_permissions`, `user_roles`, and `users`.
- **Duplicate Role Audit**: Live audit confirmed that Role ID `100011` (`ceo_5402`) has **0 user assignments** and **0 role_permission rows**. Active CEO user (`vijay`) is bound to Role ID `100010`.
- **Declarative Remapping**: 100% of legacy permission variations are mapped to the 88 atomic keys before legacy purging.
- **Rollback Safeguard**: Full pre-migration `mysqldump` snapshot taken prior to any changes. Zero changes executed without explicit approval.

---

## 14. Phase 2: Backend Security Enforcement & Permission Caching

### 14.1 RBAC Service Refactoring (`backend/rbac.py`)
- Remove fallback string parsing (lines 275-320).
- Implement thread-safe in-memory caching:
  ```python
  _USER_PERMISSIONS_CACHE: Dict[int, Set[str]] = {}
  ```
- Cache hit evaluation: $O(1)$ set membership test.
- Cache invalidation: Cleared automatically whenever `POST /roles/{id}/permissions` is executed.

### 14.2 Router Security Hardening
- Add `Depends(get_current_user)` to all endpoints in `config_router.py` and `document_router.py`.
- Apply `@require_permission` annotations across all 153 currently unprotected endpoints.
- Enforce tenant isolation by injecting `payload.company_id = current_user.company_id` on the server side.

---

## 15. Phase 2: Frontend UI/UX Modernization Specification

### 15.1 Architectural Overhaul of `role_permission_screen.dart`
- Replace 3,279-line monolith with modular widgets:
  1. `ModuleAccordion`: Expandable card per core module with granted badge and "Grant All / Revoke All" toggle.
  2. `PermissionActionGrid`: Structured 4-column cards (View, Create, Edit, Delete) + Special Domain Actions.
  3. `LiveSearchBar`: Persistent real-time keyword filter across permissions, titles, and screens.
  4. `RolePresetDropdown`: One-click template applicator ("Apply Accountant Preset", "Apply Manager Preset", etc.).
  5. `UnsavedChangesGuard`: Modal dialog preventing accidental data loss when switching roles.

---

## 16. Phase 2: Step-by-Step Execution Plan & Verification Criteria

| Phase | Task | Artifact / Code Modified | Verification Criteria |
|---|---|---|---|
| **Phase 1** | Automated Database Backup | `backend/backups/*.sql` | Verified readable mysqldump snapshot |
| **Phase 1** | Role Table Cleanup | Delete duplicate `CEO` (100011) | `SELECT count(*) FROM roles WHERE name = 'CEO' == 1` |
| **Phase 1** | Registry Update | `backend/permission_registry.py` | Exactly 88 `MASTER_PERMISSIONS` |
| **Phase 1** | Database Migration Execution | `migrate_role_permissions_v2.py` | Exactly 88 rows in `permissions` |
| **Phase 2** | Backend RBAC Refactoring | `backend/rbac.py` | Caching active; fallback code removed |
| **Phase 2** | Secure Config & Documents | `config_router.py`, `document_router.py` | Unauthenticated calls return 401 |
| **Phase 2** | Router RBAC Hardening | All 19 routers | All 198 endpoints gated |
| **Phase 3** | Frontend UI Overhaul | `role_permission_screen.dart` | Vertical accordion, search, batch presets active |
| **Phase 4** | Full Integration Verification | Pytest suite + `flutter analyze` | 0 backend errors, 0 Flutter analyzer errors |

---

*This document serves as the single source of truth for the SS Coir Account Manager Role & Permission System.*
