# Phase 2.1: Final Validated Permission Catalog (88 Permissions)

**Author:** System Architecture Team  
**Date:** November 16, 2026  
**Status:** Architecture Correction & Validation  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Overview & Classification Legend

Every permission in this catalog is strictly categorized by its operational and security classification:

- 🟢 **Operational**: Daily operational data entry, viewing, and routine logging.
- 🟡 **Sensitive / Admin**: Configuration, master data management, and user access control.
- 🔴 **Financial**: Direct involvement in monetary disbursement, collection, bank balances, or Daily Ledger journal entries.
- 🟣 **Destructive / Cancellation**: Permanent deletion, cancellation, or transaction reversal.

---

## 2. Complete Module-by-Module Permission Catalog

### Module 1: HR & Labor Management (`hr`) — 16 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 1 | `hr.employees.view` | View Employee Directory | Employees | `view` | 🟢 Operational | View active and archived worker lists, phone numbers, and job designations. | `GET /hr/employees`, `GET /hr/employees/{id}` | `employees` |
| 2 | `hr.employees.create` | Add Employee | Employees | `create` | 🟢 Operational | Onboard new factory workers, assign wage types (`Monthly`, `Daily`, `PieceRate`), and set base pay rates. | `POST /hr/employees` | `employees` |
| 3 | `hr.employees.edit` | Edit Employee Details | Employees | `edit` | 🟢 Operational | Update worker personal information, contact numbers, designations, and wage rates. | `PUT /hr/employees/{id}` | `employees` |
| 4 | `hr.employees.delete` | Delete / Deactivate Employee | Employees | `delete` | 🟣 Destructive | Permanently delete or archive employee records from the active register. | `DELETE /hr/employees/{id}` | `employees` |
| 5 | `hr.attendance.view` | View Attendance Calendar | Attendance | `view` | 🟢 Operational | Inspect daily muster roll, present/absent counts, overtime hours, and shift summaries. | `GET /hr/attendance` | `attendance` |
| 6 | `hr.attendance.mark` | Mark Daily Attendance | Attendance | `edit` | 🟢 Operational | Record daily worker presence, absent status, half-days, and overtime hours. | `POST /hr/attendance/bulk`, `PUT /hr/attendance/{id}` | `attendance` |
| 7 | `hr.job_work.view` | View Job Work Logs | Job Work | `view` | 🟢 Operational | Inspect piece-rate unit production entries, worker allocations, and date histories. | `GET /hr/job-work` | `job_work` |
| 8 | `hr.job_work.create` | Record Job Work Entry | Job Work | `create` | 🟢 Operational | Log units completed (bundles pressed, pith blocks formed) and unit rates per worker. | `POST /hr/job-work` | `job_work` |
| 9 | `hr.job_work.edit` | Edit Job Work Entry | Job Work | `edit` | 🟢 Operational | Correct piece-rate production unit counts, assigned workers, or rates before payroll processing. | `PUT /hr/job-work/{id}` | `job_work` |
| 10 | `hr.job_work.delete` | Delete Job Work Entry | Job Work | `delete` | 🟣 Destructive | Delete inaccurate or duplicate piece-rate work tickets. | `DELETE /hr/job-work/{id}` | `job_work` |
| 11 | `hr.advances.view` | View Salary Advances | Advances | `view` | 🟢 Operational | View employee salary loan records, repayment schedules, and outstanding balances. | `GET /hr/advances` | `salary_advances` |
| 12 | `hr.advances.create` | Record Advance Request | Advances | `create` | 🟢 Operational | Record an employee's loan or advance request, terms, and repayment installment amounts. | `POST /hr/advances` | `salary_advances` |
| 13 | `hr.advances.disburse` | Disburse Salary Advance | Advances | `disburse` | 🔴 Financial | Release advance cash/bank funds to worker, creating a Daily Ledger expense and debiting Payment Account. | `POST /hr/advances/disburse` | `salary_advances`, `general_transactions`, `payment_accounts` |
| 14 | `hr.payroll.view` | View Payroll Runs & Slips | Payroll | `view` | 🟢 Operational | Inspect monthly payroll sheets, worker wage breakdowns, deduction summaries, and payslips. | `GET /hr/payroll`, `GET /hr/payroll/slip/{id}` | `payroll_runs`, `payroll_items` |
| 15 | `hr.payroll.calculate` | Calculate Monthly Payroll | Payroll | `calculate` | 🟡 Sensitive | Run payroll calculation algorithm compiling attendance, job work, and advance deductions into draft wage sheets. | `POST /hr/payroll/calculate` | `payroll_runs`, `payroll_items` |
| 16 | `hr.payroll.disburse` | Disburse Salary Payments | Payroll | `disburse` | 🔴 Financial | Approve and release monthly salaries, execute CTE account debits, and post salary expense vouchers. | `POST /hr/payroll/disburse` | `payroll_runs`, `payroll_items`, `general_transactions`, `payment_accounts` |

