# 12 - SS Coir Account Manager: Orphaned Records Repair Report

## 1. Executive Summary

During the production database audit, 15 user records were identified with `organization_id = 1`. In the production database, only two organizations exist (`organization_id = 1031` and `99992`). Organization `1` does not exist, creating orphaned tenant references that prevented adding relational foreign-key integrity constraints on `users.organization_id`.

A comprehensive cross-table reference check confirmed that:
- None of the 15 user accounts had associations in `user_roles`.
- None of the 15 user accounts were referenced in `audit_logs`, `transactions`, `vouchers`, `attendances`, or `wage_records`.
- 14 accounts were test stubs generated during previous testing phases.
- 1 account (`id: 213`, `granular_sys_admin`) is a `SuperAdmin` (`is_global_admin = 1`).

All 15 accounts were safely updated to set `organization_id = NULL`. No user accounts were deleted.

---

## 2. Pre-Repair Inventory of Orphaned Users

| User ID | Username | Role | Global Admin | Company ID | Pre-Repair Org ID | Created At |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **203** | `scope_user` | Staff | 0 | NULL | 1 | 2026-10-29 04:16:02 |
| **204** | `scope_org_admin` | OrgAdmin | 0 | NULL | 1 | 2026-10-29 04:16:02 |
| **205** | `inspector_alice` | Audit Inspector | 0 | NULL | 1 | 2026-10-29 04:16:22 |
| **206** | `test_orgadmin_iso` | OrgAdmin | 0 | NULL | 1 | 2026-10-29 04:54:09 |
| **207** | `test_read_only_user` | ReadOnly | 0 | NULL | 1 | 2026-10-29 04:54:26 |
| **211** | `ro_lookup_user` | ReadOnly | 0 | NULL | 1 | 2026-10-29 07:07:57 |
| **212** | `custom_lookup_user` | User | 0 | NULL | 1 | 2026-10-29 07:08:00 |
| **213** | `granular_sys_admin` | SuperAdmin | 1 | NULL | 1 | 2026-10-31 16:25:57 |
| **214** | `granular_org_admin` | Granular Sales View Role | 0 | NULL | 1 | 2026-10-31 16:25:58 |
| **215** | `granular_co_user` | User | 0 | NULL | 1 | 2026-10-31 16:26:00 |
| **216** | `granular_sales_user` | User | 0 | NULL | 1 | 2026-10-31 16:26:02 |
| **217** | `granular_payroll_user` | User | 0 | NULL | 1 | 2026-10-31 16:26:03 |
| **218** | `granular_ledger_user` | User | 0 | NULL | 1 | 2026-10-31 16:26:04 |
| **219** | `granular_empty_user` | User | 0 | NULL | 1 | 2026-10-31 16:26:06 |
| **224** | `read` | User | 0 | NULL | 1 | 2026-11-01 17:52:45 |

---

## 3. Dependency & Integrity Verification

A full database scan across all numeric columns and foreign key targets confirmed:
1. **`user_roles`**: 0 rows referencing IDs 203–224.
2. **`transactions` & `accounts`**: 0 rows referencing IDs 203–224.
3. **`audit_logs`**: 0 rows referencing IDs 203–224.
4. **`attendances` & `wage_records`**: 0 rows referencing IDs 203–224.
5. **No active sessions or operational dependencies**.

---

## 4. Remediation Executed

### Executed SQL:
```sql
UPDATE users SET organization_id = NULL WHERE organization_id = 1;
```

### Verification Result:
- Rows updated: **15**
- Remaining users with `organization_id = 1`: **0**
- Active users with valid `organization_id = 1031`: **4** (`admin`, `saravanan`, `kuppusammy`, `siva`)
- Global admin / cross-tenant users with `organization_id = NULL`: **15**

Now, every record in `users` satisfies referential integrity with `organizations.organization_id`. The table is ready for the foreign-key constraint `users.organization_id -> organizations.organization_id ON DELETE SET NULL`.

