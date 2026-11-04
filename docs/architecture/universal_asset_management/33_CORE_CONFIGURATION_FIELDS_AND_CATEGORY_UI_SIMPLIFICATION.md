# Universal Asset Management – Asset Configuration UI Simplification and Core Configuration Fields Improvement

**Document ID:** `33_CORE_CONFIGURATION_FIELDS_AND_CATEGORY_UI_SIMPLIFICATION.md`  
**Date:** 2026-11-04  
**Project:** SS Coir Account Manager – Flutter + FastAPI + Hostinger MySQL  
**Module:** Dashboard → Settings & Config → Asset Configuration → Create/Edit Asset Categories  

---

## 1. Executive Summary & Status Overview

This update delivers UI simplification and granular configuration for Asset Categories in the SS Coir Account Manager. It replaces the binary "Show Core Specification Fields" toggle with a selectable, chip-based Core Configuration Fields section (mirroring the Quick Add Maintenance Fields pattern), hides cluttered status badges and preview controls, organizes form configuration into four distinct subsections, and ensures existing categories and asset versions are preserved.

In accordance with strict production safety gates:
- **No production records were updated or deleted** during testing.
- **No SQL UPDATE or DELETE queries** were executed against the database.
- Implementation was verified via Flutter static analysis, Python syntax validation, and visual UI verification on the Android emulator.

### Status Table

| Item | Requirement Description | Implementation Scope | Status | Notes |
|---|---|---|---|---|
| **1** | **Simplify Asset Configuration Category List** | Flutter UI (`asset_configuration_screen.dart`) | **FIXED** | Hidden `Dynamic Form Configured`, `Statutory Rules Configured`, and `Maintenance Workflow Enabled` badges. Kept scope, version tag, metadata, and single-line actions. |
| **2** | **Remove "Show Core Specification Fields" Toggle** | Flutter UI (`asset_category_create_screen.dart`) | **FIXED** | Removed the binary `SwitchListTile` and `_showCoreSpecifications` switch from the category creation/edit view. |
| **3** | **Selectable Core Configuration Fields** | Flutter UI + Backend Router + Schema | **FIXED** | Standard core fields selected by default on new category creation; displayed in removable list with Quick Add chip selector and duplicate prevention. |
| **4** | **Preserve Existing Category Configurations & Versioning** | Backend Router (`asset_config_router.py`) | **FIXED** | Edit mode loads actual saved core fields from `fullConfig` / version snapshot. New version snapshots V(N+1) capture configured core fields under `core_specs` section. Historical values remain intact. |
| **5** | **Hide Form Preview Options** | Flutter UI (`asset_category_create_screen.dart`) | **FIXED** | Removed `Show Form Preview` in Step 2 and `Preview Dynamic Maintenance Form` in Step 4. Asset registration form (`asset_form_screen.dart`) functions independently. |
| **6** | **Structured Form Configuration Subsections** | Flutter UI (`asset_category_create_screen.dart`) | **FIXED** | Distinct numbered headers: 2.1 Core Configuration Fields, 2.2 Central Field Library Suggestions, 2.3 Custom Category Fields, 2.4 Configured Dynamic Category Fields. |
| **7** | **Dynamic Core Fields in Add Asset Screen** | Flutter UI (`asset_form_screen.dart`) | **FIXED** | Core specifications card dynamically shows/hides individual fields based on category schema configuration. |
| **8** | **Runtime User Update / Delete Operations** | Database / Runtime | **NOT TESTED** | Per explicit user instructions, update and delete runtime operations are reserved for manual testing by the user. |

---

## 2. Detailed Implementation Breakdown

