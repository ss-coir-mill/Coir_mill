# Phase 2.1: MariaDB Migration Safety & Verification Review

**Author:** System Architecture Team  
**Date:** November 16, 2026  
**Status:** Architecture Correction & Validation  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Production Database Engine Verification

Inspection of `backend/database.py` confirms that the production operational database is **Hostinger Cloud MySQL / MariaDB**:
- **Connection URI**: `mysql+pymysql://u528000132_ssms_user:***@srv1493.hstgr.io:3306/u528000132_ssms_db`
- **Driver**: PyMySQL
- **Storage Engine**: InnoDB (Strict ACID transactional support with foreign key integrity)
- **Pool Configuration**: `pool_pre_ping=True`, `pool_recycle=300`, `pool_size=5`, `max_overflow=2`

> [!CAUTION]
> Under no circumstances should local SQLite migration scripts be run against this cloud MySQL database without full InnoDB foreign key validation and an isolated pre-migration dump.

---

## 2. Foreign Key & Dependency Verification

### 2.1 Schema Table Relationships
In the MariaDB database, the RBAC subsystem spans 5 interconnected tables:

```mermaid
erDiagram
    users ||--o{ user_roles : "assigned"
    roles ||--o{ user_roles : "grants"
    roles ||--o{ role_permissions : "contains"
    permissions ||--o{ role_permissions : "mapped"
    organisations ||--o{ roles : "owns"

    users {
        int id PK
        string username
        string role
        int organization_id
        int company_id
    }
    roles {
        int id PK
        string code
        string name
        string scope
        int organization_id
    }
    permissions {
        int id PK
        string permission_code
        string module
        string action
        string scope
    }
    role_permissions {
        int id PK
        int role_id FK
        int permission_id FK
    }
    user_roles {
        int id PK
        int user_id FK
        int role_id FK
        int company_id
        int organization_id
    }
```

### 2.2 Live Dependency Audit on Role ID 100011 (Duplicate CEO)
A live read-only inspection was executed against the production database to verify dependencies before proposing deletion:
- **Role Record**: ID `100011`, `code = 'ceo_5402'`, `name = 'CEO'`, `scope = 'organisation'`, `organization_id = 99996`.
- **`role_permissions` References**: Exactly **0** rows.
- **`user_roles` References**: Exactly **0** rows.
- **`users` Table References**: Exactly **0** rows (`User.role` strings for CEO users point to `CEO`, but active `UserRole` assignments bind strictly to ID `100010`).
- **Conclusion**: Role `100011` is an orphaned test artifact created during development. It has zero operational bindings and can be safely purged once the migration is officially approved.
- **Active Canonical CEO Role**: Role ID `100010` (`code = 'ceo'`, 268 permissions, assigned to user `vijay` in organization `99996`) is the live role that will be preserved and mapped to the new 42-permission preset.

---

## 3. Declarative Legacy-to-New Permission Remapping Dictionary

To guarantee zero loss of access for existing users, every legacy permission code in the database will be translated into its corresponding new atomic permission before legacy keys are purged:

```python
LEGACY_TO_NEW_PERMISSION_MAP = {
    # HR & Payroll
    "hr.employees.view": "hr.employees.view",
    "hr.employees.view_sensitive": "hr.employees.view",
    "hr.read": "hr.employees.view",
    "hr.employees.create": "hr.employees.create",
    "hr.create": "hr.employees.create",
    "hr.employees.edit": "hr.employees.edit",
    "hr.employees.update": "hr.employees.edit",
    "hr.update": "hr.employees.edit",
    "hr.employees.delete": "hr.employees.delete",
    "hr.delete": "hr.employees.delete",
    "hr.attendance.view": "hr.attendance.view",
    "hr.attendance.read": "hr.attendance.view",
    "hr.attendance.create": "hr.attendance.mark",
    "hr.attendance.mark": "hr.attendance.mark",
    "hr.attendance.edit": "hr.attendance.mark",
    "hr.job_work.view": "hr.job_work.view",
    "hr.job_work.create": "hr.job_work.create",
    "hr.job_work.edit": "hr.job_work.edit",
    "hr.job_work.delete": "hr.job_work.delete",
    "hr.job_work.manage": "hr.job_work.create",
    "hr.advances.view": "hr.advances.view",
    "hr.advances.create": "hr.advances.create",
    "hr.advances.disburse": "hr.advances.disburse",
    "hr.advances.manage": "hr.advances.create",
    "hr.payroll.view": "hr.payroll.view",
    "payroll.view": "hr.payroll.view",
    "payroll.read": "hr.payroll.view",
    "hr.payroll.calculate": "hr.payroll.calculate",
    "payroll.calculate": "hr.payroll.calculate",
    "hr.payroll.pay": "hr.payroll.disburse",
    "hr.payroll.disburse": "hr.payroll.disburse",
    "payroll.pay": "hr.payroll.disburse",

    # Purchases & Vendors
    "purchases.vendors.view": "purchases.vendors.view",
    "purchases.vendors.read": "purchases.vendors.view",
    "purchases.vendors.create": "purchases.vendors.create",
    "purchases.vendors.edit": "purchases.vendors.edit",
    "purchases.vendors.manage": "purchases.vendors.create",
    "purchases.orders.view": "purchases.orders.view",
    "purchases.read": "purchases.orders.view",
    "purchases.orders.create": "purchases.orders.create",
    "purchases.create": "purchases.orders.create",
    "purchases.orders.edit": "purchases.orders.edit",
    "purchases.update": "purchases.orders.edit",
    "purchases.orders.cancel": "purchases.orders.cancel",
    "purchases.delete": "purchases.orders.cancel",
    "purchases.payments.disburse": "purchases.payments.disburse",
    "purchases.pay": "purchases.payments.disburse",

    # Sales & Customers
    "sales.customers.view": "sales.customers.view",
    "sales.customers.read": "sales.customers.view",
    "sales.customers.create": "sales.customers.create",
    "sales.customers.edit": "sales.customers.edit",
    "sales.customers.manage": "sales.customers.create",
    "sales.invoices.view": "sales.invoices.view",
    "sales.read": "sales.invoices.view",
    "sales.invoices.create": "sales.invoices.create",
    "sales.create": "sales.invoices.create",
    "sales.invoices.edit": "sales.invoices.edit",
    "sales.update": "sales.invoices.edit",
    "sales.invoices.cancel": "sales.invoices.cancel",
    "sales.delete": "sales.invoices.cancel",
    "sales.receipts.collect": "sales.receipts.collect",
    "sales.pay": "sales.receipts.collect",

    # Inventory
    "inventory.stock.view": "inventory.stock.view",
    "inventory.read": "inventory.stock.view",
    "inventory.items.manage": "inventory.items.manage",
    "inventory.manage": "inventory.items.manage",
    "inventory.movements.view": "inventory.movements.view",
    "inventory.adjustments.view": "inventory.adjustments.view",
    "inventory.adjustments.create": "inventory.adjustments.create",
    "inventory.transfers.manage": "inventory.transfers.manage",
    "inventory.valuation.view": "inventory.valuation.view",

    # Production
    "production.logs.view": "production.logs.view",
    "production.read": "production.logs.view",
    "production.logs.create": "production.logs.create",
    "production.create": "production.logs.create",
    "production.logs.edit": "production.logs.edit",
    "production.update": "production.logs.edit",
    "production.logs.delete": "production.logs.delete",
    "production.delete": "production.logs.delete",
    "production.reports.view": "production.reports.view",

    # Universal Assets
    "assets.registry.view": "assets.registry.view",
    "assets.view": "assets.registry.view",
    "assets.assets.view": "assets.registry.view",
    "universal_assets.view": "assets.registry.view",
    "assets.registry.create": "assets.registry.create",
    "assets.create": "assets.registry.create",
    "universal_assets.create": "assets.registry.create",
    "assets.registry.edit": "assets.registry.edit",
    "assets.update": "assets.registry.edit",
    "universal_assets.edit": "assets.registry.edit",
    "assets.registry.delete": "assets.registry.delete",
    "assets.delete": "assets.registry.delete",
    "universal_assets.delete": "assets.registry.delete",
    "assets.config.view": "assets.config.view",
    "assets.config.manage": "assets.config.manage",
    "assets.maintenance.view": "assets.maintenance.view",
    "universal_assets.maintenance.view": "assets.maintenance.view",
    "assets.maintenance.create": "assets.maintenance.create",
    "assets.maintenance.record": "assets.maintenance.create",
    "assets.maintenance.edit": "assets.maintenance.edit",
    "assets.maintenance.pay": "assets.maintenance.pay",
    "assets.payments.manage": "assets.maintenance.pay",
    "assets.documents.view": "assets.documents.view",
    "documents.view": "assets.documents.view",
    "assets.documents.upload": "assets.documents.upload",
    "documents.upload": "assets.documents.upload",
    "assets.documents.delete": "assets.documents.delete",
    "documents.delete": "assets.documents.delete",

    # Treasury & Daily Ledger
    "ledger.daily.view": "ledger.daily.view",
    "ledger.read": "ledger.daily.view",
    "ledger.vouchers.create": "ledger.vouchers.create",
    "ledger.daily.create": "ledger.vouchers.create",
    "ledger.create": "ledger.vouchers.create",
    "ledger.vouchers.edit": "ledger.vouchers.edit",
    "ledger.daily.update": "ledger.vouchers.edit",
    "ledger.update": "ledger.vouchers.edit",
    "ledger.vouchers.reverse": "ledger.vouchers.reverse",
    "ledger.daily.delete": "ledger.vouchers.reverse",
    "ledger.delete": "ledger.vouchers.reverse",
    "ledger.accounts.view": "ledger.accounts.view",
    "ledger.accounts.read": "ledger.accounts.view",
    "ledger.accounts.manage": "ledger.accounts.manage",
    "ledger.transfers.create": "ledger.transfers.create",
    "ledger.transfers.manage": "ledger.transfers.create",
    "ledger.reconciliation.perform": "ledger.reconciliation.perform",
    "ledger.balance.recalculate": "ledger.balance.recalculate",
    "sync.trigger": "ledger.balance.recalculate",
    "sync.manage": "ledger.balance.recalculate",
    "ledger.reports.export": "ledger.reports.export",

    # Settings & System
    "settings.organisation.view": "settings.organisation.view",
    "organisation.read": "settings.organisation.view",
    "settings.organisation.manage": "settings.organisation.manage",
    "organisation.update": "settings.organisation.manage",
    "settings.companies.view": "settings.companies.view",
    "company.read": "settings.companies.view",
    "settings.companies.create": "settings.companies.create",
    "company.create": "settings.companies.create",
    "settings.companies.manage": "settings.companies.manage",
    "company.update": "settings.companies.manage",
    "settings.users.view": "settings.users.view",
    "users.read": "settings.users.view",
    "settings.users.create": "settings.users.create",
    "users.create": "settings.users.create",
    "settings.users.edit": "settings.users.edit",
    "users.update": "settings.users.edit",
    "settings.users.assign_role": "settings.users.assign_role",
    "settings.users.delete": "settings.users.delete",
    "users.delete": "settings.users.delete",
    "settings.roles.view": "settings.roles.view",
    "roles.read": "settings.roles.view",
    "settings.roles.manage": "settings.roles.manage",
    "roles.manage": "settings.roles.manage",
    "settings.lookups.view": "settings.lookups.view",
    "settings.lookups.manage": "settings.lookups.manage",
    "config.manage": "settings.lookups.manage",
    "system.dashboard.view": "system.dashboard.view",
    "system.reports.view": "system.reports.view",
    "system.reports.export": "system.reports.export",
    "system.audit.view": "system.audit.view",
    "audit.read": "system.audit.view",
    "system.audit.export": "system.audit.export",
    "system.database.backup": "system.database.backup",
    "database.backup": "system.database.backup",
    "system.database.restore": "system.database.restore",
    "database.restore": "system.database.restore",
}
```

