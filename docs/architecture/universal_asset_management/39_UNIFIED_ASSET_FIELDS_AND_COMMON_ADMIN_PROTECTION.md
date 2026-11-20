# Architecture & Implementation: Unified Asset Fields & Common Admin Protection

## 1. Overview & Objective

In **SS Coir Account Manager**, asset definitions previously distinguished between "Core Configuration Fields" and "Custom Fields / Dynamic Fields" across configuration screens and asset registration/view screens.

This architecture update unites them into **ONE unified field system**:
1. **Asset Configuration** (`Settings & Config → Asset Configuration`):
   - `asset_configuration_screen.dart`: Tab 2 unified to **Asset Fields**, listing all standard core and library/custom fields in one searchable, filterable interface with source indicators (`[Core]`, `[Library]`, `[Custom]`).
   - `asset_category_create_screen.dart`: Step 2 unified to **Asset Fields**, combining standard core field quick-add, Central Field Library suggestions, and custom attributes into ONE single **Configured Asset Fields** section.
2. **Asset Management** (`Dashboard → Asset Management`):
   - `asset_form_screen.dart` (Add / Edit Asset): Core specifications and dynamic attributes unified into ONE **Asset Fields** card with source labels and lock indicators.
   - `asset_detail_screen.dart` (Asset Profile View): Two separate specification cards unified into ONE **Asset Fields** card with source tags and admin-protection lock indicators.
   - `universal_asset_home_screen.dart`: Standardized preview badges and labels to **Asset Fields**.
3. **Common Admin Protection**:
   - Applies equally to ALL field types (Core, Library, Custom).
   - Only backend-confirmed **System Level Admins** can designate fields as Admin Protected or remove protection.
   - Organization Level and Company Level users cannot see protection controls, cannot toggle protection, and cannot delete or modify protected fields.
   - Backend APIs strictly enforce HTTP 403 Forbidden against unauthorized modification or deletion of any protected field.

---

## 2. Architecture & Data Flow

```mermaid
flowchart TD
    subgraph UI["Flutter Frontend"]
        ACS["Asset Configuration Screen<br/>(Tab 2: Asset Fields)"]
        ACC["Asset Category Create/Edit<br/>(Step 2: Unified Asset Fields)"]
        AFS["Asset Form Screen<br/>(Add / Edit Asset: Unified Asset Fields)"]
        ADS["Asset Detail Screen<br/>(Profile: Unified Asset Fields)"]
    end

    subgraph Backend["FastAPI Backend (/api/v1/asset-config)"]
        API_DEF["GET/PUT /core-fields/defaults<br/>Fallback: /config/items/14956"]
        API_SCH["GET /types/{id}/schema<br/>Live schema + is_locked + source"]
        API_FULL["GET /types/{id}/full-config<br/>Full category snapshot + sources"]
        API_FLD["PUT/DELETE /fields/{id}<br/>Enforces HTTP 403 if is_locked & non-system"]
        API_CAT["POST/PUT /categories/unified<br/>Persists core_fields & fields seamlessly"]
    end

    subgraph Storage["Hostinger Cloud MySQL (srv1493.hstgr.io)"]
        APP_CFG["app_configurations<br/>(Asset Core Field Defaults)"]
        FLD_DEF["asset_field_definitions<br/>(is_locked, target, lookup_id)"]
        CAT_VER["asset_type_versions<br/>(Immutable schema snapshots)"]
    end

    ACS -->|Toggle Admin Protection| API_DEF
    ACC -->|Fetch Library & Defaults| API_DEF
    ACC -->|Save Unified Category| API_CAT
    AFS -->|Fetch Merged Schema| API_SCH
    ADS -->|Fetch Asset & Values| API_FULL

    API_DEF --> APP_CFG
    API_SCH --> FLD_DEF
    API_FULL --> FLD_DEF
    API_CAT --> FLD_DEF
    API_CAT --> CAT_VER
    API_FLD --> FLD_DEF
```

---

## 3. Implementation Details

