# Architectural Specification: Mandatory Automatic Maintenance, Central Transaction Engine & Daily Ledger Integration

**Document Reference**: `41_MANDATORY_AUTOMATIC_MAINTENANCE_LEDGER_INTEGRATION.md`  
**System Module**: Universal Asset Management – Asset Maintenance & Financial Ledger Synchronization  
**Implementation Phase**: Post Phase 8 Integration Fix  
**Standards Adherence**: Decision 20 (Normalized 1->N Payment Vouchers), Decision 08 (Financial Safeguards & Audit Trail), Double-Entry Financial Consistency  

---

## 1. Executive Summary & Objective

In SS Coir Account Manager, the maintenance of physical assets carries direct financial consequences. Previously, the creation dialog (`MaintenanceFormDialog`) contained an optional user toggle (`SwitchListTile: Record Initial Payment Voucher ("Links maintenance directly with Central Transaction Engine & Daily Ledger")`). This introduced human discretion into what must be an inviolable, automated financial recording system.

Under this architectural update:
1. **Mandatory Automatic Integration**: The integration between **Asset Maintenance → Maintenance Financial Record → Central Transaction Engine → Accounts (Cash/Bank) → Daily Ledger** is now **automatic and mandatory** for every maintenance transaction.
2. **Zero Optional Toggles**: All user-facing switches, checkboxes, or prompts asking whether to "link" to the ledger or transaction engine have been **completely eliminated**.
3. **Comprehensive Financial Event Handling**:
   - **Full Payment**: When paid amount equals or exceeds total expense, a payment voucher and corresponding Debit transaction are automatically created, linked to the chosen Cash/Bank account, reducing the account's balance, setting `payment_status = 'Fully Paid'` and `total_outstanding = 0.0`.
   - **Partial Payment**: When paid amount is positive but less than total expense, a payment voucher and Debit transaction are created for the exact paid amount, reducing account balance, setting `payment_status = 'Partially Paid'` and `total_outstanding = total_cost - total_paid`.
   - **Zero Payment (Accrual Liability)**: When paid amount is zero, the expense is recognized as an unpaid liability (`total_cost`, `total_paid = 0.0`, `total_outstanding = total_cost`, `payment_status = 'Unpaid'`). Cash/Bank accounts are not debited until actual disbursement.
   - **Additional Payments / Multi-Vouchers**: Subsequent payments recorded against the maintenance event via `MaintenancePaymentDialog` independently generate immutable vouchers and Debit transactions without overwriting historical payments.
   - **Refunds & Accounting Reversals**: Refund vouchers post as Credit transactions, refunding money back into the Cash/Bank account and adjusting outstanding balances according to standard accounting reversal principles.
   - **Idempotency Protection**: Enforced via normalized source coordinates (`source_module = 'ASSET_MAINTENANCE'`, `source_section = 'MAINTENANCE_VOUCHER'`, `source_record_id = voucher.id`, `source_transaction_type = payment_type`), preventing double-posting.
   - **Bidirectional Consistency**: Full drill-down visibility between Universal Asset Management and Daily Ledger.

---

## 2. Mandatory Automatic Transaction Flow

```mermaid
flowchart TD
    A["Asset Maintenance Event"] --> B["Service Items & Particulars"]
    B --> C["Total Maintenance Expense Calculated"]
    C --> D{"Paid Amount > 0 ?"}
    D -- Yes --> E["Mandatory Payment Voucher Created"]
    E --> F["Central Transaction Engine (FastAPI)"]
    F --> G["Account Balance Synchronized (MySQL)"]
    G --> H["Central Daily Ledger (Transactions Table)"]
    H --> I["Local SQLite Ledger Synchronization"]
    D -- No --> J["Accrual Liability Recognized (UNPAID)"]
    J --> K["Zero Account Deductions; Outstanding = Total Cost"]
```

---

## 3. Detailed Component Modifications

### A. Frontend Form Dialog (`frontend/lib/widgets/maintenance_form_dialog.dart`)
1. **Removed Optional Switch**:
   - Deleted `bool _includePayment = false;` and `SwitchListTile(title: 'Record Initial Payment Voucher', ...)`.
2. **Permanent Settlement & Payment Section**:
   - Section 8 is now permanently rendered as **"Settlement & Payment Details"** with subtitle **"Automatic Ledger Integration • Cash/Bank Deductions"**.
   - Features quick-action convenience chips:
     - `Full Payment (₹[total])`: Sets `_payAmountController.text` and sets `_payType = 'Final Settlement'`.
     - `Unpaid / Credit (₹0)`: Sets `_payAmountController.text = '0.00'`.
   - Required input `Paid From Account *` (dropdown with live balance of each account) when paid amount $> 0$.
   - Input `Paid Amount (₹)` with live dynamic calculation of outstanding balance and automated classification of `_payType` (`Advance`, `Part Payment`, `Final Settlement`).
   - Dynamic real-time explanatory status card updating the user on exact debit amounts and ledger posting.
3. **Edit Mode Handling**:
   - In edit mode (`_isEdit`), displays existing payment vouchers with amounts and account names, and an **"Add Payment"** action button launching `MaintenancePaymentDialog`.

### B. Universal Asset Home Screen (`frontend/lib/screens/assets/universal_asset_home_screen.dart`)
1. **Maintenance Card Action**: Added a direct payment voucher icon button (`Icons.payments_outlined`) to every maintenance card.
2. **Maintenance Detail Modal Action**: Added an **"Add Payment"** action button in the detail view modal.
3. **Helper `_showPaymentDialog`**: Launches `MaintenancePaymentDialog` with full financial context, refreshing all asset and maintenance KPIs upon completion.

### C. Daily Ledger Screen (`frontend/lib/screens/daily_ledger_screen.dart`)
1. **Enhanced Module Filter Recognition**: Added `txn['category'] == 'Asset Maintenance'` to ensure every maintenance transaction displays the dedicated asset maintenance card.
2. **Bidirectional Navigation**: "Open Record" button allows users in the Daily Ledger to open and edit the linked `MaintenanceFormDialog` directly.

### D. Backend Maintenance Router (`backend/routers/asset_maintenance_router.py`)
1. **Account Balance Synchronization (`_recalculate_account_balance`)**:
   - Automatically computes and updates `models.Account.current_balance` in MySQL for the affected account.
   - If a voucher's account changes on update, recalculates balances for both old and new accounts.
2. **Ledger Synchronization (`_sync_voucher_to_ledger`)**:
   - Posts `module = "Asset"`, `category = "Asset Maintenance"`, `subcategory = maint_type`.
   - Enforces unique idempotent lookup using `source_module == "ASSET_MAINTENANCE"`, `source_record_id == voucher.id`, and `source_transaction_type`.
3. **Update Synchronization**:
   - `update_maintenance_record` automatically re-syncs all existing payment vouchers for that maintenance record to update transaction descriptions and attributes in the ledger.
4. **Audit Safeguards**:
   - `delete_maintenance_record` blocks hard delete if payments exist, safely marking the record as `"Cancelled"` while preserving all posted transactions.

---

## 4. Verification & Static Analysis

1. **Python Compilation**:
   - `backend/routers/asset_maintenance_router.py` compiled cleanly (`python -m py_compile`) with **0 errors**.
2. **Flutter Analysis**:
   - `maintenance_form_dialog.dart`, `maintenance_payment_dialog.dart`, `universal_asset_home_screen.dart`, `daily_ledger_screen.dart`, and `asset_maintenance_service.dart` analyzed with **0 errors**.

