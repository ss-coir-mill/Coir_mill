# 01 - Complete Application Module Inventory
**Project:** SS Coir Account Manager  
**Phase:** 1 - Application Discovery & Role Permission Audit  
**Status:** Audit & Discovery Complete (Read-Only)  
**Date:** 2026-11-16  

---

## 1. Executive Overview

This document presents the exhaustive structural and navigation inventory of the **SS Coir Account Manager** multi-tenant ERP platform across both the Flutter frontend and the FastAPI backend.

The system is organized around **8 Core Business & Operational Modules**, plus **System & Administration**, spanning **42 distinct screens/tabs**, **19 backend routers**, **198 API endpoints**, and **38 verified database entities**.

```
SS Coir Account Manager
├── 1. Authentication & Tenant Access (Landing / Tenant Gateway)
├── 2. Core Dashboard & Synchronisation Monitor
├── 3. HR & Payroll (Employees, Attendance, Job Work, Wages)
├── 4. Inventory & Stock (Raw Materials, Finished Goods, Stock Balances)
├── 5. Billing & Operations (Purchases, Production, Sales, GST Invoicing)
├── 6. Universal Asset Management (Assets, Category Configs, Maintenance, Payments, Documents)
├── 7. Daily Ledger & Financial Treasury (Vouchers, Payment Accounts, Reports, CTE)
├── 8. Master Data & Entity Lookups (Vendors, Clients, Accounts, Ratios, Units)
└── 9. System Administration & RBAC (Organizations, Companies, Users, Roles, Permissions, Audits)
```

---

## 2. Complete Module & Submodule Hierarchy Tree

### Module 1: Authentication & Tenant Selection
- **Purpose**: Authenticates credentials, establishes JWT tokens, resolves tenant scope (System, Organization, Company), and gates entrance to active tenants.
- **Root Screen**: `LoginScreen` (`frontend/lib/screens/login_screen.dart`)
- **Tenant Landing Screen**: `CompanySelectScreen` (`frontend/lib/screens/company_select_screen.dart`)
- **SuperAdmin Landing Screen**: `SuperAdminLandingScreen` (`frontend/lib/screens/admin/super_admin_landing_screen.dart`)
- **Submodules & Screens**:
  - `LoginScreen` (`/login`): Authentication with username, password, offline cache fallback.
  - `CompanySelectScreen` (`/select-company`): Multi-tenant selector; filters organizations and companies; provides "Add Company" dialog for authorized org users; server settings modal.
  - `SuperAdminLandingScreen` (`/super-admin`): Command center for platform-wide metrics, system diagnostics, and tenant switching.

---

### Module 2: Dashboard & Offline Synchronization
- **Purpose**: Central operational hub displaying active company details, permitted module navigation cards, and live cloud database synchronization status.
- **Root Screen**: `DashboardScreen` (`frontend/lib/screens/dashboard_screen.dart`)
- **Submodules & Features**:
  - **Sync Database Banner**: Monitors `SyncStatus` (syncing, online, offline, error) with direct Hostinger MySQL connection status, last sync timestamp, and "Sync Now" trigger.
  - **Permitted Module Grid**: Dynamically renders navigation cards based on RBAC evaluations (`hasPermission` / `hasModuleAccess`):
    - HR & Employees
    - Inventory Status
    - Billing & Operations
    - Asset Management
    - Daily Ledger
    - Settings & Config

---

### Module 3: HR, Attendance, Job Work & Payroll
- **Purpose**: Manages workforce directory, daily attendance tracking, piece-rate job work operations, salary/wage calculations, employee advance loans, and final payroll settlements.
- **Root Screen**: `HrEmployeesScreen` (`frontend/lib/screens/hr_screen.dart`)
- **Submodules & Screens**:
  - **3.1 Employees Directory (`EmployeesTab`)**:
    - Employee list, search, active/inactive filters.
    - Create Employee dialog: Name, designation, wage type (`Hourly`, `Daily`, `Monthly`), base rate, contact number.
    - Edit Employee dialog.
    - Employee Details & History modal.
    - Employee Advance Payment dialog (`EmployeeAdvanceDialog`): Issues cash/bank loans with direct deduction scheduling.
  - **3.2 Attendance Tracking (`AttendanceViewerTab`)**:
    - Monthly/daily calendar view of attendance records.
    - Batch/individual attendance marking: Present, Absent, Half Day.
    - Overtime (OT) hours tracking and recording.
    - Monthly attendance summary metrics.
  - **3.3 Job Work Tracking (`JobWorkTab`)**:
    - Operational piece-rate production log.
    - Add Job Work entry: Select employee, select configured `JobType`, enter completed units, unit rate, total amount.
    - Job work verification and batch logs (operational; financial disbursement deferred to Payroll).
  - **3.4 Wages & Payroll Settlement (`WagesTab`)**:
    - Payroll generation wizard: Employee selection, date range.
    - Automated wage calculator: Base earnings + OT earnings + Job work piece-rate earnings - Advance loan deductions.
    - Payroll disbursement / payment voucher modal: Select `PaymentAccount`, mode, transaction date.
    - Financial integration: Dispatches voucher to Central Transaction Engine (`CTE`) and Daily Ledger.

