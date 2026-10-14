# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 15. Module Dependency & Impact Matrix

---

### 1. Architectural Dependency Diagram

```mermaid
flowchart TD
    COMPANY["Company Profile / Auth<br/>(companies, users)"]
    
    PRODUCT_TAX["Product Taxonomy<br/>(product_types, unit_configs)"]
    PRODUCTS["Products Master Catalog<br/>(products)"]
    RATIOS["Production Ratios<br/>(ratio_configs)"]
    
    VENDORS["Vendors<br/>(vendors)"]
    PURCHASES["Raw Material Purchases<br/>(raw_material_purchases)"]
    
    PRODUCTION["Production Runs<br/>(product_entries)"]
    INVENTORY["Inventory Ledger<br/>(inventory_ledger)"]
    
    CLIENTS["Clients & GST Customers<br/>(clients, gst_customers)"]
    SALES["Sales & GST Invoices<br/>(invoices, gst_invoices)"]
    
    EMPLOYEES["Employees<br/>(employees)"]
    ATTENDANCE["Attendance & Job Work<br/>(attendances, job_work_entries)"]
    PAYROLL["Wage Records & Payroll<br/>(wage_records, payrolls)"]
    
    ACCOUNTS["Payment Accounts<br/>(accounts)"]
    LEDGER["Daily Ledger<br/>(transactions)"]

    COMPANY --> PRODUCT_TAX
    PRODUCT_TAX --> PRODUCTS
    PRODUCTS --> RATIOS
    
    COMPANY --> VENDORS
    VENDORS --> PURCHASES
    PRODUCTS --> PURCHASES
    
    PRODUCTS --> PRODUCTION
    RATIOS --> PRODUCTION
    PRODUCTION --> INVENTORY
    PURCHASES --> INVENTORY
    
    COMPANY --> CLIENTS
    CLIENTS --> SALES
    PRODUCTS --> SALES
    SALES --> INVENTORY
    
    COMPANY --> EMPLOYEES
    EMPLOYEES --> ATTENDANCE
    ATTENDANCE --> PAYROLL
    
    COMPANY --> ACCOUNTS
    PURCHASES -. Expense Debit .-> LEDGER
    SALES -. Income Credit .-> LEDGER
    PAYROLL -. Salary Debit .-> LEDGER
    LEDGER --> ACCOUNTS
```

---

### 2. Comprehensive Module Impact & Cascading Matrix

