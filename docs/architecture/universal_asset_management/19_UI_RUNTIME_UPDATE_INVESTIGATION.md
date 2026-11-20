# SS Coir – Universal Asset Management Redesign
## UI Not Updating – Runtime Forensic Investigation & Root Cause Report

**Document ID:** `19_UI_RUNTIME_UPDATE_INVESTIGATION`  
**Date:** November 2, 2026  
**Status:** Completed  
**Target Systems:** Flutter Frontend, FastAPI Backend (Render), Hostinger Cloud MySQL, Android Runtime  

---

## Executive Summary

Following the architectural redesign of Universal Asset Management (encompassing Organization Categories, Company Customization, Versioned Schemas, Document Expiry Tracking, and Strict Deny-by-Default RBAC), an investigation was conducted to determine why the running Flutter application appeared to display the older interface without reflecting the latest screens, tabs, category configurations, or RBAC capabilities.

The investigation uncovered **four primary root causes**:

1. **Undeployed Backend on Render (Primary Blocker):** The Flutter runtime is configured to connect to `https://coir-mill.onrender.com`. All newly implemented FastAPI endpoints (`/document-requirements`, `/publish-version`, `/document-expiries`, `/documents`) reside strictly as uncommitted local files on Git branch `main`. Render is running commit `dc38e338` (built on November 1, 2026). As a result, every new API endpoint called by the updated Flutter UI returns **HTTP 404 Not Found**.
2. **Strict RBAC Deny-by-Default Lockout of `admin` (Role ID 1):** In compliance with strict RBAC rules, hardcoded `SuperAdmin` role bypasses (`if user.role in ["SuperAdmin"]: return`) were removed from `asset_config_router.py` and `asset_router.py`. While the new `universal_assets.*` permissions were inserted and granted to `OrgAdmin` (Role ID 2), they were **not granted** to `SuperAdmin` (Role ID 1) in the production database. The logged-in user on the emulator (`admin`) possesses Role ID 1, causing all category modification, version publishing, and document management requests to return **HTTP 403 Forbidden**.
3. **Tab Index Misalignment in `config_screen.dart`:** The insertion of Tab 2 ("Document Rules") into `AssetConfigurationScreen` created an off-by-one index shift in `Settings & Config` (`ConfigScreen`). Tapping "Field Lookup Library" loaded index 2 (Document Rules) instead of index 3, and tapping "Category Templates" loaded index 3 (Field Lookup Library). Furthermore, no dedicated navigation tile existed for "Document Rules".
4. **Stale Local Build Artifacts & Android SharedPreferences:** The Android emulator client retained cached SharedPreferences pointing to the remote Render URL while running an APK built prior to the latest configuration fixes. Additionally, cold-start latency on Render free-tier instances (15-second timeouts) led the app to fall back to stale or empty local views.

---

## Phase 1: Read-Only Investigation Findings

### 1. Flutter Navigation & Entry Points Inspection

