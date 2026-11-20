# Permission Labels & Help Text Catalog (All 88 Permissions)

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** UI/UX Copywriting & Plain-English Standard  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Classification & Warning Standards

Every permission presented to a mill administrator follows standard visual and textual conventions:

- 🟢 **Operational**: Day-to-day data entry and reporting.
- 🟡 **Sensitive / Admin**: Configuration, master data, and user administration.
- 🔴 **Financial**: Direct monetary movement, cash/bank accounts, and ledger vouchers.
- 🟣 **Destructive / Reversal**: Permanent deletions or financial cancellations.

---

## 2. Complete Catalog of 88 Human-Readable Capabilities

### Group 1: HR & Labour Management (16 Capabilities)

#### Sub-workflow: Employee Directory
1. **View Employee Directory**
   - *Technical Key*: `hr.employees.view` | *Badge*: 🟢 Operational
   - *What this allows*: View the list of all factory employees, emergency contact numbers, job designations, and active employment statuses.
2. **Add New Employee**
   - *Technical Key*: `hr.employees.create` | *Badge*: 🟢 Operational
   - *What this allows*: Onboard new factory workers, assign wage types (Monthly, Daily, or Piece-Rate), and configure base pay rates.
3. **Edit Employee Information**
   - *Technical Key*: `hr.employees.edit` | *Badge*: 🟢 Operational
   - *What this allows*: Update worker personal details, phone numbers, department assignments, and salary rates.
4. **Delete / Deactivate Employee**
   - *Technical Key*: `hr.employees.delete` | *Badge*: 🟣 Destructive
   - *What this allows*: Permanently remove or archive employee records from the active company directory.
   - ⚠️ *Warning: Deleting a worker removes their profile from active muster rolls.*

#### Sub-workflow: Attendance & Muster Roll
5. **View Attendance Calendar**
   - *Technical Key*: `hr.attendance.view` | *Badge*: 🟢 Operational
   - *What this allows*: Inspect the daily, weekly, and monthly attendance matrix, worker present/absent summaries, and total overtime hours.
6. **Mark Daily Attendance**
   - *Technical Key*: `hr.attendance.mark` | *Badge*: 🟢 Operational
   - *What this allows*: Record daily worker presence, mark absent or half-day statuses, and log overtime hours worked on shift.

#### Sub-workflow: Piece-Rate Job Work
7. **View Job Work Logs**
   - *Technical Key*: `hr.job_work.view` | *Badge*: 🟢 Operational
   - *What this allows*: Inspect daily piece-rate production tickets, worker allocations, completed unit counts, and date histories.
8. **Record Job Work Entry**
   - *Technical Key*: `hr.job_work.create` | *Badge*: 🟢 Operational
   - *What this allows*: Log piece-rate units produced per worker (e.g., bundles of coir fiber pressed, pith blocks formed) and unit rates.
9. **Edit Job Work Entry**
   - *Technical Key*: `hr.job_work.edit` | *Badge*: 🟢 Operational
   - *What this allows*: Correct unit counts, assigned worker names, or piece rates before monthly payroll processing.
10. **Delete Job Work Entry**
    - *Technical Key*: `hr.job_work.delete` | *Badge*: 🟣 Destructive
    - *What this allows*: Delete inaccurate or duplicate piece-rate work tickets.

#### Sub-workflow: Employee Salary Advances
11. **View Salary Advances**
    - *Technical Key*: `hr.advances.view` | *Badge*: 🟢 Operational
    - *What this allows*: View employee loan records, disbursed amounts, monthly recovery installments, and remaining balances.
12. **Record Advance Request**
    - *Technical Key*: `hr.advances.create` | *Badge*: 🟢 Operational
    - *What this allows*: Record an employee's loan or advance application and configure monthly deduction terms.
    - ℹ️ *Note: This records the request only. Releasing money requires the Disburse Advance permission.*
