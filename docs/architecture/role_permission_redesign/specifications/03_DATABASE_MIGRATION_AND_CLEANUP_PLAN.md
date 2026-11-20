# Phase 2: Database Migration & Cleanup Specification

This specification provides the step-by-step, zero-downtime database migration plan to transition the **SS Coir Account Manager** database from the 380 fragmented permissions to the new 78-permission catalog.

---

## 1. Migration Goals & Invariants

1. **Zero Data Loss**: Existing user accounts, historical daily ledger vouchers, and company relationships will remain untouched.
2. **Atomic Execution**: All permission re-indexing, role assignment updates, and table cleanups execute inside a single transactional database block.
3. **Rollback Safety**: An automated pre-migration backup will be generated immediately before migration.
4. **Idempotency**: Running the migration script multiple times must yield the exact same clean state without duplicate key errors.

---

## 2. Step-by-Step Migration Phases

```mermaid
flowchart TD
    M1[Phase A: Automated Database Backup] --> M2[Phase B: Duplicate Role Purge<br/>Delete duplicate CEO ID 100011]
    M2 --> M3[Phase C: Insert 78 New Clean Permissions]
    M3 --> M4[Phase D: Migrate Existing Role Permissions<br/>Map legacy IDs to new permission IDs]
    M4 --> M5[Phase E: Seed Standard Default Role Presets<br/>SuperAdmin, CEO, Admin, Accountant, etc.]
    M5 --> F6[Phase F: Purge 380 Old Permissions<br/>Drop deprecated lookup and legacy keys]
    F6 --> M7[Phase G: Verification & Constraint Validation]
```

---

## 3. Legacy-to-New Permission Mapping Rules

The migration script uses the following mapping dictionary to translate historical user permissions into the new clean schema:

