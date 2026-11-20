# SSMS Account Manager — Complete Application Inventory
**Project:** SS Coir / SSMS Account Manager  
**Frontend:** Flutter (Dart)  
**Backend:** FastAPI (Python)  
**Database:** Cloud MySQL (Production) / SQLite (Offline Cache & Isolated Test Bed)  
**Generated Date:** 2026-10-18  

---

## 1. Executive Application Scope

The SSMS Account Manager is an enterprise resource management, financial accounting, and manufacturing operations platform tailored for coir mills and agro-industrial manufacturing units. It coordinates procurement of raw materials (coconut husk, fiber), factory machine maintenance, fleet logistics, employee biometric attendance and payroll, tax invoicing under Indian GST laws, and real-time cash/bank daily ledger reconciliation.

---

## 2. Module & Screen Inventory (21 Flutter Screens)

| # | Screen Name | Source Path | Primary Role | Navigation Route / Access |
|---|-------------|-------------|--------------|---------------------------|
| 1 | `LoginScreen` | `frontend/lib/screens/login_screen.dart` | Authentication gate, server URL configuration, offline fallback | Initial route (`/`) |
| 2 | `DashboardScreen` | `frontend/lib/screens/dashboard_screen.dart` | Operational overview, real-time metrics, quick launch tiles | Main app home |
| 3 | `BillingScreen` | `frontend/lib/screens/billing_screen.dart` | Tabbed wrapper for Sales, Purchases, and GST Invoicing | Sidebar -> Billing |
| 4 | `SalesScreen` | `frontend/lib/screens/sales_screen.dart` | Sales orders, customer directory, commercial invoices, payments | Billing Tab 1 |
| 5 | `PurchaseScreen` | `frontend/lib/screens/purchase_screen.dart` | Raw material procurement, vendor ledger, unit conversion | Billing Tab 2 |
| 6 | `GstInvoiceScreen` | `frontend/lib/screens/gst_invoice_screen.dart` | Full GST-compliant tax invoices, e-Way bill data, PDF export | Billing Tab 3 |
| 7 | `HrScreen` | `frontend/lib/screens/hr_screen.dart` | Daily attendance, overtime, permission hours, wage advances, payroll | Sidebar -> HR & Attendance |
| 8 | `EmployeesScreen` | `frontend/lib/screens/employees_screen.dart` | Employee master, wage configs (Hourly/Daily/Monthly), contact info | HR Tab -> Employees |
| 9 | `AttendanceViewScreen` | `frontend/lib/screens/attendance_view_screen.dart` | Visual monthly calendar matrix of attendance logs | HR Tab -> Calendar View |
| 10 | `InventoryScreen` | `frontend/lib/screens/inventory_screen.dart` | Live stock levels of raw materials & finished goods, ledger audit | Sidebar -> Inventory |
| 11 | `ProductScreen` | `frontend/lib/screens/product_screen.dart` | Product catalog, types, primary/secondary units, conversion factors | Config -> Products |
| 12 | `ProductionTab` | `frontend/lib/screens/production_tab.dart` | Finished goods logging, automatic raw material deduction via ratio | Inventory -> Production |
| 13 | `DailyLedgerScreen` | `frontend/lib/screens/daily_ledger_screen.dart` | Cash/bank ledger, running balance, credit/debit filter, manual entries | Sidebar -> Daily Ledger |
| 14 | `PaymentAccountScreen`| `frontend/lib/screens/payment_account_screen.dart` | Bank accounts & petty cash desks, IFSC, live balances, sync trigger | Sidebar -> Accounts |
| 15 | `ConfigScreen` | `frontend/lib/screens/config_screen.dart` | Company profile, logo upload, product types, unit configs, ratios | Sidebar -> Settings |
| 16 | `FactoryManagementScreen` | `frontend/lib/screens/factory_management_screen.dart` | Machine registry, motor HP, operational status, maintenance logs | Sidebar -> Factory |
| 17 | `AssetManagementScreen` | `frontend/lib/screens/asset_management_screen.dart` | Unified asset hub, KPI cards, fleet vs machinery routing | Sidebar -> Assets |
| 18 | `AssetMachineDetailScreen`| `frontend/lib/screens/asset_machine_detail_screen.dart` | Machine service logs, spare parts usage, breakdown costs | Machine click |
| 19 | `AssetVehicleDetailScreen`| `frontend/lib/screens/asset_vehicle_detail_screen.dart` | Fleet vehicle details, fuel expenses, maintenance history, driver | Vehicle click |
| 20 | `VehicleManagementScreen` | `frontend/lib/screens/vehicle_management_screen.dart` | Vehicle registry, insurance/FC/tax/pollution docs, compliance alerts | Sidebar -> Vehicles |
| 21 | `SparePartsManagementScreen`| `frontend/lib/screens/spare_parts_management_screen.dart`| Spare parts inventory, vehicle vs machine categories, min stock | Sidebar -> Spare Parts |

