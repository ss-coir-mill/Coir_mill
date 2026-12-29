"""
Central Permission Registry for SSMS Account Manager
====================================================
The authoritative single source of truth for all protected features, screens, tabs,
and actions across the application.

Guarantees:
1. Complete coverage across all 9 core modules (88 atomic business capabilities).
2. Standardized action taxonomy (5 CRUD verbs + 4 Domain verbs).
3. Plain-English metadata (names, screens, tabs, descriptions) for non-technical admins.
4. Additive preservation of existing database records and role mappings.
5. Role preset definitions for the 8 standard system roles.
"""

from dataclasses import dataclass, asdict
from typing import List, Dict, Optional, Tuple, Set
import datetime
from sqlalchemy.orm import Session
from sqlalchemy import text


@dataclass(frozen=True)
class PermissionDef:
    code: str
    name: str
    module: str
    screen: str
    tab_name: str
    action: str
    description: str
    scope: str = "company"  # system, organisation, company
    is_active: bool = True
    category: Optional[str] = None


# ─────────────────────────────────────────────────────────────────────────────
# Master Catalog of All 88 Application Permissions
# ─────────────────────────────────────────────────────────────────────────────
MASTER_PERMISSIONS: List[PermissionDef] = [
    # ── Group 1: HR & Labour Management (16 Permissions) ─────────────────────
    PermissionDef(
        code="hr.employees.view",
        name="View Employee Directory",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="view",
        description="View employee list, designations, emergency contacts, and employment statuses.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.create",
        name="Add Employee",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="create",
        description="Onboard new factory workers, assign wage types (Monthly, Daily, Piece-Rate), and set base pay rates.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.edit",
        name="Edit Employee Details",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="edit",
        description="Update worker personal details, designation, wage rates, and contact info.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.delete",
        name="Delete / Deactivate Employee",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="delete",
        description="Permanently remove or archive employee records from the active company directory.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.configure_compensation",
        name="Configure Working Hours & Salary",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="configure_compensation",
        description="Configure employee daily working hours, wage type, and base salary rates.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.override_conversion_rate",
        name="Override Conversion Rate",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="override_conversion_rate",
        description="Manually override the auto-calculated hourly Conversion Rate (Permission Rate) for employees.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.reports.view",
        name="View Employee Consolidated Reports",
        module="hr",
        screen="Employees",
        tab_name="Employee Reports",
        action="view",
        description="View consolidated Attendance & Permissions, Job Work, Advances, and Payroll History reports inside Employee Details.",
        scope="company",
    ),
    PermissionDef(
        code="hr.attendance.view",
        name="View Attendance Calendar",
        module="hr",
        screen="Attendance",
        tab_name="Attendance Calendar",
        action="view",
        description="Inspect daily, weekly, and monthly employee attendance matrix, overtime totals, and shift summaries.",
        scope="company",
    ),
    PermissionDef(
        code="hr.attendance.mark",
        name="Mark Daily Attendance",
        module="hr",
        screen="Attendance",
        tab_name="Attendance Calendar",
        action="edit",
        description="Record daily worker presence, absent status, half-days, and working hours on shift.",
        scope="company",
    ),
    PermissionDef(
        code="hr.attendance.permission_entry",
        name="Manage Attendance Permission Hours",
        module="hr",
        screen="Attendance",
        tab_name="Attendance Calendar",
        action="permission_entry",
        description="Enter or modify employee permission hours and permission deduction reasons on attendance records.",
        scope="company",
    ),
    PermissionDef(
        code="hr.attendance.adjust_salary",
        name="Adjust Daily Attendance Salary",
        module="hr",
        screen="Attendance",
        tab_name="Attendance Calendar",
        action="adjust_salary",
        description="Apply positive or negative manual daily salary adjustments with reason notes on attendance records.",
        scope="company",
    ),
    PermissionDef(
        code="hr.holidays.view",
        name="View Holidays",
        module="hr",
        screen="Attendance",
        tab_name="Holiday Management",
        action="view",
        description="View configured organization-wide and company-level holidays on the Attendance calendar and Holiday list.",
        scope="company",
    ),
    PermissionDef(
        code="hr.holidays.create",
        name="Add Holiday",
        module="hr",
        screen="Attendance",
        tab_name="Holiday Management",
        action="create",
        description="Create organization-wide or company-level holidays.",
        scope="company",
    ),
    PermissionDef(
        code="hr.holidays.edit",
        name="Edit Holiday",
        module="hr",
        screen="Attendance",
        tab_name="Holiday Management",
        action="edit",
        description="Modify existing holiday dates, names, descriptions, and scopes.",
        scope="company",
    ),
    PermissionDef(
        code="hr.holidays.delete",
        name="Delete Holiday",
        module="hr",
        screen="Attendance",
        tab_name="Holiday Management",
        action="delete",
        description="Remove configured holidays from the calendar.",
        scope="company",
    ),
    PermissionDef(
        code="hr.job_work.view",
        name="View Job Work Logs",
        module="hr",
        screen="Job Work",
        tab_name="Piece-Rate Production",
        action="view",
        description="Inspect daily piece-rate production tickets, worker allocations, completed unit counts, and date histories.",
        scope="company",
    ),
    PermissionDef(
        code="hr.job_work.create",
        name="Record Job Work Entry",
        module="hr",
        screen="Job Work",
        tab_name="Piece-Rate Production",
        action="create",
        description="Log piece-rate units produced per worker (bundles of fiber pressed, pith blocks formed) and unit rates.",
        scope="company",
    ),
    PermissionDef(
        code="hr.job_work.edit",
        name="Edit Job Work Entry",
        module="hr",
        screen="Job Work",
        tab_name="Piece-Rate Production",
        action="edit",
        description="Correct unit counts, assigned worker names, or piece rates before monthly payroll processing.",
        scope="company",
    ),
    PermissionDef(
        code="hr.job_work.delete",
        name="Delete Job Work Entry",
        module="hr",
        screen="Job Work",
        tab_name="Piece-Rate Production",
        action="delete",
        description="Delete inaccurate or duplicate piece-rate work tickets.",
        scope="company",
    ),
    PermissionDef(
        code="hr.advances.view",
        name="View Salary Advances",
        module="hr",
        screen="Advances",
        tab_name="Salary Advances",
        action="view",
        description="View employee loan records, disbursed amounts, monthly recovery installments, and remaining balances.",
        scope="company",
    ),
    PermissionDef(
        code="hr.advances.create",
        name="Record Advance Request",
        module="hr",
        screen="Advances",
        tab_name="Salary Advances",
        action="create",
        description="Record an employee loan application and configure repayment installment terms.",
        scope="company",
    ),
    PermissionDef(
        code="hr.advances.disburse",
        name="Disburse Salary Advance Funds",
        module="hr",
        screen="Advances",
        tab_name="Salary Advances",
        action="disburse",
        description="Approve and release loan cash/bank funds to worker, debiting Payment Account and posting Daily Ledger expense.",
        scope="company",
    ),
    PermissionDef(
        code="hr.advances.delete",
        name="Delete Employee Account Ledger / Advance",
        module="hr",
        screen="Advances",
        tab_name="Salary Advances",
        action="delete",
        description="Delete eligible employee advance or account ledger detail entries and update advance balances safely.",
        scope="company",
    ),
    PermissionDef(
        code="hr.payroll.view",
        name="View Payroll Runs & Slips",
        module="hr",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="view",
        description="Inspect monthly payroll calculation sheets, worker gross earnings, advance deductions, and payslips.",
        scope="company",
    ),
    PermissionDef(
        code="hr.payroll.calculate",
        name="Calculate Monthly Payroll",
        module="hr",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="calculate",
        description="Run wage compilation algorithm combining attendance, overtime, job work tickets, and advance deductions into draft wage sheets.",
        scope="company",
    ),
    PermissionDef(
        code="hr.payroll.disburse",
        name="Disburse Salary Payments",
        module="hr",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="disburse",
        description="Approve monthly payroll, execute bank transfers, clear monthly advance recovery balances, and post Daily Ledger salary expense vouchers.",
        scope="company",
    ),
    PermissionDef(
        code="hr.payroll.delete",
        name="Delete Payroll Record",
        module="hr",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="delete",
        description="Delete payroll records and cascade deletions/reversals to Employee Account Ledger and Daily Ledger entries.",
        scope="company",
    ),
    PermissionDef(
        code="hr.payroll.clear",
        name="Clear Payroll Data",
        module="hr",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="clear",
        description="Clear payroll history batches and reconcile associated Employee Account Ledger entries.",
        scope="company",
    ),

    # ── Group 2: Purchases & Raw Materials (8 Permissions) ───────────────────
    PermissionDef(
        code="purchases.vendors.view",
        name="View Vendor Directory",
        module="purchases",
        screen="Vendors",
        tab_name="Vendors Directory",
        action="view",
        description="View raw material suppliers, contact numbers, factory addresses, GSTIN, and accounts payable balances.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.vendors.create",
        name="Add Supplier",
        module="purchases",
        screen="Vendors",
        tab_name="Vendors Directory",
        action="create",
        description="Register new coconut husk suppliers, chemical vendors, and packaging suppliers.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.vendors.edit",
        name="Edit Supplier Details & Terms",
        module="purchases",
        screen="Vendors",
        tab_name="Vendors Directory",
        action="edit",
        description="Update supplier addresses, bank account numbers, credit terms, and GST details.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.vendors.delete",
        name="Delete Vendor Record",
        module="purchases",
        screen="Vendors",
        tab_name="Vendors Directory",
        action="delete",
        description="Delete unused supplier / vendor directory records.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.orders.view",
        name="View Purchase Inward Orders",
        module="purchases",
        screen="Purchases",
        tab_name="Purchase Orders",
        action="view",
        description="View raw material purchase history, inward truck records, weighbridge slips, and husk counts.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.orders.create",
        name="Record Raw Material Purchase",
        module="purchases",
        screen="Purchases",
        tab_name="Purchase Orders",
        action="create",
        description="Log incoming truckload of husks, fiber, or chemicals, automatically increasing raw material inventory stocks.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.orders.edit",
        name="Edit Purchase Order",
        module="purchases",
        screen="Purchases",
        tab_name="Purchase Orders",
        action="edit",
        description="Correct purchase quantities, vehicle numbers, or inward rates before payment settlement.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.orders.cancel",
        name="Cancel / Reverse Purchase Order",
        module="purchases",
        screen="Purchases",
        tab_name="Purchase Orders",
        action="delete",
        description="Cancel a purchase order, automatically reversing inventory stock additions and voiding supplier liabilities.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.payments.disburse",
        name="Disburse Vendor Payment",
        module="purchases",
        screen="Purchases",
        tab_name="Purchase Payments",
        action="disburse",
        description="Release individual and bulk payments to suppliers, debiting company Payment Account and creating Daily Ledger expense entry.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.invoices.view",
        name="View Purchase Invoices & PDFs",
        module="purchases",
        screen="Purchase Invoices",
        tab_name="Purchases Invoices",
        action="view",
        description="View purchase invoices, item breakups, freight & transport charges, payment history, and PDF prints.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.invoices.create",
        name="Create Purchase Invoice",
        module="purchases",
        screen="Purchase Invoices",
        tab_name="Purchases Invoices",
        action="create",
        description="Generate Purchase Invoices linked to inward purchases.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.invoices.edit",
        name="Edit Purchase Invoice",
        module="purchases",
        screen="Purchase Invoices",
        tab_name="Purchases Invoices",
        action="edit",
        description="Edit Purchase Invoice details, freight paid by, delivery details, items, and remarks.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.invoices.delete",
        name="Delete Purchase Invoice",
        module="purchases",
        screen="Purchase Invoices",
        tab_name="Purchases Invoices",
        action="delete",
        description="Delete Purchase Invoices and clean up associated ledger/payment allocations safely.",
        scope="company",
    ),

    # ── Group 3: Sales, Dispatch & Billing (8 Permissions) ───────────────────
    PermissionDef(
        code="sales.customers.view",
        name="View Customer Directory",
        module="sales",
        screen="Customers",
        tab_name="Customers Directory",
        action="view",
        description="View buyer directory, contact persons, delivery addresses, GSTIN, and outstanding receivable balances.",
        scope="company",
    ),
    PermissionDef(
        code="sales.customers.create",
        name="Add Customer",
        module="sales",
        screen="Customers",
        tab_name="Customers Directory",
        action="create",
        description="Onboard new customer accounts, wholesale dealers, and commercial clients.",
        scope="company",
    ),
    PermissionDef(
        code="sales.customers.edit",
        name="Edit Customer Details & Credit Limits",
        module="sales",
        screen="Customers",
        tab_name="Customers Directory",
        action="edit",
        description="Update customer contact details, tax numbers, and approved credit limits.",
        scope="company",
    ),
    PermissionDef(
        code="sales.customers.delete",
        name="Delete Customer Record",
        module="sales",
        screen="Customers",
        tab_name="Customers Directory",
        action="delete",
        description="Delete unused customer / client directory records.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoices.view",
        name="View Sales Invoices & Orders",
        module="sales",
        screen="Invoicing",
        tab_name="Sales Invoices",
        action="view",
        description="Inspect finished goods sales invoices, customer dispatch notes, tax amounts, and billing histories.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoices.create",
        name="Create Sales Invoice & Dispatch",
        module="sales",
        screen="Invoicing",
        tab_name="Sales Invoices",
        action="create",
        description="Generate sales invoice, record dispatch of finished goods (fiber bales, pith blocks), automatically deducting warehouse stock.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoices.edit",
        name="Edit Sales Invoice",
        module="sales",
        screen="Invoicing",
        tab_name="Sales Invoices",
        action="edit",
        description="Correct line items, prices, discounts, or transport details on unpaid sales bills.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoices.cancel",
        name="Cancel Sales Invoice / Issue Credit Note",
        module="sales",
        screen="Invoicing",
        tab_name="Sales Invoices",
        action="delete",
        description="Cancel an invoice, returning dispatched finished goods to warehouse stock and voiding customer receivable debt.",
        scope="company",
    ),
    PermissionDef(
        code="sales.receipts.collect",
        name="Collect Customer Payment Receipt",
        module="sales",
        screen="Invoicing",
        tab_name="Customer Receipts",
        action="disburse",
        description="Record incoming payments from customers, crediting company Payment Account and posting Daily Ledger income.",
        scope="company",
    ),

    # ── Group 4: Inventory & Warehouse (7 Permissions) ───────────────────────
    PermissionDef(
        code="inventory.stock.view",
        name="View Real-Time Stock Balances",
        module="inventory",
        screen="Stock Summary",
        tab_name="Warehouse Stock",
        action="view",
        description="Inspect real-time stock quantities of raw husks, fiber bales, pith blocks, and curled rope across all godowns.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.items.manage",
        name="Manage Inventory Item Master",
        module="inventory",
        screen="Items Catalog",
        tab_name="Item Master",
        action="manage",
        description="Create and configure inventory items, SKU codes, minimum reorder thresholds, and measurement units.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.movements.view",
        name="View Stock Movement Ledger",
        module="inventory",
        screen="Movements",
        tab_name="Stock Movements",
        action="view",
        description="Audit chronological stock movements: purchases inward, production consumption, sales dispatch, and transfers.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.adjustments.view",
        name="View Stock Adjustment History",
        module="inventory",
        screen="Adjustments",
        tab_name="Stock Adjustments",
        action="view",
        description="Inspect historical physical count adjustments, drying shrinkage logs, and variance explanations.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.adjustments.create",
        name="Record Stock Adjustment",
        module="inventory",
        screen="Adjustments",
        tab_name="Stock Adjustments",
        action="create",
        description="Adjust physical inventory quantities due to physical count variances, drying shrinkage, weather damage, or theft.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.transfers.manage",
        name="Manage Inter-Branch Transfers",
        module="inventory",
        screen="Transfers",
        tab_name="Stock Transfers",
        action="manage",
        description="Dispatch and receive raw materials and finished goods between different company branches or warehouse locations.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.valuation.view",
        name="View Financial Stock Valuation",
        module="inventory",
        screen="Valuation",
        tab_name="Stock Valuation",
        action="view",
        description="Access monetary inventory valuation reports based on weighted average procurement cost.",
        scope="company",
    ),

    # ── Group 5: Production & Manufacturing (5 Permissions) ───────────────────
    PermissionDef(
        code="production.logs.view",
        name="View Daily Production Yield Logs",
        module="production",
        screen="Daily Processing",
        tab_name="Production Batches",
        action="view",
        description="View daily defibering, baling, and briquetting batch yields, machine run hours, and shift output.",
        scope="company",
    ),
    PermissionDef(
        code="production.logs.create",
        name="Record Daily Processing Batch",
        module="production",
        screen="Daily Processing",
        tab_name="Production Batches",
        action="create",
        description="Log daily production runs, automatically deducting input raw husks and adding finished fiber bales and pith blocks to stock.",
        scope="company",
    ),
    PermissionDef(
        code="production.logs.edit",
        name="Edit Production Batch Entry",
        module="production",
        screen="Daily Processing",
        tab_name="Production Batches",
        action="edit",
        description="Correct batch input counts, machine hours, labor counts, or scrap percentages.",
        scope="company",
    ),
    PermissionDef(
        code="production.logs.delete",
        name="Delete Production Batch Entry",
        module="production",
        screen="Daily Processing",
        tab_name="Production Batches",
        action="delete",
        description="Delete an inaccurate batch production entry, automatically reversing warehouse stock additions and deductions.",
        scope="company",
    ),
    PermissionDef(
        code="production.reports.view",
        name="View Yield & Wastage Analytics",
        module="production",
        screen="Production Reports",
        tab_name="Yield Analytics",
        action="view",
        description="Analyze conversion efficiency: husk-to-fiber yield ratios, pith extraction percentages, dust wastage, and plant throughput.",
        scope="company",
    ),

    # ── Group 6: Universal Asset Management (13 Permissions) ─────────────────
    PermissionDef(
        code="assets.registry.view",
        name="View Plant Asset Register",
        module="assets",
        screen="Asset Register",
        tab_name="Asset Master",
        action="view",
        description="View list of all machinery (defibering units, baling presses), vehicles (tractors, trucks), and electrical tools.",
        scope="company",
    ),
    PermissionDef(
        code="assets.registry.create",
        name="Register New Asset",
        module="assets",
        screen="Asset Register",
        tab_name="Asset Master",
        action="create",
        description="Onboard new machinery or vehicles, recording serial numbers, purchase dates, costs, and category-specific dynamic fields.",
        scope="company",
    ),
    PermissionDef(
        code="assets.registry.edit",
        name="Edit Asset Details",
        module="assets",
        screen="Asset Register",
        tab_name="Asset Master",
        action="edit",
        description="Update machine specifications, department assignments, operational status, and dynamic field values.",
        scope="company",
    ),
    PermissionDef(
        code="assets.registry.delete",
        name="Decommission / Retire Asset",
        module="assets",
        screen="Asset Register",
        tab_name="Asset Master",
        action="delete",
        description="Retire, scrap, or permanently remove machinery and vehicles from the active plant register.",
        scope="company",
    ),
    PermissionDef(
        code="assets.registry.view_details",
        name="View Asset Details",
        module="assets",
        screen="Asset Register",
        tab_name="Asset Master",
        action="view_details",
        description="Inspect full Asset 360 profile, custom/default field values, maintenance history, and attached documents.",
        scope="company",
    ),
    PermissionDef(
        code="assets.config.view",
        name="View Dynamic Category Schemas",
        module="assets",
        screen="Category Config",
        tab_name="Category Fields",
        action="view",
        description="Inspect asset categories, dynamic fields, document expiry tracking rules, and maintenance schemas.",
        scope="company",
    ),
    PermissionDef(
        code="assets.config.create",
        name="Add Asset Category",
        module="assets",
        screen="Asset Categories",
        tab_name="Asset Configuration",
        action="create",
        description="Create asset categories with core/custom date expiry options and document expiry tracking rules.",
        scope="company",
    ),
    PermissionDef(
        code="assets.config.manage",
        name="Configure Dynamic Category Schemas",
        module="assets",
        screen="Category Config",
        tab_name="Category Fields",
        action="manage",
        description="Edit asset categories, custom/core fields (including Expiry Date option), document expiry rules, and admin-protection flags.",
        scope="company",
    ),
    PermissionDef(
        code="assets.config.status",
        name="Activate / Deactivate Asset Category",
        module="assets",
        screen="Asset Categories",
        tab_name="Asset Configuration",
        action="status",
        description="Toggle active/inactive status of asset categories in Asset Configuration.",
        scope="company",
    ),
    PermissionDef(
        code="assets.config.delete",
        name="Delete Asset Category",
        module="assets",
        screen="Asset Categories",
        tab_name="Asset Configuration",
        action="delete",
        description="Delete or archive unused asset categories.",
        scope="company",
    ),
    PermissionDef(
        code="assets.lookup.view",
        name="View Field Lookups",
        module="assets",
        screen="Field Lookup",
        tab_name="Asset Configuration",
        action="view",
        description="View Central Field Lookup catalog (Default Core and Custom/Suggestion fields including Expiry Date indicators).",
        scope="company",
    ),
    PermissionDef(
        code="assets.lookup.create",
        name="Add Custom / Core Field Lookup",
        module="assets",
        screen="Field Lookup",
        tab_name="Asset Configuration",
        action="create",
        description="Add custom or core fields to Central Field Lookup including Indicates Expiry Date options.",
        scope="company",
    ),
    PermissionDef(
        code="assets.lookup.edit",
        name="Edit Custom / Core Field Lookup",
        module="assets",
        screen="Field Lookup",
        tab_name="Asset Configuration",
        action="edit",
        description="Edit custom or default core lookup field labels, requirements, and Indicates Expiry Date options.",
        scope="company",
    ),
    PermissionDef(
        code="assets.lookup.status",
        name="Activate / Deactivate Field Lookup",
        module="assets",
        screen="Field Lookup",
        tab_name="Asset Configuration",
        action="status",
        description="Toggle active/inactive status of custom lookup fields.",
        scope="company",
    ),
    PermissionDef(
        code="assets.maintenance.view",
        name="View Maintenance Records & History",
        module="assets",
        screen="Maintenance",
        tab_name="Service Logs",
        action="view",
        description="View scheduled servicing tickets, breakdown repairs, technician reports, and maintenance cost histories.",
        scope="company",
    ),
    PermissionDef(
        code="assets.maintenance.create",
        name="Log Maintenance Ticket & Services",
        module="assets",
        screen="Maintenance",
        tab_name="Service Logs",
        action="create",
        description="Record machine servicing date, technician, odometer/run hours, service items (spare parts, grease), and incidentals.",
        scope="company",
    ),
    PermissionDef(
        code="assets.maintenance.edit",
        name="Edit Maintenance Ticket",
        module="assets",
        screen="Maintenance",
        tab_name="Service Logs",
        action="edit",
        description="Update maintenance service items, parts costs, or repair notes prior to financial payment settlement.",
        scope="company",
    ),
    PermissionDef(
        code="assets.maintenance.delete",
        name="Delete Maintenance Record",
        module="assets",
        screen="Maintenance",
        tab_name="Service Logs",
        action="delete",
        description="Delete maintenance logs and reverse associated ledger items.",
        scope="company",
    ),
    PermissionDef(
        code="assets.maintenance.pay",
        name="Pay Maintenance Bills",
        module="assets",
        screen="Maintenance",
        tab_name="Maintenance Payments",
        action="disburse",
        description="Settle machine repair bills, creating an Asset Maintenance expense entry in Daily Ledger and debiting Payment Account.",
        scope="company",
    ),
    PermissionDef(
        code="assets.documents.view",
        name="View Asset Documents & Bills",
        module="assets",
        screen="Documents",
        tab_name="Asset Documents",
        action="view",
        description="Inspect and download attached vehicle RC books, machine warranties, service invoices, and insurance certificates.",
        scope="company",
    ),
    PermissionDef(
        code="assets.documents.upload",
        name="Upload Compliance / Service Document",
        module="assets",
        screen="Documents",
        tab_name="Asset Documents",
        action="create",
        description="Attach PDF or image copies of repair bills, RC books, warranty cards, or statutory fitness certificates to an asset.",
        scope="company",
    ),
    PermissionDef(
        code="assets.documents.delete",
        name="Delete Asset Document",
        module="assets",
        screen="Documents",
        tab_name="Asset Documents",
        action="delete",
        description="Permanently delete attached compliance, insurance, or repair invoice documents.",
        scope="company",
    ),
    PermissionDef(
        code="assets.overview.view",
        name="View Asset Overview & Metrics",
        module="assets",
        screen="Overview",
        tab_name="Overview",
        action="view",
        description="View Asset Management Overview metrics, valuation totals, and category distribution.",
        scope="company",
    ),
    PermissionDef(
        code="assets.reminders.view",
        name="View Statutory Compliance Reminders",
        module="assets",
        screen="Overview",
        tab_name="Compliance Reminders",
        action="view",
        description="View upcoming and overdue scheduled maintenance and statutory document compliance reminders.",
        scope="company",
    ),
    PermissionDef(
        code="assets.expiry_notifications.view",
        name="View Home/Dashboard Expiry Date Notifications",
        module="assets",
        screen="Dashboard & Overview",
        tab_name="Expiry Notifications",
        action="view",
        description="View Home/Dashboard and Asset Overview expiry notifications (1 month, 15 days, 7 days, 3/2/1 days before, expiry day, and expired) for documents and expiry-marked date fields.",
        scope="company",
    ),
    PermissionDef(
        code="assets.reports.export",
        name="Export Asset Register Report",
        module="assets",
        screen="Overview",
        tab_name="Asset Reports",
        action="export",
        description="Export asset register and valuation summaries to CSV.",
        scope="company",
    ),

    # ── Group 7: Treasury & Daily Ledger (10 Permissions) ────────────────────
    PermissionDef(
        code="ledger.daily.view",
        name="View Daily Ledger & Cash Book",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Daily Journal",
        action="view",
        description="View chronological cash and bank journal transactions, opening balances, running balances, and daily closing totals.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.vouchers.view",
        name="View Transaction Details",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Financial Vouchers",
        action="view",
        description="Inspect detailed breakdowns, references, and audit details of individual Daily Ledger entries.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.vouchers.create",
        name="Post Financial Voucher",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Financial Vouchers",
        action="create",
        description="Post direct expense vouchers (supplies, diesel fuel) or miscellaneous income vouchers (scrap, recovery).",
        scope="company",
    ),
    PermissionDef(
        code="ledger.vouchers.edit",
        name="Edit Financial Voucher",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Financial Vouchers",
        action="edit",
        description="Correct voucher narration, category, or payment mode references on non-reconciled transactions.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.vouchers.reverse",
        name="Reverse Financial Voucher",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Financial Vouchers",
        action="delete",
        description="Post an offsetting contra-reversal entry in Daily Ledger, canceling the voucher and restoring Payment Account balances.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.view",
        name="View Payment Accounts & Balances",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Cash & Bank Accounts",
        action="view",
        description="View list of company bank accounts, cash registers, and digital wallets with current closing balances.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.create",
        name="Add Payment Account",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Cash & Bank Accounts",
        action="create",
        description="Create new company bank accounts, cash registers, or digital wallets.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.manage",
        name="Manage Bank Accounts & Opening Balances",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Cash & Bank Accounts",
        action="manage",
        description="Add new bank accounts, edit account numbers, bank branches, and configure initial opening balance baselines.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.set_default",
        name="Set Default Payment Account",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Cash & Bank Accounts",
        action="manage",
        description="Designate or change the company Default Payment Account used across transactions and Daily Ledger balance view.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.delete",
        name="Delete Payment Account",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Cash & Bank Accounts",
        action="delete",
        description="Remove or deactivate a Payment Account while preserving historical ledger records.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.transfers.create",
        name="Transfer Liquidity Between Accounts",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Account Transfers",
        action="disburse",
        description="Record contra fund transfers between company accounts (e.g., bank withdrawal to Petty Cash vault).",
        scope="company",
    ),
    PermissionDef(
        code="ledger.intercompany.transfer",
        name="Transaction Between Companies",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Inter-Company Transfer",
        action="transfer",
        description="Transfer funds from this company's payment account to another company within the same organization without exposing receiving account balances or confidential details.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.reconciliation.perform",
        name="Reconcile Daily Cash & Bank Books",
        module="ledger",
        screen="Reconciliation",
        tab_name="Book Closing",
        action="reconcile",
        description="Perform official daily cash count verification, bank statement matching, and lock transactions for the day.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.balance.recalculate",
        name="Force Balance Synchronization (CTE)",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Central Transaction Engine",
        action="manage",
        description="Trigger full atomic recalculation of all payment account balances using the Central Transaction Engine.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.reports.export",
        name="Export Ledger & Cash Books",
        module="ledger",
        screen="Reports",
        tab_name="Ledger Statements",
        action="export",
        description="Export Daily Ledger journals, cash books, and voucher registers to official PDF or Excel spreadsheets.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.periods.view",
        name="View Financial Periods & Opening/Closing Balances",
        module="ledger",
        screen="Financial Periods",
        tab_name="Opening & Closing Balances",
        action="view",
        description="View company Financial Periods, entity-wise Opening Balances, Closing Balances, As-Of balances, and statement ledgers across Employee Advance, Clients, Vendors & Payment Accounts.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.periods.manage",
        name="Manage Financial Periods & Initial Opening Balances",
        module="ledger",
        screen="Financial Periods",
        tab_name="Opening & Closing Balances",
        action="manage",
        description="Create Financial Periods, configure initial Opening Balances, and trigger downstream period balance recalculations.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.periods.close",
        name="Close Financial Period & Carry Forward",
        module="ledger",
        screen="Financial Periods",
        tab_name="Opening & Closing Balances",
        action="manage",
        description="Close an open Financial Period, snapshot verified closing balances, and automatically carry forward opening balances into the next period.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.periods.reopen",
        name="Reopen Closed Period & Adjust Opening Balances",
        module="ledger",
        screen="Financial Periods",
        tab_name="Opening & Closing Balances",
        action="manage",
        description="Reopen Closed financial periods with audit reason and perform controlled historical opening balance adjustments.",
        scope="company",
    ),

    # ── Group 8: Settings & Master Configuration (14 Permissions) ────────────
    PermissionDef(
        code="settings.organisation.view",
        name="View Organization Profile",
        module="settings",
        screen="Organization",
        tab_name="Enterprise Settings",
        action="view",
        description="View enterprise corporate information, legal registration numbers, and group branding.",
        scope="organisation",
    ),
    PermissionDef(
        code="settings.organisation.manage",
        name="Manage Organization Settings",
        module="settings",
        screen="Organization",
        tab_name="Enterprise Settings",
        action="manage",
        description="Update corporate details, corporate headquarters address, billing preferences, and master defaults.",
        scope="organisation",
    ),
    PermissionDef(
        code="settings.companies.view",
        name="View Operating Companies & Branches",
        module="settings",
        screen="Companies",
        tab_name="Companies & Branches",
        action="view",
        description="View operating business entities, branch codes, addresses, GSTIN numbers, and operational licenses.",
        scope="company",
    ),
    PermissionDef(
        code="settings.companies.create",
        name="Provision New Operating Company",
        module="settings",
        screen="Companies",
        tab_name="Companies & Branches",
        action="create",
        description="Provision a new operating entity, facility, or branch under the enterprise organization.",
        scope="organisation",
    ),
    PermissionDef(
        code="settings.companies.manage",
        name="Manage Company Profile",
        module="settings",
        screen="Companies",
        tab_name="Companies & Branches",
        action="manage",
        description="Update company details, operational licenses, GSTIN registrations, and operational parameters.",
        scope="company",
    ),
    PermissionDef(
        code="settings.users.view",
        name="View User Accounts Directory",
        module="settings",
        screen="Users",
        tab_name="User Accounts",
        action="view",
        description="View system user profiles, usernames, active login statuses, and assigned company branches.",
        scope="company",
    ),
    PermissionDef(
        code="settings.users.create",
        name="Add New System User",
        module="settings",
        screen="Users",
        tab_name="User Accounts",
        action="create",
        description="Create new user accounts and configure username, email, phone number, and default operating company.",
        scope="company",
    ),
    PermissionDef(
        code="settings.users.edit",
        name="Edit User Credentials & Reset Password",
        module="settings",
        screen="Users",
        tab_name="User Accounts",
        action="edit",
        description="Update user profile information, reset forgotten passwords, and toggle active/inactive account status.",
        scope="company",
    ),
    PermissionDef(
        code="settings.users.assign_role",
        name="Assign or Change User Roles",
        module="settings",
        screen="Users",
        tab_name="Role Assignments",
        action="manage",
        description="Assign or change user role designations (e.g., promote to Accountant, Manager, or Supervisor).",
        scope="company",
    ),
    PermissionDef(
        code="settings.users.delete",
        name="Deactivate / Delete User",
        module="settings",
        screen="Users",
        tab_name="User Accounts",
        action="delete",
        description="Permanently remove or deactivate user login credentials from the system.",
        scope="company",
    ),
    PermissionDef(
        code="settings.roles.view",
        name="View Roles & Permission Matrix",
        module="settings",
        screen="Roles",
        tab_name="Role Permissions",
        action="view",
        description="Inspect system roles, role descriptions, and their configured permission matrices.",
        scope="company",
    ),
    PermissionDef(
        code="settings.roles.manage",
        name="Manage Roles & Permission Toggles",
        module="settings",
        screen="Roles",
        tab_name="Role Permissions",
        action="manage",
        description="Create custom roles, rename roles, and toggle capability checkboxes in the permission matrix.",
        scope="company",
    ),
    PermissionDef(
        code="settings.lookups.view",
        name="View Dropdown Lookups & Units",
        module="settings",
        screen="Lookups & Units",
        tab_name="Master Lookups",
        action="view",
        description="View master lookup categories (departments, payment modes, vehicle types) and measurement units (KG, Tonne).",
        scope="company",
    ),
    PermissionDef(
        code="settings.lookups.manage",
        name="Manage Lookups & Conversion Ratios",
        module="settings",
        screen="Lookups & Units",
        tab_name="Master Lookups",
        action="manage",
        description="Add, edit, or delete master dropdown options, measurement units, product sub-types, and inventory unit conversion ratios.",
        scope="company",
    ),
    PermissionDef(
        code="parties.other.view",
        name="View Other Parties Directory",
        module="settings",
        screen="Party Management",
        tab_name="Other Parties",
        action="view",
        description="View non-vendor, non-client counterparties (Other Parties) and their account balances.",
        scope="company",
    ),
    PermissionDef(
        code="parties.other.create",
        name="Add Other Party",
        module="settings",
        screen="Party Management",
        tab_name="Other Parties",
        action="create",
        description="Register new Other Parties with phone, address, bank, and UPI details.",
        scope="company",
    ),
    PermissionDef(
        code="parties.other.edit",
        name="Edit Other Party",
        module="settings",
        screen="Party Management",
        tab_name="Other Parties",
        action="edit",
        description="Update Other Party contact, address, bank, and UPI details.",
        scope="company",
    ),
    PermissionDef(
        code="parties.other.delete",
        name="Delete Other Party",
        module="settings",
        screen="Party Management",
        tab_name="Other Parties",
        action="delete",
        description="Delete unused Other Party records.",
        scope="company",
    ),
    PermissionDef(
        code="settings.preferences.view",
        name="View Format & Appearance Settings",
        module="settings",
        screen="Format & Appearance",
        tab_name="Format & Appearance",
        action="view",
        description="View organization Date, Time, Currency, Number, Font, Colour, Layout, and Theme format preferences.",
        scope="company",
    ),
    PermissionDef(
        code="settings.preferences.manage",
        name="Manage Format & Appearance Settings",
        module="settings",
        screen="Format & Appearance",
        tab_name="Format & Appearance",
        action="manage",
        description="Configure Date, Time, Currency, Number, Font, Colour, Layout, and Light/Dark Theme preferences for authorized organizations.",
        scope="company",
    ),
    PermissionDef(
        code="settings.notification_config.view",
        name="View Notification Action Configuration",
        module="settings",
        screen="Format & Appearance",
        tab_name="Notification Configuration",
        action="view",
        description="View module/action notification enable and disable settings.",
        scope="company",
    ),
    PermissionDef(
        code="settings.notification_config.manage",
        name="Manage Notification Action Configuration",
        module="settings",
        screen="Format & Appearance",
        tab_name="Notification Configuration",
        action="manage",
        description="Enable or disable notifications per module, section, action, expiry reminder, and app update.",
        scope="company",
    ),
    PermissionDef(
        code="settings.round_off.view",
        name="View Round-Off Settings",
        module="settings",
        screen="Format & Appearance",
        tab_name="Round-Off Settings",
        action="view",
        description="View Round-Off Mode, Precision (1s, 5s, 10s, Both 5s & 10s), and Rounding Method across Conversion Rate, Payroll, Purchases, and Sales.",
        scope="company",
    ),
    PermissionDef(
        code="settings.round_off.manage",
        name="Configure Round-Off Settings",
        module="settings",
        screen="Format & Appearance",
        tab_name="Round-Off Settings",
        action="manage",
        description="Configure independent Round-Off Mode, Precision, and Rounding Method rules for Conversion Rate, Permission Deduction, Final Net Salary, Purchase Total, and Sales Total.",
        scope="company",
    ),
    PermissionDef(
        code="settings.global_preferences.manage",
        name="Enforce Global Format & Appearance",
        module="settings",
        screen="Format & Appearance",
        tab_name="Global Format Defaults",
        action="manage",
        description="Configure or reset platform-wide Data & Currency Format and Appearance defaults applied across all organizations (Strictly SuperAdmin).",
        scope="system",
    ),
    PermissionDef(
        code="lookup.payment_account_type.view",
        name="View Payment Account Types",
        module="settings",
        screen="Finance",
        tab_name="Payment Account Types",
        action="view",
        description="View Payment Account Type lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.create",
        name="Add Payment Account Type",
        module="settings",
        screen="Finance",
        tab_name="Payment Account Types",
        action="create",
        description="Create new Payment Account Type lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.edit",
        name="Edit Payment Account Type",
        module="settings",
        screen="Finance",
        tab_name="Payment Account Types",
        action="edit",
        description="Update existing Payment Account Type lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.status",
        name="Activate / Deactivate Payment Account Type",
        module="settings",
        screen="Finance",
        tab_name="Payment Account Types",
        action="manage",
        description="Toggle Active or Inactive status on Payment Account Types.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.delete",
        name="Delete Payment Account Type",
        module="settings",
        screen="Finance",
        tab_name="Payment Account Types",
        action="delete",
        description="Delete unused Payment Account Type lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_mode.view",
        name="View Payment Modes",
        module="settings",
        screen="Finance",
        tab_name="Payment Modes",
        action="view",
        description="View Payment Mode lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_mode.create",
        name="Add Payment Mode",
        module="settings",
        screen="Finance",
        tab_name="Payment Modes",
        action="create",
        description="Create new Payment Mode lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_mode.edit",
        name="Edit Payment Mode",
        module="settings",
        screen="Finance",
        tab_name="Payment Modes",
        action="edit",
        description="Update existing Payment Mode lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_mode.status",
        name="Activate / Deactivate Payment Mode",
        module="settings",
        screen="Finance",
        tab_name="Payment Modes",
        action="manage",
        description="Toggle Active or Inactive status on Payment Modes.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_mode.delete",
        name="Delete Payment Mode",
        module="settings",
        screen="Finance",
        tab_name="Payment Modes",
        action="delete",
        description="Delete unused Payment Mode lookup options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_expense_category.view",
        name="View General Expense Categories",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Expense Categories",
        action="view",
        description="View lookup categories used for General Expense transactions in Daily Ledger.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_expense_category.create",
        name="Add General Expense Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Expense Categories",
        action="create",
        description="Create new General Expense category lookup values.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_expense_category.edit",
        name="Edit General Expense Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Expense Categories",
        action="edit",
        description="Rename or update General Expense category lookup values.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_expense_category.status",
        name="Activate / Deactivate General Expense Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Expense Categories",
        action="manage",
        description="Toggle Active or Inactive status on General Expense categories.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_expense_category.delete",
        name="Delete General Expense Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Expense Categories",
        action="delete",
        description="Delete unused General Expense category lookup values.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_income_category.view",
        name="View General Income Categories",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Income Categories",
        action="view",
        description="View lookup categories used for General Income transactions in Daily Ledger.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_income_category.create",
        name="Add General Income Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Income Categories",
        action="create",
        description="Create new General Income category lookup values.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_income_category.edit",
        name="Edit General Income Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Income Categories",
        action="edit",
        description="Rename or update General Income category lookup values.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_income_category.status",
        name="Activate / Deactivate General Income Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Income Categories",
        action="manage",
        description="Toggle Active or Inactive status on General Income categories.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general_income_category.delete",
        name="Delete General Income Category",
        module="settings",
        screen="Daily Ledger - General Transactions",
        tab_name="Income Categories",
        action="delete",
        description="Delete unused General Income category lookup values.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.view",
        name="View Job Work Types",
        module="settings",
        screen="HR & Payroll",
        tab_name="Job Work Types",
        action="view",
        description="View configured Job Work Types under Settings & Config -> HR & Payroll.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.create",
        name="Add Job Work Type",
        module="settings",
        screen="HR & Payroll",
        tab_name="Job Work Types",
        action="create",
        description="Create new Job Work Type definitions under HR & Payroll settings.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.edit",
        name="Edit Job Work Type",
        module="settings",
        screen="HR & Payroll",
        tab_name="Job Work Types",
        action="edit",
        description="Modify existing Job Work Type names and configurations.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.status",
        name="Activate / Deactivate Job Work Type",
        module="settings",
        screen="HR & Payroll",
        tab_name="Job Work Types",
        action="manage",
        description="Toggle Active or Inactive status on Job Work Types.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.delete",
        name="Delete Job Work Type",
        module="settings",
        screen="HR & Payroll",
        tab_name="Job Work Types",
        action="delete",
        description="Delete unused Job Work Type definitions.",
        scope="company",
    ),

    # ── Group 9: Analytics & System Administration (7 Permissions) ───────────
    PermissionDef(
        code="system.dashboard.view",
        name="View Executive Dashboard & KPIs",
        module="system",
        screen="Dashboard",
        tab_name="Executive Dashboard",
        action="view",
        description="Access executive summary KPI cards, cash-in-hand totals, daily production charts, and sales overview.",
        scope="company",
    ),
    PermissionDef(
        code="system.reports.view",
        name="View Analytical Business Reports",
        module="system",
        screen="Reports",
        tab_name="Management Reports",
        action="view",
        description="View operational and management reports across procurement, sales, stock, labor productivity, and financial summaries.",
        scope="company",
    ),
    PermissionDef(
        code="system.reports.export",
        name="Export Management Reports",
        module="system",
        screen="Reports",
        tab_name="Management Reports",
        action="export",
        description="Export management reports, financial summaries, and tax sheets to official PDF or Excel files.",
        scope="company",
    ),
    PermissionDef(
        code="system.audit.view",
        name="View System Audit Logs",
        module="system",
        screen="Audit Trail",
        tab_name="Security Audit",
        action="view",
        description="Inspect system-wide audit logs: user action timestamps, IP addresses, affected records, and before/after values.",
        scope="company",
    ),
    PermissionDef(
        code="system.audit.export",
        name="Export Security Audit Trail",
        module="system",
        screen="Audit Trail",
        tab_name="Security Audit",
        action="export",
        description="Export security audit trails and administrative change logs for compliance reviews.",
        scope="organisation",
    ),
    PermissionDef(
        code="system.recycle_bin.view",
        name="View Recycle Bin & Recovery History",
        module="system",
        screen="Audit Trail",
        tab_name="Recycle Bin",
        action="view",
        description="Inspect deleted, decommissioned, and reversed records staged in the safe Recycle Bin.",
        scope="company",
    ),
    PermissionDef(
        code="system.recycle_bin.restore",
        name="Restore Deleted Records",
        module="system",
        screen="Audit Trail",
        tab_name="Recycle Bin",
        action="manage",
        description="Safely restore deleted master or transactional records from the Recycle Bin preserving integrity and audit logs.",
        scope="company",
    ),
    PermissionDef(
        code="system.recycle_bin.reverse",
        name="Create Compensating Reversals",
        module="system",
        screen="Audit Trail",
        tab_name="Recycle Bin",
        action="manage",
        description="Perform compensating financial, invoice, or stock reversal transactions without deleting accounting history.",
        scope="company",
    ),
    PermissionDef(
        code="system.recycle_bin.purge",
        name="Permanently Purge Recycle Bin Snapshots",
        module="system",
        screen="Audit Trail",
        tab_name="Recycle Bin",
        action="delete",
        description="Permanently clear archived snapshots from the Recycle Bin (SuperAdmin only; accounting history preserved).",
        scope="system",
    ),
    PermissionDef(
        code="system.database.backup",
        name="Create Database Snapshot Backup",
        module="system",
        screen="Maintenance",
        tab_name="Database Backups",
        action="manage",
        description="Generate an encrypted snapshot backup of the operational MariaDB cloud database.",
        scope="system",
    ),
    PermissionDef(
        code="system.database.restore",
        name="Restore Database Snapshot",
        module="system",
        screen="Maintenance",
        tab_name="Database Backups",
        action="manage",
        description="Restore database state from an encrypted backup snapshot (Strictly SuperAdmin).",
        scope="system",
    ),

    # ── Group 10: Notifications, Media View/Upload, Employee Types & Dashboards ──
    PermissionDef(
        code="notifications.view",
        name="View Notifications Center & Alerts",
        module="system",
        screen="Notifications",
        tab_name="Notifications Center",
        action="view",
        description="View in-app and external notifications within authorized company and module scope.",
        scope="company",
    ),
    PermissionDef(
        code="notifications.mark_read",
        name="Mark Notifications Read / Unread",
        module="system",
        screen="Notifications",
        tab_name="Notifications Center",
        action="manage",
        description="Mark individual or all notifications as read/unread.",
        scope="company",
    ),
    PermissionDef(
        code="notifications.manage",
        name="Manage & Dismiss Notifications",
        module="system",
        screen="Notifications",
        tab_name="Notifications Center",
        action="manage",
        description="Manage outside-app push preferences, delete/dismiss notifications, and configure expiry reminder triggers.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.photo.view",
        name="View & Download Employee Profile Picture",
        module="hr",
        screen="Employees",
        tab_name="Employee Info",
        action="view",
        description="View and download employee profile pictures in full-screen viewer.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.photo.upload",
        name="Upload / Replace / Remove Employee Profile Picture",
        module="hr",
        screen="Employees",
        tab_name="Employee Info",
        action="edit",
        description="Upload, capture, replace, or remove employee profile pictures.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.employee_type.view",
        name="View Employee Types Configuration",
        module="settings",
        screen="HR & Payroll",
        tab_name="Employee Types",
        action="view",
        description="View Employee Type lookup options and collapsible employee groups.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.employee_type.create",
        name="Add Employee Type (+ Add Option)",
        module="settings",
        screen="HR & Payroll",
        tab_name="Employee Types",
        action="create",
        description="Create Employee Types and use '+ Add Employee Type' from Employee and Payroll dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.employee_type.edit",
        name="Edit Employee Type",
        module="settings",
        screen="HR & Payroll",
        tab_name="Employee Types",
        action="edit",
        description="Edit existing custom Employee Type names and labels.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.employee_type.status",
        name="Activate / Deactivate Employee Type",
        module="settings",
        screen="HR & Payroll",
        tab_name="Employee Types",
        action="manage",
        description="Toggle Active or Inactive status on Employee Types.",
        scope="company",
    ),
    PermissionDef(
        code="assets.picture.view",
        name="View & Download Asset Picture",
        module="assets",
        screen="Asset List",
        tab_name="Asset Details",
        action="view",
        description="View and download primary Asset Pictures.",
        scope="company",
    ),
    PermissionDef(
        code="assets.picture.upload",
        name="Upload / Replace / Remove Asset Picture",
        module="assets",
        screen="Asset List",
        tab_name="Asset Details",
        action="edit",
        description="Capture, upload, replace, or remove Asset Pictures.",
        scope="company",
    ),
    PermissionDef(
        code="assets.config.picture",
        name="Configure Asset Picture in Asset Categories",
        module="assets",
        screen="Asset Configuration",
        tab_name="Asset Categories",
        action="manage",
        description="Enable or configure Asset Picture fields inside Asset Category templates.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.vouchers.document.view",
        name="View & Download General Transaction Documents",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Transaction Details",
        action="view",
        description="View and download supporting PDF and image documents on Daily Ledger General Transactions.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.vouchers.document.upload",
        name="Upload / Replace Transaction Supporting Documents",
        module="ledger",
        screen="Daily Ledger",
        tab_name="General Transaction",
        action="create",
        description="Upload, capture, replace, or remove supporting documents on General Transactions.",
        scope="company",
    ),
    PermissionDef(
        code="settings.organisation.logo.view",
        name="View & Download Organization Logo",
        module="settings",
        screen="Organization",
        tab_name="Organization Profile",
        action="view",
        description="View and download organization logo images.",
        scope="organisation",
    ),
    PermissionDef(
        code="settings.organisation.logo.upload",
        name="Upload / Replace Organization Logo",
        module="settings",
        screen="Organization",
        tab_name="Organization Profile",
        action="manage",
        description="Upload or replace organization branding logos.",
        scope="organisation",
    ),
    PermissionDef(
        code="system.dashboard.org.view",
        name="View Organization Dashboard",
        module="system",
        screen="Dashboard",
        tab_name="Organization Dashboard",
        action="view",
        description="Access multi-company Organization Dashboard summary and financial/operational charts.",
        scope="organisation",
    ),
    PermissionDef(
        code="system.dashboard.org.select_company",
        name="Select Company in Organization Dashboard",
        module="system",
        screen="Dashboard",
        tab_name="Organization Dashboard",
        action="manage",
        description="Drill down from Organization Dashboard to switch and open individual Company Dashboards.",
        scope="organisation",
    ),
    PermissionDef(
        code="app.download",
        name="Download Trakly Application (Android APK)",
        module="system",
        screen="Dashboard",
        tab_name="Download Application",
        action="view",
        description="Access the Download Application option to fetch the latest Android APK package.",
        scope="company",
    ),
]

