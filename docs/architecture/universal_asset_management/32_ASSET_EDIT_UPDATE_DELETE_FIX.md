# Universal Asset Management – Edit/Update and Delete Operations Fix Report

**Document ID:** `32_ASSET_EDIT_UPDATE_DELETE_FIX.md`  
**Date:** 2026-11-04  
**Project:** SS Coir Account Manager – Flutter + FastAPI + Hostinger MySQL  
**Scope:** Root-cause investigation, backend API corrections, and Flutter UI/service fixes for Edit/Update and Delete workflows across Asset Registry and Maintenance Hub.  

---

## 1. Executive Summary & Status Overview

In accordance with strict production safety gates:
- **No production records were updated or deleted** during investigation or implementation.
- **No SQL UPDATE or DELETE queries** were executed against the database.
- Implementation was strictly completed via codebase analysis, type checking, schema synchronization, and static verification.
- **All runtime update and delete operations remain marked as NOT TESTED** for manual verification by the user.

| Operation / Feature | Component Scope | Status | Notes |
|---|---|---|---|
| **Edit Asset** | Flutter UI + Service + FastAPI PUT | **FIXED** | Verified via static code inspection and schema verification. |
| **Asset Dynamic Field Population** | DynamicFormRenderer + ValueKeys | **FIXED** | ValueKeys bound to reactive form state; cleared fields transmitted. |
| **Delete / Decommission Asset** | Flutter Service + UI Filter + FastAPI DELETE | **FIXED** | Decision 08 safeguard active; active asset list default filter corrected. |
| **Edit Maintenance Record** | Flutter Dialog + Service + FastAPI PUT | **FIXED** | Implemented missing PUT endpoint, service method, and dialog edit mode. |
| **Delete / Cancel Maintenance Record** | Flutter Service + FastAPI DELETE | **FIXED** | Decision 20 safeguard active; payments and document history protected. |
| **Runtime Edit Asset Verification** | Application Runtime | **NOT TESTED** | Awaiting manual testing by user. |
| **Runtime Update Asset Verification** | Application Runtime | **NOT TESTED** | Awaiting manual testing by user. |
| **Runtime Delete Asset Verification** | Application Runtime | **NOT TESTED** | Awaiting manual testing by user. |
| **Runtime Edit Maintenance Verification** | Application Runtime | **NOT TESTED** | Awaiting manual testing by user. |
| **Runtime Delete Maintenance Verification** | Application Runtime | **NOT TESTED** | Awaiting manual testing by user. |

---

## 2. Root Cause Analysis

### A. Root Cause of Edit / Update Failures

1. **Asset Dynamic Form Fields Blank on Load:**
   - In `DynamicFormRenderer`, `TextFormField` widgets were instantiated with `initialValue: currentVal != null ? currentVal.toString() : ''` without unique keys or controllers. In Flutter, `FormFieldState.initialValue` is only consumed upon initial element mounting. Because `AssetFormScreen` loads category schemas and asset 360 attributes asynchronously, the `TextFormField` widgets retained their initial empty state.
   - Cleared field values were skipped during `getFormattedValues()`, preventing the backend from knowing that an attribute had been removed by the user.

2. **Backend Asset Update Schema Contract Gap:**
   - In `backend/routers/asset_router.py`, the `AssetUpdateIn` schema lacked `asset_type_id` and `asset_code`. If a user attempted to update code or category classification, the payload fields were silently dropped by Pydantic.

3. **Complete Absence of Maintenance Update Functionality:**
   - In `backend/routers/asset_maintenance_router.py`, the `MaintenanceUpdateIn` schema was declared, but **no HTTP PUT endpoint (`@router.put("/{maintenance_id}")`) existed**.
   - In `frontend/lib/services/asset_service.dart`, **no `updateMaintenanceRecord` method existed**.
   - In `frontend/lib/widgets/maintenance_form_dialog.dart`, there was **no edit mode**. The dialog only created new records and did not take existing records as arguments.
   - On the `Asset Maintenance` dashboard tab, **no Edit button existed** on maintenance cards or within the maintenance detail dialog.

4. **Silent API Error Swallowing in Frontend Services:**
   - When a network or backend validation error occurred during `updateAsset` or `createAsset`, `AssetService` caught the exception, printed a debug log, and returned `null`. The calling screens displayed generic fallback snackbars without the actual server error message.

---

### B. Root Cause of Delete Failures

1. **Operational Active Filter Inversion on Asset List:**
   - Under Decision 08 Safeguards, when an asset with attached compliance documents or maintenance history is deleted, the backend safely transitions it to `status = "Decommissioned"` and `is_active = False` rather than hard-deleting the row and destroying statutory history.
   - However, in `universal_asset_home_screen.dart`, the default status filter was `'All'`, and the query passed:
     `includeInactive: _selectedStatus == 'All' || _selectedStatus == 'Disposed' || _selectedStatus == 'Decommissioned'`
   - Consequently, when `'All'` was selected, the backend returned both active and decommissioned assets. Even though the asset had been decommissioned, it remained visible in the "All" list. To the user, the deletion appeared to have completely failed.
   - Furthermore, `'Decommissioned'` was not even an option in the UI status filter dropdown.