---

## 3. Discovered Dialogs & Modals (6 Primary Dialog Components)

| # | Dialog Component | Source Path | Trigger / Purpose |
|---|------------------|-------------|-------------------|
| 1 | `AssetDialogs` (Collection) | `frontend/lib/widgets/asset_dialogs.dart` | Modals for Add Machine, Add Vehicle, Record Breakdown, Vehicle Expense, Service Records |
| 2 | `FactoryAssetMaintenanceDialog` | `frontend/lib/widgets/factory_asset_maintenance_dialog.dart` | Machine maintenance with multi-part selection, labour cost, and payment accounts |
| 3 | `VehicleMaintenanceDialog` | `frontend/lib/widgets/vehicle_maintenance_dialog.dart` | Vehicle maintenance, service particulars, spare parts replacement, bill uploads |
| 4 | `VehicleDocumentDialog` | `frontend/lib/widgets/vehicle_document_dialog.dart` | Document entry for Insurance, Fitness Certificate (FC), Road Tax, Pollution (PUC) |
| 5 | `InvoiceSuccessDialog` | `frontend/lib/widgets/invoice_success_dialog.dart` | Post-invoice completion modal: Print PDF, Share WhatsApp, Preview, New Invoice |
| 6 | `CustomScaffold` | `frontend/lib/widgets/custom_scaffold.dart` | Responsive navigation shell, company switch dropdown, sync status pill |

---

## 4. Discovered Form Fields & Data Inputs

### A. Sales Form (`sales_screen.dart`)
- **Customer:** Dropdown/autocomplete (`Client.company_name`), Add Customer inline dialog.
- **Dates:** `Invoice Date`, `Due Date` (DatePickers).
- **Line Items:** `Product` (Dropdown), `Quantity` (Number/Decimal), `Unit` (Dropdown: Ton, Bales, Kg), `Rate / Price` (Currency), `Item Total` (Calculated auto-field).
- **Totals:** `Subtotal` (Read-only), `Discount` (Currency), `Tax / GST %` (Dropdown: 0%, 5%, 12%, 18%), `Grand Total` (Calculated).
- **Payment:** `Paid Amount` (Currency), `Payment Account` (Dropdown from `accounts`), `Payment Status` (Calculated: Paid, Partial, Unpaid).
- **Notes:** `Additional Notes` (Multiline text).

### B. Purchase Form (`purchase_screen.dart`)
- **Vendor:** Dropdown (`Vendor.name`), Contact Person, Phone, GSTIN.
- **Dates:** `Purchase Date`, `Payment Date`.
- **Product:** `Raw Material Product` (Dropdown: Coconut Husk, Brown Fiber, Curled Coir, White Fiber).
- **Quantities:** `Quantity Primary` (Numbers/Pcs/Loads), `Quantity Secondary` (Units), `Unit Type` (Dropdown).
- **Rates:** `Price Per Unit` (Currency), `Total Cost` (Calculated = Qty * Price).
- **Payment:** `Paid Amount` (Currency), `Discount` (Currency), `Payment Account` (Dropdown), `Payment Status` (Paid, Partial, Unpaid).
- **Handler:** `Handled By Employee` (Dropdown from `employees`).