---

### Module 4: Inventory & Stock Management
- **Purpose**: Live stock visibility, raw material inflows, production conversions, and finished goods outflows.
- **Root Screen**: `InventoryScreen` (`frontend/lib/screens/inventory_screen.dart`)
- **Submodules & Screens**:
  - **Stock Status (`StockTab`)**:
    - Real-time stock cards for Raw Materials (e.g. Raw Husk, Coir Fibre) and Finished Goods (e.g. Curled Coir Rope, Pith Blocks).
    - Dual unit tracking: Primary units (KG, Numbers) and Secondary units (Loads, Bundles).
    - Stock history log and balance reconciliation view.

---

### Module 5: Billing & Operations
- **Purpose**: Complete commercial cycle covering raw material procurement, factory production/BOM processing, sales billing, and GST tax invoicing.
- **Root Screen**: `BillingScreen` (`frontend/lib/screens/billing_screen.dart`)
- **Submodules & Screens**:
  - **5.1 Raw Material Purchases (`PurchaseTab` / `PurchaseScreen`)**:
    - Procurement purchase entries: Vendor selection, material selection, primary/secondary quantities, price per unit, total cost, discounts.
    - Payment settlement: Unpaid, Partially Paid, Fully Paid.
    - Payment voucher capture: Paid amount, payment account, payment mode, reference.
    - Stock impact: Automatically increments raw material stock in `inventory_ledger`.
    - Financial impact: Triggers debit expense in `CTE` and updates Payment Account.
  - **5.2 Factory Production (`ProductionTab`)**:
    - Finished goods manufacturing entry.
    - Select finished good, enter quantity produced.
    - BOM auto-calculation: Uses `RatioConfig` to calculate and deduct required raw materials from inventory and credit finished goods inventory.
  - **5.3 Sales Billing (`SalesTab` / `SalesScreen`)**:
    - Sales invoice creation: Client selection, product line items, quantities, selling rates, discounts, GST options.
    - Payment settlement: Record customer receipts, payment account selection, payment mode.
    - Stock impact: Deducts finished goods from inventory.
    - Financial impact: Triggers credit income in `CTE` and updates Payment Account.
    - Receipt success dialog (`InvoiceSuccessDialog`).
  - **5.4 GST Invoicing (`GstInvoiceScreen` - `frontend/lib/screens/gst_invoice_screen.dart`)**:
    - Formal tax invoice builder compliant with GST standards.
    - GST Customer management (`GstCustomerScreen`).
    - HSN/SAC code handling, CGST/SGST/IGST breakdown, PDF generation.

---

