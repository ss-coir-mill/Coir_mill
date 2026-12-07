# Role Permission Tree — Detailed Specification

> **Interactive UI Hierarchy**: Exactly matches `Settings & Config -> Role Permission -> Role Permissions Tree`.
> **Architecture**: 4-Tier Hierarchy (`Module` -> `Section` -> `Sub Section` -> `Individual Capability`).
> **Scope Enforcement**: Granular Multi-Tenant Access Control (`SYSTEM`, `ORGANIZATION`, `COMPANY`).

---

## Legend

| Indicator | Meaning | Description |
|---|---|---|
| `[ ]` / `[x]` | Permission State | Toggle checkbox for granting capability |
| 🟢 `STANDARD` | Low / Standard Risk | Read-only views, lookups, and normal workflow records |
| 🟠 `ELEVATED` | Elevated / Financial Risk | Financial disbursements, approvals, wage calculations, invoices |
| 🔴 `CRITICAL` | High Risk / Governance | Hard deletion, account deactivation, database resets, security |
| 🛡️ `SENSITIVE` | Elevated Audit Shield | Requires explicit privilege delegation and produces immutable WORM logs |
| 🌐 `SYSTEM` | SuperAdmin Scope | Available only to platform System Administrators |
| 🌐 `ORGANIZATION`| OrgAdmin Scope | Available to Organization Administrators and their companies |
| 🌐 `COMPANY` | Company Scope | Standard company tenant operational capability |

---

## 📦 Module: HR & Employees (`mod_hr`) — `36 capabilities`

### 📂 Section: Employee Directory & Staff Records (`hr_emp_directory_branch`) — `9 capabilities`

- [ ] **View Employee Directory** (`hr.employees.view`) `[ID: 122]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View employee list, designations, emergency contacts, and employment statuses.*
- [ ] **Add New Employee** (`hr.employees.create`) `[ID: 161]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Create new employee profiles, assign wage types, base rates, and phone numbers.*
- [ ] **Edit Employee Details** (`hr.employees.edit`) `[ID: 124]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Modify employee personal details, designation, wage rates, and contact info.*
- [ ] **Deactivate / Delete Employee** (`hr.employees.delete`) `[ID: 162]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Permanently remove employee records from the company directory.*
- [ ] **View Sensitive Staff Data** (`hr.employees.view_sensitive`) `[ID: 6393]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Access confidential wage rates, Aadhaar numbers, and bank account details.*
- [ ] **View Wage Types** (`lookup.wage_type.view`) `[ID: 6580]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View wage types list and configuration options.*
- [ ] **Create Wage Type** (`lookup.wage_type.create`) `[ID: 6581]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new wage type values directly or via contextual dropdowns.*
- [ ] **Edit Wage Type** (`lookup.wage_type.edit`) `[ID: 6582]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update existing wage type definitions and properties.*
- [ ] **Delete Wage Type** (`lookup.wage_type.delete`) `[ID: 6583]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove wage type lookup options from the system.*

### 📂 Section: Attendance Tracking (`hr_attendance_branch`) — `4 capabilities`

- [ ] **View Attendance Calendar & Records** (`hr.attendance.view`) `[ID: 163]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect daily, weekly, and monthly employee attendance matrix and totals.*
- [ ] **Mark / Update Daily Attendance** (`hr.attendance.mark`) `[ID: 487]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Record daily worker presence, absent status, half-days, and overtime hours worked on shift.*
- [ ] **Record Detailed Attendance** (`hr.attendance.record`) `[ID: 6394]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Mark daily presence, absence, half-day status, and working hours.*
- [ ] **Manage Attendance Permissions** (`hr.attendance.permissions.manage`) `[ID: 6418]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Approve, calculate, and record employee permission hours and deduction reasons.*

### 📂 Section: Job Work Logs (`hr_job_work_branch`) — `8 capabilities`

- [ ] **View Job Work Logs** (`hr.job_work.view`) `[ID: 165]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect piece-rate and contract job work entries logged for staff.*
- [ ] **Record Job Work Entry** (`hr.job_work.create`) `[ID: 166]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Record completed pieces, piece rates, and assign finished work to employees.*
- [ ] **Edit Job Work Entry** (`hr.job_work.edit`) `[ID: 167]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Modify piece counts, rates, or dates on logged job work entries.*
- [ ] **Delete Job Work Entry** (`hr.job_work.delete`) `[ID: 168]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove erroneous job work logs from payroll calculations.*
- [ ] **View Job Types** (`lookup.job_type.view`) `[ID: 6588]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View job types list and configuration options.*
- [ ] **Create Job Type** (`lookup.job_type.create`) `[ID: 6589]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new job type values directly or via contextual dropdowns.*
- [ ] **Edit Job Type** (`lookup.job_type.edit`) `[ID: 6590]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update existing job type definitions and properties.*
- [ ] **Delete Job Type** (`lookup.job_type.delete`) `[ID: 6591]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove job type lookup options from the system.*

### 📂 Section: Salary Advances (`hr_advances_branch`) — `3 capabilities`

- [ ] **View Salary Advances** (`hr.advances.view`) `[ID: 414]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View employee loan records, disbursed amounts, monthly recovery installments, and remaining balances.*
- [ ] **Record Advance Request** (`hr.advances.create`) `[ID: 415]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Record an employee loan application and configure repayment installment terms.*
- [ ] **Disburse Salary Advance Funds** (`hr.advances.disburse`) `[ID: 488]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Approve and release loan cash/bank funds to worker, debiting Payment Account and posting Daily Ledger expense.*

### 📂 Section: Payroll Processing (`hr_payroll_branch`) — `12 capabilities`

- [ ] **View Payroll Runs & Slips** (`hr.payroll.view`) `[ID: 489]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect monthly payroll calculation sheets, worker gross earnings, advance deductions, and payslips.*
- [ ] **Calculate Monthly Payroll** (`hr.payroll.calculate`) `[ID: 490]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Run wage compilation algorithm combining attendance, overtime, job work tickets, and advance deductions into draft wage sheets.*
- [ ] **Disburse Salary Payments** (`hr.payroll.disburse`) `[ID: 491]` 🌐 `COMPANY` 🟠 `ELEVATED` 🛡️ `SENSITIVE`
    > *Approve monthly payroll, execute bank transfers, clear monthly advance recovery balances, and post Daily Ledger salary expense vouchers.*