### C. GST Invoice Form (`gst_invoice_screen.dart`)
- **Header:** `Invoice No` (Auto-sequenced or manual override), `Invoice Date` (Date), `State / Place of Supply` (Dropdown).
- **Buyer Information:** `Customer Selector`, `Name Board`, `GSTIN` (15-character alphanumeric format `33AAAAA0000A1Z5`), `Address`, `Contact Person`, `Phone`.
- **Shipping Details:** `Ship To Name`, `Ship To Address`, `Ship To GSTIN`, `State Code`.
- **Logistics:** `Vehicle No` (e.g. `TN 38 AB 1234`), `LR No`, `Transporter Name`, `Freight Charges` (Currency), `Freight Paid By` (Buyer / Company), `Loading Charges` (Currency).
- **Item Grid:** `Description`, `HSN Code` (e.g. `5305`), `Quantity`, `Unit`, `Rate`, `Taxable Value`.
- **Tax Breakdown:** `CGST %`, `SGST %`, `IGST %` (Conditional based on buyer state vs company state), `Round Off` (+/- Decimal), `Grand Total`.
- **Payment & Accounts:** `Paid Amount`, `Payment Account`, `Payment Method` (Cash, UPI, NEFT, Cheque).

### D. HR & Attendance Form (`hr_screen.dart`, `employees_screen.dart`)
- **Employee Master:** `Name` (Text), `Designation` (Text), `Phone` (10-digit number), `Wage Type` (Hourly, Daily, Monthly, Per Unit), `Wage Rate` (Currency), `Permission Rate` (Currency/hour), `Date of Joining`, `Aadhaar Number` (12-digit), `Blood Group`, `Emergency Contact`.
- **Daily Attendance:** `Date` (DatePicker), `Employee` (Dropdown), `Status` (Present, Absent, Half Day), `Hours Worked` (Numeric float), `Overtime Hours` (Numeric float), `Permission Hours` (Numeric float), `Permission Reason` (Text), `Notes`.
- **Wage Advance:** `Advance Date`, `Advance Amount` (Currency), `Payment Account` (Dropdown), `Remarks`.
- **Period Payroll:** `From Date`, `To Date`, `Payable Days`, `Payable Hours`, `Gross Salary`, `Advance Deduction`, `Permission Deduction`, `Net Salary`, `Paid Amount`, `Balance`.

### E. Vehicle Management & Maintenance Forms (`vehicle_management_screen.dart`, `vehicle_maintenance_dialog.dart`, `vehicle_document_dialog.dart`)
- **Vehicle Master:** `Vehicle Number` (e.g. `TN 38 BK 9090`), `Vehicle Name` (e.g. `Mahindra Bolero Pickup`), `Vehicle Type` (Lorry, Tractor, Car, Auto, Two-Wheeler), `Current KM` (Number), `Assigned Driver` (Text/Employee), `FC Expiry`, `Insurance Expiry`, `Pollution Expiry`.
- **Vehicle Maintenance:** `Maintenance Date`, `Vehicle ID`, `Total Amount`, `Paid Amount`, `Payment Account`, `Payment Method`.
- **Particulars Grid:** `Type` (Spare Part, Labour, Greasing, Washing, Tyre, Battery, Oil Change), `Particular / Spare Part Name` (From catalog or custom), `Description`, `Amount`.
- **Compliance Documents:** `Document Type` (Insurance, FC, Tax, PUC), `Provider Name`, `Document Number`, `Effective Date`, `Expiry Date`, `Document File Upload`.

### F. Factory Machinery & Maintenance Forms (`factory_management_screen.dart`, `factory_asset_maintenance_dialog.dart`, `asset_machine_detail_screen.dart`)
- **Machine Master:** `Machine Number / Code`, `Machine Type` (Defibering Machine, Screener, Baling Press, Conveyor, Willowing, Decorticator), `Motor HP` (Horsepower number), `Installation Date`, `Operational Status` (Running, Idle, Under Maintenance, Breakdown), `Location`.
- **Machine Maintenance:** `Maintenance Date`, `Machine ID`, `Maintenance Type` (Preventive, Breakdown, Lubrication, Overhaul), `Parts Cost`, `Labour Cost`, `Other Charges`, `Other Description`, `Total Amount`, `Paid Amount`, `Payment Account`, `Next Due Date / Hours`.
- **Spare Parts Used:** `Category` (V-Belts, Bearings, Blades, Beaters, Shafts, Electricals), `Spare Part Name`, `Custom Part Name`, `Quantity`, `Unit`, `Unit Price`, `Total Cost`.