---

### Module 2: Purchases & Raw Materials (`purchases`) — 8 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 17 | `purchases.vendors.view` | View Vendor Directory | Vendors | `view` | 🟢 Operational | View raw material suppliers, contact details, GSTIN, and outstanding balances. | `GET /vendors/`, `GET /vendors/{id}` | `vendors` |
| 18 | `purchases.vendors.create` | Add Supplier | Vendors | `create` | 🟢 Operational | Register new raw husk or material suppliers in the company directory. | `POST /vendors/` | `vendors` |
| 19 | `purchases.vendors.edit` | Edit Supplier Details | Vendors | `edit` | 🟡 Sensitive | Update vendor addresses, bank details, credit terms, and GST details. | `PUT /vendors/{id}` | `vendors` |
| 20 | `purchases.orders.view` | View Purchase Inward Orders | Purchases | `view` | 🟢 Operational | Inspect raw husk and material purchase entries, truck weighbridge slips, and inward history. | `GET /purchases/`, `GET /purchases/{id}` | `raw_material_purchases` |
| 21 | `purchases.orders.create` | Record Raw Material Purchase | Purchases | `create` | 🟢 Operational | Record incoming truckload of husks, fibers, or chemicals and update warehouse inventory stock. | `POST /purchases/` | `raw_material_purchases`, `inventory_items` |
| 22 | `purchases.orders.edit` | Edit Purchase Order | Purchases | `edit` | 🟢 Operational | Correct purchase quantities, vehicle numbers, or inward details before financial settlement. | `PUT /purchases/{id}` | `raw_material_purchases` |
| 23 | `purchases.orders.cancel` | Cancel / Reverse Purchase | Purchases | `delete` | 🟣 Destructive | Cancel a purchase entry, reverse inventory stock additions, and update supplier balance. | `POST /purchases/{id}/cancel` | `raw_material_purchases`, `inventory_items` |
| 24 | `purchases.payments.disburse` | Disburse Vendor Payment | Purchases | `disburse` | 🔴 Financial | Release payment to raw material supplier, debiting Payment Account and posting Daily Ledger expense. | `POST /purchases/{id}/pay` | `raw_material_purchases`, `general_transactions`, `payment_accounts` |

---

