# Accounting Workflow & Central Transaction Engine – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect & Financial Data Integrity Auditor  
> **Primary Implementation Files:** `frontend/lib/services/transaction_service.dart`, `frontend/lib/screens/daily_ledger_screen.dart`, `backend/routers/ledger_router.py`, `backend/models.py`

---

## 1. Accounting Architecture & Authoritative Source

The application utilizes a **Single-Entry Cash/Bank Ledger with Categorized Journaling** rather than formal double-entry bookkeeping. Financial transactions record cash and bank flows across operational departments.

### Authoritative Financial Engine: Client-Side `TransactionService`
A critical architectural discovery: The authoritative processor for financial transactions is **not** the FastAPI backend; it is the client-side Dart service `TransactionService` (`frontend/lib/services/transaction_service.dart`).
- When a user pays a raw material vendor, disburses employee wages, records vehicle diesel, or bills a customer, the screen invokes `TransactionService.saveTransaction()`.
- `TransactionService` writes directly to the remote MySQL `transactions` table via `DatabaseHelper` and recalculates the balance in the `accounts` table in real time.
- The FastAPI backend `ledger_router.py` provides `/ledger/transactions` and `/ledger/accounts` endpoints, but they function as secondary batch sync APIs rather than authoritative transactional gateways.

---

## 2. Core Financial Data Models

### A. Chart of Accounts (`accounts` table)
| Column | Data Type | Description |
| :--- | :--- | :--- |
| `id` | `Integer` (PK) | Unique account identifier |
| `company_id` | `Integer` (FK) | Multi-tenant company boundary |
| `name` | `String(255)` | Unique account name (e.g., 'Petty Cash', 'SBI Current', 'IOB') |
| `type` | `String(255)` | Account classification: `Cash` or `Bank` |
| `opening_balance`| `Float` | Initial ledger balance set during account creation |
| `current_balance`| `Float` | Running real-time computed ledger balance |
| `active` | `Integer` | Soft deletion / active status flag |
| `extra_data` | `Text` (JSON) | Bank metadata: `holder_name`, `account_number`, `ifsc`, `branch` |

### B. Financial Transactions (`transactions` table)
| Column | Data Type | Description |
| :--- | :--- | :--- |
| `id` | `Integer` (PK) | Transaction unique journal ID |
| `company_id` | `Integer` (FK) | Multi-tenant company boundary |
| `txn_date` | `String` / `DateTime`| Transaction date (ISO string `YYYY-MM-DD`) |
| `txn_type` | `String(50)` | Transaction Direction: `Credit` (Inflow) or `Debit` (Outflow) |
| `module` | `String(100)` | Originating business module (`Purchases`, `Sales`, `HR`, `Vehicle`, `Assets`) |
| `category` | `String(100)` | Ledger category (e.g. `Raw Material`, `Advance`, `Diesel`, `Maintenance`)|
| `subcategory` | `String(100)` | Granular sub-category |
| `amount` | `Float` | Absolute transactional amount |
| `payment_account`| `String(255)` | Linked account name matching `accounts.name` |
| `source_module` | `String(100)` | System source module identifier for duplicate prevention |
| `source_record_id`| `Integer` | Source table primary key (e.g., `purchases.id`, `expenses.id`) |
| `source_transaction_type` | `String(100)` | Granular source operation (e.g., `Vehicle Expense`, `Machine Maintenance`)|
| `reference` | `String(255)` | External bill number, cheque number, or UPI reference |
| `description` | `String(255)` | Line item narration or remarks |

---

## 3. Debit & Credit Rules and Balance Formulation

The system defines cash flows from the factory's perspective:

$$\text{Current Account Balance} = \text{Opening Balance} + \sum \text{Credits (Inflows)} - \sum \text{Debits (Outflows)}$$

| Transaction Direction | Cash Flow Direction | Ledger Effect | Typical Triggers |
| :--- | :--- | :--- | :--- |
| **Credit** | **Cash Inflow (+)** | Increases Account Balance | Customer sales receipt, GST invoice payment received, capital injection. |
| **Debit** | **Cash Outflow (-)** | Decreases Account Balance | Vendor purchase payment, wage payment, vehicle diesel, machinery repairs, office petty cash expense. |

---

## 4. End-to-End Accounting Workflow Across Modules

```mermaid
flowchart TD
    subgraph Operations["Operational Business Modules"]
        PUR["Purchases (purchase_screen.dart)"]
        SAL["Sales & Invoicing (sales_screen.dart, gst_invoice_screen.dart)"]
        HR["HR & Payroll (hr_screen.dart, employees_screen.dart)"]
        VEH["Vehicle Operations (vehicle_management_screen.dart)"]
        FAC["Factory Machinery (factory_management_screen.dart)"]
    end

    subgraph Engine["Authoritative Transaction Engine (transaction_service.dart)"]
        ST["saveTransaction(...)"]
        DUP{"getTransactionBySource() Check"}
        INS["Insert or Update transactions table"]
        REC["recalculatePaymentAccountBalance(accountName)"]
    end

    subgraph Storage["Cloud MySQL Database (srv1493.hstgr.io)"]
        TXN[("transactions table")]
        ACC[("accounts table (current_balance)")]
    end

    subgraph Ledger["Reporting & Ledger UI (daily_ledger_screen.dart)"]
        DL["Daily Ledger Day-Book"]
        DASH["Dashboard Financial KPIs & Balances"]
    end

    PUR -->|Debit: Vendor Bill Paid| ST
    SAL -->|Credit: Customer Invoice Paid| ST
    HR -->|Debit: Wage / Salary Disbursed| ST
    VEH -->|Debit: Fuel / Maintenance Cost| ST
    FAC -->|Debit: Spare Part / Repair Cost| ST

    ST --> DUP
    DUP -- Already Exists --> UPD["Update Existing Transaction"]
    DUP -- New Event --> INS
    UPD --> TXN
    INS --> TXN
    TXN --> REC
    REC --> ACC

    ACC --> DL
    TXN --> DL
    ACC --> DASH
```

