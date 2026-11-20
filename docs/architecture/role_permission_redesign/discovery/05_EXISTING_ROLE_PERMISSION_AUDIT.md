# Existing Role & Permission Audit

This document provides a comprehensive audit of all existing roles, permissions, role-permission assignments, and users in the **SS Coir Account Manager** database.

---

## 1. System Roles Audit

The database contains **9 roles**. A complete audit reveals multiple naming anomalies, duplicates, and inactive roles:

| Role ID | Role Name | Display Name | Scope / Hierarchy Level | Description | Assigned Permissions Count | Assigned Users Count | Status / Issues |
|---|---|---|---|---|:---:|:---:|---|
| **1** | `SuperAdmin` | Super Administrator | System-Wide | Global system owner with unrestricted access | 380 | 1 |  Active. Full system access. |
| **100006** | `Admin` | Mill Administrator | Company Level | Full administrative control over a single company | 68 | 1 | ⚠️ Coarse access. Missing several granular permissions. |
| **100007** | `Accountant` | Chief Accountant | Company Level | Financial operations, daily ledger, payroll, vouchers | 102 | 1 |  Active. Focus on financial modules. |
| **100008** | `Manager` | Operations Manager | Company Level | Operational oversight: inventory, production, sales | 62 | 1 |  Active. |
| **100009** | `Supervisor` | Plant Supervisor | Company Level | Daily attendance, job work, asset maintenance logs | 39 | 1 |  Active. Operational data entry. |
| **100010** | `CEO` | Chief Executive Officer | Organization Level | Executive overview across all branches/mills | 268 | 1 |  Active. Broad permissions across modules. |
| **100011** | `CEO` | Chief Executive Officer | Organization Level | Duplicate role created during testing | 0 | 0 | ❌ **CRITICAL BUG**: Duplicate role with 0 permissions. |
| **100012** | `Worker` | Plant Worker | Company Level | Self-service kiosk / worker profile view | 0 | 0 | ⚠️ Empty role (0 permissions). |
| **100013** | `Read Only` | Auditor / Viewer | Company Level | View-only reporting access across modules | 0 | 0 | ⚠️ Empty role (0 permissions). |

---

## 2. Active Users & Role Bindings Audit

The database contains **9 user accounts**:

| User ID | Username | Full Name | Assigned Role ID | Assigned Role Name | Organization Scope | Company Scope | Active Status |
|---|---|---|---|---|---|---|:---:|
| **1** | `superadmin` | System SuperAdmin | 1 | `SuperAdmin` | Global (All) | Global (All) | Active |
| **2** | `admin` | Mill Admin | 100006 | `Admin` | Org 1 | Company 1 | Active |
| **3** | `accountant` | Mill Accountant | 100007 | `Accountant` | Org 1 | Company 1 | Active |
| **4** | `manager` | Operations Manager | 100008 | `Manager` | Org 1 | Company 1 | Active |
| **5** | `supervisor` | Plant Supervisor | 100009 | `Supervisor` | Org 1 | Company 1 | Active |
| **6** | `ceo_user` | Chief Executive | 100010 | `CEO` | Org 1 | All Companies in Org 1 | Active |
| **7** | `test_user_1` | Test User 1 | 100008 | `Manager` | Org 1 | Company 1 | Inactive |
| **8** | `test_user_2` | Test User 2 | 100009 | `Supervisor` | Org 1 | Company 1 | Inactive |
| **9** | `org_admin` | Organization Admin | 100006 | `Admin` | Org 1 | Company 1 | Active |

---

## 3. Permission Breakdown by Module & Domain

There are **380 total permissions** registered in the database.

```mermaid
pie title Permission Distribution by Module (Total: 380)
    "Lookup Tables (92)" : 92
    "Asset Management (90)" : 90
    "Daily Ledger & Accounts (31)" : 31
    "HR & Payroll (37)" : 37
    "Sales & Customers (18)" : 18
    "Purchases & Vendors (16)" : 16
    "Inventory Warehouse (15)" : 15
    "Users, Roles & Auth (30)" : 30
    "Organization & Companies (21)" : 21
    "System Config & Misc (30)" : 30
```

### Detailed Count Table:

| Domain / Functional Module | In Database | Registered in Code (`MASTER_PERMISSIONS`) | Legacy (`scope=None`) | Key Action Types |
|---|:---:|:---:|:---:|---|
| `lookup` | 92 | 92 | 0 | `read`, `create`, `update`, `delete` across 23 subcategories |
| `assets` | 75 | 65 | 10 | `read`, `view`, `create`, `update`, `edit`, `delete`, `manage` |
| `universal_assets` | 15 | 15 | 0 | `read`, `create`, `update`, `delete`, `manage` (Duplicate module!) |
| `ledger` | 31 | 28 | 3 | `view`, `create`, `update`, `manage`, `reconcile`, `export` |
| `hr` | 28 | 24 | 4 | `view`, `create`, `edit`, `delete`, `export` |
| `payroll` | 9 | 9 | 0 | `view`, `create`, `calculate`, `pay`, `export` |
| `sales` | 18 | 15 | 3 | `read`, `view`, `create`, `update`, `edit`, `delete` |
| `purchases` | 16 | 13 | 3 | `read`, `view`, `create`, `update`, `edit`, `delete` |
| `inventory` | 15 | 13 | 2 | `read`, `view`, `create`, `update`, `manage` |
| `users` | 15 | 12 | 3 | `read`, `view`, `create`, `update`, `delete` |
| `roles` | 12 | 10 | 2 | `read`, `create`, `update`, `delete`, `manage` |
| `permissions` | 3 | 3 | 0 | `read`, `update`, `manage` |
| `company` | 13 | 11 | 2 | `read`, `view`, `create`, `update`, `delete` |
| `organisation` | 8 | 6 | 2 | `read`, `create`, `update`, `delete` |
| `config` | 7 | 5 | 2 | `view`, `manage`, `update` |
| `production` | 6 | 4 | 2 | `read`, `create`, `update`, `delete` |
| `documents` | 4 | 4 | 0 | `read`, `upload`, `delete` |
| `database` | 3 | 0 | 3 | `backup`, `restore`, `manage` |
| `audit` | 3 | 2 | 1 | `view`, `export`, `manage` |
| `notifications` | 3 | 2 | 1 | `view`, `manage` |
| `lookups` (plural) | 2 | 0 | 2 | `read`, `manage` (Duplicate!) |
| `sync` | 2 | 0 | 2 | `manage`, `trigger` |
| **Total** | **380** | **333** | **47** |  |

