# Walkthrough: Sales Tab Invoice Status & GST Invoice Edit

We have implemented:
1. A dynamic **"Invoice Status"** column in the **Sales** tab reflecting whether a GST invoice exists for each sale ("Yes" or "No").
2. An **"Edit"** option in the GST **Invoice List** three-dot menu that opens a modal dialog reusing the existing invoice form with full validation, Update, and Cancel functionality.

---

## Changes Summary

### 1. Database Schema
- [database_helper.dart](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart):
  - Incremented database version from `9` to `10`.
  - Added migration for version `10` adding column `sale_id INTEGER` to `gst_invoices`.
  - Updated table creation schema to include `sale_id INTEGER`.

### 2. Service Layer
- [invoice_service.dart](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart):
  - Added `updateGstInvoice({required int invoiceId, required Map<String, dynamic> invoiceData, required List<Map<String, dynamic>> items})`: updates the invoice header and replaces invoice items atomically within a transaction.
  - Added `getGstInvoiceSaleIds()`: returns a `Set<int>` of sale IDs currently linked to existing GST invoices.

### 3. Sales Tab – Invoice Status
- [sales_screen.dart](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/sales_screen.dart):
  - Added `Set<int> _gstSaleIds` state.
  - In `_loadData()`, queries `InvoiceService().getGstInvoiceSaleIds()`.
  - Attached a listener to `BillingScreen.mainTabController` to automatically re-fetch whenever the user navigates to the Sales tab.
  - Passed `'saleId': inv['id']` when creating a GST invoice from the three-dot menu.
  - Added **"Invoice Status"** column header to the sales table.
  - In each row, displays:
    - **"Yes"** (green badge with check icon) if the sale has an active GST invoice.
    - **"No"** (grey badge with cancel icon) if no GST invoice has been created or if it has been deleted.

### 4. Invoice List – Edit Invoice
- [gst_invoice_screen.dart](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/gst_invoice_screen.dart):
  - Added **"Edit"** option with `Icons.edit` in the three-dot menu of `GstInvoiceListTab`.
  - Clicking "Edit" fetches the full invoice with items and customer snapshot and opens a modal dialog.
  - Reused `GstInvoiceFormTab(editInvoiceData: inv, onSaved: ..., onCancel: ...)`:
    - Pre-fills invoice number, date, customer, items, and transport details.
    - Shows **"Cancel"** and **"Update Invoice"** buttons at the bottom.
    - Clicking **"Cancel"** closes the modal without altering the database.
    - Clicking **"Update Invoice"** validates form data, updates `gst_invoices` and `gst_invoice_items`, shows a success notification, closes the modal, and immediately refreshes the invoice list.

---

## Validation & Verification

- `flutter analyze` was executed across all modified files (`sales_screen.dart`, `gst_invoice_screen.dart`, `invoice_service.dart`, `database_helper.dart`).
- Result: **0 errors**.