- [ ] **View Wage Rates & Configuration** (`hr.wages.view`) `[ID: 6419]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View standard wage types, hourly rates, and daily rates configured for staff.*
- [ ] **Configure Wage Schemes** (`hr.wages.configure`) `[ID: 6395]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Configure wage types, overtime multipliers, and permission rate formulas.*
- [ ] **Execute Wage Payments** (`hr.wages.pay`) `[ID: 6396]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Record wage payment transactions and disbursals to staff.*
- [ ] **Configure Piece-Rate Pay** (`hr.wage_based_pay.configure`) `[ID: 6421]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Configure role and designation-specific base daily and hourly pay scales.*
- [ ] **View Historical Payroll Slips** (`payroll.records.view`) `[ID: 6397]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect past payroll batches, disbursed net amounts, and employee pay history.*
- [ ] **Calculate Net Salary** (`payroll.salary.calculate`) `[ID: 6398]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Generate payroll calculations across attendance days, permissions, and piece work.*
- [ ] **Process Salary Run** (`payroll.salary.process`) `[ID: 6399]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Commit and finalize payroll periods, freezing attendance hours for disbursement.*
- [ ] **Approve Payroll Disbursals** (`payroll.salary.approve`) `[ID: 6400]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Authorize finalized payroll batches for cash or bank payout.*
- [ ] **Export Payroll Reports** (`payroll.reports.export`) `[ID: 6401]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export payroll summaries and payslips*

---

## 📦 Module: Inventory & Stock (`mod_inventory`) — `8 capabilities`

### 📂 Section: Stock Balances & Overview (`inv_stock_overview_branch`) — `3 capabilities`

- [ ] **View Real-Time Stock Balances** (`inventory.stock.view`) `[ID: 186]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View current real-time inventory and historical stock valuation at date.*
- [ ] **Adjust Stock Balances** (`inventory.stock.adjust`) `[ID: 6441]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Perform manual stock adjustments, physical count reconciliations, and write-offs.*
- [ ] **Export Stock Reports** (`inventory.reports.export`) `[ID: 6388]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export inventory balances, product valuation reports, and inward/outward summaries.*

### 📂 Section: Stock Movements & Ledger (`inv_movements_branch`) — `1 capabilities`

- [ ] **View Stock Movement Ledger** (`inventory.movements.view`) `[ID: 506]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Audit chronological stock movements: purchases inward, production consumption, sales dispatch, and transfers.*

### 📂 Section: Stock Adjustments (`inv_adjustments_branch`) — `2 capabilities`

- [ ] **View Stock Adjustment History** (`inventory.adjustments.view`) `[ID: 507]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect historical physical count adjustments, drying shrinkage logs, and variance explanations.*
- [ ] **Record Stock Adjustment** (`inventory.adjustments.create`) `[ID: 508]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Adjust physical inventory quantities due to physical count variances, drying shrinkage, weather damage, or theft.*

### 📂 Section: Inter-Branch Transfers (`inv_transfers_branch`) — `1 capabilities`

- [ ] **Manage Inter-Branch Transfers** (`inventory.transfers.manage`) `[ID: 509]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Dispatch and receive raw materials and finished goods between different company branches or warehouse locations.*

### 📂 Section: Financial Stock Valuation (`inv_valuation_branch`) — `1 capabilities`

- [ ] **View Financial Stock Valuation** (`inventory.valuation.view`) `[ID: 510]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Access monetary inventory valuation reports based on weighted average procurement cost.*

---

## 📦 Module: Purchases, Sales & Production (`mod_billing`) — `39 capabilities`

### 📂 Section: Purchases & Vendors (`ops_purchases_branch`) — `13 capabilities`

- [ ] **View Vendor Directory** (`purchases.vendors.view`) `[ID: 175]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View supplier directory, contact info, credit terms, and payable balances.*
- [ ] **Add Supplier / Vendor** (`purchases.vendors.create`) `[ID: 176]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Create new vendor accounts for raw material and service suppliers.*
- [ ] **Edit Supplier Details & Terms** (`purchases.vendors.edit`) `[ID: 177]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Update vendor addresses, phone numbers, GSTIN, and bank account details.*
- [ ] **View Purchase Inward Orders** (`purchases.orders.view`) `[ID: 492]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View raw material purchase history, inward truck records, weighbridge slips, and husk counts.*
- [ ] **Record Raw Material Purchase Order** (`purchases.orders.create`) `[ID: 493]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Log incoming truckload of husks, fiber, or chemicals, automatically increasing raw material inventory stocks.*
- [ ] **Edit Purchase Order** (`purchases.orders.edit`) `[ID: 494]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Correct purchase quantities, vehicle numbers, or inward rates before payment settlement.*
- [ ] **Cancel / Reverse Purchase Order** (`purchases.orders.cancel`) `[ID: 495]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Cancel a purchase order, automatically reversing inventory stock additions and voiding supplier liabilities.*
- [ ] **Disburse Vendor Payment** (`purchases.payments.disburse`) `[ID: 496]` 🌐 `COMPANY` 🟠 `ELEVATED` 🛡️ `SENSITIVE`
    > *Release payment to suppliers, debiting company Payment Account and creating Daily Ledger expense entry.*
