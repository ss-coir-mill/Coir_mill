# Asset Management & Asset Maintenance: Dynamic Field Focus, Payment Integration, Expense Calculation, and Daily Ledger Synchronization

**Document ID:** `37_ASSET_MAINTENANCE_PAYMENT_AND_LEDGER_INTEGRATION`  
**Module:** Universal Asset Management & Central Financial Accounting  
**Date:** November 2026  
**System:** SS Coir Account Manager (Flutter Frontend + FastAPI Backend + MariaDB Cloud Database)  

---

## 1. Executive Summary

This architecture document details the root cause investigation, architectural redesign, and end-to-end implementation of key functional requirements in the Asset Maintenance and Financial Ledger modules:
1. **Dynamic Field Auto-Focus Glitch Fix**: Eliminating cursor focus loss and keyboard jumping during keystrokes in category-specific dynamic asset and maintenance forms.
2. **Payment Account & Payment Mode Integration**: Enriching maintenance payment vouchers with live company accounts (including real-time balances) and standard payment instruments (Bank Transfer, Cash, UPI, Cheque).
3. **Itemized Expense Calculation Model**: Distinguishing between **Service Items** (spare parts, labour, lubricant, machining) and **Particulars & Incidentals** (transport, consumables, extra repairs, taxes), calculating sub-totals and overall maintenance expense automatically.
4. **Flexible Settlement Lifecycle**: Supporting Full, Partial, and Advance payments with real-time outstanding balance calculation and dynamic payment status badges (`FULLY PAID`, `PARTIALLY PAID`, `UNPAID`).
5. **Form Reorganization**: Elevating Service Items and Particulars above dynamic maintenance fields for intuitive work-order data entry.
6. **Bidirectional Daily Ledger Synchronization**: Seamlessly linking ledger postings created from maintenance payment vouchers back to the asset maintenance record, complete with itemized inspection details and direct record editing.

---

## 2. Root Cause Analysis: Dynamic Form Focus snapping

### The Glitch
When entering text into dynamic fields (such as `Technician Name` or `Labour Cost`), typing a single letter caused the cursor to vanish, the soft keyboard to flicker, or the focus to snap to the first focusable field on the page.

### Root Cause
In Flutter, `TextFormField` widgets within dynamic forms were keyed dynamically with their runtime string value:
```dart
// Flawed implementation
key: ValueKey('field_${field.id}_$currentVal')
```
Because the `ValueKey` depended on `currentVal`, every keystroke triggered a state mutation that changed the widget's key. When the key changed, Flutter's element reconciliation destroyed the existing `StatefulElement` and mounted an entirely new widget, destroying the active `FocusNode` and discarding keyboard focus.

### The Architectural Fix
1. **Stable Widget Keys**: Replaced value-dependent keys with permanent field identifiers:
   ```dart
   key: ValueKey('dynamic_field_${field.id}')
   ```
2. **Persistent Controllers and FocusNodes**: Maintained instance maps `Map<int, TextEditingController>` and `Map<int, FocusNode>` (and `Map<String, ...>` for string-based dynamic maintenance keys) in the `State` class.
3. **Non-Rebuilding Field Updates**: For active text input, state values are updated without invoking full-form `setState()`, ensuring the widget tree remains completely stable while typing.
4. **Lifecycle Cleanup**: Explicit disposal of all allocated controllers and focus nodes in the `dispose()` lifecycle.

---

## 3. Separation of Service Items and Particulars

Asset maintenance expenses comprise both structured work-order service elements and incidental expenses. These are now cleanly segregated into two distinct sub-sections:

### Sub-section 1: Service Items
- **Classification**: `Spare Part`, `Labour`, `Lubricant/Oil`, `Machining/Lathe`
- **Fields**:
  - `Type` (Dropdown)
  - `Item Description *` (Full-width Text)
  - `Quantity` (Numeric)
  - `Unit` (e.g., Nos, Litres, Hrs)
  - `Rate (₹)` (Numeric)
  - `Line Item Total (₹)` (Computed: $Qty \times Rate$)
- **Action**: Add Item, Delete Item with confirmation.

### Sub-section 2: Particulars & Incidentals
- **Classification**: `Transport`, `Consumables`, `Additional Repair`, `Taxes/Fees`, `Other`
- **Fields**:
  - `Type` (Dropdown)
  - `Particular Description *` (Full-width Text)
  - `Amount (₹) *` (Numeric)
  - `Notes / Remarks` (Text)
- **Action**: Add Particular, Delete Particular.

### Financial Calculation Formula
$$\text{Total Service Items Cost} = \sum_{i=1}^{n} (\text{Qty}_i \times \text{Rate}_i)$$
$$\text{Total Particulars Cost} = \sum_{j=1}^{m} \text{Amount}_j$$
$$\text{Total Maintenance Expense} = \text{Total Service Items Cost} + \text{Total Particulars Cost}$$
$$\text{Outstanding Amount} = \max(0, \text{Total Maintenance Expense} - \text{Paid Amount})$$

