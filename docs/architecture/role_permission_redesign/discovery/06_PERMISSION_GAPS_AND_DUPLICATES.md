# Permission Gaps, Duplicates & Structural Anomalies

This document catalogs every duplicate permission, unreferenced permission, naming inconsistency, and missing security gate discovered during the audit of **SS Coir Account Manager**.

---

## 1. Summary of Identified Defects

```mermaid
graph LR
    subgraph Defect_Categories [Permission System Anomalies]
        A["47 Legacy Coarse Keys<br/>(scope=None, redundant)"]
        B["92 Fragmented Lookup Keys<br/>(Bloating matrix by 24%)"]
        C["17 Duplicate Module Keys<br/>(assets vs universal_assets)"]
        D["10+ Inconsistent Action Verbs<br/>(read vs view, update vs edit)"]
        E["45 Unassigned Permissions<br/>(Dead in DB, 0 non-admin roles)"]
        F["153 Backend Endpoints Lacking Granular RBAC<br/>(Only 45/198 enforce require_permission)"]
    end
```

---

## 2. Duplicate Module Codes & Namespaces

### 2.1 `assets` vs. `universal_assets`
- **Issue**: Two distinct namespaces exist for asset management:
  - `assets.*`: 75 permissions (e.g., `assets.assets.view`, `assets.maintenance.create`).
  - `universal_assets.*`: 15 permissions (e.g., `universal_assets.read`, `universal_assets.manage`).
- **Code Impact**:
  - `AssetScreen` checks `assets.assets.view`.
  - `AssetConfigScreen` checks `assets.config.manage`.
  - The 15 permissions under `universal_assets` are completely unreferenced in frontend UI and duplicate the `assets.*` keys.

### 2.2 `lookup` vs. `lookups`
- **Issue**:
  - Module `lookup`: 92 permissions (e.g., `lookup.payment_modes.create`).
  - Module `lookups`: 2 legacy permissions (`lookups.read`, `lookups.manage`).
- **Code Impact**: Redundant duplicate definitions that confuse administrators during role configuration.

---

## 3. The 47 Legacy Coarse Permissions vs. Granular System

During early development, 47 coarse permissions were inserted (e.g., `hr.read`, `sales.create`, `ledger.update`). Subsequently, a granular system of 333 permissions was implemented (e.g., `hr.employees.view`, `sales.invoices.create`, `ledger.daily.create`).

### Coexistence Friction:
1. **Fallback Bridge in Backend**:
   In `backend/rbac.py` (lines 275-320), the backend attempts to evaluate both:
   ```python
   # Fallback bridge in rbac.py
   if required_permission not in user_permissions:
       # Split hr.employees.view -> hr.read
       prefix, action = extract_parts(required_permission)
       legacy_key = f"{prefix}.{map_action(action)}"
       if legacy_key in user_permissions:
           return True
   ```
2. **Frontend Filtering Hack**:
   In `frontend/lib/screens/settings/role_permission_screen.dart` (lines 1361-1430), the UI contains 70 lines of custom filtering to hide legacy permissions from the grid so that administrators do not see two sets of checkboxes for every module.

---

## 4. Inconsistent Action Verbs

The system currently uses **10 different action verbs for reading/viewing** and **5 different verbs for editing/updating**:

### 4.1 Read / View Inconsistencies:
| Action Verb | Occurrence Count | Example Permissions | Recommended Standard |
|---|:---:|---|---|
| `read` | 77 | `sales.read`, `inventory.read`, `config.read` | Standardize to `view` |
| `view` | 18 | `hr.employees.view`, `hr.attendance.view` | Standardize to `view` |
| `details_view` | 5 | `assets.details_view`, `company.details_view` | Merge into `view` |
| `companies_view`| 1 | `organisation.companies_view` | Standardize to `view` |
| `summary_view` | 2 | `reports.summary_view` | Standardize to `view` |

### 4.2 Create / Write Inconsistencies:
| Action Verb | Occurrence Count | Example Permissions | Recommended Standard |
|---|:---:|---|---|
| `create` | 64 | `hr.employees.create`, `sales.create` | Standardize to `create` |
| `add` | 4 | `inventory.items.add` | Standardize to `create` |
| `register` | 3 | `assets.register` | Standardize to `create` |

### 4.3 Update / Modify / Edit Inconsistencies:
| Action Verb | Occurrence Count | Example Permissions | Recommended Standard |
|---|:---:|---|---|
| `update` | 47 | `sales.update`, `organisation.update` | Standardize to `edit` |
| `edit` | 10 | `hr.employees.edit`, `assets.edit` | Standardize to `edit` |
| `manage` | 33 | `inventory.manage`, `config.manage` | Split into `edit` or `delete` |
| `configure` | 3 | `assets.config.configure` | Standardize to `edit` |

