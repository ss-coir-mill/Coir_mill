# Complete Business Process Workflows

This document details the real end-to-end operational and financial workflows across the **SS Coir Account Manager** system. Every workflow traces user interactions, data modifications, cross-module dependencies, and backend Central Transaction Engine (CTE) interactions.

---

## 1. HR & Payroll Management Workflow

### 1.1 Purpose & Target Users
- **Purpose**: Manage the complete worker lifecycle, daily attendance, piece-rate (Job Work) tracking, salary advance loans, and monthly salary disbursement with automatic ledger posting.
- **Target Users**: HR Manager, Plant Supervisor, Accountant, Admin.

### 1.2 End-to-End Process Flow

```mermaid
flowchart TD
    A[Employee Master Creation] --> B[Daily Attendance Logging]
    A --> C[Piece-Rate Job Work Entry]
    A --> D[Advance Loan Issuance]
    D -->|Debits Payment Account| E[Daily Ledger Expense Entry]
    B --> F[Monthly Payroll Calculation]
    C --> F
    D -->|Advance Deduction| F
    F --> G[Payroll Summary Review]
    G --> H[Disbursement / Salary Payment]
    H -->|CTE Posting| I[Payment Account Balance Update]
    H -->|Journal Posting| J[Daily Ledger Expense Entry]
```

### 1.3 Step-by-Step Operations & Data Interactions

1. **Employee Master Creation**:
   - Screen: `EmployeeScreen` (`/hr/employees`)
   - Action: User enters name, role, pay type (`Monthly`, `Daily`, `PieceRate`), salary rate, bank details, and active status.
   - Database: Inserts into `employees`.
   - Financial Impact: None.

2. **Daily Attendance Logging**:
   - Screen: `AttendanceScreen` (`/hr/attendance`)
   - Action: Supervisor records attendance status (`Present`, `Absent`, `HalfDay`, `OvertimeHours`) for daily/monthly wage workers.
   - Database: Inserts/updates `attendance` table with date and employee reference.
   - Financial Impact: None directly; feeds payroll wage calculation.

3. **Piece-Rate Job Work Entry**:
   - Screen: `JobWorkScreen` (`/hr/job-work`)
   - Action: User records completed units (e.g., bundles of coir fiber processed, pith blocks pressed) per worker with date and unit rate.
   - Database: Inserts into `job_work` records.
   - Financial Impact: Operational tracking; accumulated into monthly gross earnings.

4. **Advance Loan Request & Issuance**:
   - Screen: `AdvanceScreen` (`/hr/advances`)
   - Action: User creates an advance record (`employee_id`, `amount`, `payment_account_id`, `disbursement_date`, `repayment_terms`).
   - Database: Inserts into `salary_advances`.
   - Financial Impact (**Immediate**):
     - Central Transaction Engine (CTE) creates a `GeneralTransaction` of type `EXPENSE` / `SALARY_ADVANCE`.
     - Debits the selected `PaymentAccount` (e.g., Petty Cash or Bank Account).
     - Daily Ledger creates an entry showing worker advance.

5. **Payroll Calculation**:
   - Screen: `PayrollScreen` (`/hr/payroll`)
   - Action: System calculates monthly salary:
     $$\text{Gross Pay} = (\text{Base Wage} \times \text{Days}) + \text{Overtime} + \text{JobWork Total} + \text{Allowances}$$
     $$\text{Net Pay} = \text{Gross Pay} - \text{Advance Deduction} - \text{Statutory Deductions}$$
   - Database: Creates draft records in `payroll_runs` and `payroll_items`.
   - Financial Impact: Accrual stage (no cash movement until paid).

6. **Salary Disbursement**:
   - Screen: `PayrollScreen` -> Pay Dialog
   - Action: User marks payroll as Paid, selecting payment account and mode (`Cash`, `NEFT`, `UPI`).
   - Database: Updates `payroll_items.status = 'PAID'`, records payment reference.
   - Financial Impact (**Immediate**):
     - Central Transaction Engine debits selected `PaymentAccount`.
     - Writes salary payment expense voucher to Daily Ledger.
     - Decrements outstanding advance balance for deducted amount.

---

## 2. Purchases & Raw Material Inward Workflow

### 2.1 Purpose & Target Users
- **Purpose**: Purchase coconut husks, raw coir fiber, binding ropes, and chemical inputs from local suppliers and farms.
- **Target Users**: Purchase Officer, Inventory Supervisor, Accountant.

### 2.2 End-to-End Process Flow