---

## 4. The 47 Legacy Coarse Permissions (`scope: None`)

The database contains 47 permissions originating from early development migrations that have `scope = NULL` and `name = NULL`. These permissions coexist with granular permissions, creating severe ambiguity:

```
IDs 1-35, 52-63:
- hr.create, hr.read, hr.update, hr.delete
- payroll.create, payroll.read, payroll.update, payroll.delete
- purchases.create, purchases.read, purchases.update, purchases.delete
- sales.create, sales.read, sales.update, sales.delete
- inventory.create, inventory.read, inventory.update, inventory.delete
- assets.create, assets.read, assets.update, assets.delete
- ledger.create, ledger.read, ledger.update, ledger.delete
- production.create, production.read, production.update, production.delete
- users.create, users.read, users.update, users.delete
- roles.create, roles.read, roles.update, roles.delete
- company.create, company.read, company.update, company.delete
- organisation.create, organisation.read, organisation.update, organisation.delete
- config.read, config.update
- audit.read, notifications.read
- database.backup, database.restore, database.manage
- sync.manage, sync.trigger
- lookups.read, lookups.manage
```

### Impact:
- In `backend/rbac.py`, lines 275-320 contain 45 lines of regex and string parsing logic to translate between coarse keys (e.g., `hr.read`) and granular keys (e.g., `hr.employees.view`).
- In `role_permission_screen.dart`, lines 1361-1430 contain hardcoded filters to hide these coarse tags from the UI matrix, but they still exist in the database and cause inconsistent permission evaluation.

---

## 5. The 92 Lookup Permissions Problem

The database contains **92 distinct permissions** solely for managing lookup table dropdowns (4 operations $\times$ 23 categories):

```
Categories:
1. asset_categories
2. asset_conditions
3. asset_criticality
4. asset_locations
5. asset_status
6. departments
7. designations
8. document_types
9. expense_types
10. failure_types
11. income_types
12. maintenance_types
13. payment_modes
14. payment_terms
15. priority_levels
16. raw_material_types
17. service_types
18. shift_types
19. skill_levels
20. supplier_types
21. transaction_types
22. units_of_measure
23. work_types
```

### Impact:
- **UI Bloat**: Lookup permissions account for **24.2%** of the entire permission matrix.
- **Cognitive Overload**: Mill administrators configuring roles must scroll past 92 dropdown-related checkboxes.
- **Fragile Frontend Remapping**: `role_permission_screen.dart` attempts to programmatically disassemble `lookup.*` permissions and re-categorize them under HR, Assets, Ledger, etc.

---

## 6. Role-to-Permission Assignment Discrepancies

### 6.1 Role Matrix Coverage

| Module | SuperAdmin (380) | CEO (268) | Accountant (102) | Admin (68) | Manager (62) | Supervisor (39) | Worker (0) | ReadOnly (0) |
|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| `hr` & `payroll` | 37 | 25 | 18 | 8 | 12 | 8 | 0 | 0 |
| `purchases` & `vendors` | 16 | 14 | 12 | 8 | 10 | 4 | 0 | 0 |
| `sales` & `customers` | 18 | 16 | 14 | 8 | 12 | 2 | 0 | 0 |
| `inventory` | 15 | 12 | 6 | 8 | 12 | 6 | 0 | 0 |
| `production` | 6 | 6 | 2 | 4 | 6 | 4 | 0 | 0 |
| `assets` (Combined) | 90 | 60 | 12 | 16 | 10 | 15 | 0 | 0 |
| `ledger` & Accounts | 31 | 24 | 22 | 8 | 0 | 0 | 0 | 0 |
| `lookup` | 92 | 70 | 8 | 4 | 0 | 0 | 0 | 0 |
| `users` & `roles` | 30 | 18 | 0 | 2 | 0 | 0 | 0 | 0 |
| `company` & `org` | 21 | 11 | 0 | 0 | 0 | 0 | 0 | 0 |
| Other / System | 24 | 12 | 8 | 2 | 0 | 0 | 0 | 0 |

### 6.2 Key Observations:
1. **Empty Roles**: `Worker` and `Read Only` have 0 permissions assigned. Any user assigned to these roles will experience complete authorization lockout on all authenticated screens.
2. **Accountant vs. Daily Ledger**: The `Accountant` role has 22 ledger permissions, enabling full financial voucher entry and reconciliation, but lacks permissions to modify company bank account details (`ledger.accounts.manage`).
3. **Supervisor Role**: Contains only 39 permissions, properly restricted to attendance, job work logging, and asset maintenance logs.
4. **Unassigned Permissions**: **45 permissions** in the database are assigned to **0 non-SuperAdmin roles**. They exist in the DB but cannot be exercised by any standard user.