# ─────────────────────────────────────────────────────────────────────────────
# Standard Role Presets Catalog (8 Production Roles)
# ─────────────────────────────────────────────────────────────────────────────
ROLE_PRESETS: Dict[str, Dict[str, any]] = {
    "super_admin": {
        "name": "SuperAdmin",
        "scope": "system",
        "description": "Global platform owner with unrestricted access across all tenants and databases.",
        "permissions": [p.code for p in MASTER_PERMISSIONS],
    },
    "ceo": {
        "name": "CEO",
        "scope": "organisation",
        "description": "Enterprise owner with executive visibility across all operating companies and financial approvals.",
        "permissions": ['hr.employees.view', 'hr.employees.photo.view', 'hr.employees.reports.view', 'hr.attendance.view', 'hr.advances.view', 'hr.payroll.view', 'hr.payroll.disburse', 'purchases.vendors.view', 'purchases.orders.view', 'purchases.invoices.view', 'purchases.payments.disburse', 'sales.customers.view', 'sales.invoices.view', 'sales.receipts.collect', 'inventory.stock.view', 'inventory.movements.view', 'inventory.adjustments.view', 'inventory.valuation.view', 'production.logs.view', 'production.reports.view', 'assets.registry.view', 'assets.registry.view_details', 'assets.picture.view', 'assets.config.view', 'assets.lookup.view', 'assets.maintenance.view', 'assets.maintenance.pay', 'assets.documents.view', 'assets.overview.view', 'assets.reminders.view', 'assets.expiry_notifications.view', 'assets.reports.export', 'ledger.daily.view', 'ledger.vouchers.view', 'ledger.vouchers.document.view', 'ledger.vouchers.create', 'ledger.vouchers.document.upload', 'ledger.accounts.view', 'ledger.accounts.create', 'ledger.accounts.manage', 'ledger.accounts.set_default', 'ledger.accounts.delete', 'ledger.transfers.create', 'ledger.intercompany.transfer', 'ledger.reconciliation.perform', 'ledger.balance.recalculate', 'ledger.reports.export', 'ledger.periods.view', 'ledger.periods.manage', 'ledger.periods.close', 'ledger.periods.reopen', 'settings.organisation.view', 'settings.organisation.logo.view', 'settings.organisation.logo.upload', 'settings.organisation.manage', 'settings.companies.view', 'settings.companies.create', 'settings.companies.manage', 'settings.users.view', 'settings.roles.view', 'settings.roles.manage', 'settings.lookups.view', 'settings.lookups.manage', 'settings.preferences.view', 'settings.preferences.manage', 'settings.notification_config.view', 'settings.notification_config.manage', 'settings.round_off.view', 'settings.round_off.manage', 'lookup.employee_type.view', 'lookup.employee_type.create', 'lookup.employee_type.edit', 'lookup.employee_type.status', 'lookup.job_type.view', 'lookup.job_type.create', 'lookup.job_type.edit', 'lookup.job_type.status', 'lookup.job_type.delete', 'lookup.payment_account_type.view', 'lookup.payment_account_type.create', 'lookup.payment_account_type.edit', 'lookup.payment_account_type.status', 'lookup.payment_account_type.delete', 'lookup.payment_mode.view', 'lookup.payment_mode.create', 'lookup.payment_mode.edit', 'lookup.payment_mode.status', 'lookup.payment_mode.delete', 'lookup.general_expense_category.view', 'lookup.general_expense_category.create', 'lookup.general_expense_category.edit', 'lookup.general_expense_category.status', 'lookup.general_expense_category.delete', 'lookup.general_income_category.view', 'lookup.general_income_category.create', 'lookup.general_income_category.edit', 'lookup.general_income_category.status', 'lookup.general_income_category.delete', 'system.dashboard.view', 'system.dashboard.org.view', 'system.dashboard.org.select_company', 'notifications.view', 'notifications.mark_read', 'notifications.manage', 'app.download', 'system.reports.view', 'system.reports.export', 'system.audit.view', 'system.audit.export', 'system.recycle_bin.view', 'system.recycle_bin.restore', 'system.recycle_bin.reverse', 'system.database.backup'],
    },
    "admin": {
        "name": "Admin",
        "scope": "company",
        "description": "General manager with complete operational control over a single operating company or facility.",
        "permissions": ['hr.employees.view', 'hr.employees.photo.view', 'hr.employees.create', 'hr.employees.edit', 'hr.employees.photo.upload', 'hr.employees.configure_compensation', 'hr.employees.override_conversion_rate', 'hr.employees.reports.view', 'hr.attendance.view', 'hr.attendance.mark', 'hr.attendance.permission_entry', 'hr.attendance.adjust_salary', 'hr.holidays.view', 'hr.holidays.create', 'hr.holidays.edit', 'hr.holidays.delete', 'hr.job_work.view', 'hr.job_work.create', 'hr.job_work.edit', 'hr.job_work.delete', 'hr.advances.view', 'hr.advances.create', 'hr.advances.disburse', 'hr.advances.delete', 'hr.payroll.view', 'hr.payroll.calculate', 'hr.payroll.disburse', 'hr.payroll.delete', 'hr.payroll.clear', 'purchases.vendors.view', 'purchases.vendors.create', 'purchases.vendors.edit', 'purchases.vendors.delete', 'purchases.orders.view', 'purchases.orders.create', 'purchases.orders.edit', 'purchases.orders.cancel', 'purchases.invoices.view', 'purchases.invoices.create', 'purchases.invoices.edit', 'purchases.invoices.delete', 'purchases.payments.disburse', 'sales.customers.view', 'sales.customers.create', 'sales.customers.edit', 'sales.customers.delete', 'sales.invoices.view', 'sales.invoices.create', 'sales.invoices.edit', 'sales.invoices.cancel', 'sales.receipts.collect', 'inventory.stock.view', 'inventory.items.manage', 'inventory.movements.view', 'inventory.adjustments.view', 'inventory.adjustments.create', 'inventory.transfers.manage', 'inventory.valuation.view', 'production.logs.view', 'production.logs.create', 'production.logs.edit', 'production.logs.delete', 'production.reports.view', 'assets.registry.view', 'assets.registry.create', 'assets.registry.edit', 'assets.registry.view_details', 'assets.picture.view', 'assets.picture.upload', 'assets.config.view', 'assets.config.create', 'assets.config.manage', 'assets.config.picture', 'assets.config.status', 'assets.config.delete', 'assets.lookup.view', 'assets.lookup.create', 'assets.lookup.edit', 'assets.lookup.status', 'assets.maintenance.view', 'assets.maintenance.create', 'assets.maintenance.edit', 'assets.maintenance.delete', 'assets.maintenance.pay', 'assets.documents.view', 'assets.documents.upload', 'assets.documents.delete', 'assets.overview.view', 'assets.reminders.view', 'assets.expiry_notifications.view', 'assets.reports.export', 'ledger.daily.view', 'ledger.vouchers.view', 'ledger.vouchers.document.view', 'ledger.vouchers.create', 'ledger.vouchers.document.upload', 'ledger.vouchers.edit', 'ledger.vouchers.reverse', 'ledger.accounts.view', 'ledger.accounts.create', 'ledger.accounts.manage', 'ledger.accounts.set_default', 'ledger.accounts.delete', 'ledger.transfers.create', 'ledger.intercompany.transfer', 'ledger.reconciliation.perform', 'ledger.reports.export', 'ledger.periods.view', 'ledger.periods.manage', 'ledger.periods.close', 'ledger.periods.reopen', 'settings.companies.view', 'settings.companies.manage', 'settings.users.view', 'settings.users.create', 'settings.users.edit', 'settings.users.assign_role', 'settings.roles.view', 'settings.roles.manage', 'settings.lookups.view', 'settings.lookups.manage', 'settings.preferences.view', 'settings.preferences.manage', 'settings.notification_config.view', 'settings.notification_config.manage', 'settings.round_off.view', 'settings.round_off.manage', 'lookup.employee_type.view', 'lookup.employee_type.create', 'lookup.employee_type.edit', 'lookup.employee_type.status', 'lookup.job_type.view', 'lookup.job_type.create', 'lookup.job_type.edit', 'lookup.job_type.status', 'lookup.job_type.delete', 'lookup.payment_account_type.view', 'lookup.payment_account_type.create', 'lookup.payment_account_type.edit', 'lookup.payment_account_type.status', 'lookup.payment_account_type.delete', 'lookup.payment_mode.view', 'lookup.payment_mode.create', 'lookup.payment_mode.edit', 'lookup.payment_mode.status', 'lookup.payment_mode.delete', 'lookup.general_expense_category.view', 'lookup.general_expense_category.create', 'lookup.general_expense_category.edit', 'lookup.general_expense_category.status', 'lookup.general_expense_category.delete', 'lookup.general_income_category.view', 'lookup.general_income_category.create', 'lookup.general_income_category.edit', 'lookup.general_income_category.status', 'lookup.general_income_category.delete', 'system.dashboard.view', 'notifications.view', 'notifications.mark_read', 'notifications.manage', 'app.download', 'system.reports.view', 'system.reports.export', 'system.audit.view', 'system.recycle_bin.view', 'system.recycle_bin.restore', 'system.recycle_bin.reverse'],
    },
    "accountant": {
        "name": "Accountant",
        "scope": "company",
        "description": "Chief cashier managing liquidity, vouchers, Daily Ledger, supplier payments, and payroll disbursement.",
        "permissions": ['hr.employees.view', 'hr.employees.photo.view', 'hr.employees.reports.view', 'hr.advances.view', 'hr.advances.disburse', 'hr.payroll.view', 'hr.payroll.calculate', 'hr.payroll.disburse', 'purchases.vendors.view', 'purchases.orders.view', 'purchases.invoices.view', 'purchases.payments.disburse', 'sales.customers.view', 'sales.invoices.view', 'sales.receipts.collect', 'inventory.stock.view', 'inventory.valuation.view', 'assets.registry.view', 'assets.registry.view_details', 'assets.picture.view', 'assets.maintenance.view', 'assets.maintenance.pay', 'assets.overview.view', 'assets.reminders.view', 'assets.expiry_notifications.view', 'ledger.daily.view', 'ledger.vouchers.view', 'ledger.vouchers.document.view', 'ledger.vouchers.create', 'ledger.vouchers.document.upload', 'ledger.vouchers.edit', 'ledger.vouchers.reverse', 'ledger.accounts.view', 'ledger.accounts.create', 'ledger.accounts.set_default', 'ledger.transfers.create', 'ledger.intercompany.transfer', 'ledger.reconciliation.perform', 'ledger.balance.recalculate', 'ledger.reports.export', 'ledger.periods.view', 'ledger.periods.manage', 'ledger.periods.close', 'settings.lookups.view', 'settings.preferences.view', 'settings.notification_config.view', 'settings.round_off.view', 'system.dashboard.view', 'notifications.view', 'notifications.mark_read', 'app.download', 'system.reports.view', 'system.reports.export', 'system.audit.view'],
    },
    "manager": {
        "name": "Manager",
        "scope": "company",
        "description": "Operations director overseeing raw materials, warehouse inventory, sales fulfillment, and plant yield.",
        "permissions": ['hr.employees.view', 'hr.employees.photo.view', 'hr.employees.reports.view', 'hr.attendance.view', 'hr.attendance.mark', 'hr.job_work.view', 'hr.job_work.create', 'hr.job_work.edit', 'hr.advances.view', 'purchases.vendors.view', 'purchases.vendors.create', 'purchases.orders.view', 'purchases.orders.create', 'purchases.orders.edit', 'purchases.invoices.view', 'purchases.invoices.create', 'purchases.invoices.edit', 'sales.customers.view', 'sales.customers.create', 'sales.invoices.view', 'sales.invoices.create', 'sales.invoices.edit', 'inventory.stock.view', 'inventory.items.manage', 'inventory.movements.view', 'inventory.adjustments.view', 'inventory.adjustments.create', 'production.logs.view', 'production.logs.create', 'production.logs.edit', 'production.logs.delete', 'production.reports.view', 'assets.registry.view', 'assets.registry.create', 'assets.registry.edit', 'assets.registry.view_details', 'assets.picture.view', 'assets.picture.upload', 'assets.config.view', 'assets.lookup.view', 'assets.maintenance.view', 'assets.maintenance.create', 'assets.maintenance.edit', 'assets.documents.view', 'assets.documents.upload', 'assets.overview.view', 'assets.reminders.view', 'assets.expiry_notifications.view', 'settings.lookups.view', 'settings.preferences.view', 'settings.notification_config.view', 'settings.round_off.view', 'lookup.employee_type.view', 'system.dashboard.view', 'notifications.view', 'notifications.mark_read', 'app.download', 'system.reports.view', 'system.reports.export'],
    },
    "supervisor": {
        "name": "Supervisor",
        "scope": "company",
        "description": "Shop-floor shift foreman logging worker attendance, piece-rate units, batch production, and maintenance tickets.",
        "permissions": ['hr.employees.view', 'hr.employees.photo.view', 'hr.attendance.view', 'hr.attendance.mark', 'hr.job_work.view', 'hr.job_work.create', 'inventory.stock.view', 'production.logs.view', 'production.logs.create', 'production.logs.edit', 'assets.registry.view', 'assets.registry.view_details', 'assets.picture.view', 'assets.maintenance.view', 'assets.maintenance.create', 'assets.overview.view', 'assets.reminders.view', 'assets.expiry_notifications.view', 'settings.lookups.view', 'settings.preferences.view', 'settings.round_off.view', 'system.dashboard.view', 'notifications.view', 'notifications.mark_read', 'app.download'],
    },
    "read_only": {
        "name": "ReadOnly",
        "scope": "company",
        "description": "Compliance auditor with view and export authority across all operational and financial books (Zero write access).",
        "permissions": ['hr.employees.view', 'hr.employees.photo.view', 'hr.employees.reports.view', 'hr.attendance.view', 'hr.payroll.view', 'purchases.vendors.view', 'purchases.orders.view', 'purchases.invoices.view', 'sales.customers.view', 'sales.invoices.view', 'inventory.stock.view', 'inventory.movements.view', 'inventory.adjustments.view', 'inventory.valuation.view', 'production.logs.view', 'production.reports.view', 'assets.registry.view', 'assets.registry.view_details', 'assets.picture.view', 'assets.config.view', 'assets.lookup.view', 'assets.maintenance.view', 'assets.documents.view', 'assets.overview.view', 'assets.reminders.view', 'assets.expiry_notifications.view', 'assets.reports.export', 'ledger.daily.view', 'ledger.vouchers.view', 'ledger.vouchers.document.view', 'ledger.accounts.view', 'ledger.reports.export', 'ledger.periods.view', 'settings.companies.view', 'settings.preferences.view', 'settings.notification_config.view', 'settings.round_off.view', 'lookup.employee_type.view', 'lookup.job_type.view', 'lookup.general_expense_category.view', 'lookup.general_income_category.view', 'system.dashboard.view', 'notifications.view', 'app.download', 'system.reports.view', 'system.reports.export', 'system.audit.view', 'system.audit.export'],
    },
    "worker": {
        "name": "Worker",
        "scope": "company",
        "description": "Factory worker self-service portal to verify logged attendance days and view monthly salary slips.",
        "permissions": ['hr.attendance.view', 'hr.payroll.view'],
    },
}


