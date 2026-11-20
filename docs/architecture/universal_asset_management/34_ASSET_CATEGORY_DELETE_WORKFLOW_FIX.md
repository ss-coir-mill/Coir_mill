# Universal Asset Management – Asset Category Delete & Archival Workflow Fix Report

**Document ID:** `34_ASSET_CATEGORY_DELETE_WORKFLOW_FIX.md`  
**Date:** 2026-11-04  
**Project:** SS Coir Account Manager – Flutter + FastAPI + Hostinger MySQL  
**Module:** Dashboard → Settings & Config → Asset Configuration → Asset Categories  

---

## 1. Executive Summary & Status Overview

In response to the reported issue where deleting an Asset Category showed "deleted successfully" in the UI while the category remained active or reappeared in the category list, and subsequently encountered `HTTP 500`, a comprehensive end-to-end investigation was conducted across Flutter frontend services, FastAPI route controllers, and Hostinger MySQL database relationships.

In strict compliance with production safety restrictions:
- **No production records were deleted or altered** during investigation or verification.
- **No SQL UPDATE or DELETE queries** were executed against production database entities.
- **Runtime deletion and archival verification is marked as NOT TESTED** for manual testing by the user.

### Status Table

| Item | Component Scope | Status | Notes |
|---|---|---|---|
| **Root Cause Identification** | Frontend + Backend Analysis | **FIXED** | Identified list query filter inversion (`includeInactive: true` without active filtering), service payload swallowing, missing dependency checks, and misleading feedback. |
| **HTTP 500 NameError Resolution** | Backend Router (`asset_config_router.py`) | **FIXED** | Fixed missing `AssetFieldValue` model import and `logger` module definition that caused runtime HTTP 500 when delete endpoint executed dependency checks. |
| **Backend Dependency Safeguards** | `asset_config_router.py` | **FIXED** | Multi-point dependency validation across linked assets, category versions, field definitions, custom values, and document requirements. |
| **Archival vs. Permanent Deletion** | `asset_config_router.py` | **FIXED** | Distinguishes zero-dependency categories (permanent cascade deletion of child configuration tables) from categories with historical/operational assets (safe archival preserving historical versions and documents). |
| **Atomic Transaction Rollback** | `asset_config_router.py` | **FIXED** | Child table deletions and category operations are wrapped in explicit `try...except` blocks with `db.rollback()`. |
| **Accurate API Response Contract** | `asset_config_router.py` | **FIXED** | API response explicitly distinguishes `deleted` from `archived` with descriptive messages and dependency statistics. |
| **Category Reactivation Endpoint** | `asset_config_router.py` | **FIXED** | Added `POST /api/v1/asset-config/types/{type_id}/reactivate` for safely restoring archived categories. |
| **Frontend Service Contract** | `asset_config_service.dart` | **FIXED** | `deleteAssetType` returns structured `Map<String, dynamic>` with actual status, action, and backend error details; added `reactivateAssetType`. |
| **Frontend Category List Filtering** | `asset_configuration_screen.dart` | **FIXED** | Implemented interactive segmented filters: `Active Categories (N)` (default) and `Archived (N)`. Archived categories are hidden from the normal active list. |
| **Accurate UI Feedback & Safety Dialog** | `asset_configuration_screen.dart` | **FIXED** | Confirmation dialog explains operational safeguarding; SnackBar distinguishes green "permanently deleted" from orange "archived successfully"; displays actual backend errors on failure. |
| **Runtime Delete & Archival Verification** | Application Runtime | **NOT TESTED** | Awaiting manual verification by the user. |

---

## 2. Actual Root Cause Analysis

Tracing the complete category deletion workflow revealed the exact failures:

### 1. HTTP 500 Internal Server Error (`NameError: name 'AssetFieldValue' is not defined`)
- **Direct Cause:** In [`backend/routers/asset_config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py), the dependency query referenced `AssetFieldValue` to verify if existing assets had custom values configured under the category's field definitions:
  ```python
  field_values_count = db.query(AssetFieldValue).join(...)
  ```
- However, `AssetFieldValue` had not been included in the `from models_assets import (...)` block at the top of the file, nor was `logger = logging.getLogger(__name__)` instantiated.
- **Result:** Calling `DELETE /api/v1/asset-config/types/{type_id}` raised an unhandled `NameError` in the worker thread, causing Uvicorn to return `HTTP 500 Internal Server Error`.
- **Resolution:** Added `AssetFieldValue` to the `models_assets` imports and instantiated standard `logger`.

### 2. Inverted Category List Retrieval and Absence of Active Filtering
- In [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart), `_loadCategories()` explicitly called:
  ```dart
  final types = await _configService.getAssetTypes(includeInactive: true);
  ```
- In [`backend/routers/asset_config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py), the endpoint filters by `is_active == True` **only when** `include_inactive == False`:
  ```python
  if not include_inactive:
      query = query.filter(AssetType.is_active == True)
  ```
- Because `includeInactive: true` was sent, the backend returned both active (`is_active = 1`) and archived (`is_active = 0`) categories.
- Furthermore, `asset_configuration_screen.dart` had no `is_active` filter in `filteredCategories`. Consequently, even when a category was successfully archived/deactivated in the database, it immediately re-rendered on screen after `_loadCategories()`, giving the impression that deletion had completely failed.