| Legacy / Deprecated Permission Patterns | Maps Directly To New Permission |
|---|---|
| `hr.employees.view`, `hr.employees.view_sensitive`, `hr.read` | `hr.employees.view` |
| `hr.employees.create`, `hr.create` | `hr.employees.create` |
| `hr.employees.edit`, `hr.employees.update`, `hr.update` | `hr.employees.edit` |
| `hr.employees.delete`, `hr.delete` | `hr.employees.delete` |
| `hr.attendance.view`, `hr.attendance.read` | `hr.attendance.view` |
| `hr.attendance.create`, `hr.attendance.mark`, `hr.attendance.edit` | `hr.attendance.mark` |
| `hr.job_work.*` | `hr.job_work.manage` |
| `hr.advances.*` | `hr.advances.manage` |
| `payroll.view`, `hr.payroll.view`, `payroll.read` | `hr.payroll.view` |
| `payroll.calculate`, `hr.payroll.calculate` | `hr.payroll.calculate` |
| `payroll.pay`, `hr.payroll.pay`, `hr.payroll.disburse` | `hr.payroll.disburse` |
| `purchases.vendors.view`, `purchases.vendors.read` | `purchases.vendors.view` |
| `purchases.vendors.create`, `purchases.vendors.edit`, `purchases.vendors.delete` | `purchases.vendors.manage` |
| `purchases.read`, `purchases.orders.view` | `purchases.orders.view` |
| `purchases.create`, `purchases.orders.create` | `purchases.orders.create` |
| `purchases.edit`, `purchases.update`, `purchases.orders.edit` | `purchases.orders.edit` |
| `purchases.delete`, `purchases.orders.delete` | `purchases.orders.delete` |
| `purchases.pay`, `purchases.payments.disburse` | `purchases.payments.disburse` |
| `sales.customers.view`, `sales.customers.read` | `sales.customers.view` |
| `sales.customers.create`, `sales.customers.edit`, `sales.customers.delete` | `sales.customers.manage` |
| `sales.read`, `sales.invoices.view` | `sales.invoices.view` |
| `sales.create`, `sales.invoices.create` | `sales.invoices.create` |
| `sales.edit`, `sales.update`, `sales.invoices.edit` | `sales.invoices.edit` |
| `sales.delete`, `sales.invoices.cancel` | `sales.invoices.cancel` |
| `sales.receipts.collect`, `sales.pay` | `sales.receipts.collect` |
| `inventory.read`, `inventory.stock.view` | `inventory.stock.view` |
| `inventory.manage`, `inventory.items.manage` | `inventory.items.manage` |
| `inventory.movements.*` | `inventory.movements.view` |
| `inventory.adjustments.*` | `inventory.adjustments.create` |
| `inventory.transfers.*` | `inventory.transfers.manage` |
| `production.read`, `production.logs.view` | `production.logs.view` |
| `production.create`, `production.logs.create` | `production.logs.create` |
| `production.edit`, `production.update`, `production.logs.edit` | `production.logs.edit` |
| `production.delete`, `production.logs.delete` | `production.logs.delete` |
| `production.reports.*` | `production.reports.view` |
| `assets.view`, `universal_assets.view`, `assets.assets.view` | `assets.registry.view` |
| `assets.create`, `universal_assets.create`, `assets.assets.create` | `assets.registry.create` |
| `assets.edit`, `assets.update`, `universal_assets.edit` | `assets.registry.edit` |
| `assets.delete`, `universal_assets.delete`, `assets.assets.delete` | `assets.registry.delete` |
| `assets.config.*`, `universal_assets.config.*` | `assets.config.manage` |
| `assets.maintenance.view`, `universal_assets.maintenance.view` | `assets.maintenance.view` |
| `assets.maintenance.create`, `assets.maintenance.record` | `assets.maintenance.create` |
| `assets.maintenance.edit`, `assets.maintenance.update` | `assets.maintenance.edit` |
| `assets.maintenance.pay`, `assets.payments.*` | `assets.maintenance.pay` |
| `documents.*`, `assets.documents.*` | `assets.documents.manage` |
| `ledger.daily.view`, `ledger.read` | `ledger.daily.view` |
| `ledger.daily.create`, `ledger.create`, `ledger.vouchers.create` | `ledger.vouchers.create` |
| `ledger.daily.update`, `ledger.update`, `ledger.vouchers.edit` | `ledger.vouchers.edit` |
| `ledger.daily.delete`, `ledger.delete`, `ledger.vouchers.delete` | `ledger.vouchers.delete` |
| `ledger.accounts.view`, `ledger.accounts.read` | `ledger.accounts.view` |
| `ledger.accounts.manage`, `ledger.accounts.update` | `ledger.accounts.manage` |
| `ledger.transfers.*` | `ledger.transfers.manage` |
| `ledger.reconciliation.*` | `ledger.reconciliation.perform` |
| `sync.trigger`, `sync.manage`, `ledger.balance.recalculate` | `ledger.balance.recalculate` |
| `ledger.reports.*` | `ledger.reports.export` |
| `organisation.read`, `organisation.view` | `settings.organisation.view` |
| `organisation.create`, `organisation.update`, `organisation.manage` | `settings.organisation.manage` |
| `company.read`, `company.view` | `settings.companies.view` |
| `company.create` | `settings.companies.create` |
| `company.update`, `company.manage`, `company.edit` | `settings.companies.manage` |
| `users.read`, `users.view` | `settings.users.view` |
| `users.create` | `settings.users.create` |
| `users.edit`, `users.update` | `settings.users.edit` |
| `users.delete` | `settings.users.delete` |
| `roles.read`, `roles.view` | `settings.roles.view` |
| `roles.manage`, `roles.create`, `roles.update`, `permissions.*` | `settings.roles.manage` |
| `lookup.*`, `lookups.*`, `config.manage` | `settings.lookups.manage` |
| `audit.view`, `audit.read` | `system.audit.view` |
| `audit.export` | `system.audit.export` |
| `database.backup` | `system.database.backup` |
| `database.restore` | `system.database.restore` |

---

## 4. Duplicate Role Cleanup

```sql
-- Safe removal of duplicate CEO role with 0 permissions
DELETE FROM role_permissions WHERE role_id = 100011;
DELETE FROM roles WHERE id = 100011 AND name = 'CEO';
```

---

## 5. Rollback & Verification Safeguards

- Pre-migration backup file: `backend/backups/pre_role_redesign_backup_<timestamp>.db`.
- Rollback command: Reverts SQLite database file from snapshot and restores git commit state.
- Post-migration validation:
  1. Confirm `SELECT count(*) FROM permissions` equals exactly **78**.
  2. Confirm `SELECT count(*) FROM roles WHERE name = 'CEO'` equals exactly **1**.
  3. Confirm `SuperAdmin` has all **78** permissions.
  4. Confirm zero unmapped permissions exist in `role_permissions`.
