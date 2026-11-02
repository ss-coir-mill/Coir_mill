# 13 - SS Coir Account Manager: Organization Deletion Lifecycle Implementation

## 1. Executive Summary

Historically, deleting an organisation risked leaving dangling user roles, unlinked child records, or accidental deletion of financial records. Crucially, previous versions executed `SET FOREIGN_KEY_CHECKS = 0`, bypassing MySQL referential integrity safeguards and risking orphaned tenant data.

The organization deletion lifecycle has been refactored in `backend/routers/organisation_router.py`:
1. **Foreign Key Integrity Preserved**: Completely eliminated `SET FOREIGN_KEY_CHECKS = 0` / `1`. All cascade operations execute in strict leaf-to-root (child-to-parent) order.
2. **Soft Deletion by Default (`hard_delete=False`)**: The primary DELETE endpoint now performs non-destructive soft deletion (`is_active = False`, `status = 'Inactive'`). Organization-level user roles are immediately deactivated, preventing user access while preserving complete financial and audit records.
3. **Protected Hard Purge (`hard_delete=True`)**: Permanent deletion is strictly restricted to `SuperAdmin` users. A pre-flight validation blocks hard purging if any financial ledger transactions or accounts exist under the organization's companies.
4. **Clean Detachment of Global Admins**: When an organization is deleted, global and system admins (`is_global_admin = 1` or `role = 'SuperAdmin'`) have their `organization_id` set to `NULL` rather than being deleted.

---

## 2. Refactored Architecture & Deletion Flow

```
DELETE /organisations/{org_id}?hard_delete=false
   │
   ├──> Authenticate caller (Requires Admin / SuperAdmin)
   │
   ├──> If hard_delete == False (DEFAULT):
   │     ├── Set org.is_active = False, org.status = 'Inactive'
   │     ├── Set comp.is_active = False, comp.status = 'Inactive' for all child companies
   │     ├── Deactivate user roles: UPDATE user_roles SET is_active = 0 WHERE organization_id = :oid
   │     ├── Emit Audit Log: action="SOFT_DELETE_ORGANISATION"
   │     └── Return 200 OK (soft_deleted: true)
   │
   └──> If hard_delete == True:
         ├── Enforce SuperAdmin only (raise 403 Forbidden if not)
         ├── Pre-flight check:
         │     SELECT COUNT(*) FROM transactions WHERE company_id IN (:cids)
         │     SELECT COUNT(*) FROM accounts WHERE company_id IN (:cids)
         │     --> If count > 0: Raise 400 Bad Request (Financial records must be preserved)
         ├── Cascade delete child companies in strict dependency order:
         │     user_roles -> users (non-system) -> universal assets & field values -> 
         │     HR/payroll -> GST invoices -> inventory -> expenses -> transactions/accounts -> 
         │     company roles -> company record
         ├── Delete org-level asset types & field definitions
         ├── Delete org-level user_roles & roles
         ├── Detach global admins (SET organization_id = NULL)
         ├── Delete non-global org users
         ├── Delete from base table `organizations WHERE organization_id = :oid`
         ├── Emit Audit Log: action="HARD_DELETE_ORGANISATION"
         └── Return 200 OK (soft_deleted: false)
```

---

## 3. Verification & Safety Guarantees

- **No Foreign Key Disabling**: MySQL enforces constraints on all deletion statements; any relational conflict immediately aborts and rolls back the transaction.
- **SQL View Protection**: Deletes target base table `organizations` rather than legacy SQL view `organisations`.
- **Financial Protection**: Active financial ledgers (`transactions`, `accounts`) can never be destroyed through routine organization management.

