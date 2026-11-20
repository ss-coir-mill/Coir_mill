# 05 — Orphaned Records Audit

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Production (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
**Audit Timestamp:** 2026-11-02T00:25:00+05:30  
**Scope:** Multi-Tenant Orphan Detection, Relational Integrity & Broken Foreign References  
**Mode:** READ-ONLY Non-Destructive Live Query Inspection  

---

## 1. Executive Summary

A comprehensive relational integrity audit was conducted across all multi-tenant entities (`organizations`, `companies`, `users`, `roles`, `user_roles`, `role_permissions`, `permissions`).

| Integrity Test | Entity Relationship | Detected Orphans | Severity | Operational Status |
| :--- | :--- | :---: | :---: | :--- |
| **Test 1: User Organization Pointers** | `users.organization_id` -> `organizations` | **15 records** | **High** | **15 users point to deleted Organization `1`** |
| **Test 2: User Company Pointers** | `users.company_id` -> `companies` | **0 records** | None | 100% valid |
| **Test 3: Company Organization Pointers**| `companies.organization_id` -> `organizations` | **0 records** | None | 100% valid |
| **Test 4: Role Organization Pointers** | `roles.organization_id` -> `organizations` | **0 records** | None | 100% valid |
| **Test 5: User-Role User Pointers** | `user_roles.user_id` -> `users` | **0 records** | None | 100% valid |
| **Test 6: User-Role Role Pointers** | `user_roles.role_id` -> `roles` | **0 records** | None | 100% valid |
| **Test 7: User-Role Company Pointers** | `user_roles.company_id` -> `companies` | **0 records** | None | 100% valid |
| **Test 8: User-Role Organization Pointers**| `user_roles.organization_id` -> `organizations`| **0 records** | None | 100% valid |
| **Test 9: Role-Permission Role Pointers**| `role_permissions.role_id` -> `roles` | **0 records** | None | 100% valid |
| **Test 10: Role-Permission Perm Pointers**| `role_permissions.permission_id` -> `permissions`| **0 records** | None | 100% valid |

---

## 2. Granular Investigation of the 15 Orphaned Users

### A. Record Manifest
The following **15 user records** in `users` possess an `organization_id = 1`, which does not exist in `organizations` (existing organizations in production are `1031: SS GROUP` and `99992: Test Isolation Org`):

| User ID | Username | Role Attribute | Assigned `organization_id` | Assigned `company_id` | Status | Profile Nature |
| :---: | :--- | :--- | :---: | :---: | :---: | :--- |
| **203** | `scope_user` | Staff | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **204** | `scope_org_admin` | OrgAdmin | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **205** | `inspector_alice` | Audit Inspector | **1 (ORPHAN)** | NULL | Inactive | Automated Test Artifact |
| **206** | `test_orgadmin_iso` | OrgAdmin | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **207** | `test_read_only_user` | ReadOnly | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **211** | `ro_lookup_user` | ReadOnly | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **212** | `custom_lookup_user` | User | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **213** | `granular_sys_admin` | SuperAdmin | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **214** | `granular_org_admin` | Granular Sales View Role | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **215** | `granular_co_user` | User | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **216** | `granular_sales_user` | User | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **217** | `granular_payroll_user`| User | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **218** | `granular_ledger_user` | User | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **219** | `granular_empty_user` | User | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |
| **224** | `read` | User | **1 (ORPHAN)** | NULL | Active | Automated Test Artifact |

### B. Root Cause Analysis
1. **Absence of Foreign Key Constraint on `users.organization_id`:**  
   As proven in Phase 3, `users.organization_id` lacks a database-level InnoDB Foreign Key referencing `organizations.organization_id`.
2. **Prior Organization Deletion Lifecycle:**  
   Organization `1` was created during earlier test or development phases and subsequently deleted. Because MySQL had no `ON DELETE CASCADE` or `ON DELETE SET NULL` constraint on `users.organization_id`, deleting Organization `1` left these 15 user records pointing to the nonexistent ID.
3. **Absence of Active User-Role Links for These Users:**  
   Inspection of `user_roles` confirmed that none of these 15 users have active entries in `user_roles`. They exist solely as inactive stub records in `users`.

---

## 3. Active Production Multi-Tenant State (Valid Records)

In contrast to the 15 test artifacts, all legitimate production operational accounts possess pristine multi-tenant integrity:

### Production Organizations (2):
- **ID 1031:** `SS GROUP` (`code="SS_GROUP"`, `is_active=1`) — Primary Production Organization
- **ID 99992:** `Test Isolation Org` (`code="ORG_TEST_ISO"`, `is_active=1`) — Automated Verification Tenant

### Production Companies (3):
- **ID 1031:** `SS COIR MILL` (`organization_id=1031`, `is_active=1`)
- **ID 1032:** `SS COIR SUBSTRATES` (`organization_id=1031`, `is_active=1`)
- **ID 99993:** `Test Isolation Company` (`organization_id=99992`, `is_active=1`)

### Production Users (4 Primary Accounts):
- **ID 1 (`admin`):** `role="SuperAdmin"`, `organization_id=1031`, `company_id=1031` (Global Administrator)
- **ID 130 (`saravanan`):** `role="OrgAdmin"`, `organization_id=1031`, `company_id=1032` (Organization Administrator)
- **ID 131 (`kuppusammy`):** `role="Supervisor"`, `organization_id=1031`, `company_id=1032`
- **ID 132 (`siva`):** `role="User"`, `organization_id=1031`, `company_id=1032`

### Active Structured User-Role Assignments (`user_roles`):
- `ur_id=2378`: User 1 -> Role 1 (`SuperAdmin`), Scope: Universal (`company_id=NULL`, `organization_id=NULL`)
- `ur_id=2935`: User 1 -> Role 1 (`SuperAdmin`), Scope: Company 1031
- `ur_id=4271`: User 130 -> Role 2 (`OrgAdmin`), Scope: Organization 1031 (`company_id=NULL`, `organization_id=1031`)
- `ur_id=4279`: User 130 -> Role 2 (`OrgAdmin`), Scope: Company 1032
- `ur_id=2385`: User 131 -> Role 361 (`Manager`), Scope: Company 1031, Org 1031
- `ur_id=2390`: User 131 -> Role 362 (`Supervisor`), Scope: Company 1032, Org 1031
- `ur_id=2389`: User 132 -> Role 362 (`Supervisor`), Scope: Company 1031, Org 1031
- `ur_id=2391`: User 132 -> Role 361 (`Manager`), Scope: Company 1032, Org 1031

---

## 4. Remediation Strategy for Orphaned Records

1. **Safety Rule:** No production records will be deleted during this audit phase.
2. **Reconciliation Action (Scheduled for Phase 9 Cleanup Migration):**
   - Option A: If users 203–224 are confirmed deprecated test stubs, delete them cleanly during migration after user approval:
     ```sql
     DELETE FROM users WHERE organization_id = 1;
     ```
   - Option B: If any account must be preserved, detach by updating:
     ```sql
     UPDATE users SET organization_id = NULL WHERE organization_id = 1;
     ```
3. **Database Prevention:** Once reconciled, apply foreign key constraint `fk_users_organization` to guarantee that MySQL engine enforces foreign key integrity permanently.

