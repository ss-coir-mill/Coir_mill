# Phase 2.1: Financial & Sensitive Permission Rules

**Author:** System Architecture Team  
**Date:** November 16, 2026  
**Status:** Architecture Correction & Validation  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Principles of Financial Separation & Least Privilege

In **SS Coir Account Manager**, financial transactions involve real cash, bank accounts, vendor payables, worker advances, and statutory taxes. To maintain strict financial controls and prevent internal fraud, the system enforces **five core financial separation rules**:

```mermaid
graph TD
    subgraph Rule_1 [Rule 1: Preparation vs. Disbursement]
        A1[Record Operational Need / Bill] -->|Requires Approval| A2[Release Cash / Bank Funds]
    end

    subgraph Rule_2 [Rule 2: Balance Visibility vs. Account Control]
        B1[View Current Bank Balance] -.->|Strictly Separated| B2[Edit Bank Details / Opening Balances]
    end

    subgraph Rule_3 [Rule 3: Reversals are Independently Controlled]
        C1[Standard Data Entry] -.->|Requires Specific Audit Authority| C2[Reverse / Cancel Posted Transactions]
    end

    subgraph Rule_4 [Rule 4: Domain Autonomy in Financial Posting]
        D1[Authorized Domain Disbursement<br/>e.g. hr.payroll.disburse] -->|Automated CTE Journal Posting| D2[Ledger Service Executes Posting<br/>Without requiring ledger.daily.create]
    end
```

---

## 2. Separation of Preparation vs. Disbursement

The table below details how operational creation is decoupled from financial disbursement across all five transaction-generating modules:

| Functional Area | Preparation / Request Permission (Non-Financial) | Financial Disbursement Permission (Cash/Bank Outflow) | Operational Separation Rationale |
|---|---|---|---|
| **Employee Advance Loans** | `hr.advances.create` | `hr.advances.disburse` | A supervisor or shift clerk can log that a worker requested a ₹5,000 festival advance. However, the advance cannot be paid out until an authorized accountant or manager with `hr.advances.disburse` approves and executes the bank/cash release. |
| **Monthly Payroll** | `hr.payroll.calculate` | `hr.payroll.disburse` | An HR officer or accountant calculates the monthly payroll sheet and verifies attendance, overtime, and deductions. Only authorized signatories holding `hr.payroll.disburse` can approve the bank transfer and debit company accounts. |
| **Raw Husk Procurement** | `purchases.orders.create` | `purchases.payments.disburse` | A weighbridge operator or purchasing clerk records incoming truckloads and husk counts (increasing inventory). Payment release to the supplier requires `purchases.payments.disburse`. |
| **Asset Maintenance & Repairs** | `assets.maintenance.create` | `assets.maintenance.pay` | A mechanical supervisor logs spare parts used and mechanic labor charges. Settle-and-pay authority requires `assets.maintenance.pay` to release funds. |
| **Customer Sales Invoices** | `sales.invoices.create` | `sales.receipts.collect` | A dispatch clerk generates the sales bill and deducts finished goods from the warehouse. Recording incoming payment receipts is governed by `sales.receipts.collect`. |

---

## 3. Account Balance Visibility vs. Account Management

A common vulnerability in financial systems is conflating the ability to view an account balance with the ability to configure account parameters:

### 3.1 `ledger.accounts.view` vs. `ledger.accounts.manage`
- **`ledger.accounts.view` (Read-Only Transparency)**:
  - Grants the ability to view the list of bank accounts (e.g., "SBI Current A/c", "Cash in Vault") and inspect their current closing balances.
  - Granted to: `Accountant`, `Admin`, `CEO`, `Auditor`.
  - Does **not** permit altering bank details, changing account numbers, or tampering with opening balances.
- **`ledger.accounts.manage` (High-Risk Administrative Control)**:
  - Grants the authority to create new bank accounts, rename accounts, or alter the base `opening_balance`.
  - Restricted to: `Admin` and `SuperAdmin`.
  - **Explicitly Denied to**: `Accountant` and `Manager` to prevent arbitrary modification of opening balance baselines to mask cash deficits.

---

## 4. Independent Authorization of Financial Reversals

In standard accounting, deleting a confirmed financial transaction is forbidden. Corrections must occur via **contra-balancing reversals**:

### 4.1 Reversal Permissions
| Domain | Reversal Permission Key | Mechanism & Financial Impact |
|---|---|---|
| **Daily Ledger** | `ledger.vouchers.reverse` | Creates an atomic reversal voucher (`REVERSAL`) in the Daily Ledger, offsetting the original debit/credit and restoring account balance. |
| **Purchases** | `purchases.orders.cancel` | Cancels purchase entry, decrements raw material inventory, and voids vendor payable liability. |
| **Sales** | `sales.invoices.cancel` | Cancels sales bill, returns finished goods to inventory, and voids customer receivable. |

### 4.2 Security Constraints:
- Reversals require an audit narration explaining the reason for cancellation.
- Reconciled or closed period transactions cannot be reversed without reopening the reconciliation period (`ledger.reconciliation.perform`).

---

## 5. Domain Autonomy in Central Transaction Engine Posting

### 5.1 The Cross-Module Permission Bottleneck (Problem)
In poorly designed systems, if an HR manager disburses payroll, the system attempts to verify if the HR manager has `ledger.daily.create` or `ledger.vouchers.create`. If missing, the payroll payment fails with a 403 Forbidden error, forcing administrators to grant broad ledger permissions to non-accountants.

### 5.2 The Domain Autonomy Solution (Implemented Architecture)
The **Central Transaction Engine (CTE)** operates as an **internal service broker**:
1. When an authorized user executes `hr.payroll.disburse`, `purchases.payments.disburse`, or `assets.maintenance.pay`, the domain router validates that specific domain permission.
2. Once validated, the domain router calls the Central Transaction Engine (`sync_router.py:_recalculate_account_balance_sync`) within the backend service context.
3. The CTE writes the required `GeneralTransaction` row and updates `PaymentAccount.current_balance` as an atomic internal transaction.
4. **The caller does NOT require `ledger.vouchers.create` or `ledger.daily.create`**.
5. This guarantees that:
   - HR managers can disburse salaries without having direct access to write manual vouchers in the Daily Ledger.
   - Operations managers can settle machine repairs without gaining access to bank transfer or contra journal tools.
   - Daily Ledger UI permissions remain strictly confined to the finance team.