13. **Disburse Salary Advance Funds**
    - *Technical Key*: `hr.advances.disburse` | *Badge*: 🔴 Financial
    - *What this allows*: Approve and release loan cash/bank funds to the worker, debiting the company Payment Account and posting a Daily Ledger expense voucher.
    - ⚠️ *Financial Warning: Directly decreases company cash or bank balance.*

#### Sub-workflow: Monthly Payroll Processing
14. **View Payroll Runs & Slips**
    - *Technical Key*: `hr.payroll.view` | *Badge*: 🟢 Operational
    - *What this allows*: Inspect monthly payroll calculation sheets, worker gross earnings, advance deductions, and print payslips.
15. **Calculate Monthly Payroll**
    - *Technical Key*: `hr.payroll.calculate` | *Badge*: 🟡 Sensitive
    - *What this allows*: Run the wage compilation algorithm combining attendance days, overtime hours, job work tickets, and advance deductions into draft wage sheets.
16. **Disburse Salary Payments**
    - *Technical Key*: `hr.payroll.disburse` | *Badge*: 🔴 Financial
    - *What this allows*: Formally approve monthly payroll, execute bank transfers, clear monthly advance recovery balances, and post Daily Ledger salary expense vouchers.
    - ⚠️ *Financial Warning: Directly releases company treasury funds.*

---

### Group 2: Purchases & Raw Materials (8 Capabilities)

17. **View Vendor Directory**
    - *Technical Key*: `purchases.vendors.view` | *Badge*: 🟢 Operational
    - *What this allows*: View raw material suppliers, contact numbers, factory addresses, GSTIN, and current accounts payable balances.
18. **Add Supplier**
    - *Technical Key*: `purchases.vendors.create` | *Badge*: 🟢 Operational
    - *What this allows*: Register new coconut husk suppliers, chemical vendors, and packaging suppliers.
19. **Edit Supplier Details & Terms**
    - *Technical Key*: `purchases.vendors.edit` | *Badge*: 🟡 Sensitive
    - *What this allows*: Update supplier addresses, bank account numbers, credit terms, and GST details.
20. **View Purchase Inward Orders**
    - *Technical Key*: `purchases.orders.view` | *Badge*: 🟢 Operational
    - *What this allows*: View raw material purchase history, inward truck records, weighbridge slips, and husk counts.
21. **Record Raw Material Purchase**
    - *Technical Key*: `purchases.orders.create` | *Badge*: 🟢 Operational
    - *What this allows*: Log incoming truckload of husks, fiber, or chemicals, automatically increasing raw material inventory stocks.
22. **Edit Purchase Order**
    - *Technical Key*: `purchases.orders.edit` | *Badge*: 🟢 Operational
    - *What this allows*: Correct purchase quantities, vehicle numbers, or inward rates before payment settlement.
23. **Cancel / Reverse Purchase Order**
    - *Technical Key*: `purchases.orders.cancel` | *Badge*: 🟣 Destructive
    - *What this allows*: Cancel a purchase order, automatically reversing inventory stock additions and voiding supplier liabilities.
24. **Disburse Vendor Payment**
    - *Technical Key*: `purchases.payments.disburse` | *Badge*: 🔴 Financial
    - *What this allows*: Release payment (Cash, Cheque, NEFT, UPI) to suppliers, debiting the company Payment Account and creating a Daily Ledger expense entry.

---

### Group 3: Sales, Dispatch & Billing (8 Capabilities)

25. **View Customer Directory**
    - *Technical Key*: `sales.customers.view` | *Badge*: 🟢 Operational
    - *What this allows*: View buyer directory, contact persons, delivery addresses, GSTIN, and outstanding receivable balances.
26. **Add Customer**
    - *Technical Key*: `sales.customers.create` | *Badge*: 🟢 Operational
    - *What this allows*: Onboard new coir product buyers, wholesale dealers, and export clients.
27. **Edit Customer Details & Credit Limits**
    - *Technical Key*: `sales.customers.edit` | *Badge*: 🟡 Sensitive
    - *What this allows*: Update customer contact details, tax numbers, and approved credit limits.
