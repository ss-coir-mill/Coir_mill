# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 09. Daily Ledger & Accounting Flow

---

### 1. Financial Accounting Architecture

The SSMS Account Manager implements a centralized **double-entry ledger engine** encapsulated in [`TransactionService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart). Rather than maintaining fragmented cash records across individual business modules, all payments and collections converge into a single unified table: `transactions`.

```
                    ┌───────────────────────────┐
                    │  GST Invoices & Sales     │──► [Credit: Income]
                    └───────────────────────────┘
                    ┌───────────────────────────┐
                    │  Raw Material Purchases   │──► [Debit: Expense]
                    └───────────────────────────┘
                    ┌───────────────────────────┐
                    │  Employee Advances/Salary │──► [Debit: Expense]
                    └───────────────────────────┘
                    ┌───────────────────────────┐
                    │  Vehicle Maintenance/Fuel │──► [Debit: Expense]
                    └───────────────────────────┘
                    ┌───────────────────────────┐
                    │  Factory Machine Servicing│──► [Debit: Expense]
                    └───────────────────────────┘
                    ┌───────────────────────────┐
                    │  Manual Cash / Bank Entry │──► [Credit or Debit]
                    └───────────────────────────┘
                                  │
                                  ▼
                    ┌───────────────────────────┐
                    │    TransactionService     │
                    │    (saveTransaction)      │
                    └───────────────────────────┘
                                  │
                   ┌──────────────┴──────────────┐
                   ▼                             ▼
        ┌─────────────────────┐       ┌─────────────────────┐
        │    transactions     │       │      accounts       │
        │  (Immutable Ledger) │       │ (Live Bank Balance) │
        └─────────────────────┘       └─────────────────────┘
```

---

### 2. Financial Event Lifecycle & Rules

#### 1. Transaction Classification (Debit vs. Credit)
* **Credit (Income / Receipt):** Any funds entering the business accounts.
  * Customer payment on GST Invoice (`module = 'Sales'`).
  * Customer payment on commercial sale order.
  * Manual credit entry (capital injection, loan receipt, refund).
* **Debit (Expense / Payment):** Any funds disbursed from the business accounts.
  * Supplier payment on raw material purchase (`module = 'Purchases'`).
  * Employee wage advance or salary payout (`module = 'HR'`).
  * Vehicle fuel, insurance renewal, or maintenance (`module = 'Vehicles'`).
  * Machinery spare parts, motor repair, or servicing (`module = 'Factory'`).
  * Manual debit entry (petty cash expense, utility bill, lunch/tea expense).

#### 2. Duplicate Prevention & Transaction Fingerprinting
To prevent duplicate ledger entries when forms are edited or saved multiple times, [`TransactionService.saveTransaction`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L68-L74) employs a **4-part deterministic fingerprint**:
* `source_module`: Originating subsystem (e.g. `GST_INVOICE`, `Purchases`, `HR`, `Vehicle`).
* `source_record_id`: Primary key of the originating source record.
* `source_transaction_type`: Purpose tag (e.g. `GST_INVOICE_PAYMENT`, `RAW_MATERIAL_PAYMENT`, `ADVANCE_PAYMENT`).
* If an existing transaction matches this 4-part key, `TransactionService` executes an `UPDATE` on the existing `transactions` row rather than creating an erroneous duplicate.

#### 3. Automatic Bank Balance Recalculation
Whenever a transaction is inserted, updated, or deleted, [`TransactionService.recalculatePaymentAccountBalance`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L189) triggers an atomic re-sum:
1. Queries target account in `accounts` table for its immutable initial `opening_balance`.
2. Sums all transactions linked to this account:
   $$\text{Total Credit} = \sum \text{amount} \quad (\text{where txn\_type} = \text{'Credit'})$$
   $$\text{Total Debit} = \sum \text{amount} \quad (\text{where txn\_type} = \text{'Debit'})$$
3. Computes exact balance:
   $$\text{current\_balance} = \text{opening\_balance} + \text{Total Credit} - \text{Total Debit}$$
4. Updates `accounts` record, sets `is_dirty = 1`, and triggers background auto-sync so the balance updates across all devices.

---

### 3. Running Balance Query & Daily Ledger View

In [`DailyLedgerScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/daily_ledger_screen.dart), every row displays a chronological running balance (`balance_after`) calculated using a SQL correlated subquery:

```sql
SELECT t.*, 
       a.type AS payment_account_type,
       (
         COALESCE(a.opening_balance, 0) + 
         (
           SELECT COALESCE(SUM(CASE WHEN t2.txn_type = 'Credit' THEN t2.amount ELSE -t2.amount END), 0)
           FROM transactions t2 
           WHERE t2.payment_account = t.payment_account 
             AND (t2.txn_date < t.txn_date OR (t2.txn_date = t.txn_date AND t2.id <= t.id))
         )
       ) AS balance_after
FROM transactions t
LEFT JOIN accounts a ON a.name = t.payment_account
WHERE 1=1
ORDER BY t.txn_date DESC, t.id DESC
```

---

### 4. Cascade & Deletion Dynamics

1. **Deleting an Invoice / Purchase:**
   * When a GST Invoice is deleted via [`InvoiceService.deleteGstInvoice(id)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart#L494), the service locates the linked ledger entry via `getTransactionBySource('GST_INVOICE', id, 'GST_INVOICE_PAYMENT')` and deletes it.
   * Deletion automatically invokes `recalculatePaymentAccountBalance()`, reversing the credit and restoring the bank balance.
2. **Deleting a Transaction directly from Daily Ledger:**
   * If an operator deletes a ledger entry in `DailyLedgerScreen`, [`TransactionService.deleteTransaction(id)`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L176) executes:
     1. Queries the target transaction to identify its `payment_account`.
     2. Deletes the row from `transactions`.
     3. Triggers `recalculatePaymentAccountBalance(account)`.
     4. Triggers `SyncService.triggerAutoSync(debounceSeconds: 2)`.

---

### 5. Architectural Integrity Findings

* **Is Daily Ledger the Single Source of Financial Truth?**  
  **Yes.** In this architecture, `transactions` is the verifiable journal of financial truth. The `current_balance` column in `accounts` is a cached projection that is recalculated from `transactions`.
* **One-Way Connection Limitation:**  
  While modifications in source modules (Invoices, Purchases, Salaries) propagate forward into `transactions`, manual edits made directly in `DailyLedgerScreen` on a generated transaction do not retroactively alter the originating Invoice or Purchase row. This is standard accounting practice (journal adjustments remain in the ledger).