### 2.1 Simplify Asset Configuration Category List
- **Problem:** Category cards in `Dashboard → Settings & Config → Asset Configuration` displayed cluttered capability badges (`Dynamic Form Configured`, `Statutory Rules Configured`, `Maintenance Workflow Enabled`) that duplicated information already implicit in the category's definition.
- **Resolution:**
  - Removed the capability badge `Wrap` widget from `_buildCategoryCard` in [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart).
  - Preserved essential category metadata: Category Name, Code, Industry Group, Description, Organization/Company Scope badge, Version badge (`V1`, `V2`), and single-line action buttons (`View Details`, `Edit Category`, and delete icon).
  - Backend configuration and statutory rules remain completely intact.

### 2.2 Replace "Show Core Specification Fields" Toggle with Selectable Core Fields
- **Problem:** The previous toggle was an all-or-nothing switch that forced all standard fields or none.
- **Resolution:**
  - Removed the `SwitchListTile` from [`frontend/lib/screens/config/asset_category_create_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_category_create_screen.dart).
  - Defined standard core fields:
    1. `asset_code`: Asset Code / Registration No (Text, Required)
    2. `name`: Asset Name / Title (Text, Required)
    3. `model`: Model / Make (Text)
    4. `serial_number`: Serial / Engine No (Text)
    5. `location`: Physical Location / Shed (Text)
    6. `status`: Lifecycle Status (Dropdown)
    7. `purchase_date`: Purchase / Acquisition Date (Date)
    8. `purchase_cost`: Purchase Cost (Currency ₹)
    9. `salvage_value`: Salvage / Residual Value (Currency ₹)
    10. `assigned_to_id`: Assigned Custodian / Operator (Dropdown)
    11. `notes`: Notes / Remarks (Multiline Text)
  - Implemented the exact interaction model of `Quick Add Standard Maintenance Fields`:
    - **Default-Selected:** When creating a new category, all 11 fields are selected by default.
    - **Configured List:** Displays each configured core field with numbering, label, code, data type, description, a blue "Core Field" badge, and a red trash/remove button.
    - **Quick Add Chips:** Interactive chips above the list show selection state with checkmarks. Tapping an unselected chip immediately re-adds the field to the configured list; tapping a selected chip removes it.
    - **Duplicate Prevention:** Existing field codes cannot be duplicated.

### 2.3 Category Versioning and Existing Category Compatibility
- **Backend Model & Router Integration:**
  - In [`backend/routers/asset_config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py), defined `DEFAULT_CORE_FIELDS` module-level specifications.
  - Added optional `core_fields: Optional[List[Dict[str, Any]]] = None` to `AssetTypeBase`, `UnifiedCategoryCreate`, and `DynamicFormSchemaOut`.
  - In `create_unified_category` and `update_unified_asset_category`:
    - Persisted core fields as `AssetFieldDefinition(target="core")` within `AssetSection(section_code="core_specs")`.
    - In `_create_version_snapshot`: Extracted active core fields and included them inside `schema_snapshot_json["core_fields"]`.
  - In `get_category_full_config`: Extracted saved core fields from `AssetSection(section_code="core_specs")` and version snapshots, allowing the Flutter category edit screen to load actual configured core fields rather than blindly resetting them to defaults.
  - In `get_form_schema`: Extracted and returned `core_fields` to `DynamicFormSchemaOut` so the asset registration form renders the exact fields configured for that category version.

### 2.4 Removal of Form Preview Controls
- In [`frontend/lib/screens/config/asset_category_create_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_category_create_screen.dart):
  - Removed `Show Form Preview` button and preview container from Step 2.
  - Removed `Preview Dynamic Maintenance Form` button and preview container from Step 4.
  - Cleaned up obsolete boolean variables and imports.
  - The actual `Add Asset` form in [`frontend/lib/screens/assets/asset_form_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_form_screen.dart) continues to function independently.