28. **View Sales Invoices & Orders**
    - *Technical Key*: `sales.invoices.view` | *Badge*: 🟢 Operational
    - *What this allows*: Inspect finished goods sales invoices, customer dispatch notes, tax amounts, and billing histories.
29. **Create Sales Invoice & Dispatch**
    - *Technical Key*: `sales.invoices.create` | *Badge*: 🟢 Operational
    - *What this allows*: Generate sales invoice, record dispatch of finished goods (fiber bales, pith blocks), automatically deducting warehouse stock.
30. **Edit Sales Invoice**
    - *Technical Key*: `sales.invoices.edit` | *Badge*: 🟢 Operational
    - *What this allows*: Correct line items, prices, discounts, or transport details on unpaid sales bills.
31. **Cancel Sales Invoice / Issue Credit Note**
    - *Technical Key*: `sales.invoices.cancel` | *Badge*: 🟣 Destructive
    - *What this allows*: Cancel an invoice, returning dispatched finished goods to warehouse stock and voiding customer receivable debt.
32. **Collect Customer Payment Receipt**
    - *Technical Key*: `sales.receipts.collect` | *Badge*: 🔴 Financial
    - *What this allows*: Record incoming payments from customers (Cash/NEFT/UPI), crediting the company Payment Account and posting Daily Ledger income.

---

### Group 4: Inventory & Warehouse (7 Capabilities)

33. **View Real-Time Stock Balances**
    - *Technical Key*: `inventory.stock.view` | *Badge*: 🟢 Operational
    - *What this allows*: Inspect real-time stock quantities of raw coconut husks, brown fiber bales, pith blocks, and curled rope across all godowns.
34. **Manage Inventory Item Master**
    - *Technical Key*: `inventory.items.manage` | *Badge*: 🟡 Sensitive
    - *What this allows*: Create and configure inventory items, SKU codes, minimum reorder thresholds, and measurement units.
35. **View Stock Movement Ledger**
    - *Technical Key*: `inventory.movements.view` | *Badge*: 🟢 Operational
    - *What this allows*: Audit chronological stock movements: purchases inward, production consumption, sales dispatch, and transfers.
36. **View Stock Adjustment History**
    - *Technical Key*: `inventory.adjustments.view` | *Badge*: 🟢 Operational
    - *What this allows*: Inspect historical physical count adjustments, drying shrinkage logs, and variance explanations.
37. **Record Stock Adjustment**
    - *Technical Key*: `inventory.adjustments.create` | *Badge*: 🟡 Sensitive
    - *What this allows*: Adjust physical inventory quantities due to physical count variances, drying shrinkage, weather damage, or theft.
    - ⚠️ *Warning: Modifies physical inventory levels outside normal purchase or production flows.*
38. **Manage Inter-Mill Transfers**
    - *Technical Key*: `inventory.transfers.manage` | *Badge*: 🟢 Operational
    - *What this allows*: Dispatch and receive raw materials and finished goods between different company mill locations.
39. **View Financial Stock Valuation**
    - *Technical Key*: `inventory.valuation.view` | *Badge*: 🔴 Financial
    - *What this allows*: Access monetary inventory valuation reports based on weighted average procurement cost.

---

### Group 5: Coir Production & Processing (5 Capabilities)

40. **View Daily Production Yield Logs**
    - *Technical Key*: `production.logs.view` | *Badge*: 🟢 Operational
    - *What this allows*: View daily defibering, baling, and briquetting batch yields, machine run hours, and shift output.
41. **Record Daily Processing Batch**
    - *Technical Key*: `production.logs.create` | *Badge*: 🟢 Operational
    - *What this allows*: Log daily production runs, automatically deducting input raw husks and adding finished fiber bales and pith blocks to stock.
42. **Edit Production Batch Entry**
    - *Technical Key*: `production.logs.edit` | *Badge*: 🟢 Operational
    - *What this allows*: Correct batch input counts, machine hours, labor counts, or scrap percentages.