---

## 5. Module-Specific Accounting Integration

### A. Raw Material Purchases (`PurchaseTab`)
1. User records raw material intake (coir husks, fiber) with vendor details, weight, unit rate, and total cost.
2. If `payment_status == 'Paid'` or `paid_amount > 0`:
   - Calls `TransactionService.saveTransaction()`:
     - `txn_type`: `Debit`
     - `module`: `Purchases`
     - `category`: `Raw Material Purchase`
     - `amount`: `paid_amount`
     - `source_module`: `purchases`
     - `source_record_id`: `raw_material_purchases.id`
     - `payment_account`: Selected cash or bank register.

### B. Sales & GST Invoices (`SalesTab`, `InvoicesTab`)
1. Commercial or GST invoice issued for finished goods (bales, coir yarn, pith blocks).
2. When customer payment is recorded:
   - Calls `TransactionService.saveTransaction()`:
     - `txn_type`: `Credit`
     - `module`: `Sales`
     - `category`: `Customer Payment` (or `GST Invoice Payment`)
     - `amount`: `paid_amount`
     - `source_module`: `invoices` (or `gst_invoices`)
     - `source_record_id`: `invoices.id` (or `gst_invoices.id`)
     - `payment_account`: Target receiving account (e.g. `IOB Current`).

### C. HR & Payroll (`HrEmployeesScreen`)
1. **Daily Wages:** Recording wage payment triggers `Debit` under `module: 'HR'`, `category: 'Wage Payment'`.
2. **Batch Payroll:** Committing a payroll batch marks attendance days as closed and posts a `Debit` for each employee's net disbursed salary.
3. **Salary Advances:** Advances paid to workers post a `Debit` under `category: 'Salary Advance'`. When payroll is computed, deducted advances reduce the net salary disbursement transaction.

### D. Vehicle Management (`VehicleManagementScreen`)
1. **Operational Expenses (Diesel, Oil, Toll):** User logs vehicle expense. `VMExpenseService` records expense and triggers `TransactionService.saveTransaction()` with:
   - `txn_type`: `Debit`
   - `module`: `Vehicle Management`
   - `category`: `Vehicle Expense`
   - `subcategory`: `Fuel` / `Maintenance`
   - `reference`: Vehicle registration number.
2. **Maintenance & Repairs:** Service bills post a `Debit` with line-item breakdown linking to `vehicle_maintenance_records.id`.

### E. Factory Machinery Management (`FactoryManagementScreen`)
1. Servicing machinery, replacing bearings, motors, or conveyor belts posts a `Debit` transaction under `module: 'Factory Assets'`, `category: 'Machine Maintenance'`, deducting from Petty Cash or Bank.

---

## 6. Daily Ledger Day-Book (`DailyLedgerScreen`)

The Daily Ledger screen (`frontend/lib/screens/daily_ledger_screen.dart`) acts as the company's master financial day-book:
1. **Date Filtering:** Defaults to today's date; supports date ranges.
2. **Account Summary Bar:** Displays current real-time balances for Petty Cash and Bank accounts.
3. **Journal View:** Chronological list of all Debits and Credits with category badges, payment account chips, and narration.
4. **Summary Cards:** Computes total Daily Credit (Receipts), Daily Debit (Payments), and Net Daily Cash Flow ($\text{Total Credit} - \text{Total Debit}$).
5. **Direct Entry:** Allows authorized users to record direct manual journal adjustments (e.g., Office Tea & Refreshments, Electricity Bill, Bank Charges).

---

## 7. Financial Safeguards & Vulnerability Analysis

### A. Duplicate Transaction Safeguards
`TransactionService` implements idempotency via `getTransactionBySource`:
```dart
Future<Map<String, dynamic>?> getTransactionBySource(
    String sourceModule, 
    int sourceRecordId, 
    [String? sourceTransactionType]
)
```
Before inserting, it queries `transactions` where `source_module = ? AND source_record_id = ?`. If an existing record is found, it **updates** the existing transaction amount and account instead of creating an accidental duplicate.

### B. Account Balance Recalculation Safeguard
When a transaction is edited and its `payment_account` is changed (e.g., from `Petty Cash` to `SBI Bank`):
- `TransactionService` captures `oldPaymentAccount`.
- After updating the transaction, it triggers `recalculatePaymentAccountBalance()` on **both** the new account and the old account, preventing phantom balances.

### C. Critical Vulnerabilities & Financial Risks
1. **Race Conditions in Balance Recalculation:** Because `recalculatePaymentAccountBalance()` computes `newBalance` in client memory (`openingBalance + totalCredit - totalDebit`) and executes an `UPDATE accounts SET current_balance = ?`, concurrent writes from multiple mobile devices can overwrite each other's computed balances.
2. **Missing Relational Foreign Keys:** `transactions.source_record_id` is a raw unconstrained integer. If a purchase or sales invoice is hard-deleted directly in the database, the linked transaction remains an unreferenced orphan.
3. **Direct SQL Mutation Bypasses Ledger Audit:** Because the Flutter client writes directly to `transactions` via `DatabaseHelper`, no backend audit log or validation middleware verifies transaction legitimacy.