- [ ] **View Purchase Records** (`purchases.view`) `[ID: 6422]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *List raw material purchases, received weights, supplier details, and payment status.*
- [ ] **Create Purchase Entry** (`purchases.create`) `[ID: 6423]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Record new raw material purchases and intake shipments into factory stock.*
- [ ] **View Purchase Details** (`purchases.details.view`) `[ID: 6383]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect line-item details, primary and secondary weights, and unit pricing.*
- [ ] **Cancel Purchase Record** (`purchases.cancel`) `[ID: 6384]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Cancel or delete raw material purchase records and reverse inventory additions.*
- [ ] **Export Purchase Inward Records** (`purchases.export`) `[ID: 6385]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export purchase invoices and records*

### 📂 Section: Sales & Customers (`ops_sales_branch`) — `16 capabilities`

- [ ] **View Customer Directory** (`sales.customers.view`) `[ID: 497]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View buyer directory, contact persons, delivery addresses, GSTIN, and outstanding receivable balances.*
- [ ] **Add Customer** (`sales.customers.create`) `[ID: 498]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Onboard new customer accounts, wholesale dealers, and commercial clients.*
- [ ] **Edit Customer Details & Credit Limits** (`sales.customers.edit`) `[ID: 499]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Update customer contact details, tax numbers, and approved credit limits.*
- [ ] **View Sales Invoices & Orders** (`sales.invoices.view`) `[ID: 500]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect finished goods sales invoices, customer dispatch notes, tax amounts, and billing histories.*
- [ ] **Create Sales Invoice & Dispatch** (`sales.invoices.create`) `[ID: 501]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Generate sales invoice, record dispatch of finished goods (fiber bales, pith blocks), automatically deducting warehouse stock.*
- [ ] **Edit Sales Invoice** (`sales.invoices.edit`) `[ID: 502]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Correct line items, prices, discounts, or transport details on unpaid sales bills.*
- [ ] **Cancel Sales Invoice / Issue Credit Note** (`sales.invoices.cancel`) `[ID: 503]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Cancel an invoice, returning dispatched finished goods to warehouse stock and voiding customer receivable debt.*
- [ ] **Collect Customer Payment Receipt** (`sales.receipts.collect`) `[ID: 504]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Record incoming payments from customers, crediting company Payment Account and posting Daily Ledger income.*
- [ ] **View Detailed Invoice** (`sales.invoice.details.view`) `[ID: 6378]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect invoice line items, CGST/SGST/IGST breakdown, and customer terms.*
- [ ] **Submit & Finalize Invoice** (`sales.invoice.submit`) `[ID: 6379]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Commit and post final GST tax invoices, deducting finished goods stock.*
- [ ] **Print GST Tax Invoice** (`sales.invoice.print`) `[ID: 6380]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Generate official printable GST tax invoices with QR codes and terms.*
- [ ] **Export Sales Invoices** (`sales.invoice.export`) `[ID: 6381]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export sales registers, GSTR-1 summaries, and customer sales reports.*
- [ ] **View Standard Sales Invoices** (`sales.invoice.view`) `[ID: 6433]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *List sales orders, tax invoices, customer balances, and payment statuses.*
- [ ] **Generate Standard Sales Invoice** (`sales.invoice.create`) `[ID: 6434]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Draft new sales orders and customer invoices with item prices and tax rates.*
- [ ] **Edit Standard Sales Invoice** (`sales.invoice.edit`) `[ID: 6435]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Modify draft invoice line items, quantities, discounts, and payment terms.*
- [ ] **Void Standard Sales Invoice** (`sales.invoice.cancel`) `[ID: 6382]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Void posted invoices, restore finished goods stock, and reverse ledger credits.*

### 📂 Section: Production Operations (`ops_production_branch`) — `10 capabilities`

- [ ] **View Daily Production Yield Logs** (`production.logs.view`) `[ID: 511]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View daily defibering, baling, and briquetting batch yields, machine run hours, and shift output.*
- [ ] **Record Daily Processing Batch** (`production.logs.create`) `[ID: 512]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Log daily production runs, automatically deducting input raw husks and adding finished fiber bales and pith blocks to stock.*
- [ ] **Edit Production Batch Entry** (`production.logs.edit`) `[ID: 513]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Correct batch input counts, machine hours, labor counts, or scrap percentages.*
- [ ] **Delete Production Batch Entry** (`production.logs.delete`) `[ID: 514]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Delete an inaccurate batch production entry, automatically reversing warehouse stock additions and deductions.*
- [ ] **View Yield & Wastage Analytics** (`production.reports.view`) `[ID: 515]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Analyze conversion efficiency: husk-to-fiber yield ratios, pith extraction percentages, dust wastage, and plant throughput.*
- [ ] **Export Production Reports** (`production.reports.export`) `[ID: 6392]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export factory output summaries and shift efficiency reports.*
- [ ] **View Production Entries** (`production.entries.view`) `[ID: 6429]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect daily manufacturing logs, production batches, and conversion records.*
- [ ] **Log Production Output** (`production.entries.create`) `[ID: 6430]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Record finished product output and auto-deduct consumed raw materials.*
- [ ] **Edit Production Entry** (`production.entries.edit`) `[ID: 6431]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Modify output quantities or raw material consumption on open production logs.*
- [ ] **Delete Production Entry** (`production.entries.delete`) `[ID: 6432]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove or void production logs and restore raw material stock.*

---

## 📦 Module: Plant & Asset Management (`mod_assets`) — `56 capabilities`

### 📂 Section: Asset Register & Lifecycle (`ast_registry_branch`) — `11 capabilities`

- [ ] **View Plant Asset Register** (`assets.registry.view`) `[ID: 516]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View list of all machinery (defibering units, baling presses), vehicles (tractors, trucks), and electrical tools.*
- [ ] **Register New Asset** (`assets.registry.create`) `[ID: 517]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Onboard new machinery or vehicles, recording serial numbers, purchase dates, costs, and category-specific dynamic fields.*
- [ ] **Edit Asset Details** (`assets.registry.edit`) `[ID: 518]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update machine specifications, department assignments, operational status, and dynamic field values.*
- [ ] **Decommission / Retire Asset** (`assets.registry.delete`) `[ID: 519]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Retire, scrap, or permanently remove machinery and vehicles from the active plant register.*
- [ ] **View Factory Assets & Machinery** (`assets.view`) `[ID: 6445]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Browse vehicle fleet, factory machinery, maintenance alerts, and asset values.*
- [ ] **Export Asset Reports** (`assets.reports.export`) `[ID: 6406]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export fleet fuel logs, machine repair costs, and total maintenance summaries.*
- [ ] **View Universal Asset Register** (`universal_assets.view`) `[ID: 6457]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Browse the universal asset register across all 12 categories, equipment, and company workspaces.*
- [ ] **Register Universal Asset** (`universal_assets.create`) `[ID: 6458]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Register a new asset using dynamic type-specific forms; posts acquisition cost to Central Transaction Ledger.*
- [ ] **Edit Universal Asset** (`universal_assets.edit`) `[ID: 6459]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Modify asset details, location, status, and dynamic field values including depreciation configuration.*
- [ ] **Delete Universal Asset** (`universal_assets.delete`) `[ID: 6464]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Retire or remove decommissioned assets from the register; clears active record but preserves audit history.*
- [ ] **View Asset Operational Reports** (`universal_assets.report.view`) `[ID: 6469]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Access asset register, TCO analysis, maintenance cost breakdowns, and upcoming service reminders.*