43. **Delete Production Batch Entry**
    - *Technical Key*: `production.logs.delete` | *Badge*: 🟣 Destructive
    - *What this allows*: Delete an inaccurate batch production entry, automatically reversing warehouse stock additions and deductions.
44. **View Yield & Wastage Analytics**
    - *Technical Key*: `production.reports.view` | *Badge*: 🟢 Operational
    - *What this allows*: Analyze conversion efficiency: husk-to-fiber yield ratios, pith extraction percentages, dust wastage, and plant throughput.

---

### Group 6: Universal Asset Management (13 Capabilities)

45. **View Plant Asset Register**
    - *Technical Key*: `assets.registry.view` | *Badge*: 🟢 Operational
    - *What this allows*: View list of all machinery (defibering units, baling presses, screening machines), vehicles (tractors, trucks), and electrical tools.
46. **Register New Asset**
    - *Technical Key*: `assets.registry.create` | *Badge*: 🟢 Operational
    - *What this allows*: Onboard new machinery or vehicles, recording serial numbers, purchase dates, costs, and category-specific dynamic fields.
47. **Edit Asset Details**
    - *Technical Key*: `assets.registry.edit` | *Badge*: 🟢 Operational
    - *What this allows*: Update machine specifications, department assignments, operational status (Running/Breakdown/Idle), and dynamic field values.
48. **Decommission / Retire Asset**
    - *Technical Key*: `assets.registry.delete` | *Badge*: 🟣 Destructive
    - *What this allows*: Retire, scrap, or permanently remove machinery and vehicles from the active plant register.
49. **View Dynamic Category Schemas**
    - *Technical Key*: `assets.config.view` | *Badge*: 🟢 Operational
    - *What this allows*: Inspect custom attribute definitions, dynamic fields, and data types configured for machine categories.
50. **Configure Dynamic Category Schemas**
    - *Technical Key*: `assets.config.manage` | *Badge*: 🟡 Sensitive
    - *What this allows*: Define new custom fields (e.g. Motor HP, Belt Size, Oil Grade), set required validation, and configure admin-protection flags.
51. **View Maintenance Records & History**
    - *Technical Key*: `assets.maintenance.view` | *Badge*: 🟢 Operational
    - *What this allows*: View scheduled servicing tickets, breakdown repairs, technician reports, and maintenance cost histories.
52. **Log Maintenance Ticket & Services**
    - *Technical Key*: `assets.maintenance.create` | *Badge*: 🟢 Operational
    - *What this allows*: Record machine servicing date, technician, odometer/run hours, service items (spare parts, grease), and incidentals.
53. **Edit Maintenance Ticket**
    - *Technical Key*: `assets.maintenance.edit` | *Badge*: 🟢 Operational
    - *What this allows*: Update maintenance service items, parts costs, or repair notes prior to financial payment settlement.
54. **Pay Maintenance Bills**
    - *Technical Key*: `assets.maintenance.pay` | *Badge*: 🔴 Financial
    - *What this allows*: Settle machine repair bills, creating an Asset Maintenance expense entry in the Daily Ledger and debiting the Payment Account.
55. **View Asset Documents & Bills**
    - *Technical Key*: `assets.documents.view` | *Badge*: 🟢 Operational
    - *What this allows*: Inspect and download attached vehicle RC books, machine warranties, service invoices, and insurance certificates.
56. **Upload Compliance / Service Document**
    - *Technical Key*: `assets.documents.upload` | *Badge*: 🟢 Operational
    - *What this allows*: Attach PDF or image copies of repair bills, RC books, warranty cards, or statutory fitness certificates to an asset.
57. **Delete Asset Document**
    - *Technical Key*: `assets.documents.delete` | *Badge*: 🟣 Destructive
    - *What this allows*: Permanently delete attached compliance, insurance, or repair invoice documents.

---

### Group 7: Treasury & Daily Ledger (10 Capabilities)

