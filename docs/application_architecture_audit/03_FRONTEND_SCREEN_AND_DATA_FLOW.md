# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 03. Frontend Screen & Data Flow

---

### 1. Screen Inventory & Architecture

The frontend contains **21 full-featured Flutter screens** located in [`frontend/lib/screens/`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/). Every screen is structured around reactive state management, asynchronous SQLite operations, and auto-sync triggers.

---

### 2. Detailed Screen Audit

#### 1. Login Screen
* **Source File:** [`frontend/lib/screens/login_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/login_screen.dart) (280 lines)
* **Features:** Authentication gate, server connection status indicator, custom server URL configuration dialog, seamless offline fallback login.
* **Forms & Fields:** `username` (Text), `password` (Obscured Text), `Server URL` (Modal dialog).
* **Validation:** Mandatory non-empty username and password check.
* **Data Flow:** Calls [`ApiService.login(username, password)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L106).
  1. Attempts cloud login via `POST /auth/token`. On success, stores JWT and upgrades credentials.
  2. If network fails or times out, falls back to querying the local SQLite `users` table. If credentials match local bcrypt hash or fallback `admin/admin`, issues an `offline_token_<timestamp>` and grants access.
* **State Management:** `StatefulWidget` with local `setState` for loading spinners and error messages.

#### 2. Dashboard Screen
* **Source File:** [`frontend/lib/screens/dashboard_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/dashboard_screen.dart) (340 lines)
* **Features:** Executive operational summary, real-time KPI metric tiles, quick-access tile navigation, company logo header, manual sync indicator.
* **Data Displayed:** Total sales amount, total purchase expenditure, net ledger balance, raw material stock count, finished goods stock count, active employee count.
* **Data Flow:** Calls `ApiService` aggregation queries against local SQLite tables: `invoices`, `raw_material_purchases`, `accounts`, `products`, `employees`.
* **State Management:** Refreshes on `initState` and when navigation returns.

#### 3. Billing Screen
* **Source File:** [`frontend/lib/screens/billing_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/billing_screen.dart) (65 lines)
* **Features:** Tabbed navigational container for Billing & Operations, providing top-level routing between Sales, Purchases, and GST Invoicing.

#### 4. Sales Screen
* **Source File:** [`frontend/lib/screens/sales_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/sales_screen.dart) (2,750 lines)
* **Features:** Sales order creation, customer directory management, commercial invoicing, delivery status tracking, multi-payment collection, receipt history, PDF export.
* **Forms & Fields:** Client selector (Dropdown/Autocomplete), Invoice Date, Due Date, Product items (Product, Quantity, Unit, Price, Total), Discount, Tax, Paid Amount, Payment Account, Notes.
* **Validation:** Client selection required; at least one line item required; item quantity > 0; price >= 0; paid amount cannot exceed invoice total.
* **Data Flow:** Writes to `invoices` and `invoice_items` via `ApiService`. Invokes `TransactionService.saveTransaction()` for recorded payments, updating `accounts` balance and triggering `SyncService`.

#### 5. Purchase Screen
* **Source File:** [`frontend/lib/screens/purchase_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/purchase_screen.dart) (1,820 lines)
* **Features:** Raw material procurement logging, supplier directory management, purchase orders, payment status tracking (Paid/Unpaid/Partial), unit conversions, vendor ledger.
* **Forms & Fields:** Vendor Selector, Purchase Date, Raw Material Product (Coconut Husk, Coir Fiber, etc.), Quantity (Primary & Secondary), Unit Type, Price per Unit, Total Cost, Paid Amount, Discount, Payment Status, Payment Account.
* **Validation:** Vendor selection required; positive quantities; valid unit rate; payment account required if paid amount > 0.
* **Data Flow:** Writes to `raw_material_purchases` via `ApiService`. Automatically credits/debits vendor ledger and posts payment to `transactions` table.

#### 6. GST Invoice Screen
* **Source File:** [`frontend/lib/screens/gst_invoice_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/gst_invoice_screen.dart) (2,050 lines)
* **Features:** Full GST-compliant tax invoicing; multi-item grid, auto HSN codes, IGST/CGST/SGST tax distribution, buyer vs company freight charges, reverse charge flag, PDF printing and sharing.
* **Forms & Fields:** Invoice No (auto-sequenced `INV/YYMM/XXXX`), Invoice Date, Customer Selector (auto-populates GSTIN, State, State Code), Line Items (Description, HSN, Qty, Unit, Rate, Taxable Value), Subtotal, Loading Charges, Freight Charges, Freight Paid By (`Buyer`/`Company`), GST Rate (0%, 5%, 12%, 18%, 28%), Paid Amount, Payment Account.
* **Validation:** Customer required; valid state code; valid line items; positive taxable value.
* **Data Flow:** Handled by [`InvoiceService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart). Writes to `gst_invoices` and `gst_invoice_items`, posts payment to `transactions` (`source_module = 'GST_INVOICE'`), and launches `PdfInvoiceService`.

