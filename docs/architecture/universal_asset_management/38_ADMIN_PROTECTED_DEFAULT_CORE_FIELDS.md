# Universal Asset Management – Admin-Protected Default Core Configuration Fields

**Document ID:** `38_ADMIN_PROTECTED_DEFAULT_CORE_FIELDS.md`  
**Date:** 2026-11-13  
**Project:** SS Coir Account Manager – Flutter + FastAPI + Hostinger MySQL  
**Module:** Dashboard → Settings & Config → Asset Configuration → Core Configuration Fields  

---

## 1. Executive Summary & Status Overview

This update enforces administrative protection for **Core Configuration Fields** across SS Coir Account Manager. When an authorized Administrator designates a Core Configuration Field as **Default / Locked**, the field is permanently mandatory across all asset categories:
1. The field is visible to all users across category configurations and asset registration forms.
2. No user, including other administrators, can remove it from selected category fields.
3. No user can alter its name, key, data type, or default configuration.
4. Remove/edit controls for protected fields are disabled in the UI.
5. A lock icon and `[Admin Protected]` label are prominently displayed.
6. The exact same business rules are enforced strictly in FastAPI backend endpoints (denying unauthorized changes with HTTP 400/403).
7. Protected status is preserved across category updates and version snapshots (`AssetTypeVersion`).

### Compliance Matrix

| Requirement | Implementation Detail | Scope | Status |
|---|---|---|---|
| **1. Universal Visibility** | Field is included in `core_fields` and automatically rendered in asset creation/viewing forms. | Backend + Flutter UI | **COMPLETED** |
| **2. Removal Prevention** | UI blocks unchecking chips / clicking delete; Backend returns `400 Bad Request` if payload omits any protected field. | Backend + Flutter UI | **COMPLETED** |
| **3. Type & Name Protection** | Backend rejects data type changes (`400 Bad Request`) and aligns name/unit with the standard core field specification. | Backend | **COMPLETED** |
| **4. Disabled Controls** | Remove (trash) icon is disabled/hidden for protected fields and replaced with a lock indicator. | Flutter UI | **COMPLETED** |
| **5. Lock Icon & Badge** | Displays `Icons.lock` and an amber `[Admin Protected]` badge in Subsection 2.1 and Category Details dialog. | Flutter UI | **COMPLETED** |
| **6. Backend API Protection** | REST endpoints (`POST /categories/unified-create`, `PUT /categories/{id}/unified-update`, `PUT /core-fields/defaults`) enforce RBAC and payload validation. | FastAPI | **COMPLETED** |
| **7. Snapshot Versioning** | `_create_version_snapshot` captures `is_locked` and `is_admin_protected` inside `schema_snapshot_json["core_fields"]`. | Backend | **COMPLETED** |
| **8. Admin-Only Designation** | Only users with Admin roles or `assets:*` / `universal_assets:*` permissions can change protected defaults. | FastAPI + Flutter UI | **COMPLETED** |
| **9. Non-Destructive Storage** | Uses existing `app_configurations` table and `AssetFieldDefinition.validation_rules` JSON without database migrations. | Database | **COMPLETED** |

---

## 2. Technical Architecture & Persistence Design

### 2.1 System Default Persistence (`app_configurations`)
Organization-wide protected default field codes are persisted in the existing `app_configurations` table:
- **`category`**: `"Asset Core Field Defaults"`
- **`config_key`**: `"protected_field_codes"`
- **`extra_data`**: JSON string representing the list of protected field codes, e.g., `["asset_code", "name"]`.
- **Fallback**: If uninitialized, defaults cleanly to `["asset_code", "name"]`.

### 2.2 Category Field Definition (`AssetFieldDefinition.validation_rules`)
For each category's core fields (`target == 'core'`), the lock status is persisted in the standard `validation_rules` JSON column:
```json
{
  "is_locked": true,
  "is_admin_protected": true,
  "locked_by": "admin"
}
```
This ensures zero schema alterations or destructive database migrations, maintaining full backward compatibility with historical categories and assets.

### 2.3 Immutable Version Snapshots (`AssetTypeVersion`)
When publishing a new category version snapshot V(N+1), `_create_version_snapshot` serializes all core fields including `is_locked` and `is_admin_protected` into `schema_snapshot_json["core_fields"]` and `schema_snapshot_json["asset_type"]["core_fields"]`. Historical audit trails remain intact.