58. **View Daily Ledger & Cash Book**
    - *Technical Key*: `ledger.daily.view` | *Badge*: 🔴 Financial
    - *What this allows*: View chronological cash and bank journal transactions, opening balances, running balances, and daily closing totals.
59. **Post Financial Voucher**
    - *Technical Key*: `ledger.vouchers.create` | *Badge*: 🔴 Financial
    - *What this allows*: Post direct expense vouchers (e.g., office supplies, diesel fuel, tea) or miscellaneous income vouchers (scrap, interest).
60. **Edit Financial Voucher**
    - *Technical Key*: `ledger.vouchers.edit` | *Badge*: 🔴 Financial
    - *What this allows*: Correct voucher narration, category, or payment mode references on non-reconciled transactions.
61. **Reverse Financial Voucher**
    - *Technical Key*: `ledger.vouchers.reverse` | *Badge*: 🟣 Destructive
    - *What this allows*: Post an offsetting contra-reversal entry in the Daily Ledger, canceling the voucher and restoring Payment Account balances.
    - ⚠️ *Financial Warning: Reverses a confirmed financial voucher.*
62. **View Payment Accounts & Balances**
    - *Technical Key*: `ledger.accounts.view` | *Badge*: 🔴 Financial
    - *What this allows*: View list of company bank accounts, cash registers, and digital wallets with current closing balances.
63. **Manage Bank Accounts & Opening Balances**
    - *Technical Key*: `ledger.accounts.manage` | *Badge*: 🟡 Sensitive
    - *What this allows*: Add new bank accounts, edit account numbers, bank branches, and configure initial opening balance baselines.
    - ⚠️ *Admin Warning: Governs baseline accounting records. Denied to standard accountants.*
64. **Transfer Liquidity Between Accounts**
    - *Technical Key*: `ledger.transfers.create` | *Badge*: 🔴 Financial
    - *What this allows*: Record contra fund transfers between company accounts (e.g., cash withdrawal from SBI bank to Petty Cash vault).
65. **Reconcile Daily Cash & Bank Books**
    - *Technical Key*: `ledger.reconciliation.perform` | *Badge*: 🔴 Financial
    - *What this allows*: Perform official daily cash count verification, bank statement matching, and lock transactions for the day.
66. **Force Balance Synchronization (CTE)**
    - *Technical Key*: `ledger.balance.recalculate` | *Badge*: 🟡 Sensitive
    - *What this allows*: Trigger full atomic recalculation of all payment account balances using the Central Transaction Engine.
67. **Export Ledger & Cash Books**
    - *Technical Key*: `ledger.reports.export` | *Badge*: 🔴 Financial
    - *What this allows*: Export Daily Ledger journals, cash books, and voucher registers to official PDF or Excel spreadsheets.

---

### Group 8: Settings & Master Configuration (14 Capabilities)

68. **View Organization Profile**
    - *Technical Key*: `settings.organisation.view` | *Badge*: 🟡 Sensitive
    - *What this allows*: View enterprise corporate information, legal registration numbers, and group branding.
69. **Manage Organization Settings**
    - *Technical Key*: `settings.organisation.manage` | *Badge*: 🟡 Sensitive
    - *What this allows*: Update corporate details, corporate headquarters address, billing preferences, and master defaults.
70. **View Mill Branches**
    - *Technical Key*: `settings.companies.view` | *Badge*: 🟢 Operational
    - *What this allows*: View operating mill factories, branch codes, addresses, GSTIN numbers, and factory licenses.
71. **Provision New Mill Company**
    - *Technical Key*: `settings.companies.create` | *Badge*: 🟡 Sensitive
    - *What this allows*: Provision a new manufacturing factory or branch operating entity under the enterprise organization.
72. **Manage Mill Company Profile**
    - *Technical Key*: `settings.companies.manage` | *Badge*: 🟡 Sensitive
    - *What this allows*: Update mill details, factory licenses, GSTIN registrations, and company operational parameters.