---

## 4. Payment Account, Payment Mode & Payment Lifecycle

### Payment Integration
Within both the creation/edit `MaintenanceFormDialog` (initial payment voucher toggle) and the post-completion `MaintenancePaymentDialog`, payments are fully integrated with the company's financial ledger:
1. **Paid From Account**:
   - Dynamically loaded from `TransactionService.getAccountsWithBalances(companyId)`.
   - Rendered with real-time account balances (e.g., `SBI Current A/C (₹4,50,000.00)`).
2. **Payment Mode**:
   - `Bank Transfer`, `Cash`, `UPI`, `Cheque`.
3. **Payment Type**:
   - `Advance`, `Part Payment`, `Final Settlement`.
4. **Transaction Reference**:
   - UTR number, cheque leaf number, or UPI reference ID.

### Ledger Synchronization Flow
```mermaid
sequenceDiagram
    autonumber
    actor User as Maintenance Manager
    participant UI as Flutter Frontend (MaintenanceFormDialog)
    participant MaintAPI as FastAPI Maintenance Router
    participant LedgerAPI as Central Transaction Engine
    participant DB as MariaDB Cloud (Hostinger)

    User->>UI: Adds Service Items & Particulars (Total ₹10,000)
    User->>UI: Toggles Initial Payment (₹4,000 via SBI Current)
    User->>UI: Clicks "LOG MAINTENANCE"
    UI->>MaintAPI: POST /api/asset-maintenance/ (record + items + particulars)
    MaintAPI->>DB: INSERT asset_maintenance_records
    MaintAPI->>DB: INSERT asset_maintenance_service_items
    MaintAPI->>DB: INSERT asset_maintenance_particulars
    UI->>MaintAPI: POST /api/asset-maintenance/{id}/payments (initial voucher ₹4,000)
    MaintAPI->>DB: INSERT asset_maintenance_payments (voucher)
    MaintAPI->>LedgerAPI: Post Ledger Voucher (source_module="ASSET_MAINTENANCE")
    LedgerAPI->>DB: INSERT transactions (debit Maintenance Expense, credit Bank Account)
    MaintAPI-->>UI: Maintenance & Voucher Created
    UI->>User: Shows "Maintenance Logged & Voucher Linked"
```

---

## 5. Bidirectional Daily Ledger Navigation

### Ledger to Maintenance Drill-down
In `DailyLedgerScreen`:
1. Every transaction card is clickable via `InkWell`.
2. When a transaction originates from `source_module == 'ASSET_MAINTENANCE'` or `module == 'Asset'`:
   - A modal bottom sheet appears displaying the transaction voucher summary.
   - Live maintenance details are queried asynchronously via `AssetMaintenanceService().getMaintenanceDetail(maintId)`.
   - The user sees the asset code, asset name, service items, and particulars breakdown.
   - An **"Open Record"** action button allows immediate editing via `MaintenanceFormDialog`.

---

## 6. Verification and UI Validation Results

| Test Item | Verification Method | Outcome |
| :--- | :--- | :--- |
| Dynamic field focus retention | Keystroke entry on Android emulator `Medium_Phone_API_35` | Passed: 0 focus drops, zero cursor snapping |
| Service Items multi-column responsiveness | Compact layout with full-width description and inline Qty/Unit/Rate | Passed: 0 pixel overflow across all device widths |
| Particulars multi-column responsiveness | Compact layout with full-width description and Amount/Notes | Passed: 0 pixel overflow |
| Payment Accounts balance display | Loaded live accounts via `TransactionService` | Passed: Real balances displayed in dropdown |
| Payment Modes selection | Bank Transfer, Cash, UPI, Cheque dropdown | Passed: Fully selectable and serialized |
| Real-time calculation | Service Items + Particulars subtotal and Total Expense | Passed: Real-time update on field edit |
| Outstanding & payment status badge | Full vs partial payment state evaluation | Passed: Correctly displays `FULLY PAID`, `PARTIALLY PAID`, `UNPAID` |
| Flutter Code Analysis | `flutter analyze` | Passed: 0 errors |

---

## 7. Migration and Safety Assurance

- **Zero Schema Disruptions**: Existing tables `asset_maintenance_records`, `asset_maintenance_service_items`, `asset_maintenance_particulars`, and `asset_maintenance_payments` were fully leveraged without destructive schema changes.
- **Idempotency Guard**: Ledger synchronization checks for existing vouchers with matching `source_module == 'ASSET_MAINTENANCE'` and `source_record_id` to prevent duplicate ledger debits.