### Module 3: Sales, Dispatch & Billing (`sales`) — 8 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 25 | `sales.customers.view` | View Customer Directory | Customers | `view` | 🟢 Operational | View customer buyer profiles, shipping addresses, GSTIN, and receivable balances. | `GET /sales/customers` | `customers` |
| 26 | `sales.customers.create` | Add Customer | Customers | `create` | 🟢 Operational | Register new coir product buyers, dealers, and export customers. | `POST /sales/customers` | `customers` |
| 27 | `sales.customers.edit` | Edit Customer Details | Customers | `edit` | 🟡 Sensitive | Update customer contact info, tax details, and approved credit limits. | `PUT /sales/customers/{id}` | `customers` |
| 28 | `sales.invoices.view` | View Sales Invoices | Invoicing | `view` | 🟢 Operational | Inspect finished goods sales bills, customer dispatch notes, and invoice histories. | `GET /sales/invoices` | `sales_invoices` |
| 29 | `sales.invoices.create` | Create Sales Invoice | Invoicing | `create` | 🟢 Operational | Generate sales invoice, deduct finished goods from inventory, and record customer receivable. | `POST /sales/invoices` | `sales_invoices`, `sales_invoice_items`, `inventory_items` |
| 30 | `sales.invoices.edit` | Edit Sales Invoice | Invoicing | `edit` | 🟢 Operational | Correct line items, pricing, discounts, or transport details on unpaid invoices. | `PUT /sales/invoices/{id}` | `sales_invoices`, `sales_invoice_items` |
| 31 | `sales.invoices.cancel` | Cancel Sales Invoice | Invoicing | `delete` | 🟣 Destructive | Cancel sales invoice, return dispatched finished goods to stock, and reverse receivable debt. | `POST /sales/invoices/{id}/cancel` | `sales_invoices`, `inventory_items` |
| 32 | `sales.receipts.collect` | Collect Customer Payment | Invoicing | `disburse` | 🔴 Financial | Record incoming customer payment (Cash/NEFT/UPI), credit Payment Account, and post Daily Ledger income. | `POST /sales/invoices/{id}/receipt` | `sales_invoices`, `general_transactions`, `payment_accounts` |

---

### Module 4: Inventory & Warehouse (`inventory`) — 7 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 33 | `inventory.stock.view` | View Stock Balances | Stock Summary | `view` | 🟢 Operational | View real-time quantities of raw husks, coir fibers, pith blocks, and curled ropes across warehouses. | `GET /inventory/items`, `GET /inventory/stock-summary` | `inventory_items` |
| 34 | `inventory.items.manage` | Manage Item Master | Items Catalog | `manage` | 🟡 Sensitive | Create and configure inventory items, SKU codes, reorder thresholds, and unit associations. | `POST /inventory/items`, `PUT /inventory/items/{id}` | `inventory_items` |
| 35 | `inventory.movements.view` | View Stock Movement Ledger | Movements | `view` | 🟢 Operational | Audit historical stock inward, outward, production consumption, and transfer movements. | `GET /inventory/movements` | `inventory_movements` |
| 36 | `inventory.adjustments.view` | View Stock Adjustments | Adjustments | `view` | 🟢 Operational | Inspect historical physical count adjustments, shrinkage logs, and variance explanations. | `GET /inventory/adjustments` | `inventory_adjustments` |
| 37 | `inventory.adjustments.create` | Record Stock Adjustment | Adjustments | `create` | 🟡 Sensitive | Adjust physical inventory quantities due to count discrepancies, damage, drying shrinkage, or theft. | `POST /inventory/adjustments` | `inventory_items`, `inventory_movements`, `inventory_adjustments` |
| 38 | `inventory.transfers.manage` | Manage Inter-Mill Transfers | Transfers | `manage` | 🟢 Operational | Initiate, dispatch, and receive stock transfers between different company mill locations. | `POST /inventory/transfers` | `inventory_items`, `inventory_movements` |
| 39 | `inventory.valuation.view` | View Inventory Valuation | Valuation | `view` | 🔴 Financial | Access financial valuation of warehouse stock based on weighted average procurement cost. | `GET /inventory/valuation` | `inventory_items` |

---

### Module 5: Coir Production & Processing (`production`) — 5 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 40 | `production.logs.view` | View Production Yield Logs | Daily Processing | `view` | 🟢 Operational | View daily decortication, fiber baling, and pith briquetting batch logs and yield ratios. | `GET /production/logs` | `production_logs` |
| 41 | `production.logs.create` | Record Daily Production | Daily Processing | `create` | 🟢 Operational | Record daily processing runs, deducting raw husks and adding finished fiber bales and pith blocks. | `POST /production/logs` | `production_logs`, `production_items`, `inventory_items` |
| 42 | `production.logs.edit` | Edit Production Entry | Daily Processing | `edit` | 🟢 Operational | Correct batch input counts, machine hours, labor hours, or scrap percentages. | `PUT /production/logs/{id}` | `production_logs`, `production_items` |
| 43 | `production.logs.delete` | Delete Production Entry | Daily Processing | `delete` | 🟣 Destructive | Delete inaccurate batch production entries and reverse warehouse stock adjustments. | `DELETE /production/logs/{id}` | `production_logs`, `production_items`, `inventory_items` |
| 44 | `production.reports.view` | View Yield & Efficiency Analytics | Production Reports | `view` | 🟢 Operational | Analyze husk-to-fiber yield ratios, pith extraction rates, dust wastage %, and machine throughput. | `GET /production/reports` | `production_logs` |

