# Universal Asset Management - Decision 40: Role-Based Lock Icon Visibility in Asset Management

## Objective
Harmonize the visibility of Admin Protected lock icons and controls across **Settings & Config → Asset Configuration** and **Dashboard → Asset Management** (Asset List, Add Asset, Edit Asset, Asset Details).

## Problem Statement
Previously, Admin Protected Core Fields (`asset_code`, `name`, etc.) displayed a hardcoded lock icon (`Icons.lock`) inside form suffix icons and detail rows to all authenticated users, including Organisation Level and Company Level users.

## Scope & Security Requirements
1. **System Level Admin (Global Mode):**
   - Lock icons are visible for Admin Protected core and dynamic fields.
   - Authorised System Level Admins can manage protected default settings.
2. **Organisation Level Users:**
   - Lock icons are completely hidden across all Asset Management screens.
   - "Make Admin Protected" and "Remove Admin Protection" action buttons are completely hidden.
   - Field protection remains strictly enforced in validation and backend APIs.
3. **Company Level Users:**
   - Lock icons are completely hidden across all Asset Management screens.
   - "Make Admin Protected" and "Remove Admin Protection" action buttons are completely hidden.
   - Field protection remains strictly enforced in validation and backend APIs.

## Architecture & Implementation

### 1. Centralized Scope Verification (`AssetConfigService`)
Implemented `checkIsSystemAdminSync(BuildContext context)` and `checkIsSystemAdmin(BuildContext context)` in `AssetConfigService`:
- Inspects `CompanyProvider`:
  - `isCompanyLevelUser`: true if `currentCompanyId != null` or company-scoped role.
  - `isOrganisationLevelUser`: true if `currentOrgId != null` or organisation-scoped role.
  - `isSystemLevelScope`: true ONLY if global admin with no tenant confinement.
- Inspects `SharedPreferences` for active tenant IDs (`company_id`, `organisation_id`).
- Authoritatively checks backend endpoint `/api/v1/asset-config/core-fields/defaults`.

### 2. Screen & Widget Updates
- **`DynamicFormRenderer` (`frontend/lib/widgets/dynamic_form_renderer.dart`)**:
  - Added `isSystemAdmin` property.
  - Hides `(Protected)` label and lock icon suffix for Organisation and Company users.
  - Preserves `mandatory = isRequired || isProtected` so field validation cannot be bypassed.
- **`AssetFormScreen` (`frontend/lib/screens/assets/asset_form_screen.dart`)**:
  - Dynamically evaluates `_isSystemAdmin` and `_isCoreFieldProtected(fieldCode)`.
  - Hides the lock icon `suffixIcon` on all form fields for Organisation and Company users.
- **`AssetDetailScreen` (`frontend/lib/screens/assets/asset_detail_screen.dart`)**:
  - `_buildUnifiedDetailRow` guards lock icon rendering with `if (isProtected && _isSystemAdmin)`.
  - Hides lock icons for Organisation and Company users while maintaining accurate field metadata.
- **`UniversalAssetHomeScreen` (`frontend/lib/screens/assets/universal_asset_home_screen.dart`)**:
  - Asset List tab guards protected field indicator with `if (_isSystemAdmin)`.
  - Completely hides lock icons for Organisation and Company users.
- **`AssetConfigurationScreen` & `AssetCategoryCreateScreen`**:
  - Reused the same centralized `AssetConfigService.checkIsSystemAdmin` and `checkIsSystemAdminSync` helpers.

### 3. Backend RBAC (`backend/routers/asset_config_router.py`)
- `get_user_scope_and_admin_capability` enforces:
  - Any request with `company_id > 0` returns `("company", False)`.
  - Organisation users return `("organisation", False)`.
  - Company users return `("company", False)`.
  - `PUT /api/v1/asset-config/core-fields/defaults` rejects non-system admins with HTTP 403 Forbidden.

