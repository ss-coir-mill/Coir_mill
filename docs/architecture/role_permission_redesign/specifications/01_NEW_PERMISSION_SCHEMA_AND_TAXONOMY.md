# Phase 2: New Permission Schema & Taxonomy Specification

This specification defines the newly redesigned, streamlined, and business-focused permission catalog for the **SS Coir Account Manager**. It consolidates the bloated, fragmented 380-permission system down to **78 clean, human-readable, and strictly audited permissions**.

---

## 1. Design Principles

1. **Business Capability Focus**: Every permission represents a real operational business action, not an internal database dropdown table or schema column.
2. **Standardized 5-Verb Action Architecture**:
   - `view`: Inspect screens, search directories, read records, open dashboards.
   - `create`: Add, register, insert new records or start new batches.
   - `edit`: Modify, update, correct existing records.
   - `delete`: Archive, deactivate, or delete records.
   - `manage`: Supervise full lifecycle, configure schemas, or administer submodules.
3. **Specialized Financial & Operational Verbs**:
   - `disburse`: Release money, pay salaries, settle supplier invoices, record asset maintenance payments.
   - `calculate`: Run payroll wage compilation algorithms.
   - `reconcile`: Verify and close daily bank/cash books in the Daily Ledger.
   - `export`: Generate PDF/Excel audit reports and tax summaries.
4. **Lookup Decoupling**:
   - The 92 individual `lookup.*` permissions are removed.
   - Standard users can read dropdown lookup values automatically to perform their jobs.
   - Managing lookup tables is governed by two clean permissions under Settings: `settings.lookups.view` and `settings.lookups.manage`.
5. **Universal Assets Consolidation**:
   - The dual namespaces `assets.*` and `universal_assets.*` are merged into a single clean `assets.*` module.

---

## 2. Complete Redesigned Permission Catalog (78 Permissions)

### Module 1: HR & Payroll (`hr`) — 11 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `hr.employees.view` | View Employee Directory | Employees | `view` | View worker directory, contact info, and employment status. |
| `hr.employees.create` | Add Employee | Employees | `create` | Register new workers, assign wage types, and set pay rates. |
| `hr.employees.edit` | Edit Employee | Employees | `edit` | Update worker personal details, pay rate, or bank information. |
| `hr.employees.delete` | Delete Employee | Employees | `delete` | Deactivate or remove employee profiles. |
| `hr.attendance.view` | View Attendance | Attendance | `view` | Inspect daily muster roll, present/absent counts, and overtime. |
| `hr.attendance.mark` | Mark Daily Attendance | Attendance | `edit` | Record daily worker presence, half-days, and overtime hours. |
| `hr.job_work.manage` | Manage Job Work (Piece-Rate) | Job Work | `manage` | Log completed units and piece-rate earnings per worker. |
| `hr.advances.manage` | Manage Salary Advances | Advances | `manage` | Record worker advance loan requests and repayment terms. |
| `hr.payroll.view` | View Payroll Runs | Payroll | `view` | View monthly payroll summaries, draft sheets, and salary slips. |
| `hr.payroll.calculate` | Calculate Monthly Payroll | Payroll | `calculate` | Compile attendance, job work, and advance deductions into payroll runs. |
| `hr.payroll.disburse` | Disburse Salary (Financial) | Payroll | `disburse` | Approve salary payments, trigger CTE bank debits, and issue vouchers. |

---

### Module 2: Purchases & Suppliers (`purchases`) — 7 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `purchases.vendors.view` | View Vendors | Vendors | `view` | View supplier directory, contact details, and account balances. |
| `purchases.vendors.manage` | Manage Vendors | Vendors | `manage` | Add, edit, or deactivate supplier records and credit terms. |
| `purchases.orders.view` | View Purchases | Purchases | `view` | View raw husk and material procurement records. |
| `purchases.orders.create` | Record Raw Material Purchase | Purchases | `create` | Log incoming husk truckloads and update raw material inventory. |
| `purchases.orders.edit` | Edit Purchase Record | Purchases | `edit` | Modify purchase quantities, vehicle numbers, or unit rates. |
| `purchases.orders.delete` | Cancel / Delete Purchase | Purchases | `delete` | Cancel purchase entries and reverse inventory stock. |
| `purchases.payments.disburse` | Disburse Vendor Payment | Purchases | `disburse` | Record cash/bank payments to suppliers and debit Payment Accounts. |

---

