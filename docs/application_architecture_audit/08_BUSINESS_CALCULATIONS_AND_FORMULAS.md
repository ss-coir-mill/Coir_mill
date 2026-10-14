# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 08. Business Calculations & Formulas

---

### 1. Mathematical Formulas & Calculation Inventory

All business mathematical formulas implemented across the application are centralized in [`CalculationService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/calculation_service.dart), [`ApiService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart), [`InvoiceService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart), and [`TransactionService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart).

---

### 2. Comprehensive Formula Specifications

#### 1. Human Resources: Base Wage Calculations
* **Purpose:** Determines an employee's base earned wage based on their configured wage type (`Hourly`, `Daily`, `Monthly`) and attendance records in the period.
* **Source Location:** [`ApiService.calculatePayroll`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L697-L742)
* **Formulas Implemented:**
  1. **Hourly Wage Model:**
     $$\text{Payable Hours} = \sum (\text{hours\_worked} + \text{overtime\_hours})$$
     $$\text{Base Wage} = \text{Wage Rate} \times \text{Payable Hours}$$
  2. **Daily Wage Model:**
     $$\text{Payable Days} = \sum \left( 1.0 + \frac{\text{overtime\_hours}}{\text{Standard Day Hours}} \right) \quad (\text{for Present or Overtime status})$$
     $$\text{Base Wage} = \text{Wage Rate} \times \text{Payable Days}$$
     *Default Standard Day Hours = 8.0.*
  3. **Monthly Wage Model:**
     $$\text{Base Wage} = \text{Monthly Wage Rate}$$
* **Inputs & Types:** `empWageRate` (Float), `hours_worked` (Float), `overtime_hours` (Float), `stdHours` (Float).
* **Tables Read:** `attendances`, `employees`.

---