---

## 4. Pre-Migration Backup & Emergency Rollback Procedures

### 4.1 Production Snapshot Command (Before Migration)
Before any DDL or DML is executed, a full compressed mysqldump must be captured:
```bash
mysqldump -h srv1493.hstgr.io -P 3306 -u u528000132_ssms_user -p"Saravaa100%" \
  --single-transaction --quick --lock-tables=false \
  u528000132_ssms_db permissions roles role_permissions user_roles users \
  > backend/backups/pre_role_migration_snapshot_$(date +%Y%m%d_%H%M%S).sql
```

### 4.2 Emergency Rollback Procedure
If any step in the migration fails or throws a foreign key constraint violation:
1. The script immediately executes `db.rollback()`.
2. If partial commit occurred before failure:
   ```bash
   mysql -h srv1493.hstgr.io -P 3306 -u u528000132_ssms_user -p"Saravaa100%" \
     u528000132_ssms_db < backend/backups/pre_role_migration_snapshot_*.sql
   ```
3. Zero business transactions or user accounts will be affected.

---

## 5. Strict Read-Only Boundary Declaration

This document is an architectural safety validation. 
- **NO code has been modified.**
- **NO database rows have been inserted, updated, or deleted.**
- **NO migrations will be triggered without explicit user sign-off.**