```mermaid
flowchart TD
    P1[Vendor Master Creation] --> P2[Raw Material Purchase Entry]
    P2 --> P3[Stock Level Increment]
    P2 --> P4{Payment Status}
    P4 -->|Paid / Partial| P5[Central Transaction Engine]
    P5 --> P6[Daily Ledger Debit / Expense]
    P5 --> P7[Payment Account Balance Decremented]
    P4 -->|Unpaid Credit| P8[Vendor Outstanding Payable]
```

### 2.3 Operations & Data Interactions

1. **Vendor Setup**:
   - Screen: `VendorScreen` (`/purchases/vendors`)
   - Action: Create vendor with contact details, GSTIN, opening credit balance.
   - Database: Inserts into `vendors`.

2. **Raw Material Purchase Entry**:
   - Screen: `PurchaseScreen` (`/purchases`)
   - Action: User records purchase with `vendor_id`, `material_type` (Husks, Coir, Chemicals), `quantity`, `unit`, `unit_price`, `total_amount`, `paid_amount`, and `payment_account_id`.
   - Database: Inserts into `raw_material_purchases` and updates `inventory_items` stock balance.

3. **Financial Impact & Ledger Posting**:
   - If `paid_amount > 0`:
     - Creates `GeneralTransaction` tagged to `raw_material_purchases.id`.
     - Daily Ledger records a purchase payment debit.
     - Debits the associated `PaymentAccount`.
   - If unpaid or partial:
     - Outstanding amount is tracked in `vendor.current_balance` as an accounts payable liability.

---

## 3. Production & Coir Processing Workflow

### 3.1 Purpose & Target Users
- **Purpose**: Track conversion of raw coconut husk into coir fiber, coir yarn, pith blocks, and curled rope, monitoring yields and process wastage.
- **Target Users**: Production Manager, Plant Supervisor.

### 3.2 End-to-End Process Flow

```mermaid
flowchart TD
    M1[Raw Husk Stock] --> M2[Daily Production Entry]
    M2 --> M3[Raw Material Consumption Deduction]
    M2 --> M4[Finished Goods Stock Increment]
    M2 --> M5[Wastage / Coir Dust Recorded]
    M2 -.-> M6[Optional Job Work Linking to Workers]
```

### 3.3 Operations & Data Interactions

1. **Daily Production Run**:
   - Screen: `ProductionScreen` (`/production`)
   - Action: User logs input raw materials (e.g., 5,000 husks) and outputs produced (e.g., 50 bales of brown fiber, 10 bags of pith, 5% scrap).
   - Database: Inserts into `production_logs` and `production_items`.
   - Inventory Update: Automatically decrements raw materials in `inventory_items` and increments finished product stocks.
   - Financial Impact: **Non-financial operational record** (no direct cash movement; impacts COGS and stock valuation).

---

## 4. Sales, Dispatch & Customer Invoicing Workflow

### 4.1 Purpose & Target Users
- **Purpose**: Manage finished coir product orders, customer invoices, dispatch documentation, and payment receipts.
- **Target Users**: Sales Manager, Dispatch Officer, Cashier, Admin.

### 4.2 End-to-End Process Flow

```mermaid
flowchart TD
    S1[Customer Master Setup] --> S2[Sales Order & Invoicing]
    S2 --> S3[Inventory Deduction Finished Goods]
    S2 --> S4{Payment Receipt}
    S4 -->|Full / Partial Cash/Bank| S5[Central Transaction Engine]
    S5 --> S6[Daily Ledger Income Credit]
    S5 --> S7[Payment Account Balance Incremented]
    S4 -->|Credit Sale| S8[Customer Outstanding Receivable]
```

### 4.3 Operations & Data Interactions

1. **Customer Master Creation**:
   - Screen: `CustomerScreen` (`/sales/customers`)
   - Action: Enter customer details, credit limits, GST numbers, contact persons.
   - Database: Inserts into `customers`.

2. **Sales Invoice Entry**:
   - Screen: `SalesScreen` (`/sales`)
   - Action: Record invoice with customer, products, unit rates, taxes, freight charges, `total_amount`, and `received_amount`.
   - Database: Inserts into `sales_invoices` and `sales_invoice_items`.
   - Inventory: Decrements finished goods in `inventory_items`.

3. **Payment Receipt Posting**:
   - When payment is received (at invoice creation or later via Payment Receipt):
     - CTE records a `GeneralTransaction` of type `INCOME`.
     - Daily Ledger logs an Income Credit entry with invoice reference.
     - Increments the selected `PaymentAccount.current_balance`.
     - Unpaid balance updates `customer.outstanding_balance`.

---

## 5. Universal Asset Management & Maintenance Workflow