---

### Module 6: Universal Asset Management (`assets`) — 13 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 45 | `assets.registry.view` | View Asset Register | Asset Register | `view` | 🟢 Operational | View plant machinery, vehicles, electrical equipment, and their operational statuses. | `GET /universal-assets/` | `universal_assets` |
| 46 | `assets.registry.create` | Register New Asset | Asset Register | `create` | 🟢 Operational | Onboard new machinery, vehicles, or equipment, entering base details and dynamic category fields. | `POST /universal-assets/` | `universal_assets` |
| 47 | `assets.registry.edit` | Edit Asset Details | Asset Register | `edit` | 🟢 Operational | Modify asset specifications, serial numbers, department assignments, and dynamic field values. | `PUT /universal-assets/{id}` | `universal_assets` |
| 48 | `assets.registry.delete` | Decommission / Delete Asset | Asset Register | `delete` | 🟣 Destructive | Retire, scrap, or permanently delete machinery and vehicle assets from the active register. | `DELETE /universal-assets/{id}` | `universal_assets` |
| 49 | `assets.config.view` | View Dynamic Category Config | Category Config | `view` | 🟢 Operational | Inspect category field definitions, custom attribute lists, and validation rules. | `GET /universal-assets/config` | `asset_category_configs` |
| 50 | `assets.config.manage` | Configure Dynamic Categories | Category Config | `manage` | 🟡 Sensitive | Define dynamic custom fields, data types, required validations, and admin-protection flags per asset category. | `POST /universal-assets/config` | `asset_category_configs` |
| 51 | `assets.maintenance.view` | View Maintenance Records | Maintenance | `view` | 🟢 Operational | Inspect preventive maintenance tickets, breakdown repairs, and servicing histories. | `GET /universal-assets/maintenance` | `asset_maintenance_logs` |
| 52 | `assets.maintenance.create` | Log Maintenance Ticket | Maintenance | `create` | 🟢 Operational | Record machine servicing date, technician, service items, and incidentals. | `POST /universal-assets/maintenance` | `asset_maintenance_logs`, `asset_service_items`, `asset_incidentals` |
| 53 | `assets.maintenance.edit` | Edit Maintenance Ticket | Maintenance | `edit` | 🟢 Operational | Update maintenance details, service parts, or repair notes prior to financial settlement. | `PUT /universal-assets/maintenance/{id}` | `asset_maintenance_logs` |
| 54 | `assets.maintenance.pay` | Pay Maintenance Expense | Maintenance | `disburse` | 🔴 Financial | Settle machine repair bills, creating a Daily Ledger expense entry and debiting Payment Account. | `POST /universal-assets/maintenance/{id}/pay` | `asset_maintenance_logs`, `general_transactions`, `payment_accounts` |
| 55 | `assets.documents.view` | View Asset Documents | Documents | `view` | 🟢 Operational | Inspect and download vehicle RC books, machinery warranties, insurance policies, and service bills. | `GET /documents/asset/{id}` | `asset_documents` |
| 56 | `assets.documents.upload` | Upload Asset Document | Documents | `create` | 🟢 Operational | Upload warranty cards, invoices, inspection certificates, or vehicle documents. | `POST /documents/upload` | `asset_documents` |
| 57 | `assets.documents.delete` | Delete Asset Document | Documents | `delete` | 🟣 Destructive | Permanently remove attached compliance or service documents. | `DELETE /documents/{id}` | `asset_documents` |

---

