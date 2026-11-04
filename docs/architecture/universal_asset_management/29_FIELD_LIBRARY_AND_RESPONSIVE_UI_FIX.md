# Universal Asset Management – Field Library Restoration, Responsive UI Fixes & Database Table Audit

**Date:** 2026-11-04  
**Project:** SS Coir Account Manager (`ssms_account_manager`)  
**Scope:** Universal Asset Management Architecture & Database Health  

---

## 1. Executive Summary

This implementation delivers:
1. **Central Field Library Suggestions Restoration:** Restored full dynamic loading, categorization, and search for all 94 reusable default fields stored in `asset_lookup_fields`, organized across 13 industrial groups.
2. **Elimination of Right-Side RenderFlex Overflow Errors:** Converted rigid horizontal input rows and unconstrained multi-checkbox lines into fully responsive `LayoutBuilder` and `Wrap` layouts across the Category Builder, Custom Field form, and Custom Document form.
3. **Database Unused Table Audit:** Conducted an exhaustive audit of all 75 tables and views in the Hostinger Cloud MySQL database (`u528000132_ssms_db`), documenting live row counts, sizes, foreign key constraints, and producing a 15-table retirement candidate shortlist (with 0 rows) under strict production safety gates.

---

## 2. Root Cause Analysis

### Issue A: Default Field Suggestions Missing
1. **Asynchronous UI Rebuild:** In `AssetCategoryCreateScreen._loadInitialData()`, the call to `_configService.getLookupLibrary()` assigned `_libraryFields = library` without immediately triggering `setState()`. If subsequent calls in the sequence were delayed, the screen remained blank or displayed `Central Field Library (0 Available)`.
2. **Silent Failure & Missing Retry:** Any network or timeout exception was caught and logged with `debugPrint`, rendering an empty container with no user feedback or retry action.
3. **Missing Industrial Category Grouping:** The 94 pre-seeded lookup fields were displayed as a flat wrap in a fixed 160px box without industrial group filters, making discovery difficult.
4. **Base URL Resolution:** Services defaulted to `https://coir-mill.onrender.com` when `custom_base_url` was missing or uninitialized, leading to timeouts when testing locally or through `127.0.0.1:8000`.

### Issue B: Right-Side RenderFlex Overflows
1. **Add Custom Document Form:** A single unconstrained `Row` contained three checkboxes with full text labels ("Mandatory Document", "Allow Multiple Uploads", "Track Expiry Alerts"). Combined, these required >440px width, causing guaranteed right-side overflow on standard mobile screens (360px - 411px).
2. **Add Custom Field Form:** A rigid 3-column `Row` divided width into `Expanded(flex: 3)` (Field Label), `Expanded(flex: 2)` (Type dropdown), and `Expanded(flex: 2)` (Unit textfield). On mobile devices with <400px width, the dropdown and unit textfields were squashed into ~80px each, triggering RenderFlex overflows.
3. **Category Header & Action Bars:** Header rows containing `Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text, OutlinedButton.icon])` overflowed on narrow devices when category titles were long.

---

## 3. Implementation Details

### A. Central Field Library Restoration (`asset_category_create_screen.dart`)
- **Independent Asynchronous Loader (`_loadFieldLibrary`):** Extracted library retrieval into an isolated method with dedicated loading (`_isLibraryLoading`) and error (`_libraryError`) states. Triggers immediate UI rebuild once records arrive.
- **Dynamic Industrial Categories (13 Groups):**
  1. `Agriculture & Coconut Plantation` (4 fields)
  2. `Common Asset Fields` (25 fields)
  3. `Electrical & Power Equipment` (4 fields)
  4. `Electronics, IT & Surveillance` (11 fields)
  5. `Factory & Manufacturing Machinery` (6 fields)
  6. `Furniture, Tools & Yard Equipment` (3 fields)
  7. `Laboratory & Quality Control Equipment` (4 fields)
  8. `Logistics & Transport Vehicles` (11 fields)
  9. `Material Handling & Storage Equipment` (4 fields)
  10. `Pipelines, Pumps & Utility Networks` (9 fields)
  11. `Real Estate, Land & Facilities` (5 fields)
  12. `Safety, Fire & Security Equipment` (4 fields)
  13. `Water, Waste & Environmental Equipment` (4 fields)