### Module 6: Universal Asset Management
- **Purpose**: End-to-end asset lifecycle governance, category-specific dynamic form configurations, maintenance logging, payment tracking, document attachments, and lifecycle expense reporting.
- **Root Screen**: `UniversalAssetHomeScreen` (`frontend/lib/screens/assets/universal_asset_home_screen.dart`)
- **Submodules & Screens**:
  - **6.1 Asset Register (`_buildAssetListTab`)**:
    - Universal asset catalog with category filtering (Machinery, Vehicles, Infrastructure, Electronics, Custom).
    - Add Asset Screen (`AssetFormScreen` - `frontend/lib/screens/assets/asset_form_screen.dart`): Dynamically renders custom sections and typed fields from `AssetTypeVersion`.
    - Asset Detail Screen (`AssetDetailScreen` - `frontend/lib/screens/assets/asset_detail_screen.dart`): Tabbed inspector showing Overview, Registered Details, Custom Dynamic Fields, Maintenance Events, Attached Documents.
  - **6.2 Asset Maintenance (`_buildAssetMaintenanceTab`)**:
    - Comprehensive maintenance logs: Scheduled, In-Progress, Completed, Overdue.
    - Maintenance Form Dialog (`MaintenanceFormDialog` - `frontend/lib/widgets/maintenance_form_dialog.dart`):
      - Combined Section 1: Maintenance Details & Registered/Dynamic Fields.
      - Section 2: Service Items (Services, labor, overhaul).
      - Section 3: Particulars & Incidentals (Spare parts consumed, lubricants, lathe).
      - Combined Section 4: Expense, Calculation & Payment (Item totals, expense sum, paid amount, outstanding balance, status, account, payment history).
    - Maintenance Payment Dialog (`MaintenancePaymentDialog` - `frontend/lib/widgets/maintenance_payment_dialog.dart`): Advances, installments, and final settlements.
    - Financial impact: Debits Payment Account and posts maintenance expense to Daily Ledger via `CTE`.
  - **6.3 Asset Lifecycle Reports (`_buildOverviewTab` / `asset_report_router.py`)**:
    - Overview KPIs: Total Asset Value, Active vs Under Maintenance counts, Year-to-Date Maintenance Expenses, Pending Maintenance Payables.
    - Detailed cost breakdown by asset and category.
  - **6.4 Category & Dynamic Field Configuration (`AssetConfigurationScreen` - `frontend/lib/screens/config/asset_configuration_screen.dart`)**:
    - Category Manager: Create, edit, activate/deactivate asset categories.
    - Category Creation Screen (`AssetCategoryCreateScreen` - `frontend/lib/screens/config/asset_category_create_screen.dart`).
    - Field Builder: Add, edit, reorder dynamic fields; assign data types (text, number, date, dropdown, boolean); set required/visibility rules; manage Admin Protected core fields.
    - Lookup Field Configuration: Contextual dropdown option values (`ContextualLookupDropdown`).
  - **6.5 Auxiliary & Legacy Screens**:
    - `AssetMachineDetailScreen` (`frontend/lib/screens/asset_machine_detail_screen.dart`)
    - `AssetVehicleDetailScreen` (`frontend/lib/screens/asset_vehicle_detail_screen.dart`)
    - `VehicleManagementScreen` (`frontend/lib/screens/vehicle_management_screen.dart`)
    - `FactoryManagementScreen` (`frontend/lib/screens/factory_management_screen.dart`)
    - `SparePartsManagementScreen` (`frontend/lib/screens/spare_parts_management_screen.dart`)

---

### Module 7: Daily Ledger & Financial Treasury
- **Purpose**: Authoritative financial journal, cash/bank treasury accounting, transaction reconciliation, and financial performance reporting.
- **Root Screen**: `DailyLedgerScreen` (`frontend/lib/screens/daily_ledger_screen.dart`)
- **Submodules & Screens**:
  - **7.1 Central Transactions Journal (`Ledger Transactions Tab`)**:
    - Account Balance Card: Dynamic Payment Account selector (All Accounts, Petty Cash, Bank Accounts).
    - Financial KPI metrics: Selected Account Opening Balance, Total Inflow (Credits), Total Outflow (Debits), Closing Balance.
    - Transaction Filter Toolbar: Date filters (Today, Yesterday, Last 7 Days, Month, Custom Range), Transaction Type (All, Inflow, Outflow), Keyword search.
    - Financial Journal Table: Transaction date, source module badge (`HR/Payroll`, `Purchases`, `Sales`, `Maintenance`, `General`), description, voucher reference, payment account, mode, credit amount, debit amount, running balance.
  - **7.2 Direct General Transactions (`GeneralTransactionScreen` - `frontend/lib/screens/general_transaction_screen.dart`)**:
    - Manual financial entry for transactions not originating from operational modules (e.g. utility bills, rent, capital injection, owner drawings, bank charges).
    - Supports Income (Credit), Expense (Debit), and Account-to-Account Transfers.
  - **7.3 Financial Reports (`_buildFinancialReportsTab`)**:
    - Monthly income vs expense breakdowns, net cash flow, categorical expense distribution, CSV/PDF export.

---