### Module 7: Treasury & Daily Ledger (`ledger`) — 10 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 58 | `ledger.daily.view` | View Daily Ledger | Daily Ledger | `view` | 🔴 Financial | View chronological cash and bank transactions, running balances, and daily closing totals. | `GET /ledger/daily` | `general_transactions` |
| 59 | `ledger.vouchers.create` | Create Financial Voucher | Daily Ledger | `create` | 🔴 Financial | Post direct expense vouchers (supplies, fuel) or income vouchers (scrap, recovery) into the Daily Ledger. | `POST /ledger/transactions` | `general_transactions`, `payment_accounts` |
| 60 | `ledger.vouchers.edit` | Edit Financial Voucher | Daily Ledger | `edit` | 🔴 Financial | Modify voucher narration, category, or payment mode references on non-reconciled transactions. | `PUT /ledger/transactions/{id}` | `general_transactions` |
| 61 | `ledger.vouchers.reverse` | Reverse Financial Voucher | Daily Ledger | `delete` | 🟣 Destructive | Post a contra-balancing reversal transaction, restoring Payment Account balances and canceling voucher. | `POST /ledger/transactions/{id}/reverse` | `general_transactions`, `payment_accounts` |
| 62 | `ledger.accounts.view` | View Payment Accounts | Payment Accounts | `view` | 🔴 Financial | Inspect list of company bank accounts, cash in vault, and petty cash registers with current balances. | `GET /ledger/accounts` | `payment_accounts` |
| 63 | `ledger.accounts.manage` | Manage Payment Accounts | Payment Accounts | `manage` | 🟡 Sensitive | Add or edit bank accounts, bank names, account numbers, and configure opening balances. | `POST /ledger/accounts`, `PUT /ledger/accounts/{id}` | `payment_accounts` |
| 64 | `ledger.transfers.create` | Record Account Transfer | Daily Ledger | `disburse` | 🔴 Financial | Transfer liquidity between accounts (e.g., bank withdrawal to petty cash, vault deposit to bank). | `POST /ledger/transfers` | `general_transactions`, `payment_accounts` |
| 65 | `ledger.reconciliation.perform` | Reconcile Books & Cash | Reconciliation | `reconcile` | 🔴 Financial | Perform daily physical cash verification, bank statement reconciliation, and official book closing. | `POST /ledger/reconciliation` | `reconciliation_logs` |
| 66 | `ledger.balance.recalculate` | Force Balance Synchronization | Daily Ledger | `manage` | 🟡 Sensitive | Trigger atomic balance recalculation across all payment accounts using Central Transaction Engine. | `POST /sync/trigger-recalculate` | `payment_accounts`, `general_transactions` |
| 67 | `ledger.reports.export` | Export Ledger & Cash Books | Reports | `export` | 🔴 Financial | Export Daily Ledger journals, cash books, and voucher registers to PDF or Excel. | `GET /ledger/export` | `general_transactions` |

---