### 📂 Section: Machinery Operations & Breakdown (`ast_machinery_branch`) — `8 capabilities`

- [ ] **Register Factory Machine** (`assets.machinery.create`) `[ID: 6452]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Register factory machines, defibring units, bailing presses, and serial numbers.*
- [ ] **Edit Machine Specifications** (`assets.machinery.edit`) `[ID: 6453]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Update machine specifications, factory location, and operational status.*
- [ ] **Delete Machine Record** (`assets.machinery.delete`) `[ID: 6454]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove decommissioned machinery records.*
- [ ] **Log Machine Breakdown & Downtime** (`assets.machinery.breakdown`) `[ID: 6455]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Record machine breakdown events, repair downtime hours, and root causes.*
- [ ] **View Maintenance Types** (`lookup.maintenance_type.view`) `[ID: 6524]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View maintenance types list and configuration options.*
- [ ] **Create Maintenance Type** (`lookup.maintenance_type.create`) `[ID: 6525]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new maintenance type values directly or via contextual dropdowns.*
- [ ] **Edit Maintenance Type** (`lookup.maintenance_type.edit`) `[ID: 6526]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update existing maintenance type definitions and properties.*
- [ ] **Delete Maintenance Type** (`lookup.maintenance_type.delete`) `[ID: 6527]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove maintenance type lookup options from the system.*

### 📂 Section: Fleet & Vehicles Management (`ast_vehicles_branch`) — `9 capabilities`

- [ ] **Register Commercial Vehicle** (`assets.vehicles.create`) `[ID: 6446]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Register new transport vehicles with registration numbers, model, and year.*
- [ ] **Edit Vehicle Specifications** (`assets.vehicles.edit`) `[ID: 6447]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Update vehicle specifications, status, fuel type, and assigned drivers.*
- [ ] **Delete Vehicle Record** (`assets.vehicles.delete`) `[ID: 6448]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove decommissioned vehicles from fleet records.*
- [ ] **Log Fuel & Mileage** (`assets.vehicles.log_fuel`) `[ID: 6449]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Record fuel intake, litres, odometer readings, and fuel costs.*
- [ ] **Log Vehicle Service & Repairs** (`assets.vehicles.log_service`) `[ID: 6450]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Record vehicle oil changes, tyre replacements, and external workshop invoices.*
- [ ] **View Vehicle Types** (`lookup.vehicle_type.view`) `[ID: 6516]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View vehicle types list and configuration options.*
- [ ] **Create Vehicle Type** (`lookup.vehicle_type.create`) `[ID: 6517]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new vehicle type values directly or via contextual dropdowns.*
- [ ] **Edit Vehicle Type** (`lookup.vehicle_type.edit`) `[ID: 6518]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update existing vehicle type definitions and properties.*
- [ ] **Delete Vehicle Type** (`lookup.vehicle_type.delete`) `[ID: 6519]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove vehicle type lookup options from the system.*

### 📂 Section: Maintenance & Service Tickets (`ast_maint_branch`) — `9 capabilities`

- [ ] **View Maintenance Records & History** (`assets.maintenance.view`) `[ID: 520]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View scheduled servicing tickets, breakdown repairs, technician reports, and maintenance cost histories.*
- [ ] **Log Maintenance Ticket & Service** (`assets.maintenance.create`) `[ID: 521]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Record machine servicing date, technician, odometer/run hours, service items (spare parts, grease), and incidentals.*
- [ ] **Edit Maintenance Ticket** (`assets.maintenance.edit`) `[ID: 522]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Update maintenance service items, parts costs, or repair notes prior to financial payment settlement.*
- [ ] **Pay Maintenance Bills** (`assets.maintenance.pay`) `[ID: 523]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Settle machine repair bills, creating an Asset Maintenance expense entry in Daily Ledger and debiting Payment Account.*
- [ ] **Record Machine Service History** (`assets.maintenance.record`) `[ID: 6404]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Log preventive maintenance, grease schedules, repairs, and replaced spare parts.*
- [ ] **View Universal Maintenance** (`universal_assets.maintenance.view`) `[ID: 6465]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect maintenance history, scheduled services, completed repairs, and spare part replacements.*
- [ ] **Log Universal Maintenance** (`universal_assets.maintenance.create`) `[ID: 6466]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new maintenance records with workshop, technician, job description, and next service date.*
- [ ] **Edit Universal Maintenance** (`universal_assets.maintenance.edit`) `[ID: 6467]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update maintenance details, odometer, service type, and linked payment vouchers.*
- [ ] **Delete Universal Maintenance** (`universal_assets.maintenance.delete`) `[ID: 6468]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove erroneous maintenance entries; reversal of voucher posted to Central Transaction Ledger.*

### 📂 Section: Spare Parts & Consumables (`ast_spare_parts_branch`) — `2 capabilities`

- [ ] **Manage Spare Parts Inventory** (`assets.spare_parts.manage`) `[ID: 6405]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Manage spare part stock balances, reorder thresholds, and unit costs.*
- [ ] **Configure Spare Parts Categories** (`assets.spare_parts.categories`) `[ID: 6456]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Configure spare part categories for vehicle and factory machine spares.*

### 📂 Section: Asset Documents & Attachments (`ast_documents_branch`) — `11 capabilities`