### 5.1 Purpose & Target Users
- **Purpose**: Register plant machinery (defibering machines, hydraulic presses, baling units, tractors, trucks), configure category-specific custom attributes, record routine maintenance/breakdown repairs, and disburse maintenance expenses.
- **Target Users**: Maintenance Engineer, Plant Supervisor, Accountant.

### 5.2 End-to-End Process Flow

```mermaid
flowchart TD
    U1[Universal Category Config] -->|Dynamic Fields Definition| U2[Asset Registration]
    U2 -->|Registered Fields + Dynamic Fields| U3[Asset Master Saved]
    U3 --> U4[Asset Maintenance Log]
    U4 --> U5[Add Service Items + Incidentals]
    U5 --> U6[Expense Calculation]
    U6 --> U7{Payment Recorded?}
    U7 -->|Yes| U8[Central Transaction Engine Posting]
    U8 --> U9[Daily Ledger Expense Entry]
    U8 --> U10[Payment Account Balance Decremented]
    U7 -->|No / Outstanding| U11[Maintenance Record Unpaid/Partial Status]
    U4 --> U12[Document Attachment Upload]
```

### 5.3 Operations & Data Interactions

1. **Dynamic Category Configuration**:
   - Screen: `AssetConfigScreen` (`/universal-assets/config`)
   - Action: Admin defines dynamic fields for machine categories (e.g., Motor HP, Belt Size, Oil Grade, Next Inspection Date, Admin Protected flags).
   - Database: Inserts into `asset_category_configs`.

2. **Asset Registration**:
   - Screen: `AssetScreen` (`/universal-assets/register`)
   - Action: User enters base asset details (Name, Code, Purchase Date, Cost) + dynamic category-specific fields.
   - Database: Inserts into `universal_assets` with `custom_attributes` JSON.

3. **Asset Maintenance Logging**:
   - Screen: `AssetMaintenanceScreen` (`/universal-assets/maintenance`)
   - Action: User logs service date, odometer/run hours, technician/vendor, line items (spare parts, grease, labor), and incidental costs.
   - Expense Calculation:
     $$\text{Total Maintenance Expense} = \sum \text{Service Items} + \sum \text{Incidentals}$$
     $$\text{Outstanding Amount} = \text{Total Expense} - \text{Paid Amount}$$
   - Status Determination:
     - `Unpaid`: $\text{Paid Amount} = 0$
     - `Partially Paid`: $0 < \text{Paid Amount} < \text{Total Expense}$
     - `Fully Paid`: $\text{Paid Amount} \ge \text{Total Expense}$

4. **Financial Posting & CTE Integration**:
   - When maintenance payment is recorded:
     - CTE creates `GeneralTransaction` linked to maintenance log ID.
     - Debits the chosen `PaymentAccount`.
     - Daily Ledger writes an Expense Debit entry under Asset Maintenance.
   - Associated service bills or inspection certificates are uploaded via `DocumentScreen`.

---

## 6. Treasury, Banking & Daily Ledger Workflow

### 6.1 Purpose & Target Users
- **Purpose**: Serve as the central financial core for all liquidity management, petty cash vouchers, bank transfers, income/expense auditing, and daily closing reconciliation.
- **Target Users**: Head Cashier, Chief Accountant, Financial Controller, SuperAdmin.

### 6.2 End-to-End Process Flow

```mermaid
flowchart TD
    T1[Payment Account Master] -->|Cash, Bank, Wallet| T2[Daily Ledger Dashboard]
    T3[Upstream Modules: HR, Sales, Purchases, Assets] -->|Automatic CTE Events| T2
    T4[Manual General Transaction Voucher] -->|Income / Expense / Transfer| T2
    T2 --> T5[Recalculate Account Balance Query]
    T5 --> T6[Account Balance = Opening + Credits - Debits]
    T2 --> T7[Daily Closing Audit & Verification]
```

### 6.3 Operations & Data Interactions

1. **Payment Account Master Setup**:
   - Screen: `PaymentAccountScreen` (`/ledger/accounts`)
   - Action: Admin sets up accounts (e.g., SBI Current A/c, HDFC Mill A/c, Cash in Vault, Factory Petty Cash) with initial `opening_balance`.
   - Database: Inserts into `payment_accounts`.

2. **Direct Financial Vouchers (General Transactions)**:
   - Screen: `DailyLedgerScreen` (`/ledger/daily`) -> Add Voucher Dialog
   - Action: Accountant records manual transactions:
     - **Expense**: Office supplies, electricity bill, diesel fuel, tea/refreshments.
     - **Income**: Scrap sale, interest earned, miscellaneous recovery.
     - **Account Transfer**: Cash withdrawal from bank, cash deposit into bank.
   - Database: Inserts into `general_transactions` with `account_id`, `amount`, `transaction_type`, `payment_mode`, `narration`.