### 4.4 Special Business Actions:
The following domain-specific verbs are valid and should be preserved as specialized operational permissions:
- `calculate` (Payroll calculation)
- `pay` / `disburse` (Salary payment, vendor disbursement)
- `reconcile` (Daily ledger balance reconciliation)
- `upload` (Document attachment)
- `export` (Report generation to PDF/Excel)

---

## 5. Missing Permissions & Unprotected Backend Endpoints

Out of **198 API endpoints** scanned in `backend/routers/*.py`, **only 45 endpoints** explicitly declare `@require_permission(...)`. The remaining 153 endpoints fall into three categories:

### 5.1 Endpoints Completely Missing User Authentication & RBAC (Critical Security Gap):
The following endpoints execute without validating JWT credentials or user identity:

| Router File | Endpoint | Method | Operation Description | Security Risk |
|---|---|:---:|---|---|
| `config_router.py` | `/config/units` | `GET`, `POST` | Read and create measurement units | Any unauthenticated client can modify units |
| `config_router.py` | `/config/ratios` | `GET`, `POST` | Read and create conversion ratios | Any client can corrupt inventory ratios |
| `config_router.py` | `/config/lookups/*` | `ALL` | Full CRUD on all lookup values | Public modification of master data |
| `document_router.py`| `/documents/upload` | `POST` | Upload files to asset records | Unauthenticated file upload vulnerability |
| `document_router.py`| `/documents/{id}` | `DELETE` | Delete asset documents | Unauthenticated deletion of compliance files |

### 5.2 Endpoints Checking Only Authentication (Missing Granular RBAC):
The following endpoints require a valid login token (`get_current_user`), but **do not check permissions**:

| Router File | Endpoint | Method | Risk |
|---|---|:---:|---|
| `asset_config_router.py`| `/universal-assets/config` | `POST` | Any authenticated user (even a Worker) can reconfigure machine category schemas. |
| `production_router.py` | `/production/logs` | `POST` | Any logged-in user can insert batch production logs without `production.create`. |
| `sync_router.py` | `/sync/trigger-recalculate` | `POST` | Any logged-in user can trigger global CTE balance recalculation. |
| `company_router.py` | `/companies/{id}` | `PUT` | Any company user can modify company profile and bank details. |

---

## 6. Dead & Unassigned Permissions

**45 permissions** in the database are currently assigned to **0 roles** (excluding the hardcoded bypass for SuperAdmin):

| Dead Permission Code | Category | Reason for Dormancy |
|---|---|---|
| `database.backup` | Database | No UI or dedicated user role for database backups |
| `database.restore` | Database | Dangerous operation; no UI role |
| `database.manage` | Database | Dormant |
| `sync.manage` | Sync | Legacy synchronization feature removed |
| `sync.trigger` | Sync | Replaced by automatic CTE balance sync |
| `universal_assets.*` (15 keys) | Assets | Redundant duplicate of `assets.*` |
| `lookups.read`, `lookups.manage` | Lookups | Legacy plural module duplicate |
| `assets.criticality.manage` | Lookups | Replaced by universal lookup tables |
| `notifications.manage` | Notifications | No notification configuration screen |
| Coarse keys (18 keys) | Legacy | Filtered out by frontend; never assigned to standard roles |

---

## 7. Recommendations for Clean Redesign

1. **Delete All 47 Legacy Coarse Permissions**: Remove `scope=None` records and remove the 45-line fallback bridge in `backend/rbac.py`.
2. **Eliminate 92 Lookup Permissions from the Matrix**:
   - Master lookup tables should be governed by a single permission pair under Settings: `settings.lookups.view` and `settings.lookups.manage`.
   - Standard operational screens will read lookups freely via public/authenticated master queries without requiring 23 separate permissions.
3. **Consolidate `assets` and `universal_assets`**: Drop the duplicate `universal_assets` namespace entirely and standardize on `assets.*`.
4. **Standardize Action Verbs**: Enforce a strict 5-verb CRUD standard across all modules:
   - `view` (read, inspect, list)
   - `create` (insert, add, register)
   - `edit` (update, modify, change)
   - `delete` (remove, archive, cancel)
   - `manage` (used only for high-level administration)
   + Specialized verbs where functionally required: `pay`, `calculate`, `reconcile`, `export`.
5. **Secure All Unprotected Endpoints**: Apply `@require_permission(...)` across all endpoints in `config_router.py`, `document_router.py`, `asset_config_router.py`, and `production_router.py`.