### Module 8: Settings, Configurations & Master Lookups
- **Purpose**: Master entity definitions, production ratios/BOM, measurement units, payment accounts, and platform environment parameters.
- **Root Screen**: `ConfigScreen` (`frontend/lib/screens/config_screen.dart`)
- **Submodules & Screens**:
  - **8.1 Financial Masters**:
    - Payment Accounts Master (`PaymentAccountScreen` - `frontend/lib/screens/payment_account_screen.dart`): Add bank/cash accounts, opening balances, account numbers, IFSC codes.
    - Payment Modes Master (`AppConfigList(category: 'payment_mode')`): Cash, NEFT/RTGS, UPI, Cheque.
  - **8.2 Commercial Masters**:
    - Product Master (`ProductScreen` - `frontend/lib/screens/product_screen.dart`): Finished goods product catalog, standard prices.
    - Raw Materials Master (`RawMaterialsScreen`): Types of raw materials purchased.
    - Vendor / Supplier Master (`VendorScreen`): Vendor names, contacts, GSTIN, addresses.
    - Client / Customer Master (`ClientScreen`): Customer names, contacts, GSTIN, credit limits.
    - GST Customers Master (`GstCustomerScreen`): Registered GST entities.
  - **8.3 Operational & Factory Masters**:
    - Product Types Configuration (`ProductTypeConfig`): Raw Material, Intermediate, Finished Good.
    - Production Ratios / BOM (`RatioConfigScreen`): Ratios defining raw material input per unit of finished good output.
    - Units of Measurement (`UnitConfigScreen`): Primary (KG, Nos) and Secondary (Loads, Bundles) unit conversion definitions.
    - Job Types Configuration (`JobTypeConfig`): Piece-rate tasks (e.g. De-husking, Spinning, Packing).
  - **8.4 System Environment**:
    - Cloud Server Settings: Switch backend endpoints between local dev and cloud (`https://coir-mill.onrender.com`).
    - Sync Diagnostics & Health checks.

---

### Module 9: System Administration, Multi-Tenant & RBAC
- **Purpose**: Multi-tenant organization and company management, user provisioning, role creation, granular permission matrix assignment, audit log monitoring, and notification provider administration.
- **Submodules & Screens**:
  - **9.1 Organizations Management (`OrganizationManagementScreen` - `frontend/lib/screens/admin/organization_management_screen.dart`)**:
    - Platform organization catalog, create organization dialog, logo upload, code generation.
  - **9.2 Companies Management (`CompanyManagementScreen` - `frontend/lib/screens/admin/company_management_screen.dart`)**:
    - Company catalog, tenant database provisioning, provisioning retry, company detail drawer, Add Company dialog.
  - **9.3 User Accounts Management (`UserManagementScreen` - `frontend/lib/screens/admin/user_management_screen.dart`)**:
    - System user directory, create user dialog, edit user dialog, password reset, active/inactive toggle, organization/company assignment.
  - **9.4 Roles Management (`RoleManagementScreen` - `frontend/lib/screens/admin/role_management_screen.dart`)**:
    - Role catalog, create role dialog with Scope dropdown (`System`, `Organisation`, `Company`), edit role, role activation.
  - **9.5 Permissions Catalog (`PermissionManagementScreen` - `frontend/lib/screens/admin/permission_management_screen.dart`)**:
    - Master permission definitions, module and action inspection, permission search.
  - **9.6 Role Permissions Matrix (`RolePermissionScreen` - `frontend/lib/screens/admin/role_permission_screen.dart`)**:
    - Primary administrative matrix: Assign permissions to roles; dual tabs (`Role Catalog & Permissions` and `User Effective Permissions`); save sticky bar.
  - **9.7 User Role Assignments (`UserRoleAssignmentScreen` - `frontend/lib/screens/admin/user_role_assignment_screen.dart`)**:
    - Assign users to specific roles with start/end validity dates and company scopes.
  - **9.8 Security Audit Trail (`AuditLogScreen` - `frontend/lib/screens/admin/audit_log_screen.dart`)**:
    - Centralized log of administrative actions, user logins, entity modifications, and permission updates.
  - **9.9 Notification Provider Dashboard (`NotificationProviderDashboardScreen` - `frontend/lib/screens/admin/notification_provider_dashboard_screen.dart`)**:
    - Configuration and health monitoring of SMS/Email/WhatsApp notification gateways.

---

## 3. Inventory Totals Discovered

| Metric | Verified Count |
|---|---|
| **Top-Level Business Modules** | **8 Modules** (HR, Inventory, Billing/Commercial, Assets, Ledger/Finance, System Administration, Masters/Lookups, Multi-Tenant Gateway) |
| **Functional Submodules** | **29 Submodules** |
| **Discovered Screens and Tabs** | **42 Screens / Views** |
| **Discovered Modals / Dialogs** | **26 Forms & Dialogs** |
| **FastAPI Backend Routers** | **19 Router Modules** |
| **FastAPI Backend Endpoints** | **198 API Endpoints** |
| **Verified Database Tables** | **38 Active Tables** |
| **Database Permissions** | **380 Permission Records** |
| **System Roles Configured** | **9 Roles** |
