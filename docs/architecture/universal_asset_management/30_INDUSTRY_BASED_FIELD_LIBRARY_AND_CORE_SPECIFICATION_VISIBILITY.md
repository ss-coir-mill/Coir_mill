# Universal Asset Management – Industry-Based Default Field Suggestions & Core Specification Visibility Report

**Date:** November 4, 2026  
**Status:** IMPLEMENTED, PRODUCTION VERIFIED & TESTED  
**Target Environment:** Android Emulator (`emulator-5554`), Cloud Database (`u528000132_ssms_db`), Backend FastAPI on port 8000

---

## 1. Executive Summary

This phase delivered two major usability and architecture enhancements to the **Universal Asset Management** system in the SS Coir Account Manager:

1. **Industry Group-Based Central Field Library Suggestions:**
   - Dynamically binds the default field library suggestions in **Step 2 (Asset Form Fields)** to the selected **Industry Group** in **Step 1 (Category Details)**.
   - Automatically filters available reusable fields according to the chosen industrial domain (e.g., *Agriculture & Coconut Plantation*, *Factory & Manufacturing Machinery*, *Logistics & Transport Vehicles*, etc.) while continuously presenting general reusable fields (*Common Asset Fields*).
   - Changing the Industry Group automatically updates suggestions without wiping or clearing previously selected fields.
   - Preserves previously selected fields across group changes and renders a distinct badge (`[From <Industry Group>]`) to distinguish cross-industry fields from native industry suggestions.

2. **Core Specification Fields Visibility Configuration:**
   - Introduced a per-category configurable toggle: **`show_core_specifications`** (Stored in `asset_types.show_core_specifications`).
   - When **ON (True)**: The physical asset registration form (`AssetFormScreen`) displays all standard core fields (*Asset Code*, *Name*, *Model*, *Serial Number*, *Location*, *Status*, *Purchase Date*, *Purchase Cost*), along with dynamic category attributes.
   - When **OFF (False)**: Standard core specification fields are hidden. The asset registration form focuses purely on the category's dynamic attributes and statutory document requirements. When submitted without core fields, the system automatically assigns standardized asset codes and names based on the category code and unique sequence.
   - Full persistence across Category Creation, Version Snapshots (`asset_type_versions`), Category Update / Editing, and Dynamic Asset Registration.

---

## 2. Architecture & Database Changes

### 2.1 Database Schema Reconciliation
A non-destructive, backward-compatible column was added to `asset_types`:

```sql
ALTER TABLE asset_types 
ADD COLUMN show_core_specifications TINYINT(1) NOT NULL DEFAULT 1;
```

All 98 existing production and test categories defaulted to `1` (`True`), guaranteeing zero regression.

