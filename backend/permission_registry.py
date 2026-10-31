"""
Central Permission Registry for SSMS Account Manager
====================================================
The authoritative single source of truth for all protected features, screens, tabs,
and actions across the application.

Guarantees:
1. Complete coverage across all 8 modules + System Administration.
2. Automatic discovery & idempotent registration during application startup.
3. Plain-English metadata (names, screens, tabs, descriptions) for non-technical admins.
4. Additive preservation of existing database records and role mappings.
5. Extensible API (register_permission) for future developers to declare new features.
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
    scope: str = "company"  # system, organisation, company, all
    is_active: bool = True
    category: Optional[str] = None


# ─────────────────────────────────────────────────────────────────────────────
# Master Catalog of All Application Permissions
# ─────────────────────────────────────────────────────────────────────────────
MASTER_PERMISSIONS: List[PermissionDef] = [
    # ── HR & Employees ─────────────────────────────────────────────────────────
    PermissionDef(
        code="hr.employees.view",
        name="View Employee Directory",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="read",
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
        description="Create new employee profiles, assign wage types, base rates, and phone numbers.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.edit",
        name="Edit Employee Info",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="update",
        description="Modify employee personal details, designation, wage rates, and contact info.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.delete",
        name="Delete Employee",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="delete",
        description="Permanently remove employee records from the company directory.",
        scope="company",
    ),
    PermissionDef(
        code="hr.employees.view_sensitive",
        name="View Sensitive Wage & Personal Data",
        module="hr",
        screen="Employees",
        tab_name="Employees Directory",
        action="view_sensitive",
        description="Access confidential wage rates, Aadhaar numbers, and bank account details.",
        scope="company",
    ),

    # Attendance
    PermissionDef(
        code="hr.attendance.view",
        name="View Attendance Calendar",
        module="hr",
        screen="Attendance",
        tab_name="Attendance Calendar",
        action="read",
        description="Inspect daily, weekly, and monthly employee attendance matrix and totals.",
        scope="company",
    ),
    PermissionDef(
        code="hr.attendance.record",
        name="Record Daily Attendance",
        module="hr",
        screen="Attendance",
        tab_name="Attendance Calendar",
        action="record",
        description="Mark daily presence, absence, half-day status, and working hours.",
        scope="company",
    ),
    PermissionDef(
        code="hr.attendance.permissions.manage",
        name="Manage Permission Hours & Reasons",
        module="hr",
        screen="Attendance",
        tab_name="Attendance Calendar",
        action="manage",
        description="Approve, calculate, and record employee permission hours and deduction reasons.",
        scope="company",
    ),

    # Job Work
    PermissionDef(
        code="hr.job_work.view",
        name="View Job Work Entries",
        module="hr",
        screen="Job Work",
        tab_name="Job Work Entries",
        action="read",
        description="Inspect piece-rate and contract job work entries logged for staff.",
        scope="company",
    ),
    PermissionDef(
        code="hr.job_work.create",
        name="Log Job Work",
        module="hr",
        screen="Job Work",
        tab_name="Job Work Entries",
        action="create",
        description="Record completed pieces, piece rates, and assign finished work to employees.",
        scope="company",
    ),
    PermissionDef(
        code="hr.job_work.edit",
        name="Edit Job Work",
        module="hr",
        screen="Job Work",
        tab_name="Job Work Entries",
        action="update",
        description="Modify piece counts, rates, or dates on logged job work entries.",
        scope="company",
    ),
    PermissionDef(
        code="hr.job_work.delete",
        name="Delete Job Work",
        module="hr",
        screen="Job Work",
        tab_name="Job Work Entries",
        action="delete",
        description="Remove erroneous job work logs from payroll calculations.",
        scope="company",
    ),

    # Wages & Payroll
    PermissionDef(
        code="hr.wages.view",
        name="View Wage Rates & Configuration",
        module="hr",
        screen="Payroll",
        tab_name="Wages & Rates",
        action="read",
        description="View standard wage types, hourly rates, and daily rates configured for staff.",
        scope="company",
    ),
    PermissionDef(
        code="hr.wages.configure",
        name="Configure Wage Rates",
        module="hr",
        screen="Payroll",
        tab_name="Wages & Rates",
        action="configure",
        description="Configure wage types, overtime multipliers, and permission rate formulas.",
        scope="company",
    ),
    PermissionDef(
        code="hr.wages.pay",
        name="Disburse Wage Payments",
        module="hr",
        screen="Payroll",
        tab_name="Wages & Rates",
        action="pay",
        description="Record wage payment transactions and disbursals to staff.",
        scope="company",
    ),
    PermissionDef(
        code="payroll.records.view",
        name="View Payroll History",
        module="payroll",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="read",
        description="Inspect past payroll batches, disbursed net amounts, and employee pay history.",
        scope="company",
    ),
    PermissionDef(
        code="payroll.salary.calculate",
        name="Calculate & Preview Payroll",
        module="payroll",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="calculate",
        description="Generate payroll calculations across attendance days, permissions, and piece work.",
        scope="company",
    ),
    PermissionDef(
        code="payroll.salary.process",
        name="Finalize Payroll Period",
        module="payroll",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="process",
        description="Commit and finalize payroll periods, freezing attendance hours for disbursement.",
        scope="company",
    ),
    PermissionDef(
        code="payroll.salary.approve",
        name="Approve Payroll Disbursements",
        module="payroll",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="approve",
        description="Authorize finalized payroll batches for cash or bank payout.",
        scope="company",
    ),
    PermissionDef(
        code="payroll.payslips.export",
        name="Print & Export Payslips",
        module="payroll",
        screen="Payroll",
        tab_name="Payroll Processing",
        action="export",
        description="Generate printable and downloadable PDF payslips for employees.",
        scope="company",
    ),
    PermissionDef(
        code="hr.wage_based_pay.configure",
        name="Configure Category Base Rates",
        module="hr",
        screen="Payroll",
        tab_name="Wage-Based Pay",
        action="configure",
        description="Configure role and designation-specific base daily and hourly pay scales.",
        scope="company",
    ),

    # ── Billing & Operations ───────────────────────────────────────────────────
    # Purchases
    PermissionDef(
        code="purchases.view",
        name="View Purchases",
        module="purchases",
        screen="Purchases",
        tab_name="Purchases List",
        action="read",
        description="List raw material purchases, received weights, supplier details, and payment status.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.details.view",
        name="View Purchase Details",
        module="purchases",
        screen="Purchases",
        tab_name="Purchases List",
        action="details_view",
        description="Inspect line-item details, primary and secondary weights, and unit pricing.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.create",
        name="Record Purchase",
        module="purchases",
        screen="Purchases",
        tab_name="Purchases List",
        action="create",
        description="Record new raw material purchases and intake shipments into factory stock.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.edit",
        name="Edit Purchase",
        module="purchases",
        screen="Purchases",
        tab_name="Purchases List",
        action="update",
        description="Modify purchase records, adjust received quantities, discounts, and bill numbers.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.cancel",
        name="Cancel / Delete Purchase",
        module="purchases",
        screen="Purchases",
        tab_name="Purchases List",
        action="cancel",
        description="Cancel or delete raw material purchase records and reverse inventory additions.",
        scope="company",
    ),
    PermissionDef(
        code="billing.purchases.manage_payment",
        name="Record Purchase Payment",
        module="purchases",
        screen="Purchases",
        tab_name="Purchases List",
        action="manage_payment",
        description="Record cash or bank payments against outstanding vendor bills.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.invoices.view",
        name="View Purchase Invoices",
        module="purchases",
        screen="Purchases",
        tab_name="Purchase Invoices",
        action="read",
        description="Browse and inspect vendor purchase bills and invoice copies.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.invoices.export",
        name="Export Purchase Invoices",
        module="purchases",
        screen="Purchases",
        tab_name="Purchase Invoices",
        action="export",
        description="Export purchase journals, vendor bill registers, and tax summaries to Excel/PDF.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.vendors.view",
        name="View Vendor Directory",
        module="purchases",
        screen="Purchases",
        tab_name="Vendors",
        action="read",
        description="View supplier directory, contact info, credit terms, and payable balances.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.vendors.create",
        name="Add Vendor",
        module="purchases",
        screen="Purchases",
        tab_name="Vendors",
        action="create",
        description="Create new vendor accounts for raw material and service suppliers.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.vendors.edit",
        name="Edit Vendor",
        module="purchases",
        screen="Purchases",
        tab_name="Vendors",
        action="update",
        description="Update vendor addresses, phone numbers, GSTIN, and bank account details.",
        scope="company",
    ),
    PermissionDef(
        code="purchases.vendors.delete",
        name="Delete Vendor",
        module="purchases",
        screen="Purchases",
        tab_name="Vendors",
        action="delete",
        description="Remove vendor records with zero active ledger balances.",
        scope="company",
    ),

    # Production
    PermissionDef(
        code="production.entries.view",
        name="View Production Entries",
        module="production",
        screen="Production",
        tab_name="Production Output",
        action="read",
        description="Inspect daily manufacturing logs, production batches, and conversion records.",
        scope="company",
    ),
    PermissionDef(
        code="production.entries.create",
        name="Log Production Output",
        module="production",
        screen="Production",
        tab_name="Production Output",
        action="create",
        description="Record finished product output and auto-deduct consumed raw materials.",
        scope="company",
    ),
    PermissionDef(
        code="production.entries.edit",
        name="Edit Production Entry",
        module="production",
        screen="Production",
        tab_name="Production Output",
        action="update",
        description="Modify output quantities or raw material consumption on open production logs.",
        scope="company",
    ),
    PermissionDef(
        code="production.entries.delete",
        name="Delete Production Entry",
        module="production",
        screen="Production",
        tab_name="Production Output",
        action="delete",
        description="Remove or void production logs and restore raw material stock.",
        scope="company",
    ),
    PermissionDef(
        code="production.ratios.view",
        name="View Production Ratios",
        module="production",
        screen="Production",
        tab_name="Production Output",
        action="read",
        description="Inspect expected vs actual raw material conversion ratios and waste percentages.",
        scope="company",
    ),
    PermissionDef(
        code="production.reports.export",
        name="Export Production Reports",
        module="production",
        screen="Production",
        tab_name="Production Output",
        action="export",
        description="Export factory output summaries and shift efficiency reports.",
        scope="company",
    ),

    # Sales & Invoices
    PermissionDef(
        code="sales.invoice.view",
        name="View Sales Orders & Invoices",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="read",
        description="List sales orders, tax invoices, customer balances, and payment statuses.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoice.details.view",
        name="View Invoice Details",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="details_view",
        description="Inspect invoice line items, CGST/SGST/IGST breakdown, and customer terms.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoice.create",
        name="Create Sales Order",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="create",
        description="Draft new sales orders and customer invoices with item prices and tax rates.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoice.edit",
        name="Edit Draft Invoice",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="update",
        description="Modify draft invoice line items, quantities, discounts, and payment terms.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoice.submit",
        name="Submit & Finalize Invoice",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="submit",
        description="Commit and post final GST tax invoices, deducting finished goods stock.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoice.print",
        name="Print GST Tax Invoice",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="print",
        description="Generate official printable GST tax invoices with QR codes and terms.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoice.export",
        name="Export Sales Invoices",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="export",
        description="Export sales registers, GSTR-1 summaries, and customer sales reports.",
        scope="company",
    ),
    PermissionDef(
        code="sales.invoice.cancel",
        name="Cancel / Void Invoice",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="cancel",
        description="Void posted invoices, restore finished goods stock, and reverse ledger credits.",
        scope="company",
    ),
    PermissionDef(
        code="billing.sales.manage_payment",
        name="Record Sales Payment",
        module="sales",
        screen="Sales",
        tab_name="Sales Orders",
        action="manage_payment",
        description="Record customer receipts and allocate incoming funds against pending invoices.",
        scope="company",
    ),
    PermissionDef(
        code="sales.clients.view",
        name="View Client Directory",
        module="sales",
        screen="Sales",
        tab_name="Clients",
        action="read",
        description="View customer directory, contact info, credit limits, and receivable balances.",
        scope="company",
    ),
    PermissionDef(
        code="sales.clients.create",
        name="Add Client",
        module="sales",
        screen="Sales",
        tab_name="Clients",
        action="create",
        description="Register new customer accounts with GSTIN, billing address, and phone numbers.",
        scope="company",
    ),
    PermissionDef(
        code="sales.clients.edit",
        name="Edit Client",
        module="sales",
        screen="Sales",
        tab_name="Clients",
        action="update",
        description="Update customer contact details, shipping addresses, and credit terms.",
        scope="company",
    ),
    PermissionDef(
        code="sales.clients.delete",
        name="Delete Client",
        module="sales",
        screen="Sales",
        tab_name="Clients",
        action="delete",
        description="Remove inactive customer profiles with zero outstanding balance.",
        scope="company",
    ),

    # ── Inventory Status ───────────────────────────────────────────────────────
    PermissionDef(
        code="inventory.stock.view",
        name="View Stock Levels",
        module="inventory",
        screen="Stock Overview",
        tab_name="Stock Balances",
        action="read",
        description="View current real-time inventory and historical stock valuation at date.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.reports.export",
        name="Export Stock Reports",
        module="inventory",
        screen="Stock Overview",
        tab_name="Stock Balances",
        action="export",
        description="Export inventory balances, product valuation reports, and inward/outward summaries.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.stock.adjust",
        name="Adjust Stock Balances",
        module="inventory",
        screen="Stock Overview",
        tab_name="Stock Balances",
        action="manage",
        description="Perform manual stock adjustments, physical count reconciliations, and write-offs.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.products.view",
        name="View Product Catalog",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Master",
        action="read",
        description="Browse finished products, coir grades, raw materials, and unit conversions.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.products.create",
        name="Add Product / Material",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Master",
        action="create",
        description="Register new finished goods, pith grades, or raw materials in catalog.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.products.edit",
        name="Edit Product Details",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Master",
        action="update",
        description="Update product names, selling prices, standard costs, and conversion factors.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.products.delete",
        name="Delete Product",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Master",
        action="delete",
        description="Remove unused product catalog records with zero historical movements.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.categories.manage",
        name="Manage Product Types",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Master",
        action="manage",
        description="Configure product types and classifications (Raw Material, Finished Good).",
        scope="company",
    ),
    PermissionDef(
        code="inventory.units.configure",
        name="Configure Units of Measurement",
        module="inventory",
        screen="Products & Materials",
        tab_name="Master Lookups",
        action="configure",
        description="Configure measurement units (KG, Bags, Litres, Pieces) and conversion factors.",
        scope="company",
    ),
    PermissionDef(
        code="inventory.ratios.configure",
        name="Configure Production Ratios",
        module="inventory",
        screen="Products & Materials",
        tab_name="Master Lookups",
        action="configure",
        description="Define standard conversion ratios between raw husks/fibre and finished coir/pith.",
        scope="company",
    ),

    # ── Asset Management ───────────────────────────────────────────────────────
    PermissionDef(
        code="assets.view",
        name="View Vehicles & Machinery",
        module="assets",
        screen="Assets Overview",
        tab_name="Overview",
        action="read",
        description="Browse vehicle fleet, factory machinery, maintenance alerts, and asset values.",
        scope="company",
    ),
    PermissionDef(
        code="assets.vehicles.create",
        name="Add Vehicle",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Directory",
        action="create",
        description="Register new transport vehicles with registration numbers, model, and year.",
        scope="company",
    ),
    PermissionDef(
        code="assets.vehicles.edit",
        name="Edit Vehicle Details",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Directory",
        action="update",
        description="Update vehicle specifications, status, fuel type, and assigned drivers.",
        scope="company",
    ),
    PermissionDef(
        code="assets.vehicles.delete",
        name="Delete Vehicle",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Directory",
        action="delete",
        description="Remove decommissioned vehicles from fleet records.",
        scope="company",
    ),
    PermissionDef(
        code="assets.vehicles.log_fuel",
        name="Log Vehicle Fuel",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Logs & Documents",
        action="create",
        description="Record fuel intake, litres, odometer readings, and fuel costs.",
        scope="company",
    ),
    PermissionDef(
        code="assets.vehicles.log_service",
        name="Log Vehicle Service & Repairs",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Logs & Documents",
        action="create",
        description="Record vehicle oil changes, tyre replacements, and external workshop invoices.",
        scope="company",
    ),
    PermissionDef(
        code="assets.vehicles.documents",
        name="Manage Vehicle Documents",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Logs & Documents",
        action="manage",
        description="Upload RC, insurance, pollution, road tax, and track statutory renewal dates.",
        scope="company",
    ),
    PermissionDef(
        code="assets.machinery.create",
        name="Add Factory Machine",
        module="assets",
        screen="Machinery",
        tab_name="Machine Directory",
        action="create",
        description="Register factory machines, defibring units, bailing presses, and serial numbers.",
        scope="company",
    ),
    PermissionDef(
        code="assets.machinery.edit",
        name="Edit Machine Details",
        module="assets",
        screen="Machinery",
        tab_name="Machine Directory",
        action="update",
        description="Update machine specifications, factory location, and operational status.",
        scope="company",
    ),
    PermissionDef(
        code="assets.machinery.delete",
        name="Delete Machine",
        module="assets",
        screen="Machinery",
        tab_name="Machine Directory",
        action="delete",
        description="Remove decommissioned machinery records.",
        scope="company",
    ),
    PermissionDef(
        code="assets.maintenance.record",
        name="Record Machine Maintenance",
        module="assets",
        screen="Machinery",
        tab_name="Machine Maintenance",
        action="record",
        description="Log preventive maintenance, grease schedules, repairs, and replaced spare parts.",
        scope="company",
    ),
    PermissionDef(
        code="assets.machinery.breakdown",
        name="Log Machine Breakdown & Downtime",
        module="assets",
        screen="Machinery",
        tab_name="Machine Maintenance",
        action="manage",
        description="Record machine breakdown events, repair downtime hours, and root causes.",
        scope="company",
    ),
    PermissionDef(
        code="assets.spare_parts.manage",
        name="Manage Spare Parts Inventory",
        module="assets",
        screen="Spare Parts",
        tab_name="Spares Inventory",
        action="manage",
        description="Manage spare part stock balances, reorder thresholds, and unit costs.",
        scope="company",
    ),
    PermissionDef(
        code="assets.spare_parts.categories",
        name="Manage Spares Categories",
        module="assets",
        screen="Spare Parts",
        tab_name="Spares Inventory",
        action="configure",
        description="Configure spare part categories for vehicle and factory machine spares.",
        scope="company",
    ),
    PermissionDef(
        code="assets.reports.export",
        name="Export Asset Reports",
        module="assets",
        screen="Asset Reports",
        tab_name="Expense Reports",
        action="export",
        description="Export fleet fuel logs, machine repair costs, and total maintenance summaries.",
        scope="company",
    ),

    # ── Universal Asset Management (Decisions 01–11, 20, 33, 34) ───────────────
    PermissionDef(
        code="universal_assets.view",
        name="View Universal Asset Register",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Asset Register",
        action="read",
        description="Browse the universal asset register including vehicles, machinery, and equipment across all asset types.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.create",
        name="Add Universal Asset",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Asset Register",
        action="create",
        description="Register a new asset using dynamic type-specific forms; posts acquisition cost to Central Transaction Ledger.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.edit",
        name="Edit Universal Asset",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Asset Register",
        action="update",
        description="Modify asset details, location, status, and dynamic field values including depreciation configuration.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.delete",
        name="Decommission / Delete Universal Asset",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Asset Register",
        action="delete",
        description="Retire or remove decommissioned assets from the register; clears active record but preserves audit history.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.maintenance.view",
        name="View Asset Maintenance Records",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Assets Maintenance",
        action="read",
        description="Inspect maintenance history, scheduled services, completed repairs, and spare part replacements.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.maintenance.create",
        name="Log Asset Maintenance",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Assets Maintenance",
        action="create",
        description="Create new maintenance records with workshop, technician, job description, and next service date.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.maintenance.edit",
        name="Edit Asset Maintenance Record",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Assets Maintenance",
        action="update",
        description="Update maintenance details, odometer, service type, and linked payment vouchers.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.maintenance.delete",
        name="Delete Asset Maintenance Record",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Assets Maintenance",
        action="delete",
        description="Remove erroneous maintenance entries; reversal of voucher posted to Central Transaction Ledger.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.report.view",
        name="View Universal Asset Reports",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Asset Reports",
        action="read",
        description="Access asset register, TCO analysis, maintenance cost breakdowns, and upcoming service reminders.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.config.view",
        name="View Asset Configuration",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Configuration",
        action="read",
        description="View asset types, layout sections, dynamic field definitions, and validation rules.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.config.create",
        name="Create Asset Type / Field Configuration",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Configuration",
        action="create",
        description="Define new asset types with custom fields, validation constraints, and section layouts.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.config.edit",
        name="Edit Asset Configuration",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Configuration",
        action="update",
        description="Modify existing asset types, adjust field ordering, and update validation rules (non-destructive).",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.config.delete",
        name="Delete Asset Type / Field",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Configuration",
        action="delete",
        description="Remove unused asset types and field definitions. Not permitted if any assets use the configuration.",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.document.upload",
        name="Upload Asset Maintenance Document",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Assets Maintenance",
        action="upload",
        description="Attach workshop invoices, job cards, and inspection reports to maintenance records (stored in MySQL LONGBLOB — Decision 34).",
        scope="company",
    ),
    PermissionDef(
        code="universal_assets.document.download",
        name="Download / Preview Asset Document",
        module="universal_assets",
        screen="Universal Assets",
        tab_name="Assets Maintenance",
        action="download",
        description="Retrieve and open previously uploaded maintenance documents from MySQL LONGBLOB storage.",
        scope="company",
    ),

    # ── Daily Ledger & Central Finance ─────────────────────────────────────────
    PermissionDef(
        code="ledger.transactions.view",
        name="View Central Ledger Transactions",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Ledger Transactions",
        action="read",
        description="Inspect daily cash flow vouchers, payment entries, and central transactions.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.transactions.debit",
        name="Record Debit (Expense) Transaction",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Ledger Transactions",
        action="create",
        description="Record expense vouchers, vendor payments, and operational cash outflows.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.transactions.credit",
        name="Record Credit (Income) Transaction",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Ledger Transactions",
        action="create",
        description="Record revenue, customer receipts, and incoming capital deposits.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.transactions.transfer",
        name="Transfer Funds Between Accounts",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Ledger Transactions",
        action="create",
        description="Execute internal fund transfers between bank accounts and cash in hand.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.transactions.delete",
        name="Delete / Reverse Transaction",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Ledger Transactions",
        action="delete",
        description="Void or reverse erroneous ledger transactions.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.transactions.post",
        name="Post Ledger Entries",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Ledger Transactions",
        action="post",
        description="Authorize and post journal entries to company balance sheets.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.transactions.sync",
        name="Sync Offline Transactions",
        module="ledger",
        screen="Daily Ledger",
        tab_name="Ledger Transactions",
        action="sync",
        description="Synchronize offline cash transactions to cloud database.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.view",
        name="View Payment Accounts",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Accounts Management",
        action="read",
        description="Inspect company bank accounts, UPI wallets, cash drawers, and current balances.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.manage",
        name="Create & Edit Payment Accounts",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Accounts Management",
        action="manage",
        description="Register new bank accounts, IFSC codes, and configure cash accounts.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.accounts.balance_adjust",
        name="Adjust Account Balance",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Accounts Management",
        action="manage",
        description="Perform manual opening balance adjustments and bank reconciliations.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.reports.view",
        name="View Financial Reports",
        module="ledger",
        screen="Financial Reports",
        tab_name="Reports & Statements",
        action="read",
        description="Inspect cash flow statements, profit & loss summaries, and category expenses.",
        scope="company",
    ),
    PermissionDef(
        code="ledger.reports.export",
        name="Export Financial Reports",
        module="ledger",
        screen="Financial Reports",
        tab_name="Reports & Statements",
        action="export",
        description="Export ledger journals, trial balances, and statements to CSV and PDF.",
        scope="company",
    ),

    # ── Settings & System Configurations ───────────────────────────────────────
    PermissionDef(
        code="config.items.view",
        name="View Company Settings",
        module="config",
        screen="Settings",
        tab_name="General Settings",
        action="read",
        description="Inspect company profile, contact address, tax numbers, and preferences.",
        scope="company",
    ),
    PermissionDef(
        code="config.items.update",
        name="Update Company Settings",
        module="config",
        screen="Settings",
        tab_name="General Settings",
        action="update",
        description="Modify company profile, financial year dates, logo, and invoice numbering.",
        scope="company",
    ),
    PermissionDef(
        code="config.items.manage",
        name="Manage Master Lookups",
        module="config",
        screen="Settings",
        tab_name="General Settings",
        action="manage",
        description="Configure lookup categories, customer groups, and vendor groups.",
        scope="company",
    ),
    PermissionDef(
        code="config.display_prefs.manage",
        name="Manage Display Preferences",
        module="config",
        screen="Settings",
        tab_name="Display Preferences",
        action="manage",
        description="Configure UI display density, dark theme, and currency formats.",
        scope="company",
    ),
    PermissionDef(
        code="database.status.view",
        name="View Cloud Database Status",
        module="database",
        screen="Cloud Database",
        tab_name="Cloud Database & Sync",
        action="read",
        description="Inspect Hostinger MySQL connectivity, response times, and database metrics.",
        scope="system",
    ),
    PermissionDef(
        code="database.provision",
        name="Provision Cloud Database",
        module="database",
        screen="Cloud Database",
        tab_name="Cloud Database & Sync",
        action="provision",
        description="Trigger database provisioning, table repairs, and automated schema migrations.",
        scope="system",
    ),
    PermissionDef(
        code="sync.status.view",
        name="View Sync Status",
        module="sync",
        screen="Cloud Database",
        tab_name="Cloud Database & Sync",
        action="read",
        description="Monitor background cloud synchronization queues, last sync times, and errors.",
        scope="system",
    ),
    PermissionDef(
        code="sync.manage",
        name="Trigger Manual Sync",
        module="sync",
        screen="Cloud Database",
        tab_name="Cloud Database & Sync",
        action="manage",
        description="Force manual bidirectional synchronization with Hostinger MySQL cloud database.",
        scope="system",
    ),

    # ── Notification Providers & Health Monitoring (Decisions 78–115) ────────
    PermissionDef(
        code="system.notifications.providers.view",
        name="View Notification Providers & Health",
        module="notifications",
        screen="Notification Management",
        tab_name="Providers & Health",
        action="read",
        description="Inspect notification provider configurations, health statuses, outages, and recovery logs.",
        scope="system",
    ),
    PermissionDef(
        code="system.notifications.providers.manage",
        name="Manage Notification Providers",
        module="notifications",
        screen="Notification Management",
        tab_name="Providers & Health",
        action="manage",
        description="Create, update, activate, deactivate, reactivate, or delete notification provider configurations.",
        scope="system",
    ),
    PermissionDef(
        code="system.notifications.recovery.manage",
        name="Failed Notification Recovery",
        module="notifications",
        screen="Notification Management",
        tab_name="Failed Notifications",
        action="resend",
        description="Access failed notification records, inspect delivery attempts timeline, and manually resend.",
        scope="system",
    ),

    # ── Documents & Attachments ────────────────────────────────────────────────
    PermissionDef(
        code="documents.attachments.view",
        name="View Uploaded Documents",
        module="documents",
        screen="Documents",
        tab_name="File Storage",
        action="read",
        description="Inspect uploaded bill vouchers, payment receipts, and vehicle document files.",
        scope="company",
    ),
    PermissionDef(
        code="documents.attachments.upload",
        name="Upload Document Files",
        module="documents",
        screen="Documents",
        tab_name="File Storage",
        action="upload",
        description="Attach PDF bills, photo vouchers, and maintenance receipts to transactions.",
        scope="company",
    ),
    PermissionDef(
        code="documents.attachments.download",
        name="Download Document Files",
        module="documents",
        screen="Documents",
        tab_name="File Storage",
        action="download",
        description="Download and export document attachments from cloud storage.",
        scope="company",
    ),
    PermissionDef(
        code="documents.attachments.delete",
        name="Delete Document Files",
        module="documents",
        screen="Documents",
        tab_name="File Storage",
        action="delete",
        description="Permanently remove file attachments from cloud storage.",
        scope="company",
    ),

    # ── System Administration & RBAC ───────────────────────────────────────────
    # Organisation Management
    PermissionDef(
        code="organisation.view",
        name="View Organisations",
        module="organisation",
        screen="Organisations",
        tab_name="Organisation Management",
        action="read",
        description="View organizations registered on the platform.",
        scope="organisation",
    ),
    PermissionDef(
        code="organisation.create",
        name="Create Organisation",
        module="organisation",
        screen="Organisations",
        tab_name="Organisation Management",
        action="create",
        description="Register new enterprise organizations on the platform.",
        scope="system",
    ),
    PermissionDef(
        code="organisation.edit",
        name="Edit Organisation Details",
        module="organisation",
        screen="Organisations",
        tab_name="Organisation Management",
        action="update",
        description="Update organization business details, legal name, and registration code.",
        scope="organisation",
    ),
    PermissionDef(
        code="organisation.change_status",
        name="Activate / Deactivate Organisation",
        module="organisation",
        screen="Organisations",
        tab_name="Organisation Management",
        action="change_status",
        description="Toggle organization active status and suspend access for all member companies.",
        scope="system",
    ),
    PermissionDef(
        code="organisation.delete",
        name="Delete Organisation",
        module="organisation",
        screen="Organisations",
        tab_name="Organisation Management",
        action="delete",
        description="Remove empty organizations without active companies or records.",
        scope="system",
    ),
    PermissionDef(
        code="organisation.companies.view",
        name="View Organisation Companies",
        module="organisation",
        screen="Organisations",
        tab_name="Organisation Management",
        action="read",
        description="Browse all companies provisioned under an authorized organization.",
        scope="organisation",
    ),

    # Company Management
    PermissionDef(
        code="company.view",
        name="View Companies",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="read",
        description="Browse company workspaces and tenant accounts.",
        scope="company",
    ),
    PermissionDef(
        code="company.details.view",
        name="View Detailed Company Settings",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="details_view",
        description="View company database connection details, address, and credentials.",
        scope="company",
    ),
    PermissionDef(
        code="company.create",
        name="Create Company",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="create",
        description="Provision new company workspaces or dedicated Hostinger tenant databases.",
        scope="organisation",
    ),
    PermissionDef(
        code="company.edit",
        name="Edit Company Details",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="update",
        description="Modify company name, code, address, and tax configuration.",
        scope="company",
    ),
    PermissionDef(
        code="company.change_status",
        name="Activate / Deactivate Company",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="change_status",
        description="Enable or disable access to a specific company workspace.",
        scope="organisation",
    ),
    PermissionDef(
        code="company.delete",
        name="Delete Company",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="delete",
        description="Remove empty company workspaces from the registry.",
        scope="organisation",
    ),
    PermissionDef(
        code="company.database.provision",
        name="Provision Company Database",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="provision",
        description="Initialize tenant schema tables in dedicated Hostinger database.",
        scope="system",
    ),
    PermissionDef(
        code="company.database.retry",
        name="Retry Failed Database Provisioning",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="manage",
        description="Rerun failed database provisioning jobs.",
        scope="organisation",
    ),
    PermissionDef(
        code="company.database.status.view",
        name="View DB Provisioning Status",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="read",
        description="Check database provisioning health, connection errors, and status.",
        scope="organisation",
    ),
    PermissionDef(
        code="company.migration.status.view",
        name="View Schema Migration Status",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="read",
        description="Inspect schema migration versions applied to tenant databases.",
        scope="system",
    ),
    PermissionDef(
        code="company.users.assign",
        name="Assign Users to Company",
        module="company",
        screen="Companies",
        tab_name="Company Management",
        action="assign_users",
        description="Grant user accounts access to an active company workspace.",
        scope="company",
    ),

    # Users Management
    PermissionDef(
        code="users.view",
        name="View User Directory",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="read",
        description="List registered user accounts and their authorized companies.",
        scope="company",
    ),
    PermissionDef(
        code="users.details.view",
        name="View User Profile Details",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="details_view",
        description="Inspect user profile details, email, phone, and company memberships.",
        scope="company",
    ),
    PermissionDef(
        code="users.create",
        name="Create User Profile",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="create",
        description="Create new user login profiles with username, role, and password.",
        scope="company",
    ),
    PermissionDef(
        code="users.edit",
        name="Edit User Profile",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="update",
        description="Update user personal details, contact info, email, and designation.",
        scope="company",
    ),
    PermissionDef(
        code="users.change_status",
        name="Activate / Deactivate User",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="change_status",
        description="Block or restore user login access to the platform.",
        scope="company",
    ),
    PermissionDef(
        code="users.delete",
        name="Delete User Profile",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="delete",
        description="Permanently delete user accounts.",
        scope="company",
    ),
    PermissionDef(
        code="users.password.reset",
        name="Reset User Password",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="password_reset",
        description="Set new password credentials for a user account.",
        scope="company",
    ),
    PermissionDef(
        code="users.company.assign",
        name="Assign Company Access",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="company_assign",
        description="Assign additional company workspaces to a user account.",
        scope="company",
    ),
    PermissionDef(
        code="users.company.revoke",
        name="Revoke Company Access",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="company_revoke",
        description="Remove a user account's access to a company workspace.",
        scope="company",
    ),
    PermissionDef(
        code="users.profile_picture.manage",
        name="Manage User Profile Photos",
        module="users",
        screen="Users",
        tab_name="User Directory",
        action="manage",
        description="Upload, update, or remove user profile pictures.",
        scope="company",
    ),

    # Roles Management
    PermissionDef(
        code="roles.view",
        name="View Roles Catalog",
        module="roles",
        screen="Roles",
        tab_name="Role Definitions",
        action="read",
        description="Browse custom and system role definitions across authorized scopes.",
        scope="company",
    ),
    PermissionDef(
        code="roles.details.view",
        name="View Role Details",
        module="roles",
        screen="Roles",
        tab_name="Role Definitions",
        action="details_view",
        description="Inspect assigned permissions, scope, and user counts for a role.",
        scope="company",
    ),
    PermissionDef(
        code="roles.create",
        name="Create Role",
        module="roles",
        screen="Roles",
        tab_name="Role Definitions",
        action="create",
        description="Create new custom roles scoped to company, organization, or system level.",
        scope="company",
    ),
    PermissionDef(
        code="roles.edit",
        name="Edit Role Details",
        module="roles",
        screen="Roles",
        tab_name="Role Definitions",
        action="update",
        description="Modify role names, descriptions, and operational scopes.",
        scope="company",
    ),
    PermissionDef(
        code="roles.change_status",
        name="Activate / Deactivate Role",
        module="roles",
        screen="Roles",
        tab_name="Role Definitions",
        action="change_status",
        description="Enable or disable a role for new user assignments.",
        scope="company",
    ),
    PermissionDef(
        code="roles.delete",
        name="Delete Role",
        module="roles",
        screen="Roles",
        tab_name="Role Definitions",
        action="delete",
        description="Delete unassigned custom roles from the platform.",
        scope="company",
    ),

    # Role Permissions Matrix
    PermissionDef(
        code="roles.permissions.view",
        name="View Permissions Matrix",
        module="roles",
        screen="Role Permissions",
        tab_name="Permissions Matrix",
        action="read",
        description="View the interactive permission matrix and granted capabilities for roles.",
        scope="company",
    ),
    PermissionDef(
        code="roles.permissions.grant",
        name="Grant / Revoke Role Permissions",
        module="roles",
        screen="Role Permissions",
        tab_name="Permissions Matrix",
        action="grant",
        description="Customize and save granular permission assignments for custom roles.",
        scope="company",
    ),
    PermissionDef(
        code="roles.effective_permissions.view",
        name="Inspect Effective Permissions",
        module="roles",
        screen="Role Permissions",
        tab_name="Permissions Matrix",
        action="read",
        description="Simulate and inspect calculated effective permissions for any user in a company.",
        scope="company",
    ),
    PermissionDef(
        code="permissions.view",
        name="View Permission Registry",
        module="permissions",
        screen="Role Permissions",
        tab_name="Permissions Matrix",
        action="read",
        description="Browse all registered application features, screens, and permission codes.",
        scope="system",
    ),
    PermissionDef(
        code="permissions.manage",
        name="Manage Permission Definitions",
        module="permissions",
        screen="Role Permissions",
        tab_name="Permissions Matrix",
        action="manage",
        description="Synchronize, register, and update system permission definitions.",
        scope="system",
    ),

    # User Role Assignments
    PermissionDef(
        code="users.roles.assign",
        name="Assign Role to User",
        module="users",
        screen="User Roles",
        tab_name="Role Assignments",
        action="assign",
        description="Assign a role to a user for an organization or company workspace.",
        scope="company",
    ),
    PermissionDef(
        code="users.roles.change",
        name="Change User Role Assignment",
        module="users",
        screen="User Roles",
        tab_name="Role Assignments",
        action="update",
        description="Switch a user's active role assignment to a different role.",
        scope="company",
    ),
    PermissionDef(
        code="users.roles.revoke",
        name="Revoke User Role Assignment",
        module="users",
        screen="User Roles",
        tab_name="Role Assignments",
        action="revoke",
        description="Remove a user's role assignment from a company workspace.",
        scope="company",
    ),

    # Audit Trail
    PermissionDef(
        code="audit.logs.view",
        name="View Audit Trail",
        module="audit",
        screen="Audit Trail",
        tab_name="Audit Logs",
        action="read",
        description="Inspect security event logs, entity modifications, and user activity.",
        scope="company",
    ),
    PermissionDef(
        code="audit.logs.export",
        name="Export Audit Logs",
        module="audit",
        screen="Audit Trail",
        tab_name="Audit Logs",
        action="export",
        description="Export security audit trails and change logs to CSV or JSON format.",
        scope="company",
    ),

    # ── Lookup Management (Contextual Lookups & Options) ───────────────────────
    PermissionDef(
        code="lookup.general.view",
        name="View Lookup Values",
        module="config",
        screen="Settings",
        tab_name="General Configuration Lookups",
        action="read",
        description="View configuration lookup values and dropdown options across all modules.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general.create",
        name="Add Lookup Values",
        module="config",
        screen="Settings",
        tab_name="General Configuration Lookups",
        action="create",
        description="Add new lookup values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general.edit",
        name="Edit Lookup Values",
        module="config",
        screen="Settings",
        tab_name="General Configuration Lookups",
        action="update",
        description="Modify existing lookup values and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.general.delete",
        name="Delete Lookup Values",
        module="config",
        screen="Settings",
        tab_name="General Configuration Lookups",
        action="delete",
        description="Remove lookup values and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.unit_of_measurement.view",
        name="View Units of Measurement",
        module="inventory",
        screen="Products & Materials",
        tab_name="Unit of Measurement",
        action="read",
        description="View units of measurement list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.unit_of_measurement.create",
        name="Add Unit of Measurement",
        module="inventory",
        screen="Products & Materials",
        tab_name="Unit of Measurement",
        action="create",
        description="Create new unit of measurement values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.unit_of_measurement.edit",
        name="Edit Unit of Measurement",
        module="inventory",
        screen="Products & Materials",
        tab_name="Unit of Measurement",
        action="update",
        description="Update existing unit of measurement definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.unit_of_measurement.delete",
        name="Delete Unit of Measurement",
        module="inventory",
        screen="Products & Materials",
        tab_name="Unit of Measurement",
        action="delete",
        description="Remove unit of measurement lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_type.view",
        name="View Vehicle Types",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Type Lookup",
        action="read",
        description="View vehicle types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_type.create",
        name="Add Vehicle Type",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Type Lookup",
        action="create",
        description="Create new vehicle type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_type.edit",
        name="Edit Vehicle Type",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Type Lookup",
        action="update",
        description="Update existing vehicle type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_type.delete",
        name="Delete Vehicle Type",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Type Lookup",
        action="delete",
        description="Remove vehicle type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_document_type.view",
        name="View Vehicle Document Types",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Document Type Lookup",
        action="read",
        description="View vehicle document types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_document_type.create",
        name="Add Vehicle Document Type",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Document Type Lookup",
        action="create",
        description="Create new vehicle document type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_document_type.edit",
        name="Edit Vehicle Document Type",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Document Type Lookup",
        action="update",
        description="Update existing vehicle document type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vehicle_document_type.delete",
        name="Delete Vehicle Document Type",
        module="assets",
        screen="Vehicles",
        tab_name="Vehicle Document Type Lookup",
        action="delete",
        description="Remove vehicle document type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_type.view",
        name="View Maintenance Types",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Type Lookup",
        action="read",
        description="View maintenance types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_type.create",
        name="Add Maintenance Type",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Type Lookup",
        action="create",
        description="Create new maintenance type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_type.edit",
        name="Edit Maintenance Type",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Type Lookup",
        action="update",
        description="Update existing maintenance type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_type.delete",
        name="Delete Maintenance Type",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Type Lookup",
        action="delete",
        description="Remove maintenance type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_spare.view",
        name="View Spares Particulars",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Spares Particular Lookup",
        action="read",
        description="View spares particulars list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_spare.create",
        name="Add Maintenance Particular Spare",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Spares Particular Lookup",
        action="create",
        description="Create new maintenance particular spare values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_spare.edit",
        name="Edit Maintenance Particular Spare",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Spares Particular Lookup",
        action="update",
        description="Update existing maintenance particular spare definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_spare.delete",
        name="Delete Maintenance Particular Spare",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Spares Particular Lookup",
        action="delete",
        description="Remove maintenance particular spare lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_service.view",
        name="View Service Particulars",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Service Particular Lookup",
        action="read",
        description="View service particulars list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_service.create",
        name="Add Maintenance Particular Service",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Service Particular Lookup",
        action="create",
        description="Create new maintenance particular service values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_service.edit",
        name="Edit Maintenance Particular Service",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Service Particular Lookup",
        action="update",
        description="Update existing maintenance particular service definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_service.delete",
        name="Delete Maintenance Particular Service",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Service Particular Lookup",
        action="delete",
        description="Remove maintenance particular service lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_repair.view",
        name="View Repair Particulars",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Repair Particular Lookup",
        action="read",
        description="View repair particulars list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_repair.create",
        name="Add Maintenance Particular Repair",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Repair Particular Lookup",
        action="create",
        description="Create new maintenance particular repair values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_repair.edit",
        name="Edit Maintenance Particular Repair",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Repair Particular Lookup",
        action="update",
        description="Update existing maintenance particular repair definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_repair.delete",
        name="Delete Maintenance Particular Repair",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Repair Particular Lookup",
        action="delete",
        description="Remove maintenance particular repair lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_tax.view",
        name="View Tax Particulars",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Tax Particular Lookup",
        action="read",
        description="View tax particulars list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_tax.create",
        name="Add Maintenance Particular Tax",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Tax Particular Lookup",
        action="create",
        description="Create new maintenance particular tax values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_tax.edit",
        name="Edit Maintenance Particular Tax",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Tax Particular Lookup",
        action="update",
        description="Update existing maintenance particular tax definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.maintenance_particular_tax.delete",
        name="Delete Maintenance Particular Tax",
        module="assets",
        screen="Machinery",
        tab_name="Maintenance Tax Particular Lookup",
        action="delete",
        description="Remove maintenance particular tax lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.customer_group.view",
        name="View Customer Groups",
        module="sales",
        screen="Sales",
        tab_name="Customer Group Lookup",
        action="read",
        description="View customer groups list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.customer_group.create",
        name="Add Customer Group",
        module="sales",
        screen="Sales",
        tab_name="Customer Group Lookup",
        action="create",
        description="Create new customer group values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.customer_group.edit",
        name="Edit Customer Group",
        module="sales",
        screen="Sales",
        tab_name="Customer Group Lookup",
        action="update",
        description="Update existing customer group definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.customer_group.delete",
        name="Delete Customer Group",
        module="sales",
        screen="Sales",
        tab_name="Customer Group Lookup",
        action="delete",
        description="Remove customer group lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vendor_group.view",
        name="View Vendor Groups",
        module="purchases",
        screen="Purchases",
        tab_name="Vendor Group Lookup",
        action="read",
        description="View vendor groups list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vendor_group.create",
        name="Add Vendor Group",
        module="purchases",
        screen="Purchases",
        tab_name="Vendor Group Lookup",
        action="create",
        description="Create new vendor group values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vendor_group.edit",
        name="Edit Vendor Group",
        module="purchases",
        screen="Purchases",
        tab_name="Vendor Group Lookup",
        action="update",
        description="Update existing vendor group definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.vendor_group.delete",
        name="Delete Vendor Group",
        module="purchases",
        screen="Purchases",
        tab_name="Vendor Group Lookup",
        action="delete",
        description="Remove vendor group lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.view",
        name="View Payment Account Types",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Type Lookup",
        action="read",
        description="View payment account types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.create",
        name="Add Payment Account Type",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Type Lookup",
        action="create",
        description="Create new payment account type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.edit",
        name="Edit Payment Account Type",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Type Lookup",
        action="update",
        description="Update existing payment account type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account_type.delete",
        name="Delete Payment Account Type",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Type Lookup",
        action="delete",
        description="Remove payment account type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account.view",
        name="View Payment Accounts",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Lookup",
        action="read",
        description="View payment accounts list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account.create",
        name="Add Payment Account",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Lookup",
        action="create",
        description="Create new payment account values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account.edit",
        name="Edit Payment Account",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Lookup",
        action="update",
        description="Update existing payment account definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.payment_account.delete",
        name="Delete Payment Account",
        module="ledger",
        screen="Payment Accounts",
        tab_name="Payment Account Lookup",
        action="delete",
        description="Remove payment account lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_type.view",
        name="View Factory Asset Types",
        module="assets",
        screen="Machinery",
        tab_name="Factory Asset Type Lookup",
        action="read",
        description="View factory asset types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_type.create",
        name="Add Factory Asset Type",
        module="assets",
        screen="Machinery",
        tab_name="Factory Asset Type Lookup",
        action="create",
        description="Create new factory asset type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_type.edit",
        name="Edit Factory Asset Type",
        module="assets",
        screen="Machinery",
        tab_name="Factory Asset Type Lookup",
        action="update",
        description="Update existing factory asset type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_type.delete",
        name="Delete Factory Asset Type",
        module="assets",
        screen="Machinery",
        tab_name="Factory Asset Type Lookup",
        action="delete",
        description="Remove factory asset type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_machinery.view",
        name="View Machinery Particulars",
        module="assets",
        screen="Machinery",
        tab_name="Machinery Particular Lookup",
        action="read",
        description="View machinery particulars list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_machinery.create",
        name="Add Factory Asset Particular Machinery",
        module="assets",
        screen="Machinery",
        tab_name="Machinery Particular Lookup",
        action="create",
        description="Create new factory asset particular machinery values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_machinery.edit",
        name="Edit Factory Asset Particular Machinery",
        module="assets",
        screen="Machinery",
        tab_name="Machinery Particular Lookup",
        action="update",
        description="Update existing factory asset particular machinery definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_machinery.delete",
        name="Delete Factory Asset Particular Machinery",
        module="assets",
        screen="Machinery",
        tab_name="Machinery Particular Lookup",
        action="delete",
        description="Remove factory asset particular machinery lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_electronics.view",
        name="View Electronics Particulars",
        module="assets",
        screen="Machinery",
        tab_name="Electronics Particular Lookup",
        action="read",
        description="View electronics particulars list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_electronics.create",
        name="Add Factory Asset Particular Electronics",
        module="assets",
        screen="Machinery",
        tab_name="Electronics Particular Lookup",
        action="create",
        description="Create new factory asset particular electronics values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_electronics.edit",
        name="Edit Factory Asset Particular Electronics",
        module="assets",
        screen="Machinery",
        tab_name="Electronics Particular Lookup",
        action="update",
        description="Update existing factory asset particular electronics definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_electronics.delete",
        name="Delete Factory Asset Particular Electronics",
        module="assets",
        screen="Machinery",
        tab_name="Electronics Particular Lookup",
        action="delete",
        description="Remove factory asset particular electronics lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_others.view",
        name="View Others Particulars",
        module="assets",
        screen="Machinery",
        tab_name="Other Assets Particular Lookup",
        action="read",
        description="View others particulars list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_others.create",
        name="Add Factory Asset Particular Others",
        module="assets",
        screen="Machinery",
        tab_name="Other Assets Particular Lookup",
        action="create",
        description="Create new factory asset particular others values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_others.edit",
        name="Edit Factory Asset Particular Others",
        module="assets",
        screen="Machinery",
        tab_name="Other Assets Particular Lookup",
        action="update",
        description="Update existing factory asset particular others definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_asset_particular_others.delete",
        name="Delete Factory Asset Particular Others",
        module="assets",
        screen="Machinery",
        tab_name="Other Assets Particular Lookup",
        action="delete",
        description="Remove factory asset particular others lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_document_type.view",
        name="View Factory Document Types",
        module="assets",
        screen="Machinery",
        tab_name="Factory Document Type Lookup",
        action="read",
        description="View factory document types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_document_type.create",
        name="Add Factory Document Type",
        module="assets",
        screen="Machinery",
        tab_name="Factory Document Type Lookup",
        action="create",
        description="Create new factory document type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_document_type.edit",
        name="Edit Factory Document Type",
        module="assets",
        screen="Machinery",
        tab_name="Factory Document Type Lookup",
        action="update",
        description="Update existing factory document type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.factory_document_type.delete",
        name="Delete Factory Document Type",
        module="assets",
        screen="Machinery",
        tab_name="Factory Document Type Lookup",
        action="delete",
        description="Remove factory document type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.wage_type.view",
        name="View Wage Types",
        module="hr",
        screen="Employees",
        tab_name="Wage Type Lookup",
        action="read",
        description="View wage types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.wage_type.create",
        name="Add Wage Type",
        module="hr",
        screen="Employees",
        tab_name="Wage Type Lookup",
        action="create",
        description="Create new wage type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.wage_type.edit",
        name="Edit Wage Type",
        module="hr",
        screen="Employees",
        tab_name="Wage Type Lookup",
        action="update",
        description="Update existing wage type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.wage_type.delete",
        name="Delete Wage Type",
        module="hr",
        screen="Employees",
        tab_name="Wage Type Lookup",
        action="delete",
        description="Remove wage type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.product_type.view",
        name="View Product Types",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Type",
        action="read",
        description="View product types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.product_type.create",
        name="Add Product Type",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Type",
        action="create",
        description="Create new product type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.product_type.edit",
        name="Edit Product Type",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Type",
        action="update",
        description="Update existing product type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.product_type.delete",
        name="Delete Product Type",
        module="inventory",
        screen="Products & Materials",
        tab_name="Product Type",
        action="delete",
        description="Remove product type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.view",
        name="View Job Types",
        module="hr",
        screen="Job Work",
        tab_name="Job Type Lookup",
        action="read",
        description="View job types list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.create",
        name="Add Job Type",
        module="hr",
        screen="Job Work",
        tab_name="Job Type Lookup",
        action="create",
        description="Create new job type values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.edit",
        name="Edit Job Type",
        module="hr",
        screen="Job Work",
        tab_name="Job Type Lookup",
        action="update",
        description="Update existing job type definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.job_type.delete",
        name="Delete Job Type",
        module="hr",
        screen="Job Work",
        tab_name="Job Type Lookup",
        action="delete",
        description="Remove job type lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.designation.view",
        name="View Designations",
        module="hr",
        screen="Employees",
        tab_name="Designation Lookup",
        action="read",
        description="View designations list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.designation.create",
        name="Add Designation",
        module="hr",
        screen="Employees",
        tab_name="Designation Lookup",
        action="create",
        description="Create new designation values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.designation.edit",
        name="Edit Designation",
        module="hr",
        screen="Employees",
        tab_name="Designation Lookup",
        action="update",
        description="Update existing designation definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.designation.delete",
        name="Delete Designation",
        module="hr",
        screen="Employees",
        tab_name="Designation Lookup",
        action="delete",
        description="Remove designation lookup options from the system.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.department.view",
        name="View Departments",
        module="hr",
        screen="Employees",
        tab_name="Department Lookup",
        action="read",
        description="View departments list and configuration options.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.department.create",
        name="Add Department",
        module="hr",
        screen="Employees",
        tab_name="Department Lookup",
        action="create",
        description="Create new department values directly or via contextual dropdowns.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.department.edit",
        name="Edit Department",
        module="hr",
        screen="Employees",
        tab_name="Department Lookup",
        action="update",
        description="Update existing department definitions and properties.",
        scope="company",
    ),
    PermissionDef(
        code="lookup.department.delete",
        name="Delete Department",
        module="hr",
        screen="Employees",
        tab_name="Department Lookup",
        action="delete",
        description="Remove department lookup options from the system.",
        scope="company",
    ),
]


# ─────────────────────────────────────────────────────────────────────────────
# Central Registry Functions
# ─────────────────────────────────────────────────────────────────────────────

def get_permission_by_code(code: str) -> Optional[PermissionDef]:
    """Retrieve permission definition by code."""
    for p in MASTER_PERMISSIONS:
        if p.code == code:
            return p
    return None


def register_permission(perm: PermissionDef) -> None:
    """
    Extensible registration hook: allows any new module, screen, or feature
    to declare its permissions at runtime or module import.
    """
    for i, existing in enumerate(MASTER_PERMISSIONS):
        if existing.code == perm.code:
            MASTER_PERMISSIONS[i] = perm
            return
    MASTER_PERMISSIONS.append(perm)


def sync_permissions(db: Session, force: bool = False) -> Dict[str, int]:
    """
    Idempotent Synchronization Engine:
    1. Reconciles legacy null `permission_code` entries safely.
    2. Removes invalid temporary test artifacts.
    3. Inserts any newly declared permissions without overwriting existing role mappings.
    4. Safely updates human-friendly metadata (name, screen, tab_name, description, scope).
    5. Returns summary counts of updated, inserted, and unchanged records.
    """
    import models

    stats = {
        "inserted": 0,
        "updated": 0,
        "reconciled_nulls": 0,
        "total_active": len(MASTER_PERMISSIONS),
    }

    # Step 1: Clean up any test artifacts (e.g. mod_admin_*)
    artifact_perms = db.query(models.Permission).filter(
        models.Permission.permission_code.like("mod_admin_%")
    ).all()
    if artifact_perms:
        artifact_ids = [p.id for p in artifact_perms]
        db.query(models.RolePermission).filter(
            models.RolePermission.permission_id.in_(artifact_ids)
        ).delete(synchronize_session=False)
        db.query(models.Permission).filter(
            models.Permission.id.in_(artifact_ids)
        ).delete(synchronize_session=False)

    # Step 2: Fix legacy null permission_code entries
    null_perms = db.query(models.Permission).filter(
        models.Permission.permission_code.is_(None)
    ).all()

    for np in null_perms:
        mod = (np.module or "general").lower().strip()
        act = (np.action or "read").lower().strip()
        derived_code = f"{mod}.{act}"

        # Check if derived code already exists on another row
        collision = db.query(models.Permission).filter(
            models.Permission.permission_code == derived_code,
            models.Permission.id != np.id
        ).first()

        if collision:
            # Reassign any role_permissions from np to collision before deleting np
            db.query(models.RolePermission).filter(
                models.RolePermission.permission_id == np.id
            ).update({"permission_id": collision.id}, synchronize_session=False)
            db.delete(np)
            stats["reconciled_nulls"] += 1
        else:
            np.permission_code = derived_code
            stats["reconciled_nulls"] += 1

    db.commit()

    # Step 3: Fetch all existing permissions by permission_code
    existing_all = db.query(models.Permission).all()
    existing_by_code: Dict[str, models.Permission] = {
        p.permission_code: p for p in existing_all if p.permission_code
    }
    existing_by_mod_act: Dict[Tuple[str, str], models.Permission] = {
        (p.module, p.action): p for p in existing_all if p.module and p.action
    }

    now = datetime.datetime.now(datetime.timezone.utc)

    # Step 4: Synchronize Master Permissions
    for p_def in MASTER_PERMISSIONS:
        target = existing_by_code.get(p_def.code)

        # Fallback match for legacy coarse entries (e.g. "hr.create")
        if not target:
            target = existing_by_mod_act.get((p_def.module, p_def.action))
            # Only adopt if the legacy code is exact or matches
            if target and target.permission_code and target.permission_code != p_def.code:
                # Target already has a distinct code, do not overwrite; create new granular entry
                target = None

        if target:
            # Update metadata additively
            changed = False
            if target.permission_code != p_def.code:
                target.permission_code = p_def.code
                changed = True
            if getattr(target, "name", None) != p_def.name:
                setattr(target, "name", p_def.name)
                changed = True
            if getattr(target, "screen", None) != p_def.screen:
                setattr(target, "screen", p_def.screen)
                changed = True
            if getattr(target, "tab_name", None) != p_def.tab_name:
                setattr(target, "tab_name", p_def.tab_name)
                changed = True
            if target.page_name != p_def.screen:
                target.page_name = p_def.screen
                changed = True
            if target.description != p_def.description:
                target.description = p_def.description
                changed = True
            if getattr(target, "scope", None) != p_def.scope:
                setattr(target, "scope", p_def.scope)
                changed = True
            if getattr(target, "is_active", True) != p_def.is_active:
                setattr(target, "is_active", p_def.is_active)
                changed = True

            if changed:
                target.updated_at = now
                stats["updated"] += 1
        else:
            # Insert new permission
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
                is_active=p_def.is_active,
                created_at=now,
                updated_at=now,
            )
            db.add(new_p)
            stats["inserted"] += 1

    db.commit()
    return stats


def validate_permissions(db: Session) -> Dict[str, List[str]]:
    """
    Automated Validation Tool:
    - Verifies no duplicates exist in MASTER_PERMISSIONS.
    - Confirms all declared permissions are present in the database.
    - Detects any database permissions not in MASTER_PERMISSIONS.
    - Identifies missing permission checks or orphaned keys.
    """
    import models

    issues: Dict[str, List[str]] = {
        "duplicate_declared_codes": [],
        "missing_from_database": [],
        "unregistered_in_database": [],
        "null_codes_in_database": [],
    }

    # 1. Check duplicate codes in declared list
    seen = set()
    for p in MASTER_PERMISSIONS:
        if p.code in seen:
            issues["duplicate_declared_codes"].append(p.code)
        seen.add(p.code)

    # 2. Check DB status
    db_perms = db.query(models.Permission).all()
    db_codes = {p.permission_code for p in db_perms if p.permission_code}

    for p in MASTER_PERMISSIONS:
        if p.code not in db_codes:
            issues["missing_from_database"].append(p.code)

    for p in db_perms:
        if not p.permission_code:
            issues["null_codes_in_database"].append(f"ID {p.id}: module={p.module}, action={p.action}")
        elif p.permission_code not in seen:
            issues["unregistered_in_database"].append(p.permission_code)

    issues["is_valid"] = (
        len(issues["duplicate_declared_codes"]) == 0
        and len(issues["missing_from_database"]) == 0
        and len(issues["null_codes_in_database"]) == 0
    )

    return issues


def get_default_permission_codes_for_level(level: str) -> List[str]:
    """
    Returns baseline permission codes for the 4 User Access Levels:
    - 'system': Universal access across all 144+ platform features.
    - 'organisation': Operational and company-management features within the organization.
    - 'company': Company-scoped operational permissions (excluding role & permission administration).
    - 'read_only': Strict view-only permissions (read, view, list, export, print) across operational modules.
    """
    lvl = (level or "").lower().strip()
    read_actions = {"read", "view", "list", "export", "print", "download", "details_view"}

    if lvl == "system":
        return [p.code for p in MASTER_PERMISSIONS if p.is_active]

    elif lvl in ("organisation", "organization"):
        # Organization-wide operational and company-management permissions
        return [
            p.code for p in MASTER_PERMISSIONS
            if p.is_active
            and p.scope in ("organisation", "organization", "company")
            and not p.code.startswith(("system.database", "system.sync", "system.cloud"))
        ]

    elif lvl == "company":
        # Company-specific operational permissions
        return [
            p.code for p in MASTER_PERMISSIONS
            if p.is_active
            and p.scope == "company"
            and not p.code.startswith(("system.", "roles.", "permissions."))
        ]

    elif lvl in ("read_only", "readonly"):
        # View-only access across business operations, strictly prohibiting state-changing mutations
        return [
            p.code for p in MASTER_PERMISSIONS
            if p.is_active
            and p.action in read_actions
            and p.scope in ("company", "organisation", "organization")
            and not p.code.startswith(("system.", "roles.", "permissions."))
        ]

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