def sync_permissions(db: Session) -> Dict[str, int]:
    """
    Idempotently synchronizes the MASTER_PERMISSIONS list with the database permissions table.
    Ensures all 88 permissions exist with correct names, screens, scopes, and actions.
    """
    import models

    now = datetime.datetime.now(datetime.timezone.utc)
    stats = {"inserted": 0, "updated": 0, "active_total": len(MASTER_PERMISSIONS)}

    existing_perms = db.query(models.Permission).all()
    existing_by_code: Dict[str, models.Permission] = {
        p.permission_code: p for p in existing_perms if p.permission_code
    }

    newly_inserted_codes: Set[str] = set()
    # Preserve existing permissions in the database; do not purge permissions registered by other modules or earlier migrations.
    for p_def in MASTER_PERMISSIONS:
        target = existing_by_code.get(p_def.code)
        if target:
            changed = False
            if target.name != p_def.name:
                target.name = p_def.name
                changed = True
            if target.module != p_def.module:
                target.module = p_def.module
                changed = True
            if getattr(target, "screen", None) != p_def.screen:
                setattr(target, "screen", p_def.screen)
                changed = True
            if getattr(target, "tab_name", None) != p_def.tab_name:
                setattr(target, "tab_name", p_def.tab_name)
                changed = True
            if getattr(target, "page_name", None) != p_def.screen:
                target.page_name = p_def.screen
                changed = True
            if target.action != p_def.action:
                target.action = p_def.action
                changed = True
            if target.description != p_def.description:
                target.description = p_def.description
                changed = True
            if getattr(target, "scope", None) != p_def.scope:
                setattr(target, "scope", p_def.scope)
                changed = True
            if not target.is_active:
                target.is_active = True
                changed = True

            if changed:
                target.updated_at = now
                stats["updated"] += 1
        else:
            new_p = models.Permission(
                permission_code=p_def.code,
                name=p_def.name,
                module=p_def.module,
                screen=p_def.screen,
                tab_name=p_def.tab_name,
                page_name=p_def.screen,
                action=p_def.action,
                description=p_def.description,
                scope=p_def.scope,
                is_active=True,
                created_at=now,
                updated_at=now,
            )
            db.add(new_p)
            newly_inserted_codes.add(p_def.code)
            stats["inserted"] += 1

    db.commit()

    # Backfill newly inserted permissions onto SuperAdmin; for built-in Org/Company roles,
    # only grant newly registered child permissions if they already hold the authorizing parent permission,
    # and never automatically grant permissions to unauthorized roles or overwrite manual revocations.
    all_perms = db.query(models.Permission).filter(models.Permission.is_active == True).all()
    perm_id_by_code = {p.permission_code: p.id for p in all_perms if p.permission_code}
    code_by_perm_id = {p.id: p.permission_code for p in all_perms if p.permission_code}
    roles = db.query(models.Role).all()
    added_rp = False
    for role in roles:
        r_name = (role.name or "").lower().strip().replace(" ", "_").replace("-", "_")
        r_code = (getattr(role, "code", None) or "").lower().strip().replace(" ", "_").replace("-", "_")
        r_scope = (getattr(role, "scope", None) or "").lower().strip()
        preset_key = None
        if r_name in ("super_admin", "superadmin") or r_code in ("super_admin", "superadmin") or r_scope == "system":
            preset_key = "super_admin"
        elif (
            r_name in ("ceo", "org_admin", "orgadmin", "organization_admin", "organisation_admin", "owner", "director", "managing_director", "enterprise_admin")
            or r_code in ("ceo", "org_admin", "orgadmin", "organization_admin", "organisation_admin", "owner", "enterprise_admin")
            or (r_scope in ("organisation", "organization") and any(t in r_name or t in r_code for t in ("admin", "owner", "ceo", "director", "executive")))
        ):
            preset_key = "ceo"
        elif (
            r_name in ("admin", "company_admin", "companyadmin")
            or r_code in ("admin", "company_admin", "companyadmin")
            or (r_scope == "company" and "admin" in r_name)
        ):
            preset_key = "admin"
        elif r_name in ("accountant", "chief_accountant") or r_code in ("accountant", "chief_accountant"):
            preset_key = "accountant"
        if not preset_key:
            continue
        existing_pids = {
            rp.permission_id
            for rp in db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).all()
        }
        existing_codes = {code_by_perm_id[pid] for pid in existing_pids if pid in code_by_perm_id}
        is_uninitialized_preset_role = len(existing_pids) == 0
        target_codes = (
            ROLE_PRESETS[preset_key]["permissions"]
            if (preset_key == "super_admin" or is_uninitialized_preset_role)
            else [c for c in ROLE_PRESETS[preset_key]["permissions"] if c in newly_inserted_codes]
        )
        for code in target_codes:
            if preset_key != "super_admin" and not is_uninitialized_preset_role:
                # Child-gate new Round-Off permissions to roles already authorized on Format & Appearance
                if code == "settings.round_off.manage" and "settings.preferences.manage" not in existing_codes:
                    continue
                if code == "settings.round_off.view" and not (
                    "settings.preferences.view" in existing_codes or "settings.preferences.manage" in existing_codes
                ):
                    continue
                if code == "settings.notification_config.manage" and "settings.preferences.manage" not in existing_codes:
                    continue
                if code == "settings.notification_config.view" and not (
                    "settings.preferences.view" in existing_codes or "settings.preferences.manage" in existing_codes
                ):
                    continue
                if code == "hr.employees.photo.upload" and not (
                    "hr.employees.edit" in existing_codes or "hr.employees.create" in existing_codes
                ):
                    continue
                if code == "hr.employees.photo.view" and "hr.employees.view" not in existing_codes:
                    continue
                if code == "assets.picture.upload" and "assets.registry.edit" not in existing_codes:
                    continue
                if code == "assets.picture.view" and "assets.registry.view" not in existing_codes:
                    continue
                if code == "assets.config.picture" and "assets.config.manage" not in existing_codes:
                    continue
                if code == "ledger.vouchers.document.upload" and "ledger.vouchers.create" not in existing_codes:
                    continue
                if code == "ledger.vouchers.document.view" and not (
                    "ledger.vouchers.view" in existing_codes or "ledger.daily.view" in existing_codes
                ):
                    continue
                if code == "settings.organisation.logo.upload" and "settings.organisation.manage" not in existing_codes:
                    continue
                if code == "settings.organisation.logo.view" and "settings.organisation.view" not in existing_codes:
                    continue
                if code in ("system.dashboard.org.view", "system.dashboard.org.select_company") and "system.dashboard.view" not in existing_codes:
                    continue
                if code in ("lookup.employee_type.create", "lookup.employee_type.edit", "lookup.employee_type.status") and "settings.lookups.manage" not in existing_codes:
                    continue
                if code == "lookup.employee_type.view" and "settings.lookups.view" not in existing_codes:
                    continue
                if code == "notifications.manage" and "settings.preferences.manage" not in existing_codes:
                    continue
                if code in ("notifications.view", "notifications.mark_read", "app.download") and not existing_codes:
                    continue
                if code == "lookup.job_type.status" and "lookup.job_type.edit" not in existing_codes:
                    continue
            pid = perm_id_by_code.get(code)
            if pid and pid not in existing_pids:
                db.add(models.RolePermission(role_id=role.id, permission_id=pid))
                existing_pids.add(pid)
                added_rp = True
    if added_rp:
        db.commit()
        try:
            from rbac import invalidate_permissions_cache
            invalidate_permissions_cache()
        except Exception:
            pass

    # Do not purge permissions outside MASTER_PERMISSIONS to preserve existing permissions across modules.
    return stats