### 2.5 Structured Form Configuration Subsections
Step 2 in [`frontend/lib/screens/config/asset_category_create_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_category_create_screen.dart) is organized into four clearly delimited subsections:
1. **2.1 Core Configuration Fields:** Select standard asset identity & registry fields (Quick Add chips + configured core field cards).
2. **2.2 Central Field Library Suggestions:** Filtered by the category's Industry Group (e.g. Machinery, Agriculture, Vehicles) with multi-select and search.
3. **2.3 Custom Category Fields:** Expandable custom field builder for category-specific attributes.
4. **2.4 Configured Dynamic Category Fields:** Visual list of all dynamically added attributes with requirement toggles and delete controls.

### 2.6 Dynamic Core Field Visibility in Asset Form
- In [`frontend/lib/screens/assets/asset_form_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_form_screen.dart):
  - Added `_isCoreFieldEnabled(String fieldCode)` and `_hasAnyCoreFieldEnabled`.
  - In `_buildCoreSpecificationsCard`: Wrapped individual core fields (code, name, model, serial number, location, status, purchase date, purchase cost, salvage value, assigned custodian, notes) in conditional checks based on whether the selected category enabled that core field.
  - In `_handleSave`: Handled fallbacks gracefully if `asset_code` or `name` are omitted from the category's core fields (auto-generating code with timestamp and using category name as title).

---

## 3. Files Modified

1. [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart)
   - Removed status badges from category cards.
   - Cleaned up unused imports and variables.

2. [`backend/routers/asset_config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py)
   - Added standard `DEFAULT_CORE_FIELDS`.
   - Updated Pydantic schemas (`AssetTypeBase`, `UnifiedCategoryCreate`, `DynamicFormSchemaOut`).
   - Handled `core_specs` sections and `target="core"` field definitions during creation, updating, full config fetching, and version snapshotting.

3. [`frontend/lib/screens/config/asset_category_create_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_category_create_screen.dart)
   - Replaced `_showCoreSpecifications` toggle with selectable Core Configuration Fields section.
   - Added `_selectedCoreFields`, `_standardCoreFields`, Quick Add chips, and individual removal buttons.
   - Divided Step 2 into subsections 2.1, 2.2, 2.3, and 2.4.
   - Removed form preview buttons and containers from Step 2 and Step 4.
   - Fixed dropdown padding to prevent RenderFlex overflow.

4. [`frontend/lib/screens/assets/asset_form_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_form_screen.dart)
   - Made Core Specifications render conditionally based on category schema.
   - Added fallback logic for auto-generating code and title if omitted from core fields.

---

## 4. UI & Emulator Verification

| Verification Step | Screen / Action | Result | Artifact |
|---|---|---|---|
| **Category List Simplification** | `Dashboard → Settings & Config → Asset Configuration` | Status badges hidden. Only Category Name, Code, Industry Group, Scope, Version, and single-line action buttons displayed. | `44_current_screen.png` |
| **Edit Category Screen** | Tap "Edit Category" on existing category | Edit mode loaded successfully with existing name, code (locked), and industry group. | `45_edit_category_screen.png` |
| **Core Fields Display & Quick Add** | Scroll to Step 2 in Category Editor | Section 2.1 displays 11 standard core fields with Quick Add chips and individual remove buttons. | `46_edit_step2_screen.png` |
| **Subsections 2.2 - 2.4** | Scroll further in Step 2 | Section 2.2 (Central Field Library filtered by Industry), Section 2.3 (+ Add Custom Field), and Section 2.4 (Configured Dynamic Fields) render cleanly without overflow. | `47_edit_step2_subsections.png`, `48_edit_step2_lower.png` |
| **Interactive Chip / Remove Test** | Remove field card and tap chip to re-add | Tapping delete removes field and updates count; tapping Quick Add chip re-adds field with checkmark. | Verified live in emulator |
| **Add Asset Screen** | `Dashboard → Asset Management → Asset List → Add Asset` | Dynamic asset form loads configured core fields and custom attributes cleanly without error. | `55_add_asset_screen.png` |

---

## 5. Production Testing Notice
In accordance with the user's explicit directive:
> *"Important: I will manually test Edit/Update and Delete after implementation. Do not perform update or delete test operations yourself."*

All create, update, and delete runtime tests on production database entities have been deferred to manual testing by the user.