### Module 3: Sales & Customers (`sales`) — 7 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `sales.customers.view` | View Customers | Customers | `view` | View customer directory, GST details, and outstanding balances. |
| `sales.customers.manage` | Manage Customers | Customers | `manage` | Add, edit, or deactivate customer profiles and credit limits. |
| `sales.invoices.view` | View Sales Invoices | Sales Invoicing | `view` | Inspect customer billing, dispatch notes, and invoice histories. |
| `sales.invoices.create` | Create Sales Invoice | Sales Invoicing | `create` | Generate sales bills, dispatch finished goods, and deduct stock. |
| `sales.invoices.edit` | Edit Sales Invoice | Sales Invoicing | `edit` | Modify invoice line items, pricing, discounts, or transport details. |
| `sales.invoices.cancel` | Cancel Sales Invoice | Sales Invoicing | `delete` | Cancel invoices and return dispatched goods to warehouse stock. |
| `sales.receipts.collect` | Collect Customer Payment | Sales Invoicing | `disburse` | Record incoming customer payments and credit Payment Accounts. |

---

### Module 4: Inventory & Warehouse (`inventory`) — 6 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `inventory.stock.view` | View Stock Balances | Stock Summary | `view` | Inspect real-time quantities of raw husks, fibers, and pith blocks. |
| `inventory.items.manage` | Manage Inventory Master | Items Catalog | `manage` | Add or configure inventory items, reorder thresholds, and unit types. |
| `inventory.movements.view` | View Stock Ledger | Movements | `view` | Audit historical stock inward, outward, and transfer movements. |
| `inventory.adjustments.create` | Record Stock Adjustment | Adjustments | `create` | Log physical stock count variances, shrinkage, damage, or theft. |
| `inventory.transfers.manage` | Manage Inter-Mill Transfers | Transfers | `manage` | Transfer raw or finished goods between different company branches. |
| `inventory.valuation.view` | View Inventory Valuation | Valuation | `view` | Access financial stock valuation based on weighted average cost. |

---

### Module 5: Coir Production & Processing (`production`) — 5 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `production.logs.view` | View Production Logs | Daily Processing | `view` | View daily defibering, baling, and briquetting batch yields. |
| `production.logs.create` | Record Daily Production | Daily Processing | `create` | Log batch raw material consumption and finished goods produced. |
| `production.logs.edit` | Edit Production Entry | Daily Processing | `edit` | Correct batch quantities, operating machine hours, or scrap ratios. |
| `production.logs.delete` | Delete Production Entry | Daily Processing | `delete` | Delete batch production records and reverse stock movements. |
| `production.reports.view` | View Yield & Wastage Analytics | Production Reports | `view` | Analyze conversion efficiency, coir husk yield rates, and fiber recovery %. |

---

### Module 6: Universal Asset Management (`assets`) — 10 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `assets.registry.view` | View Asset Register | Asset Register | `view` | View plant machinery, vehicles, electrical equipment, and tools. |
| `assets.registry.create` | Register New Asset | Asset Register | `create` | Onboard new machinery, vehicles, and input dynamic category fields. |
| `assets.registry.edit` | Edit Asset Details | Asset Register | `edit` | Update machine serials, department assignments, or dynamic fields. |
| `assets.registry.delete` | Decommission / Delete Asset | Asset Register | `delete` | Retire, scrap, or delete asset records from the active register. |
| `assets.config.manage` | Configure Dynamic Categories | Category Config | `manage` | Define category attributes, custom fields, data types, and validations. |
| `assets.maintenance.view` | View Maintenance Records | Maintenance | `view` | View preventive maintenance logs, repair tickets, and breakdown history. |
| `assets.maintenance.create` | Log Maintenance Ticket | Maintenance | `create` | Record service date, technician, service items, and incidentals. |
| `assets.maintenance.edit` | Edit Maintenance Ticket | Maintenance | `edit` | Update maintenance details, service parts, or repair notes. |
| `assets.maintenance.pay` | Pay Maintenance Expense | Maintenance | `disburse` | Disburse service bills, trigger CTE bank debits, and log Daily Ledger entries. |
| `assets.documents.manage` | Manage Asset Documents | Documents | `manage` | Upload, download, and delete warranties, RC books, and service bills. |

---