73. **View User Accounts Directory**
    - *Technical Key*: `settings.users.view` | *Badge*: 🟡 Sensitive
    - *What this allows*: View system user profiles, usernames, active login statuses, and assigned mill branches.
74. **Add New System User**
    - *Technical Key*: `settings.users.create` | *Badge*: 🟡 Sensitive
    - *What this allows*: Create new user accounts and configure username, email, phone number, and default mill company.
75. **Edit User Credentials & Reset Password**
    - *Technical Key*: `settings.users.edit` | *Badge*: 🟡 Sensitive
    - *What this allows*: Update user profile information, reset forgotten passwords, and toggle active/inactive account status.
76. **Assign or Change User Roles**
    - *Technical Key*: `settings.users.assign_role` | *Badge*: 🟡 Sensitive
    - *What this allows*: Assign or change user role designations (e.g., promote to Accountant, Manager, or Supervisor).
    - ⚠️ *Security Notice: Governs who can assign access to staff members.*
77. **Deactivate / Delete User**
    - *Technical Key*: `settings.users.delete` | *Badge*: 🟣 Destructive
    - *What this allows*: Permanently remove or deactivate user login credentials from the system.
78. **View Roles & Permission Matrix**
    - *Technical Key*: `settings.roles.view` | *Badge*: 🟡 Sensitive
    - *What this allows*: Inspect system roles, role descriptions, and their configured permission matrices.
79. **Manage Roles & Permission Toggles**
    - *Technical Key*: `settings.roles.manage` | *Badge*: 🟡 Sensitive
    - *What this allows*: Create custom roles, rename roles, and toggle capability checkboxes in the permission matrix.
    - ⚠️ *Admin Warning: Governs the security access rules for the entire company.*
80. **View Dropdown Lookups & Units**
    - *Technical Key*: `settings.lookups.view` | *Badge*: 🟢 Operational
    - *What this allows*: View master lookup categories (departments, payment modes, vehicle types) and measurement units (`KG`, `Tonne`).
81. **Manage Lookups & Conversion Ratios**
    - *Technical Key*: `settings.lookups.manage` | *Badge*: 🟡 Sensitive
    - *What this allows*: Add, edit, or delete master dropdown options, measurement units, and inventory unit conversion ratios.

---

### Group 9: Analytics & System Administration (7 Capabilities)

82. **View Executive Dashboard & KPIs**
    - *Technical Key*: `system.dashboard.view` | *Badge*: 🟢 Operational
    - *What this allows*: Access executive summary KPI cards, cash-in-hand totals, daily production charts, and sales overview.
83. **View Analytical Business Reports**
    - *Technical Key*: `system.reports.view` | *Badge*: 🟢 Operational
    - *What this allows*: View operational and management reports across procurement, sales, stock, labor productivity, and financial summaries.
84. **Export Management Reports**
    - *Technical Key*: `system.reports.export` | *Badge*: 🟢 Operational
    - *What this allows*: Export management reports, financial summaries, and tax sheets to official PDF or Excel files.
85. **View System Audit Logs**
    - *Technical Key*: `system.audit.view` | *Badge*: 🟡 Sensitive
    - *What this allows*: Inspect system-wide audit logs: user action timestamps, IP addresses, affected records, and before/after values.
86. **Export Security Audit Trail**
    - *Technical Key*: `system.audit.export` | *Badge*: 🟡 Sensitive
    - *What this allows*: Export security audit trails and administrative change logs for compliance reviews.
87. **Create Database Snapshot Backup**
    - *Technical Key*: `system.database.backup` | *Badge*: 🟡 Sensitive
    - *What this allows*: Generate an encrypted snapshot backup of the operational MariaDB cloud database.
88. **Restore Database Snapshot**
    - *Technical Key*: `system.database.restore` | *Badge*: 🟣 Destructive
    - *What this allows*: Restore database state from an encrypted backup snapshot.
    - ⚠️ *High Risk Warning: Strictly restricted to platform SuperAdmin. Replaces live operational database state.*