- [ ] **View Asset Documents & Bills** (`assets.documents.view`) `[ID: 524]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect and download attached vehicle RC books, machine warranties, service invoices, and insurance certificates.*
- [ ] **Upload Compliance / Service Document** (`assets.documents.upload`) `[ID: 525]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Attach PDF or image copies of repair bills, RC books, warranty cards, or statutory fitness certificates to an asset.*
- [ ] **Delete Asset Document** (`assets.documents.delete`) `[ID: 526]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Permanently delete attached compliance, insurance, or repair invoice documents.*
- [ ] **View Universal Documents** (`universal_assets.document.view`) `[ID: 6470]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect metadata, effective dates, expiry dates, and download asset documents and certificates.*
- [ ] **Upload Universal Document** (`universal_assets.document.upload`) `[ID: 6471]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Upload statutory certificates, registration documents, and workshop invoices (stored in MySQL LONGBLOB — Decision 34).*
- [ ] **Edit Universal Document** (`universal_assets.document.edit`) `[ID: 6472]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Modify document numbers, provider, effective dates, expiry dates, or verification status.*
- [ ] **Delete Universal Document** (`universal_assets.document.delete`) `[ID: 6473]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Soft-delete attached documents while preserving audit trails and version history.*
- [ ] **View Uploaded Document Files** (`documents.attachments.view`) `[ID: 6407]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect uploaded bill vouchers, payment receipts, and vehicle document files.*
- [ ] **Upload Document Files** (`documents.attachments.upload`) `[ID: 6408]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Attach PDF bills, photo vouchers, and maintenance receipts to transactions.*
- [ ] **Download Document Files** (`documents.attachments.download`) `[ID: 6409]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Download and export document attachments from cloud storage.*
- [ ] **Delete Document Files** (`documents.attachments.delete`) `[ID: 6410]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Permanently remove file attachments from cloud storage.*

### 📂 Section: Asset Configuration Schemas (`ast_config_branch`) — `6 capabilities`

- [ ] **View Dynamic Category Schemas** (`assets.config.view`) `[ID: 342]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *General view permission for universal asset configuration screens and tabs.*
- [ ] **Configure Dynamic Category Schemas** (`assets.config.manage`) `[ID: 343]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Full administrative access to asset categories, form builder, lookup library, and templates.*
- [ ] **Create Universal Category** (`universal_assets.category.create`) `[ID: 6475]` 🌐 `ORGANIZATION` 🏷️ `CONFIG`
    > *Create a new asset category at organization scope.*
- [ ] **Add Universal Category Spec** (`universal_assets.category.add`) `[ID: 6476]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Add company-specific custom fields or document requirements to an organization category.*
- [ ] **Edit Universal Category Spec** (`universal_assets.category.edit`) `[ID: 6477]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Modify permitted category configurations, layout sections, and field definitions.*
- [ ] **Delete Universal Category Spec** (`universal_assets.category.delete`) `[ID: 6478]` 🌐 `ORGANIZATION` 🔴 `CRITICAL`
    > *Delete permitted category configurations after verifying no dependent asset records exist.*

---

## 📦 Module: Daily Ledger & Accounts (`mod_ledger`) — `20 capabilities`

### 📂 Section: Daily Ledger & Cash Book (`ledger_daily_branch`) — `8 capabilities`

- [ ] **View Daily Ledger & Cash Book** (`ledger.daily.view`) `[ID: 527]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View chronological cash and bank journal transactions, opening balances, running balances, and daily closing totals.*
- [ ] **Post Financial Voucher** (`ledger.vouchers.create`) `[ID: 528]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Post direct expense vouchers (supplies, diesel fuel) or miscellaneous income vouchers (scrap, recovery).*
- [ ] **Edit Financial Voucher** (`ledger.vouchers.edit`) `[ID: 529]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Correct voucher narration, category, or payment mode references on non-reconciled transactions.*
- [ ] **Reverse Financial Voucher** (`ledger.vouchers.reverse`) `[ID: 530]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Post an offsetting contra-reversal entry in Daily Ledger, canceling the voucher and restoring Payment Account balances.*
- [ ] **Post General Ledger Entry** (`ledger.transactions.post`) `[ID: 6402]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Authorize and post journal entries to company balance sheets.*
- [ ] **Sync Bank / Cash Ledger** (`ledger.transactions.sync`) `[ID: 6403]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Synchronize offline cash transactions to cloud database.*
- [ ] **View General Ledger Transactions** (`ledger.transactions.view`) `[ID: 6493]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect daily cash flow vouchers, payment entries, and central transactions.*
- [ ] **Post Ledger Debit Transaction** (`ledger.transactions.debit`) `[ID: 6494]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Record expense vouchers, vendor payments, and operational cash outflows.*

### 📂 Section: Payment Accounts & Banking (`ledger_accounts_branch`) — `8 capabilities`

- [ ] **View Payment Accounts & Balances** (`ledger.accounts.view`) `[ID: 133]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect company bank accounts, UPI wallets, cash drawers, and current balances.*
- [ ] **Manage Bank Accounts & Opening Balances** (`ledger.accounts.manage`) `[ID: 134]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Register new bank accounts, IFSC codes, and configure cash accounts.*
- [ ] **Transfer Liquidity Between Accounts** (`ledger.transfers.create`) `[ID: 531]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Record contra fund transfers between company accounts (e.g., bank withdrawal to Petty Cash vault).*
- [ ] **Adjust Account Balance** (`ledger.accounts.balance_adjust`) `[ID: 6498]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Perform manual opening balance adjustments and bank reconciliations.*
- [ ] **View Payment Account Types** (`lookup.payment_account_type.view`) `[ID: 6552]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View payment account types list and configuration options.*
- [ ] **Create Payment Account Type** (`lookup.payment_account_type.create`) `[ID: 6553]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new payment account type values directly or via contextual dropdowns.*
- [ ] **Edit Payment Account Type** (`lookup.payment_account_type.edit`) `[ID: 6554]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update existing payment account type definitions and properties.*
- [ ] **Delete Payment Account Type** (`lookup.payment_account_type.delete`) `[ID: 6555]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove payment account type lookup options from the system.*

### 📂 Section: Reconciliation & Statements (`ledger_reconciliation_branch`) — `4 capabilities`

- [ ] **Reconcile Daily Cash & Bank Books** (`ledger.reconciliation.perform`) `[ID: 532]` 🌐 `COMPANY` 🟠 `ELEVATED`
    > *Perform official daily cash count verification, bank statement matching, and lock transactions for the day.*
- [ ] **Force Balance Synchronization (CTE)** (`ledger.balance.recalculate`) `[ID: 533]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Trigger full atomic recalculation of all payment account balances using the Central Transaction Engine.*
- [ ] **Export Ledger & Cash Books** (`ledger.reports.export`) `[ID: 209]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export ledger journals, trial balances, and statements to CSV and PDF.*
- [ ] **View Financial Ledger Statements** (`ledger.reports.view`) `[ID: 6499]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect cash flow statements, profit & loss summaries, and category expenses.*