### Module 7: Treasury & Daily Ledger (`ledger`) — 10 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `ledger.daily.view` | View Daily Ledger | Daily Ledger | `view` | View chronological cash and bank transactions, running balances, and day totals. |
| `ledger.vouchers.create` | Create Financial Voucher | Daily Ledger | `create` | Post direct expense, income, or contra vouchers into the Daily Ledger. |
| `ledger.vouchers.edit` | Edit Financial Voucher | Daily Ledger | `edit` | Modify transaction descriptions, payment modes, or account references. |
| `ledger.vouchers.delete` | Reverse / Cancel Voucher | Daily Ledger | `delete` | Cancel financial vouchers and reverse account balance updates. |
| `ledger.accounts.view` | View Payment Accounts | Payment Accounts | `view` | Inspect bank accounts, cash registers, digital wallets, and balances. |
| `ledger.accounts.manage` | Manage Payment Accounts | Payment Accounts | `manage` | Create or update bank accounts, account numbers, and opening balances. |
| `ledger.transfers.manage` | Record Account Transfers | Daily Ledger | `disburse` | Transfer liquidity between bank accounts, cash in vault, and petty cash. |
| `ledger.reconciliation.perform`| Reconcile Bank & Cash Books | Reconciliation | `reconcile` | Perform daily cash verification, bank statement matching, and closing. |
| `ledger.balance.recalculate` | Force Balance Synchronization | Daily Ledger | `manage` | Trigger atomic recalculation of all account balances via CTE. |
| `ledger.reports.export` | Export Ledger & Cash Books | Reports | `export` | Export financial statements, cash books, and voucher registers to PDF/Excel. |

---

### Module 8: Settings & Master Configuration (`settings`) — 12 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `settings.organisation.view` | View Organization Profile | Organization | `view` | View corporate enterprise details, legal registration, and logo. |
| `settings.organisation.manage` | Manage Organization | Organization | `manage` | Update organization profile, billing details, and tenant preferences. |
| `settings.companies.view` | View Mill Companies | Companies | `view` | View operational mill branches, addresses, and factory licenses. |
| `settings.companies.create` | Create Mill Company | Companies | `create` | Provision new manufacturing mills or operating branch entities. |
| `settings.companies.manage` | Manage Mill Company | Companies | `manage` | Update company information, GSTIN, and branch settings. |
| `settings.users.view` | View User Directory | Users | `view` | View system user profiles, active statuses, and assigned roles. |
| `settings.users.create` | Create User Account | Users | `create` | Add new system users, assign initial roles, and configure company scope. |
| `settings.users.edit` | Edit User Account | Users | `edit` | Update user names, reset passwords, change roles, or toggle active state. |
| `settings.users.delete` | Deactivate / Delete User | Users | `delete` | Permanently remove or deactivate user login credentials. |
| `settings.roles.view` | View Roles & Permissions | Roles | `view` | Inspect system roles and their assigned permission matrices. |
| `settings.roles.manage` | Manage Roles & Permissions | Roles | `manage` | Create custom roles, rename roles, and configure permission matrix toggles. |
| `settings.lookups.manage` | Manage Dropdown Lookups | Lookups & Units | `manage` | Manage master dropdown values, measurement units, and conversion ratios. |

---

### Module 9: Analytics & System Administration (`system`) — 7 Permissions
| Code | Name | Screen / Feature | Action | Description |
|---|---|---|---|---|
| `system.dashboard.view` | View Executive Dashboard | Dashboard | `view` | Access executive KPI summary cards, cash totals, and production charts. |
| `system.reports.view` | View Business Reports | Reports | `view` | View operational and managerial summaries across all domains. |
| `system.reports.export` | Export Analytics & Reports | Reports | `export` | Export high-level management reports, tax summaries, and audits to Excel/PDF. |
| `system.audit.view` | View System Audit Logs | Audit Trail | `view` | Inspect user action timestamps, IP addresses, and data change histories. |
| `system.audit.export` | Export Audit Trail | Audit Trail | `export` | Export security compliance and administrative audit logs. |
| `system.database.backup` | Trigger Database Backup | Maintenance | `manage` | Generate encrypted snapshot backups of the database. |
| `system.database.restore` | Restore Database | Maintenance | `manage` | Restore database snapshots (Restricted to SuperAdmin). |

---

## 3. Metric Comparison

| Dimension | Legacy System | New Redesigned System | Reduction % |
|---|:---:|:---:|:---:|
| **Total Permissions** | **380** | **78** | **-79.5%** |
| **Lookup Permissions** | 92 | 1 (under `settings.lookups.manage`) | **-98.9%** |
| **Legacy Coarse Keys (`scope: None`)** | 47 | 0 (All cleanly purged) | **-100%** |
| **Asset Permissions** | 90 (75 `assets` + 15 `universal_assets`) | 10 (Consolidated) | **-88.9%** |
| **Action Verb Variations** | 15+ | 5 Standard + 4 Specialized | **Clean & Predictable** |
| **UI Checkbox Overhead** | 380 per role | 78 per role | **Instant, responsive rendering** |