def validate_permissions(db: Session) -> Dict[str, any]:
    """
    Automated Validation Tool:
    - Verifies exactly 88 unique permissions declared in MASTER_PERMISSIONS.
    - Confirms all 88 are present in the database.
    - Detects any unmapped or duplicate codes.
    """
    import models

    seen = set()
    duplicates = []
    for p in MASTER_PERMISSIONS:
        if p.code in seen:
            duplicates.append(p.code)
        seen.add(p.code)

    db_perms = db.query(models.Permission).filter(models.Permission.is_active == True).all()
    db_codes = {p.permission_code for p in db_perms if p.permission_code}

    missing = [code for code in seen if code not in db_codes]

    return {
        "total_declared": len(MASTER_PERMISSIONS),
        "total_database": len(db_codes),
        "duplicates": duplicates,
        "missing_from_database": missing,
        "is_valid": len(duplicates) == 0 and len(missing) == 0,
    }


def get_default_permission_codes_for_level(level: str) -> List[str]:
    """
    Returns baseline permission codes for standard access levels.
    """
    clean_lvl = (level or "").lower().strip()
    if clean_lvl in ("super_admin", "superadmin", "system"):
        return ROLE_PRESETS["super_admin"]["permissions"]
    elif clean_lvl in ("ceo", "org_admin", "organisation", "organization"):
        return ROLE_PRESETS["ceo"]["permissions"]
    elif clean_lvl in ("admin", "company_admin"):
        return ROLE_PRESETS["admin"]["permissions"]
    elif clean_lvl == "accountant":
        return ROLE_PRESETS["accountant"]["permissions"]
    elif clean_lvl == "manager":
        return ROLE_PRESETS["manager"]["permissions"]
    elif clean_lvl == "supervisor":
        return ROLE_PRESETS["supervisor"]["permissions"]
    elif clean_lvl in ("read_only", "readonly", "auditor"):
        return ROLE_PRESETS["read_only"]["permissions"]
    elif clean_lvl == "worker":
        return ROLE_PRESETS["worker"]["permissions"]
    elif clean_lvl == "company":
        return ROLE_PRESETS["admin"]["permissions"]
    return []


def get_default_permission_ids_for_level(db: Session, level: str) -> List[int]:
    """
    Resolves the database permission IDs corresponding to the baseline permission codes for a given level.
    """
    codes = get_default_permission_codes_for_level(level)
    if not codes:
        return []

    import models
    db_perms = db.query(models.Permission.id).filter(
        models.Permission.permission_code.in_(codes),
        models.Permission.is_active == True
    ).all()
    return [p.id for p in db_perms]


def register_permission(perm: PermissionDef):
    """Dynamically register or append a permission definition."""
    for idx, existing in enumerate(MASTER_PERMISSIONS):
        if existing.code == perm.code:
            MASTER_PERMISSIONS[idx] = perm
            return
    MASTER_PERMISSIONS.append(perm)