### Module 8: Settings & Master Configuration (`settings`) — 14 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 68 | `settings.organisation.view` | View Organization Profile | Organization | `view` | 🟡 Sensitive | View enterprise corporate details, legal registration numbers, and branding logos. | `GET /organisations/{id}` | `organisations` |
| 69 | `settings.organisation.manage` | Manage Organization | Organization | `manage` | 🟡 Sensitive | Update enterprise profile details, corporate address, billing preferences, and master defaults. | `PUT /organisations/{id}` | `organisations` |
| 70 | `settings.companies.view` | View Mill Companies | Companies | `view` | 🟢 Operational | View operational mill factories, branch codes, addresses, and factory licenses. | `GET /companies/`, `GET /companies/{id}` | `companies` |
| 71 | `settings.companies.create` | Create Mill Company | Companies | `create` | 🟡 Sensitive | Provision new operational mill factories or manufacturing branch entities under the enterprise. | `POST /companies/` | `companies` |
| 72 | `settings.companies.manage` | Manage Mill Company | Companies | `manage` | 🟡 Sensitive | Update company information, mill name, GSTIN, factory license, and operational settings. | `PUT /companies/{id}` | `companies` |
| 73 | `settings.users.view` | View User Accounts Directory | Users | `view` | 🟡 Sensitive | View system user profiles, usernames, active statuses, and assigned mill companies. | `GET /users/` | `users` |
| 74 | `settings.users.create` | Create User Account | Users | `create` | 🟡 Sensitive | Register new system users and configure username, email, phone, and company associations. | `POST /users/` | `users` |
| 75 | `settings.users.edit` | Edit User Account | Users | `edit` | 🟡 Sensitive | Update user profiles, phone numbers, email addresses, reset passwords, or toggle active status. | `PUT /users/{id}` | `users` |
| 76 | `settings.users.assign_role` | Assign User Roles | Users | `manage` | 🟡 Sensitive | Assign or change user role designations (e.g., promote to Accountant, Manager, Supervisor). | `POST /users/{id}/roles` | `user_roles`, `users` |
| 77 | `settings.users.delete` | Deactivate / Delete User | Users | `delete` | 🟣 Destructive | Permanently remove or deactivate user login credentials from the system. | `DELETE /users/{id}` | `users` |
| 78 | `settings.roles.view` | View Roles & Permissions | Roles | `view` | 🟡 Sensitive | Inspect system roles, role descriptions, and their configured permission matrices. | `GET /roles/`, `GET /permissions/` | `roles`, `permissions`, `role_permissions` |
| 79 | `settings.roles.manage` | Manage Roles & Permissions | Roles | `manage` | 🟡 Sensitive | Create custom roles, rename roles, and configure permission matrix toggles. | `POST /roles/`, `POST /roles/{id}/permissions` | `roles`, `role_permissions` |
| 80 | `settings.lookups.view` | View Dropdown Lookups & Units | Lookups & Units | `view` | 🟢 Operational | View master lookup categories (departments, payment modes) and measurement units (`KG`, `Tonne`). | `GET /config/lookups/*`, `GET /config/units` | `lookups`, `lookup_values`, `measurement_units` |
| 81 | `settings.lookups.manage` | Manage Lookups & Conversion Ratios | Lookups & Units | `manage` | 🟡 Sensitive | Add, edit, or delete master dropdown values, measurement units, and conversion ratios. | `POST /config/lookups/*`, `POST /config/units`, `POST /config/ratios` | `lookups`, `lookup_values`, `measurement_units`, `unit_conversion_ratios` |

---

### Module 9: Analytics & System Administration (`system`) — 7 Permissions

| # | Permission Code | Display Name | Screen / Feature | Action | Classification | Plain-English Business Meaning | Connected API Endpoints | Connected DB Tables |
|---|---|---|---|---|:---:|---|---|---|
| 82 | `system.dashboard.view` | View Executive Dashboard | Dashboard | `view` | 🟢 Operational | Access executive summary KPI cards, cash-in-hand totals, sales summaries, and production charts. | `GET /reports/dashboard-summary` | Aggregated views |
| 83 | `system.reports.view` | View Analytical Reports | Reports | `view` | 🟢 Operational | View business reports across sales, procurement, inventory, labor productivity, and financials. | `GET /reports/{type}` | Domain tables |
| 84 | `system.reports.export` | Export Analytics & Reports | Reports | `export` | 🟢 Operational | Export management reports, tax summaries, and audit spreadsheets to PDF or Excel. | `GET /reports/{type}/export` | Domain tables |
| 85 | `system.audit.view` | View System Audit Logs | Audit Trail | `view` | 🟡 Sensitive | Inspect system-wide audit logs, user action timestamps, IP addresses, and data changes. | `GET /audit/logs` | `audit_logs` |
| 86 | `system.audit.export` | Export Audit Trail | Audit Trail | `export` | 🟡 Sensitive | Export security and administrative audit logs for compliance reviews. | `GET /audit/logs/export` | `audit_logs` |
| 87 | `system.database.backup` | Trigger Database Backup | Maintenance | `manage` | 🟡 Sensitive | Generate an encrypted snapshot backup of the operational MariaDB database. | `POST /database/backup` | System level |
| 88 | `system.database.restore` | Restore Database Snapshot | Maintenance | `manage` | 🟣 Destructive | Restore the database from an encrypted backup snapshot (Strictly SuperAdmin). | `POST /database/restore` | System level |
