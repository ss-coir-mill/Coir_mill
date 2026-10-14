# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 07. Complete CRUD Operations Mapping

---

### 1. Architectural CRUD Mapping Methodology

Because SSMS Account Manager is an **offline-first hybrid application**, CRUD operations follow a standardized two-stage lifecycle:
1. **Local Stage (Immediate):** User submits form -> Flutter Screen calls `ApiService` -> Writes to local SQLite with `is_dirty = 1` -> Triggers `SyncService.triggerAutoSync()` -> UI refreshes instantly from SQLite.
2. **Cloud Synchronization Stage (Asynchronous):** `SyncService` pushes dirty records via `POST /sync/push/{table}` -> FastAPI checks authentication & multi-tenant `X-Company-ID` -> Upserts into MySQL -> Returns HTTP 200 -> Local record marked `is_dirty = 0`.
3. **Deletion Lifecycle:** When a record is deleted locally, SQLite removes the row from the entity table and writes a tombstone into `deleted_records`. `SyncService` pushes this tombstone to `POST /sync/delete/{table}` to delete the row from cloud MySQL without resurrecting it.

---

### 2. Comprehensive Entity CRUD Operations Matrix

#### 1. Products Master Catalog
* **Create (C):**
  * **Screen:** `ProductScreen` / `ConfigScreen`
  * **Flutter Handler:** `_showAddEditProductDialog()` in [`product_screen.dart:180`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/product_screen.dart#L180)
  * **Service Method:** [`ApiService.addProduct(data)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L1820)
  * **Local SQLite:** `INSERT INTO products (name, type_id, primary_unit, conversion_factor, is_dirty=1)`
  * **Sync Push Endpoint:** `POST /sync/push/products` (also `/inventory/products`)
  * **Backend Handler:** `push_table_records` in [`sync_router.py:81`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L81)
  * **Cloud Model:** `models.Product` in MySQL
  * **Delete Behavior:** Hard delete locally + tombstone in `deleted_records`.
* **Read (R):** [`ApiService.getProducts()`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L1800) -> `SELECT * FROM products ORDER BY name ASC`.
* **Update (U):** [`ApiService.updateProduct(id, data)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L1840) -> `UPDATE products SET ... is_dirty=1 WHERE id=?`.
* **Delete (D):** [`ApiService.deleteProduct(id)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L1865) -> `DELETE FROM products WHERE id=?` + `INSERT INTO deleted_records`.

---

#### 2. Raw Material Purchases & Vendors
* **Create (C):**
  * **Screen:** `PurchaseScreen`
  * **Flutter Handler:** `_savePurchase()` in [`purchase_screen.dart:310`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/purchase_screen.dart#L310)
  * **Service Method:** [`ApiService.addRawMaterialPurchase(data)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L1450)
  * **Local SQLite:** `INSERT INTO raw_material_purchases (vendor_id, product_id, quantity_primary, cost, paid_amount, is_dirty=1)`
  * **Side Effects:** If `paid_amount > 0`: logs to `transactions` (`module='Purchases'`, `txn_type='Debit'`), recalculates `accounts` balance.
  * **Sync Push Endpoint:** `POST /sync/push/raw_material_purchases`
  * **Backend Handler:** `push_table_records` in `sync_router.py`
  * **Cloud Model:** `models.RawMaterialPurchase`
* **Read (R):** `ApiService.getRawMaterialPurchases()` -> `SELECT * FROM raw_material_purchases ORDER BY date DESC`.
* **Update (U):** `ApiService.updateRawMaterialPurchase(id, data)` -> Updates purchase and adjusts payment ledger.
* **Delete (D):** `ApiService.deleteRawMaterialPurchase(id)` -> Deletes purchase, logs tombstone, removes linked financial transaction.

---

#### 3. Finished Goods Production
* **Create (C):**
  * **Screen:** `ProductionTab`
  * **Flutter Handler:** `_logProduction()` in [`production_tab.dart:180`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/production_tab.dart#L180)
  * **Service Method:** [`ApiService.logProduction(data)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L1590)
  * **Local SQLite:**
    1. `INSERT INTO product_entries (product_id, quantity_entered, quantity_primary_produced, is_dirty=1)`
    2. Decrements raw material inventory in `products` based on `ratio_configs`.
    3. Writes production entries to `inventory_ledger`.
  * **Sync Push Endpoint:** `POST /sync/push/product_entries`
  * **Backend Handler:** `push_table_records` in `sync_router.py`
  * **Cloud Model:** `models.ProductEntry`
* **Read (R):** `ApiService.getProductEntries()` -> `SELECT * FROM product_entries ORDER BY date DESC`.
* **Update (U):** `ApiService.updateProductEntry(id, data)` -> Re-adjusts inventory consumption.
* **Delete (D):** `ApiService.deleteProductEntry(id)` -> Reverses inventory deduction.

---

#### 4. GST Tax Invoices
* **Create (C):**
  * **Screen:** `GstInvoiceScreen`
  * **Flutter Handler:** `_saveInvoice()` in [`gst_invoice_screen.dart:450`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/gst_invoice_screen.dart#L450)
  * **Service Method:** [`InvoiceService.saveGstInvoice(invoiceData, items)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart#L370)
  * **Local SQLite:**
    1. `INSERT INTO gst_invoices (invoice_no, customer_id, grand_total, paid_amount, is_dirty=1)`
    2. Batch `INSERT INTO gst_invoice_items (invoice_id, hsn, quantity, rate, amount)`
    3. Calls `_syncGstInvoiceToLedger()`: posts payment to `transactions` (`txn_type='Credit'`) and recalculates payment account.
  * **Sync Push Endpoint:** `POST /sync/push/gst_invoices` and `POST /sync/push/gst_invoice_items`
  * **Backend Handler:** `push_table_records` in `sync_router.py`
  * **Cloud Model:** `models.GstInvoice` and `models.GstInvoiceItem`
* **Read (R):** `InvoiceService.getGstInvoices()` -> `SELECT * FROM gst_invoices ORDER BY date DESC`.
* **Update (U):** `InvoiceService.updateGstInvoice(id, invoiceData, items)` -> Replaces line items, updates totals and ledger transaction.
* **Delete (D):** `InvoiceService.deleteGstInvoice(id)` -> Deletes line items, deletes invoice, deletes linked ledger payment, logs tombstones.

---

#### 5. Employee Attendance & Wage Records
* **Create (C):**
  * **Screen:** `HrScreen`
  * **Flutter Handler:** `_markAttendance()` in [`hr_screen.dart:580`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/hr_screen.dart#L580)
  * **Service Method:** [`ApiService.addAttendance(data)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L480)
  * **Local SQLite:** `INSERT INTO attendances (employee_id, date, status, hours_worked, overtime_hours, permission_hours, is_dirty=1)`
  * **Sync Push Endpoint:** `POST /sync/push/attendances`
  * **Backend Deduplication:** In `sync_router.py:134`, deduplicates by `(employee_id, DATE(date))` to prevent duplicate attendance rows.
  * **Cloud Model:** `models.Attendance`
* **Read (R):** `ApiService.getAttendances(fromDate, toDate)` -> `SELECT * FROM attendances WHERE date BETWEEN ...`.
* **Update (U):** `ApiService.updateAttendance(id, data)` -> Updates hours/status with `is_dirty = 1`.
* **Delete (D):** `ApiService.deleteAttendance(id)` -> Removes attendance record.

---

#### 6. Automated Payroll Generation
* **Create (C):**
  * **Screen:** `HrScreen`
  * **Flutter Handler:** `_generatePayroll()` in [`hr_screen.dart:1250`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/hr_screen.dart#L1250)
  * **Service Method:** [`ApiService.calculatePayroll(fromDate, toDate)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L670)
  * **Local SQLite Operations:**
    1. Evaluates attendance records, hours worked, overtime, and permission hours.
    2. Sums unpaid job work entries and salary advances from `wage_records`.
    3. Calculates gross salary, permission deduction, advance deduction, and net salary.
    4. Inserts row into `payrolls (is_dirty=1)`.
    5. Closes attendance records (`is_closed = 1`).
  * **Sync Push Endpoint:** `POST /sync/push/payrolls`
  * **Backend Handler:** `push_table_records` in `sync_router.py`
  * **Cloud Model:** `models.Payroll`
* **Read (R):** `ApiService.getPayrolls()` -> `SELECT * FROM payrolls ORDER BY create_date DESC`.
* **Update / Pay (U):** `ApiService.paySalary(payrollId, amount, paymentAccount)` -> Updates `paid_amount`, logs expense to `transactions`, recalculates bank balance.
* **Delete (D):** `ApiService.deletePayroll(id)` -> Reopens attendance records and advance balances.

---

#### 7. Payment Accounts & Bank Desks
* **Create (C):**
  * **Screen:** `PaymentAccountScreen`
  * **Flutter Handler:** `_showAddEditDialog()` in [`payment_account_screen.dart:52`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/payment_account_screen.dart#L52)
  * **Service Method:** [`ApiService.addAppConfiguration(data)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L2058)
  * **Local SQLite:** Inserts into unified `accounts` table: `name`, `type`, `opening_balance`, `current_balance`, `extra_data` (JSON bank fields), `is_dirty = 1`.
  * **Sync Push Endpoint:** `POST /sync/push/accounts`
  * **Backend Deduplication:** `sync_router.py:167` matches existing account by `name` and preserves `extra_data` if incoming push lacks it.
  * **Cloud Model:** `models.Account`
* **Read (R):** `ApiService.getAppConfigurations(category: 'Payment Account')` -> `SELECT * FROM accounts ORDER BY name ASC`.
* **Update (U):** `ApiService.updateAppConfiguration(id, data)` -> Updates `accounts` row with `is_dirty = 1`, recalculates balance.
* **Delete (D):** `ApiService.deleteAppConfiguration(id)` -> Deletes from `accounts`, records tombstone.

---

#### 8. Financial Ledger Transactions
* **Create (C):**
  * **Screen:** `DailyLedgerScreen` (or triggered by Sales, Purchases, Payroll, Asset Maintenance)
  * **Flutter Handler:** [`TransactionService.saveTransaction(...)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L35)
  * **Local SQLite:**
    1. Looks up or creates account in `accounts`.
    2. Checks existing transaction by `source_module` and `source_record_id` to prevent duplicate ledger rows.
    3. Inserts into `transactions (is_dirty=1)`.
    4. Triggers [`recalculatePaymentAccountBalance`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L189).
  * **Sync Push Endpoint:** `POST /sync/push/transactions`
  * **Backend Handler:** `push_table_records` in `sync_router.py`
  * **Cloud Model:** `models.Transaction`
* **Read (R):** `TransactionService.getTransactions(fromDate, toDate, account, module, txnType)` -> Windowed SQL with running `balance_after`.
* **Update (U):** Re-invoking `saveTransaction` with matching `source_record_id` updates existing transaction and recalculates balance.
* **Delete (D):** `TransactionService.deleteTransaction(id)` -> Removes entry, recalculates payment account balance, triggers auto-sync.

---

#### 9. Fleet Vehicle Management & Maintenance
* **Create (C):**
  * **Screen:** `VehicleManagementScreen` / `AssetVehicleDetailScreen`
  * **Flutter Handler:** `_showAddServiceDialog()` in `vehicle_management_screen.dart`
  * **Service Method:** `ApiService.addVehicleMaintenance(data)`
  * **Local SQLite:** Inserts into `vehicle_maintenance_records` and line items into `vehicle_maintenance_particulars`. Posts expense to `transactions`.
  * **Sync Push Endpoint:** `POST /sync/push/vehicle_maintenance_records`
  * **Cloud Model:** `models.VehicleMaintenanceRecord`
* **Read (R):** `ApiService.getVehicleMaintenanceRecords(vehicleId)`.
* **Update (U):** `ApiService.updateVehicleMaintenanceRecord(id, data)`.
* **Delete (D):** `ApiService.deleteVehicleMaintenanceRecord(id)`.

---

#### 10. Machinery Maintenance & Spare Parts
* **Create (C):**
  * **Screen:** `FactoryManagementScreen` / `AssetMachineDetailScreen`
  * **Flutter Handler:** `_showMaintenanceDialog()` in `asset_machine_detail_screen.dart`
  * **Service Method:** `ApiService.addFactoryMaintenance(data)`
  * **Local SQLite:** Inserts into `factory_maintenance_records` and `factory_maintenance_particulars`.
  * **Sync Push Endpoint:** `POST /sync/push/factory_maintenance_records`
  * **Cloud Model:** `models.FactoryMaintenanceRecord`
* **Read (R):** `ApiService.getFactoryMaintenanceRecords()`.
* **Update (U):** `ApiService.updateFactoryMaintenance(id, data)`.
* **Delete (D):** `ApiService.deleteFactoryMaintenance(id)`.
