# Decision 20 Read-Only Assessment: Advance Payments, Refunds & Maintenance Payment Lifecycle
**Universal Asset Management – SS Coir Account Manager**

> **Document ID:** `13_DECISION_20_MAINTENANCE_PAYMENT_LIFECYCLE_ASSESSMENT`  
> **Evaluation Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, Database Architect & Financial Systems Analyst  
> **Status:** Strictly Read-Only Assessment. Zero Code Modifications. Zero Database Writes. Zero Financial Mutations.

---

## 1. Executive Summary & Core Architectural Verdict

This assessment evaluates how the proposed **Universal Asset Management** system in **SS Coir Account Manager** can safely, accurately, and losslessly handle the complete lifecycle of maintenance payments, including:
1. Multiple instalment payments against a single maintenance job.
2. Advance payments disbursed to service workshops prior to maintenance completion.
3. Partial payments, outstanding balances, and reconciliation.
4. Supplier and workshop refunds.
5. Payment adjustments, corrections, and cancellations.

### The Core Architectural Verdict:
> [!IMPORTANT]
> **Can the existing Central Transaction Engine (`TransactionService`) safely support this lifecycle?**  
> **YES — but with a critical relational prerequisite.**  
> The underlying financial engine ([`TransactionService.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart)) and the financial ledger ([`transactions`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py) and [`accounts`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py)) **do not need to be replaced, broken, or rewritten**. `TransactionService` already possesses full support for Debits, Credits, dynamic source modules, and real-time account balance recalculation.  
> 
> **The Critical Architectural Deficiency is in the Maintenance Domain Model:**  
> The current system models payment as flat scalar columns on the maintenance record header (`paid_amount`, `unpaid_amount`, `payment_account`). Because `saveTransaction()` uses `sourceRecordId = maintenance_id` to prevent duplicates, **any subsequent payment attempt automatically overwrites the original transaction**, destroying historical day-book entries.  
> 
> **The Recommended Architectural Solution:**  
> Introduce a normalized **Maintenance Payment Voucher entity (`asset_maintenance_payments`)** representing a **$1 \rightarrow N$ relationship** (`asset_maintenance` $1 \rightarrow N$ `asset_maintenance_payments`). Each payment event (advance, instalment, final settlement, or refund) receives its own immutable voucher ID. `TransactionService.saveTransaction()` is called with `sourceRecordId = payment_voucher_id`. This unlocks multi-payment, advance allocation, and refunds **with zero alterations to the financial engine**.

---

## 2. Existing Architecture & Verified Source-Code Tracing

### 2.1 File: `frontend/lib/services/transaction_service.dart`
The active Central Transaction Engine comprises 321 lines:
- **`saveTransaction` (lines 17–125):**
  - Resolves `accountId` and `paymentAccount`.
  - Idempotency check (lines 49–62):
    ```dart
    if (finalId == null && sourceModule != null && sourceRecordId != null) {
      final existing = await getTransactionBySource(sourceModule, sourceRecordId, sourceTransactionType);
      if (existing != null) {
        finalId = existing['id'] as int;
        oldPaymentAccount = existing['payment_account']?.toString();
      }
    }
    ```
  - **The Overwrite Trap (lines 99–105):** If `finalId` is found, it executes `db.update('transactions', data, where: 'id = ?', whereArgs: [finalId])`. **It never inserts a second row for the same `(sourceModule, sourceRecordId)`**.
  - Recalculates balance on `paymentAccount` and `oldPaymentAccount` (if account changed).
- **`deleteTransaction` (lines 200–215):** Deletes row from `transactions` and invokes `recalculatePaymentAccountBalance(account)`.
- **`recalculatePaymentAccountBalance` (lines 218–265):**
  $$\text{Current Balance} = \text{Opening Balance} + \sum (\text{Credits}) - \sum (\text{Debits})$$
  Directly updates `accounts.current_balance`.
- **`getTransactions` (lines 142–198):** Queries transactions with date, module, and account filters; computes running balance (`balance_after`) for `DailyLedgerScreen`.

### 2.2 Existing Maintenance Payment Workflow (`frontend/lib/services/api_service.dart`)
- In `saveVehicleMaintenance()` (lines 4400–4550) and `addFactoryAssetMaintenance()` (lines 4700–4820):
  - Directly writes to `asset_maintenance`:
    ```dart
    final Map<String, dynamic> mappedData = {
      'asset_id': assetId,
      'cost': totalCost,
      'paid_amount': paid,
      'unpaid_amount': unpaid,
      'payment_account': paymentMethod,
      'status': status,
    };
    ```
  - Posts to CTE:
    ```dart
    await _txnService.saveTransaction(
      txnType: 'Debit',
      module: 'Vehicle Management', // or 'Factory Machine'
      category: 'Maintenance',
      amount: paid,
      paymentAccount: paymentMethod,
      sourceModule: 'VEHICLE_MANAGEMENT',
      sourceRecordId: recordId, // <--- maintenance_id
      sourceTransactionType: 'VEHICLE_MAINTENANCE',
    );
    ```

### 2.3 Existing Advance Payment Workflow in HR (`employees_screen.dart` & `api_service.dart`)
- In `ApiService.addEmployeeAdvance()` (lines 10200–10260):
  - When an employee is paid an advance, it inserts into `wage_records` (`description: 'Advance'`, `is_paid: 0`).
  - Calls `_txnService.saveTransaction()` passing `sourceRecordId = wageId` (the unique ID of that specific advance record).
  - Multiple advances are supported because **each advance creates a distinct record in `wage_records`**.

### 2.4 Existing Refund Support in Application
- A global search across all `.dart` and `.py` source files revealed:
  **`Files containing 'refund' (case-insensitive): 0`**
- **Finding:** The application contains **zero refund or reversal infrastructure** in any module.

---

## 3. Existing Payment & Transaction Table Relationships

```mermaid
erDiagram
    COMPANIES ||--o{ ACCOUNTS : "owns"
    COMPANIES ||--o{ TRANSACTIONS : "records"
    ACCOUNTS ||--o{ TRANSACTIONS : "debited_credited"
    
    ASSETS ||--o{ ASSET_MAINTENANCE : "serviced"
    ASSET_MAINTENANCE ||--o{ ASSET_MAINTENANCE_PARTICULARS : "particulars"
    ASSET_MAINTENANCE ||--o{ ASSET_MAINTENANCE_DOCUMENTS : "invoices"
    
    ASSET_MAINTENANCE ||..|| TRANSACTIONS : "1-to-1 unconstrained link via source_record_id"
```

### Critical Relational Observations:
1. `transactions.payment_account` references `accounts.name` as a plain string, while `transactions.account_id` is populated opportunistically.
2. `transactions.source_record_id` is an unconstrained integer without a database foreign key.
3. The relationship between `asset_maintenance` and `transactions` is strictly **$1 \leftrightarrow 1$**.

---

## 4. Current Capabilities vs. Missing Capabilities Matrix

| Payment Feature | Status | Verification & Code Evidence | Architectural Impact |
| :--- | :--- | :--- | :--- |
| **Single Full Payment** | **Implemented** | Verified in `api_service.dart` (`saveVehicleMaintenance`). Single debit posted to `transactions`. | Works reliably. |
| **Partial Payment (Initial)** | **Implemented** | `asset_maintenance` computes `unpaid_amount = cost - paid_amount`, `status = 'Partially Paid'`. Debit posted for initial payment. | Works for initial payment only. |
| **Multiple Instalments** | **MISSING** | `saveTransaction()` overwrites the existing row via `getTransactionBySource`. No multi-payment entity exists. | Second payment overwrites first payment; historical day-book corrupted. |
| **Advance Payments** | **MISSING** | No mechanism in maintenance to record a payment prior to final cost and particulars entry. | Cannot pay advance to workshop without creating dummy maintenance record. |
| **Refunds & Reversals** | **MISSING** | Zero references to refunds in entire codebase. | Overpayments or supplier refunds cannot be tracked; requires manual out-of-band ledger edits. |
| **Payment Method Mixing** | **MISSING** | `asset_maintenance` has a single `payment_account` column. Cannot pay ₹5,000 Cash and ₹10,000 Bank. | Restricts multi-instrument settlement. |
| **Idempotent Retries** | **Implemented** | `getTransactionBySource` prevents duplicate rows for the same source ID. | Works well for 1-to-1 payments; breaks multi-payment. |
| **Account Balance Recalc** | **Implemented** | `recalculatePaymentAccountBalance()` sums all credits minus debits in real time. | Accurately updates `accounts.current_balance`. |
| **Running Ledger Display** | **Implemented** | `DailyLedgerScreen` renders line-item debits with running account balance. | Correctly displays posted transactions. |

---

## 5. Scenario-by-Scenario Feasibility Assessment

**Hypothetical Maintenance Cost: ₹15,000**

```mermaid
flowchart LR
    subgraph S_A["Scenario A: Instalments"]
        A1["Jan 10: ₹5,000"] --> A2["Jan 25: ₹10,000"]
        A2 --> A_RES["Total: ₹15,000 across 2 dates"]
    end
    subgraph S_B["Scenario B: Advance"]
        B1["Jan 5: Advance ₹8,000"] --> B2["Jan 20: Completion ₹15,000"]
        B2 --> B3["Jan 20: Final ₹7,000"]
    end
    subgraph S_C["Scenario C: Excess Advance"]
        C1["Jan 5: Advance ₹18,000"] --> C2["Jan 20: Cost ₹15,000"]
        C2 --> C3["Jan 22: Refund ₹3,000"]
    end
    subgraph S_D["Scenario D: Partial Refund"]
        D1["Jan 10: Paid ₹15,000"] --> D2["Jan 15: Overcharge Refund ₹2,000"]
    end
```

### Scenario A — Instalments (Payment 1: ₹5,000, Payment 2: ₹10,000)
- **Required Financial Outcome:**
  - Jan 10: Debit ₹5,000 from Petty Cash. Petty Cash balance drops by ₹5,000. Outstanding balance: ₹10,000. Status: 'Partially Paid'.
  - Jan 25: Debit ₹10,000 from Bank Account. Bank balance drops by ₹10,000. Outstanding balance: ₹0. Status: 'Completed / Fully Paid'.
  - Daily Ledger: Jan 10 displays ₹5,000 Debit; Jan 25 displays ₹10,000 Debit.
- **Current Architecture Evaluation:** **FAILS.**
  - When Payment 2 is recorded on Jan 25, the user edits `paid_amount = 15000`.
  - `saveTransaction` finds the existing transaction row from Jan 10 and **updates it**: sets `amount = 15000`, `txn_date = '2026-01-25'`, and switches account to Bank.
  - **Result:** The Jan 10 Petty Cash deduction is completely deleted; the entire ₹15,000 is deducted from Bank on Jan 25. Historical daily cash audits are invalidated.
- **Universal Solution with `asset_maintenance_payments`:**
  - Jan 10: Payment voucher #1 created for ₹5,000 $\rightarrow$ `saveTransaction(sourceRecordId: 1, amount: 5000, account: 'Petty Cash', date: '2026-01-10')`.
  - Jan 25: Payment voucher #2 created for ₹10,000 $\rightarrow$ `saveTransaction(sourceRecordId: 2, amount: 10000, account: 'Bank Account', date: '2026-01-25')`.
  - Both transactions remain distinct and permanent in `DailyLedgerScreen`.

---

### Scenario B — Advance Payment (Advance: ₹8,000, Final Cost: ₹15,000, Final Settlement: ₹7,000)
- **Required Financial Outcome:**
  - Jan 5: Advance of ₹8,000 disbursed to workshop. Debit ₹8,000 posted on Jan 5. Status: 'Advance Paid'.
  - Jan 20: Maintenance completed with final cost ₹15,000. Advance of ₹8,000 is applied. Remaining ₹7,000 is disbursed. Debit ₹7,000 posted on Jan 20. Total paid: ₹15,000. Outstanding: ₹0.
  - Daily Ledger: Jan 5 shows ₹8,000 Debit; Jan 20 shows ₹7,000 Debit.
- **Current Architecture Evaluation:** **FAILS.**
  - Current maintenance screen cannot record an advance without finalized particulars and total cost.
- **Universal Solution with `asset_maintenance_payments`:**
  - Jan 5: Maintenance status set to `'Scheduled'` or `'In Progress'`. Advance payment voucher #1 recorded for ₹8,000 $\rightarrow$ Debit ₹8,000 posted on Jan 5.
  - Jan 20: Service completed, cost finalized at ₹15,000. System computes:
    $$\text{Balance Due} = \text{Final Cost (₹15,000)} - \text{Advance Paid (₹8,000)} = \text{₹7,000}$$
  - Operator clicks "Settle Balance" $\rightarrow$ Payment voucher #2 created for ₹7,000 $\rightarrow$ Debit ₹7,000 posted on Jan 20.
  - Both debits reconcile perfectly with total expense ₹15,000.

---

### Scenario C — Excess Advance (Advance: ₹18,000, Final Cost: ₹15,000, Refund: ₹3,000)
- **Required Financial Outcome:**
  - Jan 5: Advance of ₹18,000 disbursed. Debit ₹18,000 from Bank on Jan 5.
  - Jan 20: Final cost is ₹15,000. System identifies an excess advance of ₹3,000 ($\text{Paid ₹18,000} - \text{Cost ₹15,000}$).
  - Jan 22: Workshop returns ₹3,000 cash. Credit ₹3,000 posted to Petty Cash on Jan 22 (`category: 'Maintenance Refund'`).
  - Daily Ledger: Jan 5 has ₹18,000 Debit; Jan 22 has ₹3,000 Credit. Net cash outflow = ₹15,000.
- **Current Architecture Evaluation:** **FAILS.**
  - `asset_maintenance` cannot store negative unpaid balances.
  - No mechanism to post a Credit transaction linked to a maintenance record.
- **Universal Solution with `asset_maintenance_payments`:**
  - Jan 5: Payment voucher #1 (`payment_type = 'Advance'`, `amount = 18000`, `txn_direction = 'Debit'`).
  - Jan 20: Cost recorded at ₹15,000. System computes $\text{unpaid\_balance} = -3000$, sets status to `'Excess Paid / Refund Due'`.
  - Jan 22: Operator clicks "Record Refund" $\rightarrow$ Payment voucher #2 created:
    - `payment_type = 'Refund'`
    - `amount = 3000`
    - `txn_direction = 'Credit'`
    - `payment_account = 'Petty Cash'`
  - Calls `_txnService.saveTransaction(txnType: 'Credit', amount: 3000, account: 'Petty Cash')`.
  - Petty Cash balance increases by ₹3,000. Full audit preserved.

---

### Scenario D — Partial Refund (Payment: ₹15,000, Supplier Refunds: ₹2,000)
- **Required Financial Outcome:**
  - Jan 10: Paid ₹15,000 for maintenance. Debit ₹15,000 posted on Jan 10.
  - Jan 15: Workshop acknowledges overcharging for a spare part and returns ₹2,000.
  - Jan 15: Credit ₹2,000 posted to Petty Cash. Net expenditure = ₹13,000.
  - Daily Ledger: Jan 10 displays ₹15,000 Debit; Jan 15 displays ₹2,000 Credit.
- **Current Architecture Evaluation:** **FAILS.**
  - Changing the maintenance cost to ₹13,000 overwrites the Jan 10 transaction, altering closed historical books.
- **Universal Solution with `asset_maintenance_payments`:**
  - Jan 10: Payment voucher #1 (`Debit ₹15,000`).
  - Jan 15: Refund voucher #2 created (`payment_type = 'Supplier Refund'`, `Credit ₹2,000`, `payment_account = 'Petty Cash'`).
  - `recalculatePaymentAccountBalance('Petty Cash')` adds ₹2,000 back to the account.
  - Maintenance net cost updates to ₹13,000 without mutating the Jan 10 transaction.

---

### Scenario E — Failed or Repeated Posting (Network Timeout / Retry)
- **Required Financial Outcome:**
  - Operator submits ₹15,000 payment. Network lags; operator taps "Pay" again.
  - Exactly one Debit of ₹15,000 must exist in `transactions`. Zero duplicate debits.
- **Current Architecture Evaluation:** **PROTECTED FOR 1-TO-1, BROKEN FOR MULTI-PAYMENT.**
  - For a single payment, `getTransactionBySource` intercepts the retry and updates the existing row.
  - However, because it matches solely on `sourceRecordId = maintenance_id`, it prevents legitimate second payments!
- **Universal Solution with `asset_maintenance_payments`:**
  - Form generates a client-side idempotency token or checks `sourceRecordId = payment_voucher_id`.
  - Retries update the existing payment voucher ID, guaranteeing idempotency for both single payments and instalments.

---

### Scenario F — Maintenance Cancellation with Existing Advance (Advance: ₹8,000, Cancelled, Refunded)
- **Required Financial Outcome:**
  - Jan 5: Advance ₹8,000 paid to workshop. Debit ₹8,000 on Jan 5.
  - Jan 12: Job cancelled due to unavailability of parts. Workshop returns ₹8,000.
  - Jan 12: Credit ₹8,000 posted to restore funds.
  - Maintenance status set to `'Cancelled'`. Net ledger impact = ₹0.
  - Historical audit preserved: Jan 5 Debit ₹8,000, Jan 12 Credit ₹8,000.
- **Current Architecture Evaluation:** **FAILS.**
  - Deleting or cancelling maintenance deletes the Jan 5 transaction completely, corrupting historical day-book cash audits for Jan 5.
- **Universal Solution with `asset_maintenance_payments`:**
  - Jan 5: Payment voucher #1 (Debit ₹8,000).
  - Jan 12: Maintenance status updated to `'Cancelled'`. System prompts: *"Advance of ₹8,000 was paid. Record refund to restore account balance?"*
  - Operator records refund $\rightarrow$ Refund voucher #2 created (Credit ₹8,000).
  - Funds restored to payment account; complete audit trail preserved.

---

## 6. Financial Risks of Incomplete Payment Architecture

| Risk ID | Failure Scenario | Underlying Architectural Flaw | Business Impact | Severity |
| :--- | :--- | :--- | :--- | :--- |
| **FIN-RSK-01** | Historical Day-Book Invalidation on Second Payment | `saveTransaction` updates existing transaction when `sourceRecordId = maintenance_id`. | Payment 1 date and account disappear. Cash count on Payment 1 date no longer reconciles with books. | **Critical** |
| **FIN-RSK-02** | Phantom Account Balances on Payment Account Switching | Maintenance paid ₹5,000 Cash and ₹10,000 Bank, but system only supports 1 account per maintenance record. | ₹15,000 deducted entirely from Bank or entirely from Cash. Account balances drift from actual bank statements. | **Critical** |
| **FIN-RSK-03** | Silent Cash Distortion on Refunds | User edits maintenance cost downward to reflect refund; old transaction overwritten. | Closed accounting periods altered retrospectively. No audit trail of incoming cash refund. | **High** |
| **FIN-RSK-04** | Cash Drawer Discrepancy on Cancellation | Deleting cancelled maintenance deletes transaction row entirely. | Physical cash verified on advance date does not match ledger after deletion. | **High** |
| **FIN-RSK-05** | Uncontrolled Advance Leakage | Advances paid to workshops tracked informally or in personal memory. | High risk of unrecovered advances from outside workshops if jobs are delayed or cancelled. | **High** |

---

## 7. Recommended Payment Lifecycle & Sub-Ledger Design

### 7.1 The Sub-Ledger Entity: `asset_maintenance_payments`

To eliminate all 5 financial risks without altering `TransactionService`, introduce the following normalized entity:

```sql
CREATE TABLE asset_maintenance_payments (
    id INT AUTO_INCREMENT PRIMARY KEY,
    company_id INT NOT NULL,
    maintenance_id INT NOT NULL,
    payment_date DATE NOT NULL,
    payment_type VARCHAR(50) NOT NULL, -- 'Advance', 'Instalment', 'Final', 'Refund', 'Adjustment'
    txn_direction VARCHAR(20) NOT NULL, -- 'Debit' (Cash Out) or 'Credit' (Cash In / Refund)
    amount DECIMAL(15, 2) NOT NULL,
    payment_account VARCHAR(255) NOT NULL,
    payment_account_type VARCHAR(50) DEFAULT 'Cash',
    reference_number VARCHAR(100) NULL, -- Cheque No, UPI Ref, Workshop Receipt No
    notes TEXT NULL,
    created_by_id INT NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    
    CONSTRAINT fk_amp_company FOREIGN KEY (company_id) REFERENCES companies(id) ON DELETE RESTRICT,
    CONSTRAINT fk_amp_maint FOREIGN KEY (maintenance_id) REFERENCES asset_maintenance(id) ON DELETE RESTRICT
);
```

### 7.2 The Decoupled Transaction Integration Flow

```mermaid
sequenceDiagram
    autonumber
    participant UI as Maintenance UI / Payment Dialog
    participant Svc as UniversalAssetService
    participant PayTable as asset_maintenance_payments table
    participant Header as asset_maintenance table
    participant CTE as TransactionService.dart
    participant Ledger as transactions & accounts tables

    UI->>Svc: Record Payment (Maintenance ID, Type='Instalment', Amount=10000, Account='Bank')
    Svc->>PayTable: INSERT INTO asset_maintenance_payments (...) -> payment_id (e.g. 502)
    
    rect rgb(240, 255, 240)
    Note over Svc,CTE: CTE Integration via Unique Payment Voucher ID
    Svc->>CTE: saveTransaction(sourceModule='ASSET_MANAGEMENT', sourceSection='MAINTENANCE_PAYMENT', sourceRecordId=payment_id, sourceTransactionType=payment_type, txnType=txn_direction, amount=10000, paymentAccount='Bank')
    CTE->>Ledger: INSERT INTO transactions (id=newTxnId, source_record_id=502, amount=10000, txn_type='Debit')
    CTE->>Ledger: recalculatePaymentAccountBalance('Bank')
    end
    
    Svc->>Header: Recalculate Totals on asset_maintenance
    Note over Svc,Header: paid_amount = Sum(Debits) - Sum(Credits)<br/>unpaid_amount = cost - paid_amount<br/>status = 'Completed' / 'Partially Paid'
    Header-->>UI: Updated Maintenance Profile with Payment History
```

---

## 8. Idempotency & Reconciliation Protocols

1. **Idempotency Keying:**
   - In `TransactionService`, `getTransactionBySource` matches on:
     `source_module = 'ASSET_MANAGEMENT' AND source_record_id = payment_id AND source_transaction_type = payment_type`
   - Because `payment_id` is unique to that specific payment voucher, network retries update that specific voucher's transaction rather than corrupting peer instalments.
2. **Reconciliation Invariant:**
   For every maintenance record, the database maintains an invariant that can be audited at any moment:
   $$\text{asset\_maintenance.paid\_amount} = \sum_{\text{Debits}} (\text{payment.amount}) - \sum_{\text{Credits}} (\text{payment.amount})$$
   $$\text{asset\_maintenance.unpaid\_amount} = \text{asset\_maintenance.cost} - \text{asset\_maintenance.paid\_amount}$$
3. **Daily Ledger Verification:**
   Every row in `asset_maintenance_payments` has a corresponding row in `transactions` where `source_module = 'ASSET_MANAGEMENT'` and `source_record_id = payment.id`.

---

## 9. RBAC & Audit History Architecture

### 9.1 RBAC Permission Separation
To prevent unauthorized staff from posting payments or issuing refunds:
- `assets.maintenance.create`: Can log maintenance work, particulars, and workshop details.
- `assets.maintenance.pay`: Can disburse advances, instalments, and final payments from cash/bank accounts.
- `assets.maintenance.refund`: Can record incoming refunds from workshops and restore balances.

### 9.2 Audit Log Tracing
Every insertion into `asset_maintenance_payments` logs an entry in `audit_logs`:
```json
{
  "action": "MAINTENANCE_PAYMENT_RECORDED",
  "entity_type": "asset_maintenance_payments",
  "entity_id": "502",
  "details": "Disbursed Instalment of ₹10,000 from Bank Account for Maintenance #101 (Vehicle TN-33-AX-1234)"
}
```

---

## 10. Backward-Compatibility & Implementation Sequence

### 10.1 Backward Compatibility with Legacy Records
1. For existing historical maintenance records (which only have a single `paid_amount` on `asset_maintenance`):
   - A one-time data migration script creates a baseline row in `asset_maintenance_payments` for every legacy maintenance record where `paid_amount > 0`:
     - `payment_type = 'Final'`
     - `amount = paid_amount`
     - `payment_date = maintenance_date`
     - `payment_account = payment_account`
   - In `transactions`, existing legacy records with `source_record_id = maintenance_id` are mapped in `asset_legacy_mappings`.
2. The legacy `findExistingAssetTransaction` adapter ensures that existing `VEHICLE_MANAGEMENT` and `FACTORY_MANAGEMENT` transactions remain 100% accessible.

### 10.2 Recommended Implementation Sequence
- **Step 1:** Add `asset_maintenance_payments` table in the Universal Asset migration script.
- **Step 2:** Update `UniversalAssetService` to insert into `asset_maintenance_payments` whenever a payment, advance, or refund is recorded.
- **Step 3:** Point `TransactionService.saveTransaction()` calls to `sourceSection: 'MAINTENANCE_PAYMENT'` and `sourceRecordId: payment.id`.
- **Step 4:** Build the Payment History & Voucher dialog in Flutter (`PaymentHistoryCard` and `RecordPaymentDialog`).
- **Step 5:** Add "Record Advance" button to Scheduled Maintenance view.
- **Step 6:** Add "Record Refund" button to Maintenance Detail view for overpayments.
- **Step 7:** Run reconciliation tests verifying that `DailyLedgerScreen` and `accounts.current_balance` match 100%.

---

## 11. Final Assessment Summary & Verdict

| Assessment Dimension | Verdict | Summary Justification |
| :--- | :--- | :--- |
| **Can existing CTE support the lifecycle?** | **YES** | `TransactionService` has full native support for Debits, Credits, and balance recalculation. It does not need to be replaced. |
| **Is new architecture required?** | **YES (Domain Entity Only)** | A dedicated payment voucher table (`asset_maintenance_payments`) is strictly required to decouple payment events from the maintenance header. |
| **Are existing workflows preserved?** | **YES (100%)** | Central Transaction Ledger, `accounts`, and `DailyLedgerScreen` continue operating exactly as designed with zero disruption to Purchases, Sales, or HR. |