---

## 3. FastAPI Backend Implementation

Implemented in [`backend/routers/asset_config_router.py`](file:///c:/ssms/Coir_mill-main/backend/routers/asset_config_router.py):

### 3.1 Authorization Check (`get_user_scope_and_admin_capability` & `_is_system_level_admin`)
Strictly evaluates the authenticated user's actual database RBAC scope and administrative permissions rather than relying on role names, display names, or hardcoded strings:
- **Scope Hierarchy**:
  - `system`: System Level (Platform-wide). Verified via `user.is_global_admin == True` OR active role assignment in `models.UserRole -> Role.scope == 'system'`.
  - `organisation`: Organization Level. Assigned to users whose active roles have `Role.scope in ('organisation', 'organization')` or `user.organization_id is not None`.
  - `company`: Company Level. Assigned to users with company-scoped roles.
  - `read_only`: Read Only users.
- **Administrative Capability**:
  - System-level administrators must hold administrative permissions (`*:*`, `assets:*`, `universal_assets:*`, `universal_assets.config.create`, `universal_assets.config.edit`, `assets.config.manage`, `config.manage`, `permissions.manage`, or `system.manage`).
  - Organization and Company level users are strictly excluded: `can_manage = False`.
  - Hardcoded username checks (e.g. `saravanan`) have been purged from `backend/auth.py` and `frontend/lib/providers/company_provider.dart`.

### 3.2 Default Core Fields Endpoints
1. **`GET /api/v1/asset-config/core-fields/defaults`**:
   - Decoupled from `company_id: int = Depends(auth.get_current_company_id)` to allow platform-wide System Admins to operate without requiring an active company context. Uses `x_company_id: Optional[int] = Header(None)`.
   - Returns all standard core fields with their `is_locked` / `is_admin_protected` status.
   - Returns `user_scope`, `is_system_admin`, and `can_manage_protected_fields` computed by `get_user_scope_and_admin_capability`.
2. **`PUT /api/v1/asset-config/core-fields/defaults`**:
   - Accepts `CoreFieldDefaultsUpdate(protected_field_codes: List[str])`.
   - Strictly enforces `user_scope == "system" and can_manage`. Denies Organization and Company level users with `403 Forbidden`.
   - Persists clean, lowercased field codes into `app_configurations` under scope `system`.

### 3.3 Category Creation & Update Guards
- **`create_unified_asset_category`**:
  - Automatically identifies all Admin-Protected core fields from `app_configurations`.
  - Injects any missing protected fields into `payload.core_fields`.
  - Sets `validation_rules = {"is_locked": True, "is_admin_protected": True, "locked_by": "admin"}`.
- **`update_unified_asset_category`**:
  - Validates `payload.core_fields` against both system defaults and existing category locks.
  - If any protected field is missing: raises `400 Bad Request` with message: `"Cannot remove Admin-Protected default core field '{p_name}' ({p_code}). This field is permanently mandatory."`
  - If data type is altered: raises `400 Bad Request` with message: `"Cannot modify data type of Admin-Protected core field '{cf_name}'."`
  - Denies non-admins attempting to designate new protected fields (`403 Forbidden`).

---

## 4. Flutter Frontend Implementation

### 4.1 Service Layer (`AssetConfigService`)
Updated in [`frontend/lib/services/asset_config_service.dart`](file:///c:/ssms/Coir_mill-main/frontend/lib/services/asset_config_service.dart):
- `getDefaultCoreFields()`: fetches protected field codes and admin privileges from `GET /api/v1/asset-config/core-fields/defaults`.
- `updateDefaultCoreFields(List<String> protectedFieldCodes)`: updates protected defaults via `PUT /api/v1/asset-config/core-fields/defaults`.

### 4.2 Category Create & Edit Screen (`AssetCategoryCreateScreen`)
Updated in [`frontend/lib/screens/config/asset_category_create_screen.dart`](file:///c:/ssms/Coir_mill-main/frontend/lib/screens/config/asset_category_create_screen.dart):
- **RBAC Scope Determination**: Loads user scope and capability from `getDefaultCoreFields()` API (`user_scope == 'system' && can_manage_protected_fields == true`) combined with local session validation.
- **Subsection 2.1 UI Actions**:
  - Admin Notice banner is displayed exclusively to authorized System Level Administrators.
  - Quick Add FilterChips: locked fields display `Icon(Icons.lock)` with amber selection color; clicking displays SnackBar prohibiting removal.
  - Configured Core Fields Cards:
    - Amber border and light background for protected fields.
    - Leading icon displays `Icons.lock`.
    - Amber `[Admin Protected]` badge with lock icon.
    - **System Level Admins**: Explicit action buttons are displayed on every core field card:
      - If unprotected: **Make Admin Protected** (`FilledButton.icon`, teal).
      - If protected: **Remove Admin Protection** (`OutlinedButton.icon`, orange).
      - Clicking **Remove Admin Protection** requires confirmation dialog before persisting changes.
      - Clicking **Make Admin Protected** requires confirmation dialog and persists changes.
      - Refreshes UI state immediately upon successful API response.
    - **Organization & Company Level Users**: The action buttons are completely hidden. Locked fields display only a passive lock indicator; unlocked fields display only the standard delete button.
- **Save Payload**: Explicitly serializes `is_locked: isLocked` and `is_admin_protected: isLocked`.

### 4.3 Category Management Screen (`AssetConfigurationScreen`)
Updated in [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/ssms/Coir_mill-main/frontend/lib/screens/config/asset_configuration_screen.dart):
- **Dedicated Tab Architecture**:
  - Top `TabBar` provides direct, first-class navigation:
    - **Tab 1: Asset Categories** (Search, active/archived chips, category cards, Create Category).
    - **Tab 2: Core Configuration Fields** (Standard registry fields with real-time Admin Protection controls).
- **Core Configuration Fields Tab**:
  - Lists all 11 standard Core Configuration Fields with codes, data types, descriptions, and current protection status.
  - **System Level Admins**: Every field card displays an explicit action button:
    - If unprotected: **Make Admin Protected** (Teal button).
    - If protected: **Remove Admin Protection** (Orange button).
    - Tapping **Remove Admin Protection** requires user confirmation before proceeding.
    - Saves through authenticated backend API `_configService.updateDefaultCoreFields()` and refreshes immediately.
  - **Organization Level & Company Level Users**: Action buttons are completely hidden; only passive `[Admin Protected]` badges are shown.
- **Category Details Modal**: Tab 1 ("Asset Fields") displays "Core Configuration Fields" with the same actionable buttons for System Admins and passive badges for non-admins.

---

## 5. Verification & Testing Results

### Scenario Verification Matrix

| Scenario | User Tested | RBAC Scope | Can Manage Controls | API Protection | Result |
|---|---|---|---|---|---|
| **1. Authorized System Admin** | `admin` (ID 1) | `system` | **YES** (Sees and uses "Make Admin Protected" / "Remove Admin Protection") | `200 OK` on `PUT /core-fields/defaults` | **PASS** |
| **2. Organization Admin** | `saravanan` (ID 130) | `organisation` | **NO** (Controls completely hidden) | `403 Forbidden` on `PUT /core-fields/defaults` | **PASS** |
| **3. Company Admin** | `kuppusammy` (ID 131) | `company` / `read_only` | **NO** (Controls completely hidden) | `403 Forbidden` on `PUT /core-fields/defaults` | **PASS** |
| **4. Regular User** | `siva` (ID 132) | `company` / `read_only` | **NO** (Controls completely hidden) | `403 Forbidden` on `PUT /core-fields/defaults` | **PASS** |

### Automated Test Suite Execution
- **`scratch/test_four_scenarios.py`**:
  - System Admin can mark fields as Admin Protected and remove protection at any time (`200 OK`).
  - Org Admin and Company users rejected with `HTTP 403: Permission denied: Only authorized System Level Administrators...`.
  - Category update removing mandatory protected fields rejected with `HTTP 400 Bad Request`.
  - Category update where non-system-admin designates protected field rejected with `HTTP 403 Forbidden`.
- **Flutter Static Analysis**:
  - `lib/screens/config/asset_category_create_screen.dart` and `lib/screens/config/asset_configuration_screen.dart`: **0 errors, 0 warnings**.
- **Backend Compilation**:
  - `backend/routers/asset_config_router.py`, `backend/rbac.py`, `backend/auth.py`: **0 errors**.