#### 2. Human Resources: Permission Hours Deduction
* **Purpose:** Computes monetary wage deduction when an employee takes time off with permission during work hours.
* **Source Location:** [`ApiService.calculatePayroll`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L711-L744) and [`employees_screen.dart:343`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/employees_screen.dart#L343)
* **Exact Formula:**
  $$\text{Hourly Rate} = \begin{cases} 
  \text{Wage Rate} & \text{if Hourly} \\
  \frac{\text{Wage Rate}}{\text{Standard Hours}} & \text{if Daily} \\
  \frac{\text{Wage Rate}}{\text{Standard Days} \times \text{Standard Hours}} & \text{if Monthly}
  \end{cases}$$
  $$\text{Permission Deduction} = \text{ROUND}(\sum \text{permission\_hours} \times \text{Hourly Rate}, 2)$$
* **Alternate Employee Override:** In [`employees_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/employees_screen.dart#L343), users can compute a custom `permission_rate` manually:
  $$\text{Permission Rate} = \frac{\text{Wage Rate}}{\text{Shift Conversion Rate}}$$
* **Tables Written:** `payrolls.permission_deduction`, `payrolls.permission_hours`.

---

#### 3. Human Resources: Payroll Arrears, Gross & Net Salary
* **Purpose:** Computes gross earnings, deductions (advances + permissions), and final net payable salary.
* **Source Location:** [`CalculationService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/calculation_service.dart#L48-L69) and [`ApiService.calculatePayroll`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L812-L829)
* **Exact Formulas:**
  1. **Previous Arrears (Unpaid Debt):**
     $$\text{Previous Arrears} = \sum \text{balance} \quad \text{from past payrolls with status} \in \{\text{'Unpaid'}, \text{'Partial'}, \text{'Overpaid'}\}$$
  2. **Gross Salary:**
     $$\text{Gross Salary} = \text{Base Wage} + \text{Job Work Earnings} + \text{Previous Arrears}$$
  3. **Total Deductions:**
     $$\text{Total Deductions} = \text{Advance Deductions} + \text{Permission Deductions}$$
  4. **Net Salary:**
     $$\text{Net Salary} = \text{ROUND}(\text{Gross Salary} - \text{Advance Deductions} - \text{Permission Deductions})$$
  5. **Payroll Balance:**
     $$\text{Payroll Balance} = \text{ROUND}(\text{Net Salary} - \text{Paid Amount})$$
* **Rounding Rule:** Uses `.roundToDouble()` to ensure payslips do not output fractional paise values.
* **Status Allocation:**
  $$\text{Status} = \begin{cases} 
  \text{'Paid'} & \text{if Balance} == 0 \\
  \text{'Overpaid'} & \text{if Balance} < 0 \\
  \text{'Partial'} & \text{if Paid Amount} > 0 \land \text{Balance} > 0 \\
  \text{'Unpaid'} & \text{if Paid Amount} == 0 
  \end{cases}$$

---

#### 4. Commercial GST & Tax Invoicing
* **Purpose:** GST calculation according to Indian tax rules, handling interstate (IGST) vs intra-state (CGST + SGST), loading charges, and freight responsibility.
* **Source Location:** [`InvoiceService.calculateGst`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart#L53-L96)
* **Exact Formulas:**
  1. **Taxable Amount Calculation:**
     $$\text{Taxable Amount} = \begin{cases} 
     \text{Subtotal} + \text{Loading Charges} + \text{Freight Charges} & \text{if Freight Paid By} = \text{'Buyer'} \\
     \text{Subtotal} & \text{if Freight Paid By} = \text{'Company'} 
     \end{cases}$$
  2. **Tax Apportionment:**
     $$\text{Total Tax} = \text{Taxable Amount} \times \frac{\text{GST Rate}}{100}$$
     $$\text{If Inter-State (Different State):} \quad \text{IGST} = \text{Total Tax}, \quad \text{CGST} = 0, \quad \text{SGST} = 0$$
     $$\text{If Intra-State (Same State):} \quad \text{CGST} = \frac{\text{Total Tax}}{2}, \quad \text{SGST} = \frac{\text{Total Tax}}{2}, \quad \text{IGST} = 0$$
  3. **Grand Total & Round Off:**
     $$\text{Raw Total} = \begin{cases} 
     \text{Subtotal} + \text{Total Tax} & \text{if Freight Paid By} = \text{'Company'} \\
     \text{Subtotal} + \text{Loading} + \text{Freight} + \text{Total Tax} & \text{if Freight Paid By} = \text{'Buyer'} 
     \end{cases}$$
     $$\text{Grand Total} = \text{ROUND}(\text{Raw Total})$$
     $$\text{Round Off} = \text{Grand Total} - \text{Raw Total}$$
* **Tables Written:** `gst_invoices (taxable_amount, gst_amount, cgst, sgst, igst, grand_total, round_off, balance_amount)`.

---

#### 5. Production Material Consumption & Inventory Conversion
* **Purpose:** Automatically decrements raw materials (e.g., Coconut Husks) from stock when finished coir products (e.g., Coir Fiber Bales, Pith Blocks) are produced.
* **Source Location:** [`production_tab.dart:210`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/production_tab.dart#L210) & [`backend/routers/inventory_router.py:95`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L95)
* **Exact Formula:**
  From configured `ratio_configs` with finished good ratio quantity $Q_{\text{FG}}$ and raw material ratio quantity $Q_{\text{RM}}$:
  $$\text{Raw Material Consumed} = \left( \frac{\text{Quantity Produced}}{Q_{\text{FG}}} \right) \times Q_{\text{RM}}$$
  $$\text{New Raw Material Stock} = \text{Current Stock} - \text{Raw Material Consumed}$$
  $$\text{New Finished Goods Stock} = \text{Current Stock} + \text{Quantity Produced}$$
* **Units & Conversions:** Supported unit pairs defined in `unit_configs`:
  $$\text{Quantity Secondary} = \text{Quantity Primary} \times \text{conversion\_factor}$$

---

#### 6. Accounting Ledger & Bank Balance Recalculation
* **Purpose:** Maintains real-time financial integrity of all bank accounts and cash desks.
* **Source Location:** [`TransactionService.recalculatePaymentAccountBalance`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L189-L219)
* **Exact Formula:**
  $$\text{Total Credit} = \sum \text{amount} \quad (\text{where txn\_type} = \text{'Credit'})$$
  $$\text{Total Debit} = \sum \text{amount} \quad (\text{where txn\_type} = \text{'Debit'})$$
  $$\text{Current Balance} = \text{opening\_balance} + \text{Total Credit} - \text{Total Debit}$$
* **Tables Read:** `accounts`, `transactions`.
* **Tables Written:** `accounts.current_balance`, `accounts.updated_at`, `accounts.is_dirty = 1`.

---

#### 7. Fleet & Machinery Maintenance Aggregation
* **Purpose:** Calculates total cost of workshop servicing, labor, and spare parts.
* **Source Location:** [`CalculationService.calculateMaintenanceSubtotal`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/calculation_service.dart#L27-L43)
* **Exact Formula:**
  $$\text{Parts Cost} = \sum (\text{part\_quantity} \times \text{unit\_price})$$
  $$\text{Maintenance Subtotal} = \text{Base Cost} + \text{Labour Cost} + \text{Service Charges} + \text{Transport} + \text{Parts Cost} + \text{Other}$$
  $$\text{Maintenance Total} = (\text{Maintenance Subtotal} - \text{Discount}) + \text{Tax}$$

---

### 3. Calculation Parity & Discrepancy Analysis

| Calculation Domain | Displayed in UI | Stored in SQLite | Stored in Cloud MySQL | Discrepancies Found |
| :--- | :--- | :--- | :--- | :--- |
| **GST Tax Distribution** | Inter-state vs intra-state | Exact CGST/SGST/IGST floats | Exact floats via `sync_router` | None (Consistent) |
| **GST Grand Total** | Rounded to nearest ₹1.00 | Rounded float | Rounded float | None (Consistent) |
| **Payroll Net Salary** | Rounded integer | Rounded float (`.roundToDouble()`) | Float via sync | None (Consistent) |
| **Permission Deduction** | 2 decimal places (`.toStringAsFixed(2)`) | Float | Float | Consistent |
| **Account Balances** | Sum of Credits minus Debits | Live cached in `current_balance` | Mirrored in `current_balance` | Consistent |
| **Stock Quantities** | Float | Float | Float | Consistent |