| Module Name | Primary Table(s) | Upstream Dependencies | Downstream Dependents | Creation Side-Effects | Modification Side-Effects | Deletion Side-Effects & Cascades | Sync Priority (1-45) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Product Types** | `product_types` | `companies` | `products` | Creates category in dropdowns. | Updates category name on products. | Restricted if linked products exist. | 3 |
| **Products Master** | `products` | `product_types`, `unit_configs` | `purchases`, `production`, `invoices`, `ratios` | Initializes stock counters at 0.0. | Renames item in invoices & inventory. | Highly destructive if referenced by purchases/sales. | 7 |
| **Production Ratios** | `ratio_configs` | `products` (FG & RM) | `product_entries` | Enables automated material deduction during production. | Changes future material deduction rate. | Disables automated consumption for that product pair. | 8 |
| **Raw Material Purchases** | `raw_material_purchases` | `vendors`, `products`, `accounts` | `inventory_ledger`, `transactions` | Increments RM stock; if paid > 0, logs Debit in `transactions` & decreases bank balance. | Re-adjusts stock difference and updates ledger transaction amount. | Decrements RM stock; deletes linked payment transaction; restores bank balance. | 19 |
| **Finished Goods Production** | `product_entries` | `products`, `ratio_configs` | `inventory_ledger` | Increments FG stock; automatically calculates & deducts RM stock; logs to `inventory_ledger`. | Recalculates stock differentials for both FG and RM. | Reverses stock increment on FG and restores depleted RM stock. | 18 |
| **GST Tax Invoices** | `gst_invoices`, `gst_invoice_items` | `gst_customers`, `products`, `accounts` | `transactions`, `accounts`, `inventory_ledger` | Generates sequential invoice number; if paid > 0, logs Credit in `transactions` & increases bank balance. | Replaces line items; updates taxable values; updates ledger transaction. | Deletes line items; deletes linked payment transaction; reverses bank balance. | 22, 23, 24 |
| **Employees Master** | `employees` | `companies` | `attendances`, `wage_records`, `payrolls` | Adds employee to daily muster roll. | Updates wage rate and permission rate for future calculations. | Orphan risk: breaks attendance and payroll foreign keys unless restricted. | 9 |
| **Attendance** | `attendances` | `employees` | `payrolls` | Records work presence, overtime, permission hours. | Recalculates hours worked. | Removes attendance day from period wage evaluation. | 25 |
| **Wage Records & Advances** | `wage_records` | `employees`, `accounts` | `payrolls`, `transactions` | If advance payout: logs Debit in `transactions` & decreases bank balance. | Updates advance amount and linked transaction. | Deletes transaction, reverses bank balance. | 26 |
| **Payroll Generation** | `payrolls` | `employees`, `attendances`, `wage_records` | `transactions`, `accounts` | Marks attendance closed (`is_closed=1`); computes net salary; marks past arrears as carried forward. | Adjusts paid amount and balance status. | Reopens attendance records; unlinks advance deductions. | 27 |
| **Payment Accounts** | `accounts` | `companies` | `transactions`, all payment forms | Creates bank desk / cash drawer with opening balance. | Renames account; updates bank metadata (`extra_data`). | Highly destructive: breaks all transactions referencing this account name. | 11 |
| **Financial Ledger** | `transactions` | `accounts`, various source modules | `accounts` (balance) | Increments or decrements `current_balance` in `accounts`. | Recalculates `current_balance` for old and new accounts. | Recalculates `current_balance`, reversing the credit or debit. | 29 |
| **Fleet Vehicles** | `vehicles`, `assets` | `companies` | `vehicle_documents`, `vehicle_maintenance` | Registers vehicle in fleet. | Updates registration details. | Cascades to maintenance records and vehicle documents. | 13 |
| **Vehicle Maintenance** | `vehicle_maintenance_records` | `vehicles`, `spare_parts`, `accounts` | `transactions`, `accounts` | If paid > 0, logs Debit in `transactions` & decreases bank balance. | Updates total cost and ledger entry. | Deletes line items and linked payment transaction. | 35, 36 |
| **Factory Machinery** | `factory_assets`, `assets` | `companies` | `factory_maintenance_records` | Registers plant machine and horsepower specs. | Updates machine status (Running/Breakdown). | Cascades to maintenance records. | 38 |
| **Spare Parts** | `spare_parts` | `spare_part_categories` | `asset_maintenance_parts` | Adds replacement part to catalog. | Updates unit cost. | Deletion breaks historical service part logs if not guarded. | 15 |

---

### 3. Cascading Failure & Data Corruption Risk Points

1. **Renaming a Payment Account:**  
   Because `transactions.payment_account` stores the account name as a text string (e.g. `'Petty Cash'`, `'SBI Current'`) alongside `account_id`, renaming an account in `accounts` without executing an `UPDATE transactions SET payment_account = :new WHERE payment_account = :old` breaks running balance queries and orphanizes historical records.
2. **Deleting an Employee with Unpaid Payrolls:**  
   Foreign key constraints in SQLite do not have `ON DELETE CASCADE` enabled for `payrolls.employee_id`. Attempting to delete an employee with historical payrolls will either throw a foreign key constraint violation or create orphaned payroll records.
3. **Modifying Production Ratios after Material Logging:**  
   Changing a production ratio does not retroactively alter previously depleted inventory. It only affects future production runs. This is desirable behavior, but operators must be aware that historical logs reflect the ratio active at log time.
