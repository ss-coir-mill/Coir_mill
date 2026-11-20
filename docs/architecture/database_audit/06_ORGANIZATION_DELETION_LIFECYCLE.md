# 06 — Organization Deletion Lifecycle & RBAC Integrity

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Production (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
**Audit Timestamp:** 2026-11-02T00:28:00+05:30  
**Scope:** Deletion Lifecycle, Cascade Safety, Orphan Prevention & Role Retention Analysis  
**Mode:** READ-ONLY Non-Destructive Architectural Audit  

---

## 1. Problem Statement & Audit Findings

The user request highlights a critical lifecycle vulnerability:  
> *"When an organization is deleted, associated user-role assignments still remain in the database."*

### Investigation Summary:
Our live code and database audit revealed the exact technical reasons why deleted organizations historically left orphaned records:

1. **Missing Database-Level Foreign Key Constraints:**  
   `users.organization_id` and `user_roles.organization_id` have no InnoDB foreign keys referencing `organizations(organization_id)`. When an organization row was removed, MySQL performed no automatic cascade or nullification.
2. **Use of `SET FOREIGN_KEY_CHECKS = 0` in Backend Deletion:**  
   In `backend/routers/organisation_router.py`, `delete_organisation` executes `SET FOREIGN_KEY_CHECKS = 0`. If any SQL statement failed during deletion or if an unhandled entity type existed, execution halted without relational constraints preventing partial orphan drift.
3. **Selective User Deletion Logic:**  
   The backend deletion endpoint attempts to protect SuperAdmins and SystemAdmins by filtering `WHERE role NOT IN ('SuperAdmin', 'SystemAdmin')`. However, if custom roles (e.g. `Staff`, `User`, `Audit Inspector`) were assigned to users with `organization_id = oid`, any user not matching the cascade criteria remained with a dangling `organization_id`.
4. **Historical Hard Deletes vs. Soft Deletion:**  
   Earlier administrative scripts performed direct SQL `DELETE FROM organizations WHERE id = ...` without cascading to `user_roles`, `role_permissions`, or `users`.

---

## 2. Analysis of the Complete Entity Relationship Web

The relationship across multi-tenant RBAC tables is structured as follows:

```
                  ┌──────────────────────┐
                  │    organizations     │
                  │ (organization_id PK) │
                  └──────────┬───────────┘
                             │
            ┌────────────────┼────────────────┬────────────────┐
            ▼                ▼                ▼                ▼
     ┌─────────────┐  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐
     │  companies  │  │    roles    │  │  user_roles │  │    users    │
     │   (id PK)   │  │   (id PK)   │  │ (ur_id PK)  │  │   (id PK)   │
     └──────┬──────┘  └──────┬──────┘  └──────┬──────┘  └─────────────┘
            │                │                │
            │                ▼                │
            │        ┌───────────────┐        │
            │        │role_permission│        │
            │        └───────────────┘        │
            │                                 │
            └─────────────────────────────────┘
```

### Critical Rules Defined for Production RBAC:
1. **Organization-Level Roles:**
   - Must have `scope = 'organisation'`.
   - `organization_id` identifies the owning organization.
   - `company_id` must remain `NULL`.
2. **Company-Level Roles:**
   - Must have `scope = 'company'`.
   - Must belong to a valid `organization_id` and be assigned to users with explicit `company_id`.
   - Must never be accessible from unrelated organizations or companies.
3. **User-Role Assignments (`user_roles`):**
   - Must reference a valid `user_id` and `role_id`.
   - Must never reference deleted organizations or invalid companies.
4. **System-Level Roles (`SuperAdmin`):**
   - Must have `scope = 'system'` and `is_system_role = 1`.
   - `organization_id` and `company_id` are `NULL`.
   - Must **NEVER** be deleted or mutated during an organization or company deletion lifecycle.

---

## 3. Recommended Dependency-Aware Organization Deletion Lifecycle

To guarantee 100% zero-orphan deletion, the deletion process must follow an atomic, 7-step transactional pipeline:

```
[Step 1: Pre-flight Audit & Financial Check]
  │  Verify whether organization has active General Ledger transactions or unpaid vouchers.
  │  If transactions exist -> Require explicit administrator override or block deletion.
  ▼
[Step 2: Detach Shared & Global Administrators]
  │  UPDATE users SET organization_id = NULL 
  │  WHERE organization_id = :oid AND (is_global_admin = 1 OR role = 'SuperAdmin');
  ▼
[Step 3: Revoke All Dependent User-Role Assignments]
  │  DELETE FROM user_roles 
  │  WHERE organization_id = :oid 
  │     OR company_id IN (SELECT id FROM companies WHERE organization_id = :oid)
  │     OR role_id IN (SELECT id FROM roles WHERE organization_id = :oid);
  ▼
[Step 4: Cascade Delete Company Operational Data Suites]
  │  Execute child-to-parent deletion for every company under the organization:
  │  (Maintenance bill particulars -> Records -> Asset Field Values -> Assets -> Companies).
  ▼
[Step 5: Cascade Delete Org-Scoped Roles & Permissions]
  │  DELETE FROM role_permissions WHERE role_id IN (SELECT id FROM roles WHERE organization_id = :oid);
  │  DELETE FROM roles WHERE organization_id = :oid;
  ▼
[Step 6: Handle Organization Users]
  │  DELETE FROM users WHERE organization_id = :oid AND is_global_admin = 0;
  ▼
[Step 7: Final Organization Deletion & Audit Logging]
  │  DELETE FROM organizations WHERE organization_id = :oid;
  │  Commit transaction & emit immutable audit log.
```

---

## 4. Evaluation of Deletion Strategies

| Strategy | Suitability for Organizations | Suitability for Companies | Evaluation & Justification |
| :--- | :---: | :---: | :--- |
| **InnoDB `ON DELETE CASCADE`** | **Recommended for UserRoles & Roles** | **Recommended for Child Tables** | Guarantees MySQL engine cleans up child junction rows even if application crashes. |
| **InnoDB `ON DELETE RESTRICT`** | **Recommended for Financial Ledger** | **Recommended for Central Ledger** | Prevents accidental deletion of organizations with existing financial ledger transactions (`transactions`). |
| **InnoDB `ON DELETE SET NULL`** | **Recommended for `users.org_id`** | **Recommended for `users.company_id`** | Preserves global user accounts while cleanly severing connection to deleted tenant. |
| **Soft Deletion (`is_active = 0`)** | **Highly Recommended as Primary UX** | **Highly Recommended as Primary UX** | Marks organization inactive; hides from dropdowns; retains full audit trail and financial history. |

---

## 5. Architectural Recommendations

1. **Adopt Soft Deletion as the Default Operation:**  
   In `organisation_router.py`, the primary UI "Delete Organization" action should set `is_active = 0` (Soft Deletion). This immediately revokes access for all organization users while keeping financial vouchers intact for statutory tax audits.
2. **Hard Deletion (Purge) as an Explicit Restricted Operation:**  
   Hard purge must only be accessible to SuperAdmins on empty organizations (organizations with 0 companies or 0 transactions).
3. **Database Constraint Enforcement:**  
   Add the missing foreign keys (`fk_users_organization`, `fk_ur_organization`) with appropriate cascade/set null rules.