---

## 📦 Module: Settings & Config (`mod_settings`) — `90 capabilities`

### 📂 Section: Organization Management (`set_org_branch`) — `7 capabilities`

- [ ] **View Organization Profile** (`settings.organisation.view`) `[ID: 534]` 🌐 `ORGANISATION` 🟢 `STANDARD`
    > *View enterprise corporate information, legal registration numbers, and group branding.*
- [ ] **Manage Organization Settings & Profile** (`settings.organisation.manage`) `[ID: 535]` 🌐 `ORGANISATION` 🏷️ `CONFIG`
    > *Update corporate details, corporate headquarters address, billing preferences, and master defaults.*
- [ ] **View Organization Entity** (`organisation.view`) `[ID: 6462]` 🌐 `ORGANISATION` 🟢 `STANDARD`
    > *View organizations registered on the platform.*
- [ ] **Edit Organization Profile** (`organisation.edit`) `[ID: 6341]` 🌐 `ORGANISATION` 🏷️ `CONFIG`
    > *Update organization business details, legal name, and registration code.*
- [ ] **Change Organization Status** (`organisation.change_status`) `[ID: 6342]` 🌐 `SYSTEM` 🔴 `CRITICAL`
    > *Toggle organization active status and suspend access for all member companies.*
- [ ] **Full Organization Administration** (`organisation.manage`) `[ID: 6343]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Manage organisation configuration*
- [ ] **View Organization Companies** (`organisation.companies.view`) `[ID: 6344]` 🌐 `ORGANISATION` 🟢 `STANDARD`
    > *Browse all companies provisioned under an authorized organization.*

### 📂 Section: Operating Companies Management (`set_comp_branch`) — `12 capabilities`

- [ ] **View Operating Companies & Branches** (`settings.companies.view`) `[ID: 536]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View operating business entities, branch codes, addresses, GSTIN numbers, and operational licenses.*
- [ ] **Provision New Operating Company** (`settings.companies.create`) `[ID: 537]` 🌐 `ORGANISATION` 🏷️ `CONFIG`
    > *Provision a new operating entity, facility, or branch under the enterprise organization.*
- [ ] **Manage Operating Company Profile & Details** (`settings.companies.manage`) `[ID: 538]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update company details, operational licenses, GSTIN registrations, and operational parameters.*
- [ ] **View Company Directory** (`company.view`) `[ID: 6345]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Browse company workspaces and tenant accounts.*
- [ ] **View Detailed Company Settings** (`company.details.view`) `[ID: 6346]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View company database connection details, address, and credentials.*
- [ ] **Create Company Entity** (`company.create`) `[ID: 6347]` 🌐 `ORGANISATION` 🏷️ `CONFIG`
    > *Provision new company workspaces or dedicated Hostinger tenant databases.*
- [ ] **Edit Company Profile** (`company.edit`) `[ID: 6348]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Modify company name, code, address, and tax configuration.*
- [ ] **Activate / Deactivate Company** (`company.change_status`) `[ID: 6349]` 🌐 `ORGANISATION` 🔴 `CRITICAL`
    > *Enable or disable access to a specific company workspace.*
- [ ] **Assign Users to Company** (`company.users.assign`) `[ID: 6350]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Grant user accounts access to an active company workspace.*
- [ ] **View Company Database Status** (`company.database.status.view`) `[ID: 6351]` 🌐 `ORGANISATION` 🟢 `STANDARD`
    > *Check database provisioning health, connection errors, and status.*
- [ ] **Provision Company Database Instance** (`company.database.provision`) `[ID: 6352]` 🌐 `SYSTEM` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Initialize tenant schema tables in dedicated Hostinger database.*
- [ ] **Retry Database Provisioning** (`company.database.retry`) `[ID: 6353]` 🌐 `ORGANISATION` 🔴 `CRITICAL`
    > *Rerun failed database provisioning jobs.*

### 📂 Section: User Accounts Directory (`set_users_branch`) — `13 capabilities`

- [ ] **View User Accounts Directory** (`settings.users.view`) `[ID: 539]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View system user profiles, usernames, active login statuses, and assigned company branches.*
- [ ] **Add New System User** (`settings.users.create`) `[ID: 540]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new user accounts and configure username, email, phone number, and default operating company.*
- [ ] **Edit User Credentials & Reset Password** (`settings.users.edit`) `[ID: 541]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update user profile information, reset forgotten passwords, and toggle active/inactive account status.*
- [ ] **Deactivate / Delete User** (`settings.users.delete`) `[ID: 543]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Permanently remove or deactivate user login credentials from the system.*
- [ ] **View User Directory** (`users.view`) `[ID: 6355]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *List registered user accounts and their authorized companies.*
- [ ] **View User Profile Details** (`users.details.view`) `[ID: 6356]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect user profile details, email, phone, and company memberships.*
- [ ] **Create User Profile** (`users.create`) `[ID: 6357]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Create new user login profiles with username, role, and password.*
- [ ] **Edit User Profile** (`users.edit`) `[ID: 6358]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Update user personal details, contact info, email, and designation.*
- [ ] **Activate / Deactivate User Account** (`users.change_status`) `[ID: 6359]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Block or restore user login access to the platform.*
- [ ] **Reset User Passwords** (`users.password.reset`) `[ID: 6360]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Set new password credentials for a user account.*
- [ ] **Assign User to Operating Company** (`users.company.assign`) `[ID: 6361]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Assign additional company workspaces to a user account.*
- [ ] **Revoke User Company Assignment** (`users.company.revoke`) `[ID: 6362]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Remove a user account's access to a company workspace.*
- [ ] **Delete User Profile** (`users.delete`) `[ID: 6506]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Permanently delete user accounts.*

### 📂 Section: Role Permission (`set_roles_branch`) — `18 capabilities`