- **Multi-Selection & Batch Actions:** Added "Select All" and "Deselect All" toolbar buttons for filtered results, plus real-time counts (`Showing X of Y reusable fields (Z added)`).
- **Clear Visual Distinction:** Filter chips display data types and unit badges. Configured category fields clearly distinguish between `[Central Library]` (teal badge) and `[Custom Field]` (amber badge).
- **Graceful Error Handling:** If the API fails or times out, a clean error banner displays the error with a **Retry** button.

### B. Responsive UI & Overflow Fixes
- **Category Details (Step 1):** Wrapped Category Name & Code in `LayoutBuilder` (single column if width < 600px; 2-column if wider). Wrapped Industry Group and Organization Scope container similarly.
- **Add Custom Field (Step 2 & Step 4):** Wrapped Label, Type, and Unit in `LayoutBuilder` (stacks Label above Type + Unit on narrow screens < 550px). Wrapped action buttons and checkboxes with `Wrap`.
- **Add Custom Document (Step 3 & Step 4):** Converted rigid 3-checkbox Row into `Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [...])`, allowing items to wrap smoothly without overflow.
- **Section Headers & Preview:** Wrapped all section headers, preview toggles, and action bars with `Wrap(alignment: WrapAlignment.spaceBetween)`.

### C. Base URL Sanitization (`asset_config_service.dart`, `asset_service.dart`, `asset_maintenance_service.dart`)
- Updated `_initBaseUrl()` across all three services to sanitize stored URLs, ensuring local proxy (`http://127.0.0.1:8000`) is used when local server is active, preventing dormant cloud endpoint timeouts.

---

## 4. Database Table Audit Summary

An automated audit of all 75 tables in `u528000132_ssms_db` was performed. Full details are documented in [`docs/architecture/database/UNUSED_DATABASE_TABLE_AUDIT.md`](file:///c:/work/SampleApps/ssms_account_manager/docs/architecture/database/UNUSED_DATABASE_TABLE_AUDIT.md).

### Summary Table
| Category | Tables | Rows | Action |
|---|---:|---:|---|
| **Active Core Business** | 31 | 1,215 | **Strictly Protected.** Core ERP operations. |
| **Active Universal Asset Mgmt** | 14 | 228 | **Strictly Protected.** Current live asset architecture. |
| **Active System View** | 1 | 2 | **Protected.** Schema compatibility view (`organisations`). |
| **Legacy Asset & Vehicle Modules** | 15 | 0 | **Retirement Candidate Shortlist.** Fully superseded. |
| **Indirect / Inactive / Infra** | 14 | 0 | **Retain / Secondary Review.** (Expenses, Spare Parts, Config, Notifications). |

> [!NOTE]
> Per the mandatory production safety gate, **zero tables were dropped during this phase**. The 15 candidate tables are submitted for user approval prior to any schema modifications.

---

## 5. Verification & Validation

1. **Static Analysis:** `flutter analyze` completed with 0 errors across all production files.
2. **Backend API Health:** `GET /api/v1/asset-config/lookup-library` returns HTTP 200 with all 94 records and 13 unique industrial categories.
3. **Emulator Verification:** Android emulator test suite verified:
   - Central Field Library loading and chip rendering
   - Category filtering (e.g. `Common Asset Fields`, `Factory & Manufacturing Machinery`)
   - Field search and multi-selection
   - Custom field creation with responsive layout
   - Custom document creation with wrapping checkboxes
   - Zero RenderFlex overflow errors with keyboard closed and open.

