# Asset Accounting Integration – SS Coir Account Manager

> **Audit & Design Date:** October 31, 2026  
> **Auditor Role:** Senior Financial Systems Analyst & Software Architect  
> **Target Scope:** Seamless Non-Disruptive Integration between Universal Asset Management and Central Transaction Engine  
> **Core Directive:** Integrate with existing `TransactionService`. Do not create a parallel financial engine.

---

## 1. Accounting Integration Philosophy

All monetary outflows and inflows associated with assets must flow through the application's single source of financial truth: **`transactions` and `accounts`**.
The Universal Asset Management system does not introduce new financial ledgers, nor does it alter the proven debit/credit calculation conventions. It integrates as a standard operational feeder module.

---

## 2. Operation-by-Operation Accounting Matrix

| Asset Operation | Financial Category | Transaction Direction | When Transaction is Created | Impacted Account | Narration / Reference in Ledger |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Asset Acquisition / Purchase** | Capital Expenditure (CAPEX) | **Debit (-)** | When new asset is registered with `purchase_cost > 0` and `paid_amount > 0`. | Bank Account / Cash Register | `Asset Purchase - [Asset Code] [Asset Name]` |
| **Routine Maintenance & Service** | Operating Expense (OPEX) | **Debit (-)** | When maintenance batch is finalized with `paid_amount > 0`. | Petty Cash / Bank Account | `Asset Maintenance - [Asset Code] - [Vendor]` |
| **Emergency Breakdown Repair** | Operating Expense (OPEX) | **Debit (-)** | When breakdown repair is logged and paid. | Petty Cash / Bank Account | `Breakdown Repair - [Asset Code] - [Particulars]` |
| **Vehicle Fuel / Diesel** | Operating Expense (OPEX) | **Debit (-)** | When fuel voucher is logged. | Petty Cash / Driver Imprest | `Vehicle Fuel - [Vehicle No] - [Litre Count]` |
| **Statutory Renewal (FC / Insurance)** | Compliance Expense | **Debit (-)** | When policy premium or FC fee is disbursed. | Company Bank Account | `Insurance/FC Renewal - [Asset Code] - [Policy No]` |
| **Spare Parts Procurement** | Maintenance Material Cost | **Debit (-)** | When spare parts are purchased for inventory or direct repair. | Cash / Bank Account | `Spare Parts Purchase - [Part Name] - [Qty]` |
| **Asset Scrap / Sale / Disposal** | Capital Inflow / Recovery | **Credit (+)** | When decommissioned asset is sold or scrapped. | Cash / Bank Account | `Asset Disposal Sale - [Asset Code] [Buyer Name]` |

---

## 3. Financial Transaction Processing Logic

Every asset payment invokes `TransactionService.saveTransaction()` using a unified source signature:

```dart
await _txnService.saveTransaction(
  txnDate: serviceDate,
  txnType: 'Debit',
  module: 'Assets',
  category: 'Asset Maintenance',
  subcategory: assetType.name, // e.g. 'Vehicle', 'Machinery', 'Electrical'
  amount: paidAmount,
  paymentAccount: paymentAccountName,
  reference: billNumberOrPolicyNumber,
  description: '$assetCode - $maintenanceDescription',
  sourceModule: 'ASSET_MANAGEMENT',
  sourceSection: 'MAINTENANCE',
  sourceRecordId: maintenanceRecordId,
  sourceTransactionType: 'ASSET_MAINTENANCE',
);
```

### Backwards-Compatible Source Identification:
To ensure that existing historical maintenance transactions from the legacy system can be updated without creating duplicates, `TransactionService` checks both the new and legacy source signatures:
```dart
Future<Map<String, dynamic>?> findExistingAssetTransaction(int recordId) async {
  // 1. Check universal source identifier
  var txn = await _txnService.getTransactionBySource('ASSET_MANAGEMENT', recordId, 'ASSET_MAINTENANCE');
  if (txn != null) return txn;
  
  // 2. Fallback to legacy Vehicle Management identifier
  txn = await _txnService.getTransactionBySource('VEHICLE_MANAGEMENT', recordId, 'VEHICLE_MAINTENANCE');
  if (txn != null) return txn;

  // 3. Fallback to legacy Factory Management identifier
  txn = await _txnService.getTransactionBySource('FACTORY_MANAGEMENT', recordId, 'ASSET_MAINTENANCE');
  return txn;
}
```