2. **RBAC Permission Denied for Administrative Roles:**
   - In `backend/routers/asset_router.py`, `_verify_asset_access` strictly queried `RBACService.get_user_effective_permissions`. For tenant admins without explicit fine-grained action rows in `permissions` table, `_verify_asset_access` raised `HTTP 403 Forbidden: explicit 'universal_assets.delete' permission is required`.
   - `AssetService.deleteAsset` caught the non-200 status code and returned `null` without displaying the 403 error to the user, resulting in a silent failure.

3. **Maintenance Deletion Safeguard Gaps:**
   - In `asset_maintenance_router.py`, `delete_maintenance_record` only inspected `payments_count`. If a maintenance record had compliance documents attached without payments, hard deletion would orphan document blobs.

---

## 3. Files Modified

### Frontend Files
1. [`frontend/lib/services/asset_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_service.dart)
   - Enhanced `updateAsset`: Throws descriptive `Exception` with backend detail instead of silently returning `null`.
   - Enhanced `deleteAsset`: Returns structured `Map<String, dynamic>` (`success`, `status`, `message`, `error`).
   - Implemented `updateMaintenanceRecord(int maintenanceId, Map<String, dynamic> payload)` via `PUT /api/v1/asset-maintenance/{maintenance_id}`.
   - Enhanced `deleteMaintenanceRecord`: Returns structured `Map<String, dynamic>`.

2. [`frontend/lib/widgets/dynamic_form_renderer.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/dynamic_form_renderer.dart)
   - Added `ValueKey('field_${fieldId}_$currentVal')` across all `TextFormField` types (numeric, decimal, currency, percentage, measurement, email, phone, url, gps, multiline, text).
   - Updated `didUpdateWidget` to re-synchronize state values when new `initialValues` arrive.
   - Updated `getFormattedValues()` to send `null` values for cleared fields so backend clears previously stored attributes.

3. [`frontend/lib/widgets/maintenance_form_dialog.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/maintenance_form_dialog.dart)
   - Added `existingRecord` constructor parameter and `_isEdit` mode state.
   - Populated existing maintenance attributes, dynamic fields, and line particulars on initialization.
   - Handled update submission via `_assetService.updateMaintenanceRecord`.
   - Prevented overwriting preloaded dynamic fields during configuration fetches.
   - Adjusted dialog title to "Edit Asset Maintenance" and button to "UPDATE MAINTENANCE".

4. [`frontend/lib/screens/assets/universal_asset_home_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart)
   - Updated default status filter to `'All Active'` and added `'Decommissioned'` to the dropdown.
   - Restricted `includeInactive` to only when the user explicitly chooses `'Disposed'` or `'Decommissioned'`.
   - Added `Edit Maintenance` icon button on maintenance cards.
   - Added `Edit Record` action in `_showMaintenanceDetailDialog`.
   - Updated `_confirmDeleteAsset` and `_confirmDeleteMaintenance` to inspect `res['success']` and display green success or red error SnackBars.

5. [`frontend/lib/screens/assets/asset_form_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_form_screen.dart)
   - Wrapped `updateAsset` / `createAsset` in error handling to surface backend validation messages to users.

6. [`frontend/lib/screens/assets/asset_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_detail_screen.dart)
   - Updated `_confirmDelete` to process structured delete responses.

### Backend Files
1. [`backend/routers/asset_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_router.py)
   - Updated `AssetUpdateIn` schema to support `asset_type_id: Optional[int]` and `asset_code: Optional[str]`.
   - Synchronized `_verify_asset_access` with verified global and tenant administrator checks.
   - Updated `update_asset`: Uniqueness validation for `asset_code`, category version re-binding on `asset_type_id` change, attribute upsert and clear logic, rollback on exception.
   - Updated `delete_asset`: Exception rollback and error handling.

2. [`backend/routers/asset_maintenance_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_maintenance_router.py)
   - Added endpoint `@router.put("/{maintenance_id}", response_model=MaintenanceDetailOut)` (`update_maintenance_record`).
   - Implemented line particulars replacement and financial recalculation (`_recalculate_maintenance_financials`).
   - Enhanced `delete_maintenance_record`: Enforced Decision 20 safeguard when either payment vouchers OR attached compliance documents exist.

---

## 4. API Endpoints and HTTP Methods

| Endpoint Path | HTTP Method | Router Function | Authentication / RBAC Action |
|---|---|---|---|
| `/api/v1/assets/{asset_id}` | `PUT` | `update_asset` | `assets.edit` / `universal_assets.edit` |
| `/api/v1/assets/{asset_id}` | `DELETE` | `delete_asset` | `assets.delete` / `universal_assets.delete` |
| `/api/v1/asset-maintenance/{maintenance_id}` | `PUT` | `update_maintenance_record` | `assets.maintenance.edit` |
| `/api/v1/asset-maintenance/{maintenance_id}` | `DELETE` | `delete_maintenance_record` | `assets.maintenance.delete` |

---

## 5. Request Payload & Response Handling Corrections