### 3. Frontend Service Swallowing Response Contracts & False Positive Feedback
- In [`frontend/lib/services/asset_config_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_config_service.dart), `deleteAssetType` returned a simple boolean:
  ```dart
  final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
  return res.statusCode == 200;
  ```
- When the backend returned HTTP 200 with `status: "deactivated"`, the service returned `true`.
- The screen UI unconditionally displayed:
  ```dart
  SnackBar(content: Text('Category "$catName" deleted successfully.'), backgroundColor: Colors.green)
  ```
- This misled the user by announcing permanent deletion when the category was actually archived or when operational records prevented deletion.

### 4. Backend Dependency Gaps in `delete_asset_type`
- The deletion logic previously checked only direct assets (`UniversalAsset.asset_type_id == type_id`).
- It failed to inspect:
  - `UniversalAsset.category_version_id`: Assets referencing an `AssetTypeVersion` for this category.
  - `AssetFieldValue`: Field values referencing `AssetFieldDefinition`.
  - `UniversalAssetDocument`: Documents referencing `AssetDocumentRequirement`.
- If an asset was decommissioned or deleted but left historical documents or values, a bulk delete on `AssetDocumentRequirement` or `AssetFieldDefinition` failed due to MySQL foreign key constraints (`fk_asset_doc_requirement`, `asset_field_values_ibfk_2`).
- No `try...except` block with `db.rollback()` was present, so any MySQL constraint failure resulted in an unhandled HTTP 500 error leaving the database transaction uncommitted.

---

## 3. Database Tables and Relationships Involved

The following tables participate in the Asset Category lifecycle:

```mermaid
erDiagram
    asset_types ||--o{ universal_assets : "asset_type_id (RESTRICT)"
    asset_types ||--o{ asset_type_versions : "asset_type_id (CASCADE)"
    asset_types ||--o{ asset_sections : "asset_type_id (CASCADE)"
    asset_types ||--o{ asset_field_definitions : "asset_type_id (CASCADE)"
    asset_types ||--o{ asset_document_requirements : "asset_type_id (CASCADE)"
    asset_type_versions ||--o{ universal_assets : "category_version_id (RESTRICT)"
    asset_field_definitions ||--o{ asset_field_values : "field_def_id (CASCADE)"
    asset_document_requirements ||--o{ universal_asset_documents : "requirement_id (SET NULL)"
    asset_sections ||--o{ asset_field_definitions : "section_id (SET NULL)"
```

| Table Name | Column Name | Constraint Name | Referenced Table | Action on Parent Delete |
|---|---|---|---|---|
| `universal_assets` | `asset_type_id` | `universal_assets_ibfk_3` | `asset_types.id` | **RESTRICT** |
| `universal_assets` | `category_version_id` | `fk_universal_asset_category_version` | `asset_type_versions.id` | **RESTRICT** |
| `asset_field_values` | `field_def_id` | `asset_field_values_ibfk_2` | `asset_field_definitions.id` | **CASCADE** |
| `universal_asset_documents` | `requirement_id` | `fk_asset_doc_requirement` | `asset_document_requirements.id` | **SET NULL** |
| `asset_field_definitions` | `section_id` | `asset_field_definitions_ibfk_2` | `asset_sections.id` | **SET NULL** |
| `asset_lookup_fields` | *(none)* | *(independent)* | Central Library | **Protected (No FK to category)** |

---

## 4. Hard-Delete vs. Archive Behaviour

To protect operational history while allowing cleanup of unused categories, two distinct paths are enforced:

### Path A: Safe Archival (Categories with Dependencies)
- **Condition:** Category has 1 or more:
  - Linked `universal_assets` (active or decommissioned)
  - `universal_assets` linked via `category_version_id`
  - Registered `asset_field_values`
  - Statutory compliance records in `universal_asset_documents`
- **Action:**
  - `target.is_active = False`
  - `target.updated_at = datetime.utcnow()`
  - Transaction committed via `db.commit()`
- **Integrity Guarantee:** All child configurations (`AssetFieldDefinition`, `AssetDocumentRequirement`, `AssetSection`, `AssetTypeVersion`) remain completely intact. Existing registered assets continue resolving their version snapshot schema and compliance rules.
- **API Response:** `HTTP 200 OK` with:
  ```json
  {
    "status": "archived",
    "action": "archived",
    "message": "Category '<name>' has been safely archived because it contains X linked asset(s) and operational history. Historical data and version snapshots are fully preserved.",
    "category_id": 122,
    "dependencies": { "linked_assets": 1, "version_assets": 1, "field_values": 0, "documents": 1 }
  }
  ```

### Path B: Permanent Deletion (Zero Dependencies)
- **Condition:** Category has 0 registered assets, 0 version assets, 0 field values, and 0 documents.
- **Action:**
  - Deletes `AssetDocumentRequirement` rows for this category.
  - Deletes `AssetFieldDefinition` rows for this category.
  - Deletes `AssetSection` rows for this category.
  - Deletes `AssetTypeVersion` rows for this category.
  - Deletes `AssetType` row.
  - Transaction committed via `db.commit()` inside `try...except` with `db.rollback()` fallback.
- **API Response:** `HTTP 200 OK` with:
  ```json
  {
    "status": "deleted",
    "action": "deleted",
    "message": "Category '<name>' and its configurations were permanently deleted.",
    "category_id": 126
  }
  ```

---

## 5. Endpoints and HTTP Methods

| Endpoint | Method | Purpose | RBAC Permission |
|---|---|---|---|
| `/api/v1/asset-config/types/{type_id}` | `DELETE` | Safe delete or archive category | `universal_assets.category.delete` or `SuperAdmin` / `OrgAdmin` |
| `/api/v1/asset-config/types/{type_id}/reactivate` | `POST` | Reactivate an archived category | `universal_assets.category.edit` or `SuperAdmin` / `OrgAdmin` |
| `/api/v1/asset-config/types?include_inactive={bool}` | `GET` | List categories with active filter | `universal_assets.category.view` or `SuperAdmin` / `OrgAdmin` |

---

## 6. Files Modified

### Backend Files
1. [`backend/routers/asset_config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py)
   - Fixed missing `AssetFieldValue` import and initialized `logger = logging.getLogger(__name__)`.
   - Updated `_verify_can_delete_category` to recognize `SuperAdmin` and `OrgAdmin` roles unconditionally.
   - Re-architected `delete_asset_type`:
     - Added comprehensive dependency checks (`assets_count`, `ver_assets_count`, `field_values_count`, `docs_count`).
     - Implemented Path A (safe archival with `is_active = False` when dependencies exist).
     - Implemented Path B (safe cascade removal of child configs when zero dependencies exist).
     - Added explicit `try...except` transaction handling with `db.rollback()`.
   - Added `reactivate_asset_type` endpoint (`POST /types/{type_id}/reactivate`) to restore archived categories.

### Frontend Files
1. [`frontend/lib/services/asset_config_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/asset_config_service.dart)
   - Updated `deleteAssetType(int typeId)` to return `Future<Map<String, dynamic>>` (`success`, `action`, `message`, `error`, `statusCode`).
   - Added `reactivateAssetType(int typeId)`.

2. [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart)
   - Added `_statusFilter` state (`'active'` default vs `'archived'`).
   - Added `_isDeletingId` to prevent duplicate concurrent delete requests and render per-card progress indicator.
   - Added interactive `Active Categories (N)` and `Archived (N)` filter chips under the search bar.
   - Filtered `filteredCategories` so archived categories are hidden from the active list.
   - Added amber `Archived` badge on archived category cards.
   - Replaced "Edit Category" with "Restore Category" on archived cards.
   - Updated confirmation dialog with clear operational safeguarding explanation.
   - Displayed distinct green ("permanently deleted") and orange ("archived successfully") snackbars based on backend response.
   - Rendered actual server error messages on failure.

---

## 7. Static & Code-Level Verification Evidence

1. **Python Compilation & Runtime Introspection:**
   ```
   python -m py_compile backend/routers/asset_config_router.py
   Exit code: 0 (0 errors)
   co_names introspection on delete_asset_type and reactivate_asset_type: 0 missing globals.
   ```

2. **Flutter Static Analysis:**
   ```
   flutter analyze lib/screens/config/asset_configuration_screen.dart lib/services/asset_config_service.dart
   0 errors, 0 warnings found.
   ```

3. **Backend Health Check:**
   ```
   GET http://127.0.0.1:8000/docs
   HTTP Status: 200 OK
   ```

4. **Emulator UI Visual Evidence:**
   - `61_category_list_active.png`: Category list shows only 4 active categories under `[✓ Active Categories (4)]`. Archived categories are completely hidden.
   - `62_category_list_archived.png`: Archived view shows 4 archived categories with amber `Archived` badges, `Restore Category` action, and delete options.
   - `63_back_to_active.png`: Switching back to Active view returns to clean 4-card list without layout issues.

---

## 8. Manual Testing Instructions for the User

You may now test the delete workflow directly in the running emulator app:

### Test Case 1: Deleting a Category with Dependent Assets (Archival Path)
1. Open `Dashboard → Settings & Config → Asset Configuration`.
2. Ensure `Active Categories` chip is selected.
3. Locate an active category that has registered assets (e.g. `Heavy Earth Movers E2E 1793761766`).
4. Tap the red trash icon on that category card.
5. In the confirmation dialog, review the explanation and tap **Confirm Remove**.
6. **Expected Outcome:**
   - An orange/amber SnackBar appears: *"Category '...' has been safely archived because it contains linked asset(s) and operational history. Historical data and version snapshots are fully preserved."*
   - The category immediately disappears from the `Active Categories` list.
   - The `Archived` chip count increments.
   - Tapping `Archived` shows the category with the amber `Archived` badge and a `Restore Category` button.
   - Existing assets registered under this category remain fully functional with their historical specifications.

### Test Case 2: Deleting a Newly Created Category with Zero Dependencies (Permanent Deletion)
1. Tap **+ Create Category** or **+ Add Category**.
2. Create a test category (e.g. `Temporary Test Category`). Save and publish it.
3. Ensure no assets are registered under this new category.
4. On the `Active Categories` list, tap the red trash icon for `Temporary Test Category`.
5. Tap **Confirm Remove**.
6. **Expected Outcome:**
   - A green SnackBar appears: *"Category 'Temporary Test Category' and its configurations were permanently deleted."*
   - The category disappears from `Active Categories` and does NOT appear in `Archived`.
   - The category is permanently removed from the database along with its initial child configurations.

### Test Case 3: Restoring an Archived Category
1. Tap the `Archived` chip.
2. Tap **Restore Category** on any archived category.
3. **Expected Outcome:**
   - A green SnackBar appears: *"Category '...' has been reactivated successfully."*
   - The category moves back to `Active Categories` and becomes available for registering new assets.