---

## 4. End-to-End Accounting Flow Diagram

```mermaid
flowchart TD
    subgraph AssetUI["Universal Asset Management (UI)"]
        A_BUY["Asset Purchase Dialog"]
        A_MNT["Asset Maintenance Dialog"]
        A_DIS["Asset Disposal Dialog"]
    end

    subgraph Service["Asset Service Layer"]
        VAL["Validate Costs & Payment Details"]
        WRITE_AST["Save to assets / asset_maintenance"]
    end

    subgraph CTE["Central Transaction Engine (transaction_service.dart)"]
        CHK_DUP{"findExistingAssetTransaction()"}
        INS_TXN["INSERT INTO transactions table"]
        UPD_TXN["UPDATE transactions table"]
        RECALC["recalculatePaymentAccountBalance(accountName)"]
    end

    subgraph MySQL["MySQL Database"]
        T_TXN[("transactions table")]
        T_ACC[("accounts table (current_balance)")]
    end

    subgraph DailyLedger["Daily Ledger & Dashboard"]
        DL_SCREEN["DailyLedgerScreen (Day-Book View)"]
        DASH_SCREEN["Dashboard (Cash Flow KPIs)"]
    end

    A_BUY -->|Paid Cost| VAL
    A_MNT -->|Paid Service Amount| VAL
    A_DIS -->|Sale Amount Received| VAL

    VAL --> WRITE_AST
    WRITE_AST --> CHK_DUP

    CHK_DUP -- New Record --> INS_TXN
    CHK_DUP -- Record Exists --> UPD_TXN

    INS_TXN --> T_TXN
    UPD_TXN --> T_TXN

    T_TXN --> RECALC
    RECALC --> T_ACC

    T_ACC --> DL_SCREEN
    T_TXN --> DL_SCREEN
    T_ACC --> DASH_SCREEN
```

---

## 5. Daily Ledger Day-Book Presentation

When an asset maintenance expense is posted, it immediately renders in `DailyLedgerScreen`:
- **Debit Entry:** Displays in red (`- ₹ Amount`), tagged with an amber `Assets` module badge.
- **Narration:** Displays `[Asset Code] - [Service Particulars] (Ref: Bill #)`.
- **Payment Account Chip:** Shows whether funds were deducted from `Petty Cash`, `IOB Current`, or `SBI Account`.
- **Running Balance:** The active balance of the selected cash/bank account reflects the deduction in real time.

---

## 6. Financial Safeguards & Anti-Corruption Invariants

1. **Zero-Payment Suppression:** If a maintenance record is saved with `payment_status = 'Unpaid'` or `paid_amount = 0`, no entry is created in `transactions`. An entry is posted only when an actual disbursement occurs.
2. **Account Switch Protection:** If a user edits a ₹5,000 maintenance bill and changes the payment account from `Petty Cash` to `Bank Account`:
   - `TransactionService` updates the transaction.
   - It triggers `recalculatePaymentAccountBalance('Petty Cash')` (restoring ₹5,000 to Petty Cash).
   - It triggers `recalculatePaymentAccountBalance('Bank Account')` (deducting ₹5,000 from Bank Account).
   - Neither account is left with orphaned or phantom amounts.
3. **Idempotent Re-Saving:** Re-saving an unchanged maintenance dialog does not trigger additional debits; `getTransactionBySource` detects matching amounts and exits without mutation.
4. **Cascade Deletion Reversal:** Deleting an asset maintenance record deletes the linked `transactions` record and automatically re-adds the paid amount back to the originating account balance.