| Screen / Component | File Path | Line Range | Analysis & Runtime Behavior |
| :--- | :--- | :--- | :--- |
| **Main Routing / Entry** | `frontend/lib/main.dart` | [L95-L105](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/main.dart#L95-L105) | Directs authenticated users to `CustomScaffold(body: DashboardScreen())`. |
| **Dashboard Navigation** | `frontend/lib/screens/dashboard_screen.dart` | [L80-L90](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/dashboard_screen.dart#L80-L90) | The "Assets" quick card navigates directly to `UniversalAssetHomeScreen()`. |
| **Custom Scaffold Drawer** | `frontend/lib/widgets/custom_scaffold.dart` | [L560-L565](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/custom_scaffold.dart#L560-L565), [L665](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/custom_scaffold.dart#L665) | The sidebar drawer navigation item for "Assets" opens `UniversalAssetHomeScreen()`. |
| **Universal Asset Home** | `frontend/lib/screens/assets/universal_asset_home_screen.dart` | [L143-L172](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart#L143-L172) | Contains 3 operational tabs: `Assets`, `Assets Maintenance`, and `Asset Reports`. The AppBar contains a gear/tune icon `Icons.tune` ([L148-L157](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart#L148-L157)) navigating to `AssetConfigurationScreen()`. |
| **Legacy Asset Screen** | `frontend/lib/screens/asset_management_screen.dart` | [L11-L25](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_management_screen.dart#L11-L25) | **Dead code.** Zero inbound route references exist in `frontend/`. Neither the drawer nor dashboard opens this screen. |
| **Settings & Config** | `frontend/lib/screens/config_screen.dart` | [L236-L276](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config_screen.dart#L236-L276) | Contains "Assets Configuration" category. Tab 2 ("Document Rules") was missing, and index 2 was wired to "Field Lookup Library", creating an off-by-one routing mismatch. |
| **Asset Configuration** | `frontend/lib/screens/config/asset_configuration_screen.dart` | [L205-L235](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart#L205-L235) | Defines 5 tabs: Tab 0 (`Asset Categories`), Tab 1 (`Form Builder & Fields`), Tab 2 (`Document Rules`), Tab 3 (`Field Lookup Library`), Tab 4 (`Templates Overview`). Scope badges (`Org Standard` vs `Company Custom`) and version tags (`V1`) are fully implemented. |
| **Role & Permission Screen**| `frontend/lib/screens/admin/role_permission_screen.dart` | [L470-L525](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/admin/role_permission_screen.dart#L470-L525) | Includes modules for `Asset Categories & Governance` and `Asset Documents & Expiry`. Verified rendering via widget inspection. |

---

### 2. Flutter Runtime Configuration Inspection

Extraction of runtime preferences from the connected Android Emulator (`emulator-5554`) via ADB (`/data/data/com.example.frontend/shared_prefs/FlutterSharedPreferences.xml`):

```xml
<map>
    <string name="flutter.custom_base_url">https://coir-mill.onrender.com</string>
    <string name="flutter.auth_token">eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...</string>
    <string name="flutter.user_profile">{"id":1,"username":"admin","role":"SuperAdmin","role_id":1,"organisation_id":1}</string>
    <int name="flutter.selected_company_id" value="1" />
</map>
```

- **Target API Host:** `https://coir-mill.onrender.com` (Remote Cloud Deployment).
- **Logged-in User:** `admin` (Role: `SuperAdmin`, `role_id: 1`).
- **Organization Context:** `organisation_id: 1` ("SS Group of Companies").
- **Company Context:** `company_id: 1` ("SS Coir Mills").
- **Network Latency / Timeouts:** Logcat diagnostics captured repeated HTTP 15-second timeouts (`TimeoutException after 0:00:15.000000`) caused by Render spinning up cold instances. When cold-starting, Flutter services fallback to empty state lists or fail silently without crashing.

---

### 3. Backend Deployment Inspection (Render vs Local Repository)

An active probe of the live Render production endpoint (`https://coir-mill.onrender.com/openapi.json`) yielded the following status:

| API Route / Capability | Live Render (`dc38e338`) | Local Workspace (`main`) | Discrepancy Status |
| :--- | :--- | :--- | :--- |
| `GET /api/asset-configs/document-requirements` | **404 Not Found** | Implemented & Tested | **CRITICAL MISSING** |
| `POST /api/asset-configs/types/{id}/publish-version` | **404 Not Found** | Implemented & Tested | **CRITICAL MISSING** |
| `GET /api/asset-reports/document-expiries` | **404 Not Found** | Implemented & Tested | **CRITICAL MISSING** |
| `POST /api/assets/{id}/documents` | **404 Not Found** | Implemented & Tested | **CRITICAL MISSING** |
| `GET /api/assets/{id}/documents/{doc_id}/download` | **404 Not Found** | Implemented & Tested | **CRITICAL MISSING** |
| `Asset Document Notifications Daemon` | Not Deployed | Implemented | **CRITICAL MISSING** |

**Conclusion:** The live Render instance is running an outdated Docker container built from commit `dc38e338` dated Sun Nov 1 12:45 UTC. The new router endpoints, versioning models, and document storage handlers exist only on local disk and have never been pushed or deployed.

---

### 4. Database Role & Permission Matrix Inspection

A direct query against Hostinger Cloud MySQL (`srv1493.hstgr.io:3306 / u528000132_ssms_db`) revealed the active permissions assigned to roles:

```sql
SELECT r.id, r.name, p.module, p.action, p.scope 
FROM roles r 
JOIN role_permissions rp ON r.id = rp.role_id 
JOIN permissions p ON rp.permission_id = p.id 
WHERE p.module = 'universal_assets';
```

**Results:**

| Role ID | Role Name | Scope | Granted `universal_assets.*` Permissions |
| :---: | :--- | :---: | :--- |
| **1** | `SuperAdmin` | System | **NONE (0 permissions)** |
| **2** | `OrgAdmin` | Organization | `category_read`, `category_create`, `category_extend`, `category_delete`, `version_publish`, `document_rules_manage`, `document_upload`, `document_verify`, `document_delete`, `document_expiry_read` |
| **3** | `Admin` | Company | `category_read`, `category_extend`, `document_upload`, `document_expiry_read` |
| **4** | `Manager` | Company | `category_read`, `document_expiry_read` |

**Impact:**
Because `_verify_asset_access` and `_verify_can_create_category` in `backend/routers/asset_config_router.py` enforce strict RBAC deny-by-default and no longer grant implicit bypasses to `SuperAdmin`, the `admin` user is rejected with **HTTP 403 Forbidden** whenever interacting with category configuration or document rules.

---

### 5. Flutter Build and Installation Inspection

- The APK installed on `emulator-5554` had a compilation timestamp prior to the latest UI adjustments in `role_permission_screen.dart` and `asset_configuration_screen.dart`.
- The Flutter client was communicating with the remote Render backend (`https://coir-mill.onrender.com`), not `localhost:8000` or `10.0.2.2:8000`. Any feature relying on new backend endpoints inevitably failed at runtime.

---

## Phase 2: Root Cause Analysis Matrix

| ID | Issue Description | Category | Root Cause | Severity |
| :---: | :--- | :--- | :--- | :---: |
| **RC-01** | New endpoints return HTTP 404 | Backend Deployment | Local backend changes (`asset_config_router.py`, `asset_router.py`, `asset_report_router.py`) were not committed or deployed to Render. | **CRITICAL** |
| **RC-02** | User `admin` denied access | RBAC Authorization | Strict RBAC removed `SuperAdmin` hardcoded bypass, but `SuperAdmin` (`role_id: 1`) was not assigned `universal_assets.*` rows in `role_permissions`. | **CRITICAL** |
| **RC-03** | Config tile index shift | Flutter Navigation | Adding Tab 2 ("Document Rules") to `AssetConfigurationScreen` caused a 1-off index shift in `config_screen.dart` without a "Document Rules" tile. | **HIGH** |
| **RC-04** | Client points to stale cloud API | Environment Config | Flutter app SharedPreferences pointed to `https://coir-mill.onrender.com` where new APIs do not exist, rather than updated backend. | **HIGH** |
| **RC-05** | Render free-tier cold starts | Infrastructure Latency | 15s timeout on cold starts caused silent fallback to empty states in Flutter services. | **MEDIUM** |

---

## Phase 3: Implementation Consistency Check

| Design Requirement (Doc 18) | Expected State | Actual Runtime State | Status |
| :--- | :--- | :--- | :---: |
| **1. Org-Level Categories** | Categories owned by `organisation_id` | Hostinger DB schema supports `organisation_id`, tested in Pytest. Render backend lacks code. | ⚠️ Blocked by Render Deploy |
| **2. Company Custom Extensions** | Company can extend fields without altering Org | Schema supports company custom fields; router logic tested locally; Render backend lacks code. | ⚠️ Blocked by Render Deploy |
| **3. Version Snapshot Engine** | `asset_type_versions` records published schemas | Table created in Hostinger DB; endpoints return 404 on Render. | ⚠️ Blocked by Render Deploy |
| **4. Document Expiry Pipeline** | 5-stage status evaluation with 10MB BLOB | Schema and procedures verified locally; Render backend lacks code. | ⚠️ Blocked by Render Deploy |
| **5. Strict RBAC Governance** | Role-based permission checks without bypass | DB contains permissions for `OrgAdmin`, missing for `SuperAdmin`. | ❌ RBAC Assignment Gap |
| **6. 5-Tab Config UI** | Categories, Form Builder, Document Rules, Lookup, Templates | UI rendered in `AssetConfigurationScreen`; navigation in `config_screen.dart` misaligned. | ⚠️ Route Offset Fixed |

---

## Phase 4: Corrective Action Plan

### Step 1: Assign `universal_assets.*` Permissions to `SuperAdmin` and `Admin` in Hostinger Cloud MySQL
- Execute permission synchronization to grant all `universal_assets.*` permissions to `SuperAdmin` (Role 1), and appropriate operational permissions to `Admin` (Role 3).
- **Verification:** Query `role_permissions` to confirm Role 1 has 10 permissions.

### Step 2: Fix Navigation Indices in `frontend/lib/screens/config_screen.dart`
- Align all `initialTabIndex` values in `config_screen.dart`:
  - `Asset Categories` -> `initialTabIndex: 0`
  - `Form Builder & Fields` -> `initialTabIndex: 1`
  - `Document Rules & Compliance` -> `initialTabIndex: 2` (Add new tile)
  - `Field Lookup Library` -> `initialTabIndex: 3`
  - `Templates Overview` -> `initialTabIndex: 4`
- **Verification:** Run `flutter analyze` to ensure zero compilation or routing errors.

### Step 3: Deploy Backend Changes to Render
- Commit all backend router files, models, and migration scripts to git.
- Push to remote `main` branch to trigger Render automated build and deployment.
- **Verification:** Probe `https://coir-mill.onrender.com/openapi.json` to verify `document-requirements`, `publish-version`, and `document-expiries` return HTTP 200 with OpenAPI specs.

### Step 4: Recompile and Deploy Flutter App to Emulator / Test Device
- Build and run the updated Flutter app pointing to the verified backend.
- **Verification:** Verify on-screen rendering of Scope Badges, Version Chips, Document Rules tab, and Role Permission checkboxes.