### A. Backend Route Protection (`backend/routers/asset_config_router.py`)
- **Protected Fields Discovery**:
  `get_admin_protected_default_core_field_codes(db, company_id)` loads configured protected field codes from `app_configurations` (`category: "Asset Core Field Defaults"`, `name: "default_locked_fields"`).
- **HTTP 403 RBAC Enforcement**:
  In `update_field`, `deactivate_field`, and `toggle_field_visibility`:
  ```python
  if (field.is_locked or field.is_admin_protected or field.field_code.lower() in protected_codes) and not is_sys_admin:
      raise HTTPException(status_code=403, detail="Permission denied: This field is marked as Admin Protected...")
  ```
- **Schema & Full-Config Augmentation**:
  `get_form_schema` and `get_category_full_config` dynamically annotate every field with:
  - `source`: `'core'`, `'library'`, or `'custom'`
  - `is_locked`: `True` / `False`
  - `is_admin_protected`: `True` / `False`
  - `is_required`: `True` if protected

### B. Category Configuration (`frontend/lib/screens/config/asset_category_create_screen.dart`)
- **Step 2: Unified Asset Fields**:
  - Replaced separate subsections 2.1 and 2.4 with a single cohesive layout.
  - Quick-add chips for standard core fields (`asset_code`, `name`, `model`, etc.).
  - Central Field Library suggestions filterable by category and searchable.
  - Inline custom attribute creation.
  - **Subsection 2.3: Configured Asset Fields (`_unifiedConfiguredFields`)**:
    - ONE single continuous list containing all configured fields.
    - Source badges: `[Core]` (Indigo), `[Library]` (Teal), `[Custom]` (Amber).
    - `[Admin Protected]` gold badges for locked fields.
    - System Admins: Interactive `Make Admin Protected` / `Remove Admin Protection` buttons with confirmation dialog.
    - Non-System Admins: Read-only lock indicator; remove button disabled/hidden.
  - **Backward Compatibility**:
    On save (`_saveCategory`), core fields are mapped to `payload['core_fields']` and custom/library fields to `payload['fields']`, ensuring 100% DB and API schema stability.

### C. Asset Management Forms & Views
1. **Asset Registration & Editing (`frontend/lib/screens/assets/asset_form_screen.dart`)**:
   - Replaced separate "Core Specifications" and "Dynamic Category Attributes" cards with ONE unified **Asset Fields** card.
   - Core specifications display `[Core]` labels and lock icons for protected fields (`asset_code`, `name`).
   - Dynamic fields render directly inside the card via `DynamicFormRenderer(embedInCard: false)`.
2. **Asset Details Profile (`frontend/lib/screens/assets/asset_detail_screen.dart`)**:
   - Consolidated into ONE unified **Asset Fields** card.
   - Standard core fields and custom/library values appear together via `_buildUnifiedDetailRow` with subtle source pills and lock badges.
3. **Universal Asset Home (`frontend/lib/screens/assets/universal_asset_home_screen.dart`)**:
   - Detail previews updated to display **Asset Fields**.

---

## 4. Verification Matrix

| Area | Component | Expected Behaviour | Result |
| :--- | :--- | :--- | :--- |
| **Asset Config** | `asset_configuration_screen.dart` | Unified "Asset Fields" tab showing Core + Library fields with source chips & search | Verified |
| **Asset Category** | `asset_category_create_screen.dart` | Single "Configured Asset Fields" list in Step 2; no separate core vs dynamic lists | Verified |
| **Admin Protection** | Any Field (Core/Lib/Custom) | System Admin can toggle protection; non-system admins see read-only lock badges | Verified |
| **Backend RBAC** | `asset_config_router.py` | HTTP 403 returned when non-system admin attempts to edit/delete protected fields | Verified |
| **Asset Form** | `asset_form_screen.dart` | Single unified "Asset Fields" card for Add/Edit asset | Verified |
| **Asset Profile** | `asset_detail_screen.dart` | Single unified "Asset Fields" card showing all specifications with source tags | Verified |
| **Code Quality** | Flutter Analyze | 0 compile errors, 0 critical warnings | Passed |
| **Backend Syntax** | `py_compile` | 0 syntax errors | Passed |

