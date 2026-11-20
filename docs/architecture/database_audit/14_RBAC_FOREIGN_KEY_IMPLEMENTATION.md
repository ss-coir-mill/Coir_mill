# 14 - SS Coir Account Manager: RBAC Foreign Key Implementation Report

## 1. Executive Summary

Prior to this implementation, the multi-tenant architecture lacked database-level referential integrity between the core tenant table `organizations` and the user/role mapping tables (`users`, `user_roles`). Consequently, tenant deletion or role assignments could leave dangling or orphaned records in the production database.

Alembic migration revision `b8c4e2a1d7f0` was created and successfully executed against the Hostinger Cloud MySQL database, enforcing:
1. `users.organization_id` -> `organizations.organization_id` (`ON DELETE SET NULL`)
2. `user_roles.organization_id` -> `organizations.organization_id` (`ON DELETE CASCADE`)
3. `user_roles` unique constraint on `(company_id, user_id, role_id)` (`uq_user_company_role`)
4. Synchronized SQLAlchemy models in `backend/models.py`.

---

## 2. Constraints Applied & Schema Definition

### 1. `users` Table Foreign Key
- **Constraint Name**: `fk_users_organization`
- **Source Column**: `users.organization_id` (Nullable INT)
- **Target Column**: `organizations.organization_id` (Primary Key INT)
- **On Delete Action**: `SET NULL`
- **Architectural Rationale**: Global administrators and platform-level users must not be destroyed if an individual organization is deleted. Setting `organization_id = NULL` cleanly detaches the user account while retaining user credentials and activity audit history.

### 2. `user_roles` Table Foreign Key
- **Constraint Name**: `fk_ur_organization`
- **Source Column**: `user_roles.organization_id` (Nullable INT)
- **Target Column**: `organizations.organization_id` (Primary Key INT)
- **On Delete Action**: `CASCADE`
- **Architectural Rationale**: Organization-level user permissions have no meaning if the organization ceases to exist. MySQL InnoDB engine automatically cleans up the junction row upon parent deletion, completely preventing orphaned role assignments.

### 3. `user_roles` Uniqueness
- **Constraint Name**: `uq_user_company_role`
- **Columns**: `(company_id, user_id, role_id)`
- **Architectural Rationale**: Ensures that a user cannot be given duplicate assignments of the same role within a company context.

---

## 3. Migration Verification

### Alembic Migration Details:
- **Revision ID**: `b8c4e2a1d7f0`
- **Previous Head**: `f5a1d7b8e9c2`
- **Migration Script**: `backend/alembic/versions/b8c4e2a1d7f0_enforce_rbac_org_foreign_keys.py`

### Production MySQL Validation:
Query executed against `information_schema.key_column_usage`:
```sql
SELECT table_name, constraint_name, column_name, referenced_table_name, referenced_column_name
FROM information_schema.key_column_usage
WHERE table_schema = DATABASE()
  AND constraint_name IN ('fk_users_organization', 'fk_ur_organization');
```

**Result:**
- `fk_users_organization`: `users(organization_id)` -> `organizations(organization_id)` [VERIFIED ACTIVE]
- `fk_ur_organization`: `user_roles(organization_id)` -> `organizations(organization_id)` [VERIFIED ACTIVE]
- Alembic Head: `b8c4e2a1d7f0` [CONFIRMED]

