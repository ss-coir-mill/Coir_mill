# Discovery Summary & Strategic Open Questions

This document summarizes the core findings of the Phase 1 Discovery & Role Permission Audit for **SS Coir Account Manager** and outlines key strategic decisions required before proceeding to Phase 2 redesign.

---

## 1. Executive Summary of Audit Findings

1. **Dual Permission Systems Coexisting**:
   - 47 legacy coarse permissions (`hr.read`, `sales.create`) coexist with 333 granular permissions (`hr.employees.view`, `sales.invoices.create`).
   - Maintained through fragile fallback parsing in `backend/rbac.py` and 70 lines of custom filtering logic in `role_permission_screen.dart`.
2. **Lookup Table Permission Bloat**:
   - 92 permissions (24.2% of the entire database matrix) exist solely for dropdown lookups (departments, payment modes, units).
   - This severely clutters the UI and confuses administrators.
3. **Severe Backend Security Gaps**:
   - Out of 198 API endpoints, **only 45 endpoints (22.7%)** enforce granular `@require_permission`.
   - 10 endpoints (including unit configuration, ratio setup, and file uploads) lack user authentication dependencies entirely.
4. **Duplicate & Inactive Roles**:
   - The role `CEO` is duplicated in the `roles` table (ID 100010 has 268 permissions; ID 100011 has 0 permissions).
   - `Worker` and `Read Only` roles exist with 0 permissions, rendering any user assigned to them completely locked out.
   - 45 permissions in the DB are assigned to 0 non-admin roles.
5. **UI/UX Bottlenecks in `RolePermissionScreen`**:
   - 3,279 lines of complex Flutter code using manual arrow-scroll horizontal ribbons, lacking live search, lacking "Select All" per module, and lacking unsaved change guard warnings.

---

## 2. Quantitative Architecture Summary

| Metric | Measured Value | Target After Redesign |
|---|:---:|:---:|
| **Total Permissions in Database** | **380** | **~75 - 85** (Clean, granular, human-readable) |
| **Lookup Permissions** | **92** | **2** (`settings.lookups.view`, `manage`) |
| **Legacy Coarse Permissions** | **47** | **0** (Deprecated and purged) |
| **Duplicate Module Namespaces** | **`universal_assets`, `lookups`** | **0** (Consolidated into `assets`, `lookups`) |
| **Action Verb Variations** | **15+** | **5 Standard CRUD + 4 Domain Verbs** |
| **Backend Endpoints with Granular RBAC** | **45 / 198 (22.7%)** | **100% of non-public endpoints** |
| **Role Definitions** | **9 (1 duplicate, 2 empty)** | **6 Production-Ready Roles with Presets** |

---

## 3. Strategic Open Decisions for the User

Before proceeding to Phase 2 (Redesign & Implementation), we recommend user confirmation on the following architectural choices:

### Decision 1: Deprecating the 47 Legacy Coarse Permissions
- **Option A (Recommended)**: Completely remove the 47 legacy `scope=None` permissions and purge the fallback bridge from `backend/rbac.py`. Standardize entirely on the granular schema.
- **Option B**: Retain legacy permissions in DB for backward compatibility, keeping the backend fallback code.

### Decision 2: Radical Simplification of Lookup Permissions (92 Keys $\rightarrow$ 2 Keys)
- **Option A (Recommended)**: Deprecate the 92 individual `lookup.*` permissions. Introduce two global permissions: `settings.lookups.view` and `settings.lookups.manage`. Standard operational users can read lookups automatically without explicit individual permissions.
- **Option B**: Maintain 23 individual categories under settings, but remove the 4-way CRUD split per lookup.

### Decision 3: Standardizing Action Verbs to 5 Core Verbs + 4 Domain Verbs
- **Option A (Recommended)**: Enforce strict standardization:
  - Standard CRUD: `view`, `create`, `edit`, `delete`, `manage`
  - Domain Operations: `calculate` (Payroll), `disburse` (Salary/Vendor payments), `reconcile` (Daily Ledger), `export` (Reports/Audit)
- **Option B**: Retain historical variations (`read`, `details_view`, `companies_view`).

### Decision 4: Role Table Cleanup & Presets
- **Action Required**:
  - Delete duplicate `CEO` role (ID 100011).
  - Populate initial permission presets for `Worker` (Self-service attendance/slip view) and `Read Only` (Auditor view-only across all modules).

### Decision 5: Role Permission UI Redesign Architecture
- **Option A (Recommended)**: Replace the 3,279-line horizontal arrow-scroll screen with:
  1. Vertical Accordion view by business module.
  2. Standard 4-column matrix: `View` | `Create` | `Edit` | `Delete` | `Domain Action`.
  3. One-click "Grant Module" / "Revoke Module" toggles.
  4. Real-time search/filter input.
  5. Unsaved changes confirmation dialog before role switching.
- **Option B**: Retain the existing horizontal tab layout, but fix styling and remapping bugs.

### Decision 6: Backend Security Hardening
- **Action Required**:
  - Add JWT authentication dependencies to `config_router.py` and `document_router.py`.
  - Add `@require_permission` annotations across the remaining 153 endpoints to ensure complete backend enforcement.
