# 03 — Missing Tables and Columns Audit

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Production (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
**Audit Timestamp:** 2026-11-02T00:20:00+05:30  
**Scope:** Structural Deficiency, Missing Constraints, and Omitted Database Objects  
**Mode:** READ-ONLY Non-Destructive Inspection  

---

## 1. Executive Summary

| Category | Count Detected | Severity | Operational Status |
| :--- | :---: | :---: | :--- |
| **Missing Tables (Required by Code)** | **0** | None | All 71 tables mapped in `models.py` exist in Hostinger MySQL. |
| **Missing Columns (Required by Code)** | **0** | None | All model attributes exist in corresponding MySQL tables. |
| **Missing Foreign Key Constraints** | **6** | Medium / High | Tenant columns missing foreign key constraints allow orphan drift. |
| **Missing Performance Indexes** | **4** | Low / Medium | Tenant lookup columns missing composite indexes. |
| **Missing Unique Constraints** | **2** | Medium | Potential duplicate user-role or company assignments. |

---

## 2. Table and Column Existence Audit

### A. Missing Tables Audit
- **Expected Tables:** 71 functional tables defined in `backend/models.py`.
- **Actual Tables Present:** 73 base tables + 1 view in MySQL.
- **Deficit:** **0 Missing Tables**.  
  Every core operational domain (Universal Asset Management, HR, Payroll, Production, GST Invoices, Central Transaction Ledger, Accounting Accounts, Master Lookups, and Notifications) possesses complete backing physical tables in the production database.

### B. Missing Columns Audit
- Detailed inspection of all 70 shared tables confirmed that **every column declared in SQLAlchemy models exists in the live database**.
- No runtime `OperationalError: (1054, "Unknown column ...")` will occur when executing standard SQLAlchemy ORM queries against current model declarations.

---

## 3. Missing Foreign Key Constraints Audit

While physical tables and columns exist, several critical multi-tenant relationships lack InnoDB Foreign Key constraints at the database engine level. This explains how orphaned records (such as the 15 orphaned user profiles referencing `organization_id = 1`) were able to persist without database-level rejection.

### Detailed Deficiencies Identified:

#### 1. `users.organization_id` -> `organizations.organization_id` (CRITICAL GAP)
- **Current State:** `users.organization_id` is an unconstrained `int(11) NULL`.
- **Risk:** When an organization is deleted, MySQL does not enforce integrity or cascade detachment/deletion on `users`. Users can retain deleted organization IDs indefinitely.
- **Evidence:** 15 user records currently have `organization_id = 1`, while Organization `1` does not exist in `organizations`.
- **Recommendation:** Add foreign key constraint:
  ```sql
  ALTER TABLE users 
  ADD CONSTRAINT fk_users_organization 
  FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) 
  ON DELETE SET NULL;
  ```

#### 2. `user_roles.organization_id` -> `organizations.organization_id` (HIGH GAP)
- **Current State:** `user_roles.organization_id` is an indexed `int(11) NULL`, but has no foreign key constraint.
- **Risk:** User-role assignments for organization-level roles can survive organization deletion.
- **Recommendation:** Add foreign key constraint:
  ```sql
  ALTER TABLE user_roles 
  ADD CONSTRAINT fk_ur_organization 
  FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) 
  ON DELETE CASCADE;
  ```

#### 3. `asset_types.organization_id` -> `organizations.organization_id`
- **Current State:** `asset_types` has FK `fk_asset_types_company` to `companies.id`, but no FK for `organization_id`.
- **Risk:** Organization-level asset templates can become orphaned.
- **Recommendation:** Add foreign key constraint `ON DELETE CASCADE`.

#### 4. `asset_lookup_fields.organization_id` -> `organizations.organization_id`
- **Current State:** Lacks foreign key constraint.
- **Risk:** Custom library lookup definitions can outlive owning organizations.
- **Recommendation:** Add foreign key constraint `ON DELETE CASCADE`.

#### 5. `universal_assets.organization_id` -> `organizations.organization_id`
- **Current State:** Lacks foreign key constraint.
- **Risk:** Inconsistency between asset company ownership and organization ownership.
- **Recommendation:** Add foreign key constraint `ON DELETE CASCADE`.

#### 6. `app_configurations.organisation_id` -> `organizations.organization_id`
- **Current State:** Column is unconstrained.
- **Risk:** Configuration key-value pairs persist after organization deletion.
- **Recommendation:** Add foreign key constraint `ON DELETE CASCADE`.

---

## 4. Missing Unique Constraints Audit

1. **`user_roles` Unique Triad Constraint:**
   - *Current State:* `user_roles` has individual indexes on `user_id`, `role_id`, and `company_id`, but lacks a unique composite constraint across `(user_id, role_id, company_id)`.
   - *Risk:* A user can be assigned the exact same role multiple times within the same company.
   - *Recommendation:*
     ```sql
     ALTER TABLE user_roles 
     ADD CONSTRAINT uq_user_role_company 
     UNIQUE (user_id, role_id, company_id);
     ```

2. **`roles` Scope & Name Constraint:**
   - *Current State:* `roles` has a unique constraint on `code`, but lacks a composite unique constraint on `(organization_id, name)` for custom roles.
   - *Risk:* Multiple custom roles with identical names could be created under the same organization.
   - *Recommendation:* Add composite unique index `(organization_id, name)`.

---

## 5. Actionable Roadmap & Priority Matrix

| Item | Architectural Target | Priority | Prerequisite | Safe Execution Path |
| :--- | :--- | :---: | :--- | :--- |
| **FK 1** | `users.organization_id` -> `organizations` | **P1 (High)** | Reconcile the 15 orphaned user records | Execute only after Phase 5 orphan resolution |
| **FK 2** | `user_roles.organization_id` -> `organizations` | **P1 (High)** | Clean any invalid user_role org pointers | Immediate candidate during cleanup migration |
| **FK 3–6**| Asset & Configuration Organization FKs | **P2 (Medium)**| None (all existing org_ids are valid) | Standard Alembic migration |
| **UQ 1** | `user_roles(user_id, role_id, company_id)` | **P2 (Medium)**| Verify no duplicate active assignments exist | Standard Alembic migration |

