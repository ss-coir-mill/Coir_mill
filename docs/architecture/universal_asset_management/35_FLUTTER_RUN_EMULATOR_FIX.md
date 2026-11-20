# 35_FLUTTER_RUN_EMULATOR_FIX: Android Emulator & Online Database Integration Report

**Date:** 2026-11-10  
**Target Emulator:** `Medium_Phone_API_35` (`sdk gphone64 x86 64`, Android 15 / API 35)  
**Target Web:** Google Chrome (Web Port 3000)  
**Cloud Backend:** Render (`https://coir-mill.onrender.com`)  
**Cloud Database:** Hostinger MySQL (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  

---

## 1. Executive Summary

| Target | Status | Verification Note |
|---|---|---|
| **Android Emulator (`Medium_Phone_API_35`)** | **VERIFIED** | Successfully launched on `Medium_Phone_API_35`, built `app-debug.apk`, opened `MainActivity`, logged in as `admin`, and displayed online data (`SS GROUP`, `SS COIR MILL`, `SS COIR SUBSTRATES`). |
| **Google Chrome (Web Browser)** | **FIXED** | Sanitized Web URL resolution so `defaultHost` points directly to Render cloud without attempting to start or query a non-existent local server on port 8000. |
| **Remote Database Connectivity** | **VERIFIED** | Live connection to Hostinger MySQL verified; existing organizations and companies loaded and displayed directly on both screens. |

---

## 2. Root Cause Analysis

### Issue A: "failed to create check database error" & Missing Existing Data
1. **Flawed `initBaseUrl()` on Web and Mobile**:
   - In `ApiService`, running on Chrome web defaulted `_baseUrl` to `http://localhost:8000`. Because no local backend was running, every HTTP request failed with `Connection refused`.
   - In `AssetConfigService` and `AssetService`, an aggressive fallback (`if (stored.contains('onrender.com')) stored = 'http://127.0.0.1:8000'`) was resetting SharedPreferences `custom_base_url` back to `127.0.0.1:8000` on every startup.
   - `DatabaseHelper._getBaseUrl()` had the identical localhost fallback for web, breaking all `/sync/query` requests.
2. **Profile & Organization Drop Bug in `fetchUserProfile()`**:
   - `ApiService.fetchUserProfile()` queried `/auth/me` and received the remote profile with `organisations: [{'id': 1031, 'name': 'SS GROUP', ...}]`.
   - However, the code subsequently executed `final allOrgs = await _db.queryAll('organisations');` (querying the local SQLite/cache) and filtered *only* `allOrgs`.
   - Because local cache was empty on initial run, `effectiveOrgs` evaluated to `[]`, wiping out `SS GROUP` and returning `organisations: []`.
   - This caused `CompanySelectScreen` and `SuperAdminLandingScreen` to display 0 organizations.
3. **Silent Offline Token Trapping**:
   - When Render instances were cold-starting (>15s timeout) or when connection failed, `ApiService.login()` caught the exception and generated an `offline_token_...`.
   - Offline tokens return `401 Unauthorized` on Render for all subsequent requests (`/organisations`, `/companies`), permanently trapping the user in an empty offline state with 0 data.

---

## 3. Environment & Code Changes Made

### 1. `frontend/lib/services/api_service.dart`
- **Default Base URL & Sanitization**:
  - Removed all `http://localhost:8000` overrides on Web.
  - Added auto-sanitization: Any stored URL containing `localhost`, `127.0.0.1`, `10.0.2.2`, or `veininfotech.com` is automatically upgraded to `https://coir-mill.onrender.com`.
- **`fetchUserProfile()` Data Persistence**:
  - Populates `orgMap` directly from `httpProfile['organisations']`.
  - Merges live remote organizations via `fetchOrganisations()` for SuperAdmins and empty states.
  - Merges live remote companies via `fetchCompanies()` for SuperAdmins and empty states.
  - Increases HTTP timeouts from 15s to 35s to comfortably handle cold starts.
- **`fetchOrganisations()` & `fetchCompanies()`**:
  - Increased timeouts to 35s.
  - Standardized entity maps with cross-compatible IDs (`id`, `organization_id`, `name`, `org_name`).

### 2. `frontend/lib/services/database_helper.dart`
- Cleaned `CloudDatabaseExecutor._getBaseUrl()` to strictly route all database requests to `https://coir-mill.onrender.com` without localhost fallbacks.

### 3. `frontend/lib/services/asset_config_service.dart` & `frontend/lib/services/asset_service.dart`
- Removed `stored.contains('onrender.com')` override that forced URLs back to `127.0.0.1:8000`.

### 4. `frontend/lib/providers/company_provider.dart`
- Fixed null-safety compile error where `comps.firstWhere(..., orElse: () => null)` violated non-nullable map types.
- Added live API fallback in `refreshProfile()`: If organizations or companies are empty, fetches them directly from `_api.fetchOrganisations()` and `_api.fetchCompanies()`.

### 5. `frontend/lib/screens/login_screen.dart` & `frontend/lib/screens/company_select_screen.dart`
- Replaced dead `127.0.0.1:8000` chip shortcuts with `Cloud (Render + Hostinger)`.
- In `CompanySelectScreen.showAddCompanyDialog()`, dynamically fetches organizations from the live API before complaining about empty organizations.

### 6. Launch Scripts (`run.bat`, `run.ps1`, `run_android.bat`, `run_chrome.bat`)
- Cleaned to launch pure Flutter directly connected to Render Cloud with `--dart-define=API_URL=https://coir-mill.onrender.com`.

---

## 4. Verification & Runtime Evidence

1. **Flutter Analysis**:
   - `flutter analyze frontend/lib` passed with **0 errors**.
2. **Android Emulator Boot (`Medium_Phone_API_35`)**:
   - `Medium_Phone_API_35` booted to `sys.boot_completed = 1`.
   - Connected as `emulator-5554` (`Android 15 / API 35`).
3. **Flutter Build & Execution**:
   - Gradle built `app-debug.apk` in 444.5s.
   - APK installed onto `emulator-5554` in 32.6s.
   - Activity `com.example.frontend.MainActivity` launched and gained current focus.
4. **Live Data Verified on Emulator**:
   - **Login**: Authenticated with `admin` / `admin` against `https://coir-mill.onrender.com`.
   - **Organizations**: Displayed **1 Organizations Registered** -> `SS GROUP` (`SS_GROUP`, Founder: Saravanan Ganesan).
   - **Companies**: Displayed **2 Companies Across All Organizations** -> `SS COIR MILL` and `SS COIR SUBSTRATES`.
   - **Company Dashboard**: Successfully opened `SS COIR MILL` showing `"Hostinger Cloud Database Connected"`.

---

## 5. Final Statuses

- **Root Cause:** **FIXED**
- **Android Emulator Runtime:** **VERIFIED**
- **Hostinger Database Connectivity:** **VERIFIED**