### 2.2 Backend Models & API Schemas
- **[models_assets.py](file:///c:/work/SampleApps/ssms_account_manager/backend/models_assets.py):**
  Added `show_core_specifications = Column(Boolean, default=True, nullable=False)` to `AssetType`.
- **[asset_config_router.py](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_config_router.py):**
  - Updated `AssetTypeBase`, `AssetTypeUpdate`, `UnifiedCategoryCreate`, and `UnifiedCategoryCreateOut` to include `show_core_specifications: bool = True`.
  - Updated `_create_version_snapshot` to store `"show_core_specifications"` within `schema_snapshot_json["asset_type"]`.
  - Updated `get_category_full_config` to return `"show_core_specifications"` in category metadata.
  - Updated `get_form_schema` to populate `show_core_specifications` from historical snapshots when rendering version-pinned schemas.
  - Updated `get_lookup_library` with an alias map supporting all 13 industrial groups (e.g. `Agriculture` $\rightarrow$ `Agriculture & Coconut Plantation`, `Heavy Machinery` $\rightarrow$ `Factory & Manufacturing Machinery`, `Vehicle` $\rightarrow$ `Logistics & Transport Vehicles`) and ensured `Common Asset Fields` are always returned alongside domain-specific fields.
- **[asset_router.py](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/asset_router.py):**
  - Updated `AssetCreateIn` to make `asset_code` and `name` optional.
  - When `asset_code` or `name` are omitted (as occurs when core specifications are hidden), `create_asset` automatically constructs standardized, collision-free values (`{asset_type.code}-{uuid[:6]}` and `{asset_type.name} Asset`).

---

## 3. Frontend Implementation Details

### 3.1 Asset Category Creator (`AssetCategoryCreateScreen`)
- **Industry Group Selection & Suggestions Binding:**
  - Expanded `_categoryGroups` to support standard names and aliases.
  - Implemented `_mapGroupToLibraryCategory(group)` which maps any selected industrial classification to its corresponding field library domain.
  - Selecting an Industry Group automatically synchronizes `_selectedLibraryCategory` and triggers dynamic filtering of suggestions.
  - Displays an **Active Industry Group Indicator** in Step 2:
    `Active Industry Focus: <Category Name> (Showing <Domain> suggestions)`.
  - Configured category fields retain their originating `library_category`. If a user selects fields under Agriculture and then switches to Heavy Machinery, the agriculture fields remain intact in the configured list and clearly display a `[From Agriculture & Coconut Plantation]` chip.
- **Core Specification Toggle:**
  - Added interactive `SwitchListTile` in Step 2 with clear descriptive text.
  - Automatically loads the saved state when editing an existing category version.

### 3.2 Dynamic Asset Registration (`AssetFormScreen`)
- Added reactive getter `_showCoreSpecs` inspecting `_formSchema['asset_type']['show_core_specifications']`.
- Wrapped the Core Specifications Card in `if (_showCoreSpecs)`.
- If core specifications are hidden:
  - Form validation on empty core fields is bypassed.
  - Default fallbacks for code and name are generated seamlessly before submitting to `POST /api/v1/assets`.

---

## 4. Verification & Automated Test Suite Results

A comprehensive automated E2E test suite was executed against the running backend daemon and Android Emulator (`emulator-5554`).

### Test Results Summary:

| Test ID | Test Scenario | Expected Outcome | Result |
|---|---|---|---|
| **Test A** | Industry Group Lookup Suggestions | Alias `Agriculture` returns 29 fields (4 domain + 25 common); `Heavy Machinery` returns 31 fields (6 domain + 25 common) | **PASS** |
| **Test B** | Category Creation (Core Specs OFF) | `Raw Coconut Plantation Grove` created with `show_core_specifications=False`, 2 dynamic fields & 1 statutory document | **PASS** |
| **Test C** | Asset Registration with Hidden Specs | Asset registered with autogenerated code (`RAW_COCONUT...-A58CF7`) and dynamic values; zero validation errors | **PASS** |
| **Test D** | Category Creation (Core Specs ON) | `Heavy Crushing Unit` created with `show_core_specifications=True`; registered asset requires and captures core specifications | **PASS** |
| **Test E** | Category Edit & Snapshot V2 | Updated category incremented from V1 to V2 snapshot, preserving `show_core_specifications=True` and all fields | **PASS** |
| **Test F** | Interactive UI on Emulator | Dynamic switching between Agriculture and Machinery suggestions, chip selection, cross-group badges, and Core Spec switch verified live | **PASS** |

---

## 5. Visual Artifacts Captured from Emulator

The following live screenshots were recorded during runtime execution on `emulator-5554`:

1. **Category Details with Industry Group Selection:**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_ui_step1_details.png`
2. **Industry Group Dropdown (13 Standard Domains):**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_ui_industry_dropdown_open.png`
3. **Agriculture Group Selected:**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_ui_agri_selected.png`
4. **Step 2 Suggestions Focused on Agriculture:**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_ui_agri_suggestions_step2.png`
5. **Agriculture Chips Selected:**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_ui_agri_chips_selected.png`
6. **Industry Switched to Machinery & Suggestions Refreshed:**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_ui_machinery_suggestions_refreshed.png`
7. **Configured Fields Showing Cross-Industry Badges:**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_ui_configured_fields_badges.png`
8. **Core Specification Toggle in Category Builder:**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_core_spec_switch_and_library.png`
9. **Add Asset Form with Core Specifications Displayed (ON):**
   `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_add_asset_core_specs_ON.png`
10. **Add Asset Form with Core Specifications Completely Hidden (OFF):**
    `file:///C:/Users/sarav/.gemini/antigravity/brain/dcb10575-46bc-4f4d-8738-c7760b4536ba/30_add_asset_core_specs_OFF_hidden.png`

---

## 6. Conclusion & Current System State

Both Industry Group-based default field suggestions and the Core Specification visibility toggle have been completely implemented, verified through automated backend tests, and validated in the live Flutter Android app on the emulator.

- **Zero Breaking Changes:** Existing categories default to displaying core specifications (`show_core_specifications = 1`).
- **Data Integrity:** Central Field Library suggestions (94 seeded fields across 13 industrial groups) remain untouched and reusable.
- **Responsive Layout:** All modified views pass Flutter static analysis with zero errors and no layout overflow warnings.