#### 7. HR Screen
* **Source File:** [`frontend/lib/screens/hr_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/hr_screen.dart) (2,150 lines)
* **Features:** Daily attendance marking (Present/Absent/Half-day/Overtime), overtime hours, permission hours and reasons, employee wage advance payouts, advance deductions, automated period payroll generation, payslip PDF viewer.
* **Forms & Fields:** Date picker, Employee selector, Attendance Status, Hours Worked, Overtime Hours, Permission Hours, Permission Reason, Advance Amount, Advance Date, Payment Account.
* **Validation:** Valid employee; attendance date within allowable range; permission hours <= standard daily hours; positive advance amounts.
* **Data Flow:** Writes to `attendances`, `wage_records`, `payrolls`. Posts salary payments to `transactions` under `module = 'HR'`.

#### 8. Employees Screen
* **Source File:** [`frontend/lib/screens/employees_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/employees_screen.dart) (1,850 lines)
* **Features:** Employee master directory, personal records (Name, Phone, Designation, Address), wage configuration (Wage Type: Hourly / Daily / Monthly), base wage rate, calculated permission deduction rate.
* **Forms & Fields:** Name, Phone, Designation, Address, Date of Joining, Wage Type, Wage Rate, Permission Rate, Payment Account.
* **Validation:** Name and designation required; valid numeric wage rate; wage type in allowed set.

#### 9. Attendance View Screen
* **Source File:** [`frontend/lib/screens/attendance_view_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/attendance_view_screen.dart) (80 lines)
* **Features:** Read-only visual calendar matrix displaying employee attendance logs by month and day, color-coded by status.

#### 10. Inventory Screen
* **Source File:** [`frontend/lib/screens/inventory_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/inventory_screen.dart) (190 lines)
* **Features:** Real-time stock levels of raw materials and finished products, conversion ratios, inventory ledger audit log showing purchases, production consumption, and sales dispatches.

#### 11. Product Screen
* **Source File:** [`frontend/lib/screens/product_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/product_screen.dart) (380 lines)
* **Features:** Product catalog management, product classification type, primary unit (e.g. Kg, Bundle, Ton), secondary unit, unit conversion multiplier.

#### 12. Production Tab
* **Source File:** [`frontend/lib/screens/production_tab.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/production_tab.dart) (730 lines)
* **Features:** Factory production logging; records finished goods produced and automatically deducts required raw materials from inventory based on configured production ratios (`ratio_configs`).
* **Forms & Fields:** Production Date, Finished Good Product, Quantity Produced, Unit Type, Raw Material Deductions Table.
* **Data Flow:** Inserts into `product_entries` and updates `inventory_ledger`.

#### 13. Daily Ledger Screen
* **Source File:** [`frontend/lib/screens/daily_ledger_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/daily_ledger_screen.dart) (959 lines)
* **Features:** Financial cashbook and bank account register; date-range filters, account filters, transaction type filters (Credit/Debit), running balance column, manual cash transaction entry modal.
* **Data Flow:** Queries `transactions` via [`TransactionService.getTransactions()`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L122).

#### 14. Payment Account Screen
* **Source File:** [`frontend/lib/screens/payment_account_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/payment_account_screen.dart) (460 lines)
* **Features:** Bank accounts & petty cash desks; displays account alias, account type (Petty Cash/Current/Savings), bank name, account number, IFSC, branch, holder name, current balance; live Sync Now action.
* **Data Flow:** Writes to `accounts` table in SQLite; marks `is_dirty = 1`; triggers auto-sync; listens to `SyncService.dataChangeNotifier`.

#### 15. Config Screen
* **Source File:** [`frontend/lib/screens/config_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config_screen.dart) (1,890 lines)
* **Features:** Multi-tab settings center:
  1. Company Profile (Name, Address, Phone, GSTIN, Email, Owner).
  2. Company Logo upload.
  3. Product Types.
  4. Unit Configs & Conversion Multipliers.
  5. Production Ratio Configs.
  6. Finance / Payment Accounts.
  7. Maintenance Types & Expense Types.
  8. Spare Parts Master.

#### 16. Factory Management Screen
* **Source File:** [`frontend/lib/screens/factory_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/factory_management_screen.dart) (680 lines)
* **Features:** Industrial plant overview; machine registry, motor horsepower specs, operational statuses (Running, Maintenance, Breakdown), maintenance records.