#### 📁 Subsection: View (`set_roles_view_sub`) — `6 capabilities`

  - [ ] **View Role Permission Matrix** (`roles.permissions.view`) `[ID: 6372]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *View the interactive permission matrix and granted capabilities for roles.*
  - [ ] **View Roles Catalog** (`roles.view`) `[ID: 6366]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Browse custom and system role definitions across authorized scopes.*
  - [ ] **View System Roles & Permissions Matrix** (`settings.roles.view`) `[ID: 544]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Inspect system roles, role descriptions, and their configured permission matrices.*
  - [ ] **View Role Details** (`roles.details.view`) `[ID: 6367]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Inspect assigned permissions, scope, and user counts for a role.*
  - [ ] **Inspect Effective Permissions** (`roles.effective_permissions.view`) `[ID: 6375]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Simulate and inspect calculated effective permissions for any user in a company.*
  - [ ] **View Fine-Grained Permissions Catalog** (`permissions.view`) `[ID: 6376]` 🌐 `SYSTEM` 🟢 `STANDARD`
      > *Browse all registered application features, screens, and permission codes.*

#### 📁 Subsection: Create (`set_roles_create_sub`) — `1 capabilities`

  - [ ] **Create Custom Role** (`roles.create`) `[ID: 6368]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Create new custom roles scoped to company, organization, or system level.*

#### 📁 Subsection: Update (`set_roles_update_sub`) — `5 capabilities`

  - [ ] **Edit Role Details** (`roles.edit`) `[ID: 6369]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Modify role names, descriptions, and operational scopes.*
  - [ ] **Activate / Deactivate Role** (`roles.change_status`) `[ID: 6370]` 🌐 `COMPANY` 🔴 `CRITICAL`
      > *Enable or disable a role for new user assignments.*
  - [ ] **Grant / Modify Role Permissions** (`roles.permissions.grant`) `[ID: 6373]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
      > *Customize and save granular permission assignments for custom roles.*
  - [ ] **Manage Roles & Permission Matrix** (`settings.roles.manage`) `[ID: 545]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
      > *Create custom roles, rename roles, and toggle capability checkboxes in the permission matrix.*
  - [ ] **Manage Global Permission Matrix** (`permissions.manage`) `[ID: 6377]` 🌐 `SYSTEM` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
      > *Synchronize, register, and update system permission definitions.*

#### 📁 Subsection: Delete (`set_roles_delete_sub`) — `2 capabilities`

  - [ ] **Delete Role** (`roles.delete`) `[ID: 6371]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
      > *Delete unassigned custom roles from the platform.*
  - [ ] **Revoke Role Permissions** (`roles.permissions.revoke`) `[ID: 6374]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
      > *Revoke permissions from role*

#### 📁 Subsection: Assign (`set_roles_assign_sub`) — `4 capabilities`

  - [ ] **Assign Role to User** (`users.roles.assign`) `[ID: 6363]` 🌐 `COMPANY` 🔴 `CRITICAL`
      > *Assign a role to a user for an organization or company workspace.*
  - [ ] **Change User Role Assignment** (`users.roles.change`) `[ID: 6364]` 🌐 `COMPANY` 🔴 `CRITICAL`
      > *Switch a user's active role assignment to a different role.*
  - [ ] **Revoke User Role Assignment** (`users.roles.revoke`) `[ID: 6365]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
      > *Remove a user's role assignment from a company workspace.*
  - [ ] **Assign or Change User Roles** (`settings.users.assign_role`) `[ID: 542]` 🌐 `COMPANY` 🔴 `CRITICAL`
      > *Assign or change user role designations (e.g., promote to Accountant, Manager, or Supervisor).*


### 📂 Section: Product (`set_product_branch`) — `13 capabilities`

#### 📁 Subsection: Products Catalog (`set_prod_catalog_sub`) — `5 capabilities`

  - [ ] **View Products Catalog** (`inventory.products.view`) `[ID: 6442]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Browse finished products, coir grades, raw materials, and unit conversions.*
  - [ ] **Add Product / Raw Material** (`inventory.products.create`) `[ID: 6443]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Register new finished goods, pith grades, or raw materials in catalog.*
  - [ ] **Edit Product Details & Specs** (`inventory.products.edit`) `[ID: 6386]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Update product names, selling prices, standard costs, and conversion factors.*
  - [ ] **Delete Product** (`inventory.products.delete`) `[ID: 6444]` 🌐 `COMPANY` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
      > *Remove unused product catalog records with zero historical movements.*
  - [ ] **Manage Item Master & Stock Specs** (`inventory.items.manage`) `[ID: 505]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Create and configure inventory items, SKU codes, minimum reorder thresholds, and measurement units.*

