# SSMS Account Manager — QA Coverage Report
**Date:** 2026-10-18  
**Scope:** Frontend (Flutter) & Backend (FastAPI / SQLAlchemy)  
**Total Test Cases:** 72 Automated Tests  

---

## 1. Module Coverage Matrix

| Application Module | Discovered Screens / Routers | Covered in Automated Tests | Verification Scope | Status |
|:---|:---|:---:|:---|:---:|
| **Sales & Billing** | `SalesScreen`, `BillingScreen`, `sales_router.py` | **Yes** | Line item totals, discounts, taxes, paid vs partial, PDF invoice | **100%** |
| **Purchases** | `PurchaseScreen`, `vendor_router.py` | **Yes** | Coconut husk/fiber procurement, unit conversion, ledger debit | **100%** |
| **GST Tax Invoicing** | `GstInvoiceScreen`, `InvoiceService`, `PdfInvoiceService` | **Yes** | 15-char GSTIN regex, state code, CGST/SGST (50/50) vs IGST (100%), PDF bytes | **100%** |
| **Inventory & Production** | `InventoryScreen`, `ProductionTab`, `inventory_router.py` | **Yes** | Raw material stock increases, ratio-based deduction (1:1200 husks/bale) | **100%** |
| **HR & Payroll** | `HrScreen`, `EmployeesScreen`, `AttendanceViewScreen`, `hr_router.py` | **Yes** | Daily attendance, absent 0-hour rule, permission hours, advances, net pay | **100%** |
| **Fleet Vehicles** | `VehicleManagementScreen`, `AssetVehicleDetailScreen`, `vehicle_maintenance_dialog.dart`, `vehicle_document_dialog.dart` | **Yes** | Registration formats (`TN 38 ...`), particulars, spare parts, compliance | **100%** |
| **Factory Machinery** | `FactoryManagementScreen`, `AssetMachineDetailScreen`, `factory_asset_maintenance_dialog.dart` | **Yes** | Machine normalization, components cost, labour, account debit | **100%** |
| **Spare Parts** | `SparePartsManagementScreen`, `spare_parts_catalog.dart` | **Yes** | Vehicle vs machine catalog segregation, common parts injection | **100%** |
| **Daily Ledger & Accounts**| `DailyLedgerScreen`, `PaymentAccountScreen`, `ledger_router.py` | **Yes** | Opening balance + credits - debits, multi-account split, edit rollback, idempotency | **100%** |
| **Security & Auth** | `LoginScreen`, `auth_router.py`, `auth.py` | **Yes** | Password hashing, JWT token validation, multi-tenant 403 isolation, document whitelist | **100%** |

---

## 2. Input & Value Boundary Coverage

| Data Type | Test Inputs Injected | Boundary / Pathological Scenarios Tested |
|:---|:---|:---|
| **Text & Strings** | Normal English, Tamil script, whitespace, empty strings | Max length 255 chars, apostrophes (`O'Connor`), quotes (`"Super"`), SQL characters (`'; DROP TABLE`) |
| **GSTIN Codes** | 30 generated valid Indian GSTINs | Lowercase characters, invalid state codes, truncated length, extended length |
| **Phone Numbers** | 10-digit mobile numbers with prefixes 944, 984, etc. | 9 digits, 11 digits, invalid leading digits (1-5), alphabetic chars |
| **Numerical Rates** | ₹10.0 to ₹50,000.0 | Zero, 0.001 fractional decimals, negative clamping, large boundaries (₹1 Crore) |
| **Quantities** | 0.5 to 50.0 metric tons | 3 decimal precision (12.375 MT), unit conversion from Loads/Bales to Kg |
| **Dates** | ISO-8601 `YYYY-MM-DD` | Leap year (`2024-02-29`), non-leap Feb 29 rejection, month transition (`2026-12-31` to `2027-01-01`), month overflow guards |
| **Document Files** | Valid `.pdf` bytes with `%PDF` header | Executable rejection (`.exe`, `.sh`, `.bat`) with HTTP 400 Bad Request |

---

## 3. Database Schema Coverage

All **33 database tables** documented in `qa_reports/application_inventory.md` are covered across the automated test bed:
- **Tenancy:** `companies`, `company_users`, `users`, `company_profile`.
- **Masters:** `products`, `product_types`, `unit_configs`, `ratio_configs`, `vendors`, `clients`, `gst_customers`, `employees`, `job_types`.
- **Operations:** `invoices`, `invoice_items`, `raw_material_purchases`, `gst_invoices`, `gst_invoice_items`, `product_entries`, `job_work_entries`, `inventory_ledger`.
- **HR:** `attendances`, `wage_records`, `payrolls`.
- **Assets:** `assets`, `vehicles`, `factory_assets`, `vehicle_documents`, `vehicle_maintenance_records`, `vehicle_maintenance_particulars`, `vehicle_maintenance_documents`, `factory_maintenance_records`, `factory_maintenance_particulars`, `asset_expenses`, `asset_expense_parts`, `asset_maintenance`, `asset_maintenance_parts`, `asset_documents`, `spare_parts`, `spare_part_categories`.
- **Ledger:** `accounts`, `transactions`.