3. **Central Transaction Engine Balance Recalculation**:
   - Implementation: `backend/routers/sync_router.py:_recalculate_account_balance_sync`
   - Calculation Rule:
     $$\text{Current Balance} = \text{Opening Balance} + \sum \text{Posted Credits (Income)} - \sum \text{Posted Debits (Expenses)}$$
   - Transfers debit the source account and credit the destination account atomically.

4. **Daily Closing & Reporting**:
   - Daily Ledger screen displays date-filtered transactions, running balances, opening balances for the day, total inflows, total outflows, and ending balance.

---

## 7. Master Data & System Configuration Workflow

### 7.1 Purpose & Target Users
- **Purpose**: Manage platform-wide constants, measurement units, conversion ratios, lookup categories, organizations, companies, roles, and user access.
- **Target Users**: SuperAdmin, Organization Administrator.

### 7.2 Operations & Data Interactions

1. **Organizations & Companies**:
   - Screens: `OrganizationScreen`, `CompanyScreen` (`/settings/organization`, `/settings/company`)
   - SuperAdmin creates Organizations (tenants) and Companies (operating entities/mills).
   - Database: Inserts into `organizations` and `companies`.

2. **Units & Conversion Ratios**:
   - Screen: `ConfigScreen` (`/settings/config`)
   - Action: Manage measurement units (`KG`, `Tonne`, `Bundle`, `Bale`, `Meter`) and conversion rules (e.g., 1 Tonne = 1000 KG).
   - Database: Inserts into `measurement_units`, `unit_conversion_ratios`.

3. **Universal Lookup Tables**:
   - Screen: Lookup management views
   - Action: Manage lookup values for payment modes, departments, designations, asset categories, expense types.
   - Database: Inserts into `lookups` and `lookup_values`.

4. **Security & Role Permissions**:
   - Screen: `RolePermissionScreen` (`/settings/roles`)
   - Action: Define custom roles and toggle matrix permissions across all functional modules.
   - Database: Modifies `roles`, `permissions`, and `role_permissions`.

---

## 8. Summary of Financial Impact by Module

| Module | Primary Screen | Action | Financial Record Created? | CTE / Ledger Effect | Affected Account Balance |
|---|---|---|:---:|---|---|
| **HR & Payroll** | `EmployeeScreen` | Create / Edit Employee | ❌ No | None | None |
| **HR & Payroll** | `AttendanceScreen` | Mark Daily Attendance | ❌ No | None | None |
| **HR & Payroll** | `JobWorkScreen` | Log Piece-rate Production | ❌ No | None | None |
| **HR & Payroll** | `AdvanceScreen` | Disburse Salary Advance |  **Yes** | `EXPENSE` (Salary Advance) | Selected Payment Account decrements |
| **HR & Payroll** | `PayrollScreen` | Disburse Monthly Payroll |  **Yes** | `EXPENSE` (Salary Payment) | Selected Payment Account decrements |
| **Purchases** | `PurchaseScreen` | Record Raw Material Purchase |  **Yes** (if paid > 0) | `EXPENSE` (Material Purchase) | Selected Payment Account decrements |
| **Purchases** | `VendorScreen` | Create Vendor / Opening Bal | ❌ No | None directly | Accounts Payable tracking |
| **Sales** | `SalesScreen` | Record Sales Invoice |  **Yes** (if received > 0) | `INCOME` (Sales Receipt) | Selected Payment Account increments |
| **Sales** | `CustomerScreen` | Create Customer Master | ❌ No | None directly | Accounts Receivable tracking |
| **Production** | `ProductionScreen` | Log Daily Output & Scrap | ❌ No | Inventory Stock movement only | None |
| **Assets** | `AssetScreen` | Register Plant Asset | ❌ No | Fixed Asset Register | None (unless purchase voucher linked) |
| **Assets** | `AssetMaintenanceScreen` | Log Maintenance & Pay |  **Yes** (if paid > 0) | `EXPENSE` (Asset Maintenance) | Selected Payment Account decrements |
| **Ledger** | `DailyLedgerScreen` | Add Expense Voucher |  **Yes** | `EXPENSE` | Selected Payment Account decrements |
| **Ledger** | `DailyLedgerScreen` | Add Income Voucher |  **Yes** | `INCOME` | Selected Payment Account increments |
| **Ledger** | `DailyLedgerScreen` | Account Transfer |  **Yes** | `TRANSFER` | Source decrements, Dest increments |