#### 📁 Subsection: Product Types (`set_prod_types_sub`) — `1 capabilities`

  - [ ] **Manage Product Types** (`inventory.categories.manage`) `[ID: 6387]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Configure product types and classifications (Raw Material, Finished Good).*

#### 📁 Subsection: Units of Measurement (`set_prod_units_sub`) — `5 capabilities`

  - [ ] **Configure Units of Measurement** (`inventory.units.configure`) `[ID: 6389]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Configure measurement units (KG, Bags, Litres, Pieces) and conversion factors.*
  - [ ] **View Units of Measurement Lookups** (`lookup.unit_of_measurement.view`) `[ID: 6512]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *View units of measurement list and configuration options.*
  - [ ] **Create Unit of Measurement** (`lookup.unit_of_measurement.create`) `[ID: 6513]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Create new unit of measurement values directly or via contextual dropdowns.*
  - [ ] **Edit Unit of Measurement** (`lookup.unit_of_measurement.edit`) `[ID: 6514]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Update existing unit of measurement definitions and properties.*
  - [ ] **Delete Unit of Measurement** (`lookup.unit_of_measurement.delete`) `[ID: 6515]` 🌐 `COMPANY` 🔴 `CRITICAL`
      > *Remove unit of measurement lookup options from the system.*

#### 📁 Subsection: Production Ratios (`set_prod_ratios_sub`) — `2 capabilities`

  - [ ] **Configure Production Ratios & Conversions** (`inventory.ratios.configure`) `[ID: 6390]` 🌐 `COMPANY` 🏷️ `CONFIG`
      > *Define standard conversion ratios between raw husks/fibre and finished coir/pith.*
  - [ ] **View Production Conversion Ratios** (`production.ratios.view`) `[ID: 6391]` 🌐 `COMPANY` 🟢 `STANDARD`
      > *Inspect expected vs actual raw material conversion ratios and waste percentages.*


### 📂 Section: Master Lookups & Preferences (`set_lookups_branch`) — `10 capabilities`

- [ ] **View System Dropdown Lookups** (`settings.lookups.view`) `[ID: 546]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View master lookup categories (departments, payment modes, vehicle types) and measurement units (KG, Tonne).*
- [ ] **Manage Dropdown Lookups & Data Models** (`settings.lookups.manage`) `[ID: 547]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Add, edit, or delete master dropdown options, measurement units, and inventory unit conversion ratios.*
- [ ] **Manage Master Lookups & Configuration** (`config.items.manage`) `[ID: 6461]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Configure lookup categories, customer groups, and vendor groups.*
- [ ] **View System Preferences & Config** (`config.items.view`) `[ID: 6411]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect company profile, contact address, tax numbers, and preferences.*
- [ ] **Update System Preferences & Config** (`config.items.update`) `[ID: 6460]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Modify company profile, financial year dates, logo, and invoice numbering.*
- [ ] **Manage Display & Theme Preferences** (`config.display_prefs.manage`) `[ID: 6500]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Configure UI display density, dark theme, and currency formats.*
- [ ] **View General Lookups** (`lookup.general.view`) `[ID: 6508]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View configuration lookup values and dropdown options across all modules.*
- [ ] **Create General Lookup Entry** (`lookup.general.create`) `[ID: 6509]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Add new lookup values directly or via contextual dropdowns.*
- [ ] **Edit General Lookup Entry** (`lookup.general.edit`) `[ID: 6510]` 🌐 `COMPANY` 🏷️ `CONFIG`
    > *Modify existing lookup values and configuration options.*
- [ ] **Delete General Lookup Entry** (`lookup.general.delete`) `[ID: 6511]` 🌐 `COMPANY` 🔴 `CRITICAL`
    > *Remove lookup values and configuration options.*

### 📂 Section: Cloud Database & Sync (`set_cloud_sync_branch`) — `4 capabilities`

- [ ] **View Cloud Database Status** (`database.status.view`) `[ID: 6412]` 🌐 `SYSTEM` 🟢 `STANDARD`
    > *Inspect Hostinger MySQL connectivity, response times, and database metrics.*
- [ ] **Provision Cloud Database Instance** (`database.provision`) `[ID: 6413]` 🌐 `SYSTEM` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Trigger database provisioning, table repairs, and automated schema migrations.*
- [ ] **View Sync Status & Queue** (`sync.status.view`) `[ID: 6414]` 🌐 `SYSTEM` 🟢 `STANDARD`
    > *Monitor background cloud synchronization queues, last sync times, and errors.*
- [ ] **Trigger Manual Cloud Sync** (`sync.manage`) `[ID: 6415]` 🌐 `SYSTEM` 🔴 `CRITICAL`
    > *Force manual bidirectional synchronization with Hostinger MySQL cloud database.*

### 📂 Section: Audit Trail & Security Logs (`set_audit_branch`) — `4 capabilities`

- [ ] **View System Audit Logs** (`system.audit.view`) `[ID: 551]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect system-wide audit logs: user action timestamps, IP addresses, affected records, and before/after values.*
- [ ] **Export Security Audit Trail** (`system.audit.export`) `[ID: 552]` 🌐 `ORGANISATION` 🟢 `STANDARD`
    > *Export security audit trails and administrative change logs for compliance reviews.*
- [ ] **View Operational Audit Trail** (`audit.logs.view`) `[ID: 6416]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Inspect security event logs, entity modifications, and user activity.*
- [ ] **Export Operational Audit Logs** (`audit.logs.export`) `[ID: 6417]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export security audit trails and change logs to CSV or JSON format.*

### 📂 Section: Executive Dashboard & Reports (`set_reports_analytics_branch`) — `3 capabilities`

- [ ] **View Executive Dashboard & KPIs** (`system.dashboard.view`) `[ID: 548]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Access executive summary KPI cards, cash-in-hand totals, daily production charts, and sales overview.*
- [ ] **View Analytical Business Reports** (`system.reports.view`) `[ID: 549]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *View operational and management reports across procurement, sales, stock, labor productivity, and financial summaries.*
- [ ] **Export Analytical Business Reports** (`system.reports.export`) `[ID: 550]` 🌐 `COMPANY` 🟢 `STANDARD`
    > *Export management reports, financial summaries, and tax sheets to official PDF or Excel files.*

### 📂 Section: System Notifications & Alerts (`set_notifications_branch`) — `3 capabilities`

- [ ] **View Notification Providers** (`system.notifications.providers.view`) `[ID: 6501]` 🌐 `SYSTEM` 🟢 `STANDARD`
    > *Inspect notification provider configurations, health statuses, outages, and recovery logs.*
- [ ] **Configure Notification Providers** (`system.notifications.providers.manage`) `[ID: 6502]` 🌐 `SYSTEM` 🏷️ `CONFIG`
    > *Create, update, activate, deactivate, reactivate, or delete notification provider configurations.*
- [ ] **Manage Notification Error Recovery** (`system.notifications.recovery.manage`) `[ID: 6503]` 🌐 `SYSTEM` 🔴 `CRITICAL`
    > *Access failed notification records, inspect delivery attempts timeline, and manually resend.*

### 📂 Section: System Health & Maintenance (`set_system_health_branch`) — `3 capabilities`

- [ ] **Create Database Snapshot Backup** (`system.database.backup`) `[ID: 553]` 🌐 `SYSTEM` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Generate an encrypted snapshot backup of the operational MariaDB cloud database.*
- [ ] **Restore Database Snapshot** (`system.database.restore`) `[ID: 554]` 🌐 `SYSTEM` 🔴 `CRITICAL` 🛡️ `SENSITIVE`
    > *Restore database state from an encrypted backup snapshot (Strictly SuperAdmin).*
- [ ] **View Schema Migration Status** (`company.migration.status.view`) `[ID: 6354]` 🌐 `SYSTEM` 🟢 `STANDARD`
    > *Inspect schema migration versions applied to tenant databases.*

---