### G. Daily Ledger & Accounts Form (`daily_ledger_screen.dart`, `payment_account_screen.dart`)
- **Account Master:** `Account Name` (e.g. `Cash Counter`, `SBI Current A/c - 38291`), `Account Type` (Cash, Bank, Wallet), `Opening Balance` (Currency), `Bank Name`, `Account Number`, `IFSC Code`, `Branch`, `Active Status`.
- **Manual Ledger Entry:** `Date`, `Transaction Type` (Credit [Income] / Debit [Expense]), `Module` (Sales, Purchases, HR, Vehicle, Factory Machine, General), `Category`, `Amount` (Currency), `Payment Account` (Dropdown), `Reference / Bill No`, `Description`, `Attachment Upload`.

---

## 5. Backend Services & API Endpoints Inventory (FastAPI)

| Router Prefix | Endpoint | HTTP Method | Authentication | Scope & Role |
|---------------|----------|-------------|----------------|--------------|
| `/auth` | `/auth/token` | `POST` | None (Public) | Form login, generates JWT token |
| `/auth` | `/auth/users` | `GET`, `POST` | Bearer JWT | User management |
| `/config` | `/config/company/profile` | `GET`, `POST`, `PUT` | Bearer + `X-Company-ID` | Company business details |
| `/config` | `/config/company/logo` | `POST` | Bearer + `X-Company-ID` | Logo image upload |
| `/documents` | `/documents/upload` | `POST` | Bearer + `X-Company-ID` | Multi-part file upload with whitelist validation |
| `/documents` | `/documents/download/{unique_name}` | `GET` | Bearer + `X-Company-ID` | Secure tenant-isolated document retrieval |
| `/documents` | `/documents/{unique_name}` | `DELETE` | Bearer + `X-Company-ID` | Secure document removal |
| `/hr` | `/hr/attendance` | `GET`, `POST` | Bearer + `X-Company-ID` | Attendance sync, auto zero-hour validation |
| `/hr` | `/hr/payroll/calculate` | `POST` | Bearer + `X-Company-ID` | Real-time payroll preview |
| `/hr` | `/hr/payroll/save` | `POST` | Bearer + `X-Company-ID` | Finalize payroll & wage records |
| `/inventory` | `/inventory/stock` | `GET` | Bearer + `X-Company-ID` | Real-time stock audit |
| `/inventory` | `/inventory/ledger` | `GET`, `POST` | Bearer + `X-Company-ID` | Stock transactions audit log |
| `/ledger` | `/ledger/transactions` | `GET`, `POST` | Bearer + `X-Company-ID` | Ledger sync with idempotency check |
| `/ledger` | `/ledger/accounts` | `GET`, `POST` | Bearer + `X-Company-ID` | Payment accounts & balance sync |
| `/sync` | `/sync/pull` | `GET` | Bearer + `X-Company-ID` | Delta sync for offline mobile client |
| `/sync` | `/sync/push/{table_name}` | `POST` | Bearer + `X-Company-ID` | Bulk push of offline mutations |

---

## 6. Database Tables & Entity Relationships

The system contains **33 database tables** structured around multi-tenant isolation (`company_id` foreign key):

1. **Tenancy & Authentication:** `companies`, `company_users`, `users`, `company_profile`.
2. **Master Catalogs:** `products`, `product_types`, `unit_configs`, `ratio_configs`, `vendors`, `clients`, `gst_customers`, `employees`, `job_types`.
3. **Operations & Invoicing:** `invoices`, `invoice_items`, `raw_material_purchases`, `gst_invoices`, `gst_invoice_items`, `product_entries`, `job_work_entries`, `inventory_ledger`.
4. **HR & Payroll:** `attendances`, `wage_records`, `payrolls`.
5. **Assets & Fleet:** `assets`, `vehicles`, `factory_assets`, `vehicle_documents`, `vehicle_maintenance_records`, `vehicle_maintenance_particulars`, `vehicle_maintenance_documents`, `factory_maintenance_records`, `factory_maintenance_particulars`, `asset_expenses`, `asset_expense_parts`, `asset_maintenance`, `asset_maintenance_parts`, `asset_documents`, `spare_parts`, `spare_part_categories`.
6. **Financial Bookkeeping:** `accounts`, `transactions`.