#### 17. Asset Management Screen
* **Source File:** [`frontend/lib/screens/asset_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_management_screen.dart) (740 lines)
* **Features:** Unified asset hub providing high-level metrics and tabbed navigation between Factory Machinery and Fleet Vehicles.

#### 18. Asset Machine Detail Screen
* **Source File:** [`frontend/lib/screens/asset_machine_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_machine_detail_screen.dart) (1,450 lines)
* **Features:** Individual machine log: service history, spare parts consumption, breakdown records, service cost totals, operator allocations.

#### 19. Asset Vehicle Detail Screen
* **Source File:** [`frontend/lib/screens/asset_vehicle_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_vehicle_detail_screen.dart) (880 lines)
* **Features:** Fleet vehicle detail: registration details, fuel expenses, maintenance records, spare parts replacement history, driver assignment.

#### 20. Vehicle Management Screen
* **Source File:** [`frontend/lib/screens/vehicle_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/vehicle_management_screen.dart) (1,940 lines)
* **Features:** Vehicle fleet registry; registration numbers, compliance document expiries (Insurance, Fitness, Tax, Pollution), service logs, maintenance recording.

#### 21. Spare Parts Management Screen
* **Source File:** [`frontend/lib/screens/spare_parts_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/spare_parts_management_screen.dart) (990 lines)
* **Features:** Spare parts stock directory; part numbers, categories, min stock thresholds, unit costs, association with vehicle types or machine types.

---

### 3. Screen-to-Service-to-Endpoint Mapping Table

| Screen Name | User Feature | Frontend Service Call | SQLite Table Touched | Backend Endpoint | Cloud MySQL Table |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `LoginScreen` | Cloud Login | `ApiService.login()` | `users` | `POST /auth/token` | `users` |
| `DashboardScreen` | Operations Overview | `ApiService.getSummary()` | `invoices`, `purchases`, `accounts` | Cached locally | N/A |
| `SalesScreen` | Create Sale Order | `ApiService.createInvoice()` | `invoices`, `invoice_items` | `POST /sync/push/invoices` | `invoices` |
| `PurchaseScreen` | Add Raw Material | `ApiService.addRawMaterialPurchase()` | `raw_material_purchases` | `POST /sync/push/raw_material_purchases` | `raw_material_purchases` |
| `GstInvoiceScreen` | Issue Tax Invoice | `InvoiceService.saveGstInvoice()` | `gst_invoices`, `gst_invoice_items`, `transactions` | `POST /sync/push/gst_invoices` | `gst_invoices` |
| `HrScreen` | Log Attendance | `ApiService.markAttendance()` | `attendances` | `POST /sync/push/attendances` | `attendances` |
| `HrScreen` | Generate Payroll | `ApiService.generatePayroll()` | `payrolls`, `wage_records`, `transactions` | `POST /sync/push/payrolls` | `payrolls` |
| `EmployeesScreen` | Add Employee | `ApiService.addEmployee()` | `employees` | `POST /sync/push/employees` | `employees` |
| `ProductionTab` | Log Production | `ApiService.logProduction()` | `product_entries`, `inventory_ledger` | `POST /sync/push/product_entries` | `product_entries` |
| `DailyLedgerScreen`| Post Cash Txn | `TransactionService.saveTransaction()` | `transactions`, `accounts` | `POST /sync/push/transactions` | `transactions` |
| `PaymentAccountScreen`| Add Payment Acc | `ApiService.addAppConfiguration()` | `accounts` | `POST /sync/push/accounts` | `accounts` |
| `ConfigScreen` | Upload Logo | `ApiService.uploadLogo()` | `company_profile` | `POST /config/company/logo` | `company_profile` |
| `VehicleManagementScreen`| Add Document | `ApiService.addVehicleDocument()` | `vehicle_documents` | `POST /sync/push/vehicle_documents` | `vehicle_documents` |
| `AssetManagementScreen`| Log Maintenance | `ApiService.addAssetMaintenance()` | `asset_maintenance`, `asset_maintenance_parts` | `POST /sync/push/asset_maintenance` | `asset_maintenance` |
| `SparePartsScreen`| Add Spare Part | `ApiService.addSparePart()` | `spare_parts` | `POST /sync/push/spare_parts` | `spare_parts` |