### A. Asset Update Payload (`PUT /api/v1/assets/{asset_id}`)
```json
{
  "asset_type_id": 104,
  "asset_code": "AST-EM-1766",
  "name": "Caterpillar 320D Excavator 766",
  "model": "320D",
  "serial_number": "SN-CAT-1766",
  "location": "North Quarry Site",
  "purchase_cost": 4500000.0,
  "purchase_date": "2026-11-01T00:00:00",
  "status": "Active",
  "notes": "Updated operational remarks",
  "field_values": [
    {
      "field_def_id": 101,
      "value_text": "Diesel CAT C6.4 ACERT",
      "value_number": null,
      "value_date": null,
      "value_boolean": null
    },
    {
      "field_def_id": 102,
      "value_text": null,
      "value_number": null,
      "value_date": null,
      "value_boolean": null
    }
  ]
}
```
- When `value_*` are all `null`, the backend deletes the stored `AssetFieldValue` record, clearing the attribute.

### B. Maintenance Update Payload (`PUT /api/v1/asset-maintenance/{maintenance_id}`)
```json
{
  "maintenance_type": "Periodic Service",
  "maintenance_date": "2026-11-04T10:00:00",
  "completion_date": null,
  "status": "In Progress",
  "priority": "High",
  "service_center": "CAT Authorized Workshop",
  "technician_name": "R. Kumar",
  "work_order_number": "WO-2026-8891",
  "invoice_number": "INV-7712",
  "next_service_date": "2027-02-04T00:00:00",
  "notes": "Hydraulic oil change and filter replacement",
  "custom_fields": {
    "engine_hours": 1420,
    "oil_brand": "CAT Hydo Advanced 10"
  },
  "particulars": [
    {
      "particular_type": "Spare Part",
      "item_description": "Engine Oil Filter 1R-0716",
      "quantity": 2.0,
      "unit": "Nos",
      "unit_price": 2500.0,
      "amount": 5000.0
    }
  ]
}
```

---

## 6. Financial and Historical Data Protection

In strict adherence to project safeguards:
1. **Decision 08 Safeguards (Asset Registry):**
   - Assets with linked maintenance records or statutory documents **cannot be hard-deleted**.
   - They transition safely to `status = "Decommissioned"` and `is_active = False`.
   - Accounting ledgers and transaction history (`transactions` table) are never cascaded or removed.
2. **Decision 20 Safeguards (Maintenance Hub):**
   - Maintenance records with recorded payment vouchers or `total_paid > 0` **cannot be hard-deleted**.
   - Maintenance records with compliance documents **cannot be hard-deleted**.
   - They transition safely to `status = "Cancelled"`.
   - Posted payment vouchers and Central Ledger debit/credit postings remain permanent audit trail records.
3. **Tenant & Company Isolation:**
   - Every read, update, and delete operation requires matching `company_id` and verified user permissions.

---

## 7. Static / Code-Level Verification Results

| Verification Check | Target / Command | Result |
|---|---|---|
| **Python Syntax & Compile** | `python -m py_compile routers/asset_router.py routers/asset_maintenance_router.py` | **PASSED** (Exit 0) |
| **FastAPI Route Registration** | Static inspection of `app.routes` | **PASSED** (`PUT` and `DELETE` registered for assets & maintenance) |
| **Flutter Static Analysis** | `flutter analyze` | **PASSED** (0 compilation errors in modified modules) |
| **Flutter Debug APK Compilation** | `flutter build apk --debug` | **PASSED** (37.8s build duration) |
| **Android APK Streamed Install** | `adb install -r app-debug.apk` | **PASSED** |
| **FastAPI Daemon Health** | Uvicorn on port 8000 + `adb reverse` | **PASSED** (Application startup complete) |

---

## 8. Items Requiring Manual Testing by User

As required by Phase 6, the following items have **NOT** been runtime-tested and require manual testing by the user:

1. **Dashboard → Asset Management → Asset List → Edit Asset:**
   - Tap `[Edit]` on an asset card.
   - Verify that all core text fields, dropdowns, and dynamic fields load with their existing saved values.
   - Change a field value, click `[Register / Update Asset]`, and confirm the updated value saves and displays in the list and Details screen.
2. **Dashboard → Asset Management → Asset List → Delete Asset:**
   - Tap the red trash can icon on an active asset.
   - Confirm the deletion dialog.
   - Verify that the asset is removed from the `All Active` list immediately.
   - Switch the Status dropdown to `Decommissioned` to verify that the record was safely decommissioned with history preserved.
3. **Dashboard → Asset Management → Asset Maintenance → Edit Maintenance:**
   - Tap `[Edit]` on a maintenance card or open details and tap `[Edit Record]`.
   - Verify that all existing particulars, technician name, and custom fields load.
   - Update details and save; verify that the maintenance card updates.
4. **Dashboard → Asset Management → Asset Maintenance → Delete Maintenance:**
   - Tap the red trash can icon on a maintenance record.
   - If payments or documents exist, confirm that it transitions to `Cancelled`.
   - If a draft without payments, confirm it deletes cleanly.

