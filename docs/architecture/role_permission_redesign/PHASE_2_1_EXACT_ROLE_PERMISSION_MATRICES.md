# Phase 2.1: Exact Role-Permission Matrices & Presets

**Author:** System Architecture Team  
**Date:** November 16, 2026  
**Status:** Architecture Correction & Validation  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Executive Summary of Proposed Role Presets

This document specifies the exact, audited default permission presets for all **8 standard production roles** in the **SS Coir Account Manager**. 

> [!IMPORTANT]
> **Non-Destructive Preset Policy**: These role presets are **proposed defaults** designed to serve as standard blueprints in the UI. They will **NOT** be automatically forced onto existing users. During migration, existing user assignments are preserved, and administrators can customize each role's matrix through the UI.

### Summary Metrics:

| # | Role Name | Code | Level / Scope | Proposed Permissions Count (out of 88) | Primary Business Purpose |
|---|---|---|---|:---:|---|
| 1 | **SuperAdmin** | `super_admin` | System Level | **88** | Platform owner with complete system authority across all tenants. |
| 2 | **CEO / OrgAdmin** | `ceo` / `org_admin` | Organisation Level | **42** | Enterprise owner with executive visibility across all mill companies. |
| 3 | **Admin** | `admin` | Company Level | **73** | General manager with operational authority over a single mill company. |
| 4 | **Accountant** | `accountant` | Company Level | **32** | Chief cashier managing liquidity, vouchers, ledger, and disbursements. |
| 5 | **Manager** | `manager` | Company Level | **38** | Operations director overseeing raw materials, inventory, sales, and yield. |
| 6 | **Supervisor** | `supervisor` | Company Level | **14** | Shop-floor shift foreman logging attendance, piece-work, and batch output. |
| 7 | **Auditor / ReadOnly** | `read_only` | Company / Org | **24** | Compliance auditor with view and export authority across all books. |
| 8 | **Worker** | `worker` | Company Level | **2** | Factory worker self-service (attendance records and monthly salary slips). |

---

## 2. Detailed Role-by-Role Matrices

---

### Role 1: SuperAdmin (88 of 88 Permissions Granted)
- **Scope**: System-Wide (All Organizations, All Companies).
- **Granted**: All 88 permissions across all 9 modules.
- **Why Needed**: Global cloud administrator responsible for server health, database snapshots, tenant provisioning, and disaster recovery.
- **Explicitly Denied**: None.

---

### Role 2: CEO / OrgAdmin (42 of 88 Permissions Granted)
- **Scope**: Organisation Level (All Companies within the user's Organization).
- **Primary Focus**: High-level executive monitoring, financial approvals, company provisioning, and audit reporting.

#### Granted Permissions (42):
- **HR & Labor (5)**: `hr.employees.view`, `hr.attendance.view`, `hr.advances.view`, `hr.payroll.view`, `hr.payroll.disburse`.
- **Purchases (3)**: `purchases.vendors.view`, `purchases.orders.view`, `purchases.payments.disburse`.
- **Sales (3)**: `sales.customers.view`, `sales.invoices.view`, `sales.receipts.collect`.
- **Inventory (4)**: `inventory.stock.view`, `inventory.movements.view`, `inventory.adjustments.view`, `inventory.valuation.view`.
- **Production (2)**: `production.logs.view`, `production.reports.view`.
- **Universal Assets (4)**: `assets.registry.view`, `assets.maintenance.view`, `assets.maintenance.pay`, `assets.documents.view`.
- **Treasury & Daily Ledger (6)**: `ledger.daily.view`, `ledger.accounts.view`, `ledger.transfers.create`, `ledger.balance.recalculate`, `ledger.reports.export`, `ledger.reconciliation.perform`.
- **Settings & Config (8)**: `settings.organisation.view`, `settings.organisation.manage`, `settings.companies.view`, `settings.companies.create`, `settings.companies.manage`, `settings.users.view`, `settings.roles.view`, `settings.lookups.view`.
- **Analytics & Administration (7)**: `system.dashboard.view`, `system.reports.view`, `system.reports.export`, `system.audit.view`, `system.audit.export`, `system.database.backup`.

#### Explicitly Denied (46 Permissions) & Rationale:
- **Shop-floor Operations**: Denied routine data entry (`hr.attendance.mark`, `hr.job_work.create`, `production.logs.create`, `purchases.orders.create`, `sales.invoices.create`, `assets.maintenance.create`). Rationale: The CEO acts as executive overseer and final approver, not a data-entry clerk.
- **System Administration**: Denied `system.database.restore` to prevent accidental database overwrite (SuperAdmin only).
- **Destructive Actions**: Denied permanent deletions (`hr.employees.delete`, `assets.registry.delete`, `settings.users.delete`).

---

### Role 3: Admin / Mill Admin (73 of 88 Permissions Granted)
- **Scope**: Company Level (Single Mill Branch).
- **Primary Focus**: Comprehensive operational and administrative control of one manufacturing mill.

#### Granted Permissions (73):
- **HR & Labor (15)**: All HR permissions except `hr.employees.delete` (deletions reserved for SuperAdmin/CEO; deactivations handled via `edit`).
- **Purchases (7)**: All Purchases permissions except `purchases.orders.cancel` (cancellations follow reversal workflow).
- **Sales (7)**: All Sales permissions except `sales.invoices.cancel`.
- **Inventory (6)**: All Inventory permissions except `inventory.valuation.view`.
- **Production (5)**: All Production permissions (`production.logs.view`, `create`, `edit`, `delete`, `reports.view`).
- **Universal Assets (12)**: All Asset permissions except `assets.registry.delete`.
- **Treasury & Daily Ledger (9)**: All Ledger permissions except `ledger.balance.recalculate` (sync reserved for system tools).
- **Settings & Config (8)**: `settings.companies.view`, `settings.companies.manage`, `settings.users.view`, `settings.users.create`, `settings.users.edit`, `settings.users.assign_role`, `settings.roles.view`, `settings.lookups.manage`.
- **Analytics & Administration (4)**: `system.dashboard.view`, `system.reports.view`, `system.reports.export`, `system.audit.view`.

#### Explicitly Denied (15 Permissions) & Rationale:
- **Tenant Provisioning**: Denied `settings.companies.create` and `settings.organisation.manage` (multi-tenant provisioning belongs to CEO/SuperAdmin).
- **Destructive System Operations**: Denied `system.database.backup`, `system.database.restore`, `settings.roles.manage` (preventing local admins from granting unauthorized rights).

---

### Role 4: Accountant (32 of 88 Permissions Granted)
- **Scope**: Company Level (Single Mill Branch).
- **Primary Focus**: Financial integrity, cash/bank management, salary disbursement, vendor settlement, customer collection, Daily Ledger reconciliation.

#### Granted Permissions (32):
- **HR & Labor (6)**: `hr.employees.view`, `hr.advances.view`, `hr.advances.disburse`, `hr.payroll.view`, `hr.payroll.calculate`, `hr.payroll.disburse`.
- **Purchases (3)**: `purchases.vendors.view`, `purchases.orders.view`, `purchases.payments.disburse`.
- **Sales (3)**: `sales.customers.view`, `sales.invoices.view`, `sales.receipts.collect`.
- **Inventory (2)**: `inventory.stock.view`, `inventory.valuation.view`.
- **Universal Assets (2)**: `assets.maintenance.view`, `assets.maintenance.pay`.
- **Treasury & Daily Ledger (9)**: All Ledger permissions except `ledger.accounts.manage` (adding bank master belongs to Admin):
  `ledger.daily.view`, `ledger.vouchers.create`, `ledger.vouchers.edit`, `ledger.vouchers.reverse`, `ledger.accounts.view`, `ledger.transfers.create`, `ledger.reconciliation.perform`, `ledger.reports.export`, `ledger.balance.recalculate`.
- **Settings & Analytics (7)**: `settings.lookups.view`, `system.dashboard.view`, `system.reports.view`, `system.reports.export`, `system.audit.view`.

#### Explicitly Denied (56 Permissions) & Rationale:
- **Operational Data Entry**: Denied creating or editing production logs, purchase invoices, sales bills, employee profiles, or asset records. Rationale: **Strict segregation of duties** prevents the person handling money from fabricating operational source documents.

---

### Role 5: Operations Manager (38 of 88 Permissions Granted)
- **Scope**: Company Level (Single Mill Branch).
- **Primary Focus**: Plant floor efficiency, raw material supply chain, inventory stock health, sales order fulfillment, machinery uptime.

#### Granted Permissions (38):
- **HR & Labor (7)**: `hr.employees.view`, `hr.attendance.view`, `hr.attendance.mark`, `hr.job_work.view`, `hr.job_work.create`, `hr.job_work.edit`, `hr.advances.view`.
- **Purchases (5)**: `purchases.vendors.view`, `purchases.vendors.create`, `purchases.orders.view`, `purchases.orders.create`, `purchases.orders.edit`.
- **Sales (5)**: `sales.customers.view`, `sales.customers.create`, `sales.invoices.view`, `sales.invoices.create`, `sales.invoices.edit`.
- **Inventory (5)**: `inventory.stock.view`, `inventory.items.manage`, `inventory.movements.view`, `inventory.adjustments.view`, `inventory.adjustments.create`.
- **Production (5)**: All 5 Production permissions (`logs.view`, `create`, `edit`, `delete`, `reports.view`).
- **Universal Assets (7)**: `assets.registry.view`, `assets.registry.create`, `assets.registry.edit`, `assets.maintenance.view`, `assets.maintenance.create`, `assets.maintenance.edit`, `assets.documents.view`, `assets.documents.upload`.
- **Settings & Analytics (4)**: `settings.lookups.view`, `system.dashboard.view`, `system.reports.view`, `system.reports.export`.

#### Explicitly Denied (50 Permissions) & Rationale:
- **All Financial Disbursements**: Denied `hr.payroll.disburse`, `purchases.payments.disburse`, `sales.receipts.collect`, `assets.maintenance.pay`, and all `ledger.*` permissions. The manager oversees goods and labor, not treasury funds.

---

### Role 6: Plant Supervisor (14 of 88 Permissions Granted)
- **Scope**: Company Level (Single Mill Branch).
- **Primary Focus**: Shift-level factory floor supervision: daily worker attendance, piece-rate logging, processing batch logging, and maintenance reporting.

#### Granted Permissions (14):
- **HR & Labor (5)**: `hr.employees.view`, `hr.attendance.view`, `hr.attendance.mark`, `hr.job_work.view`, `hr.job_work.create`.
- **Inventory (1)**: `inventory.stock.view`.
- **Production (3)**: `production.logs.view`, `production.logs.create`, `production.logs.edit`.
- **Universal Assets (3)**: `assets.registry.view`, `assets.maintenance.view`, `assets.maintenance.create`.
- **System (2)**: `settings.lookups.view`, `system.dashboard.view`.

#### Explicitly Denied (74 Permissions) & Rationale:
- **No Financial Authority**: Zero access to payroll runs, advances, vouchers, ledger, or supplier balances.
- **No Deletions or Master Edits**: Cannot delete assets, workers, batches, or change inventory masters.

---

### Role 7: Auditor / ReadOnly (24 of 88 Permissions Granted)
- **Scope**: Company or Organisation Level.
- **Primary Focus**: External or internal financial, statutory, tax, and inventory compliance inspection without modification privileges.

#### Granted Permissions (24):
- **HR & Labor (3)**: `hr.employees.view`, `hr.attendance.view`, `hr.payroll.view`.
- **Purchases (2)**: `purchases.vendors.view`, `purchases.orders.view`.
- **Sales (2)**: `sales.customers.view`, `sales.invoices.view`.
- **Inventory (4)**: `inventory.stock.view`, `inventory.movements.view`, `inventory.adjustments.view`, `inventory.valuation.view`.
- **Production (2)**: `production.logs.view`, `production.reports.view`.
- **Universal Assets (3)**: `assets.registry.view`, `assets.maintenance.view`, `assets.documents.view`.
- **Treasury & Daily Ledger (3)**: `ledger.daily.view`, `ledger.accounts.view`, `ledger.reports.export`.
- **Settings & Compliance (5)**: `settings.companies.view`, `system.dashboard.view`, `system.reports.view`, `system.reports.export`, `system.audit.view`, `system.audit.export`.

#### Explicitly Denied (64 Permissions) & Rationale:
- **Strict Read-Only Guarantee**: **Zero write, create, edit, pay, or delete permissions**. Any attempt to modify data results in immediate backend 403 Forbidden.

---

### Role 8: Plant Worker (2 of 88 Permissions Granted)
- **Scope**: Company Level (Self-Service).
- **Primary Focus**: Self-service portal enabling workers to verify their logged attendance days and view/download their monthly pay slips.

#### Granted Permissions (2):
1. `hr.attendance.view` (Scoped strictly to own employee ID in application logic).
2. `hr.payroll.view` (Scoped strictly to own employee payslip in application logic).

#### Explicitly Denied (86 Permissions) & Rationale:
- Denied access to all commercial, purchasing, sales, inventory, machinery, and treasury books.

---

## 3. Master Permission Cross-Reference Matrix

| # | Permission Code | SuperAdmin (88) | CEO (42) | Admin (73) | Accountant (32) | Manager (38) | Supervisor (14) | Auditor (24) | Worker (2) |
|---|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| 1 | `hr.employees.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| 2 | `hr.employees.create` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 3 | `hr.employees.edit` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 4 | `hr.employees.delete` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 5 | `hr.attendance.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | ✅ | ✅ |
| 6 | `hr.attendance.mark` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| 7 | `hr.job_work.view` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| 8 | `hr.job_work.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| 9 | `hr.job_work.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 10 | `hr.job_work.delete` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 11 | `hr.advances.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ |
| 12 | `hr.advances.create` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 13 | `hr.advances.disburse` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 14 | `hr.payroll.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ✅ |
| 15 | `hr.payroll.calculate` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 16 | `hr.payroll.disburse` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 17 | `purchases.vendors.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| 18 | `purchases.vendors.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 19 | `purchases.vendors.edit` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 20 | `purchases.orders.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| 21 | `purchases.orders.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 22 | `purchases.orders.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 23 | `purchases.orders.cancel` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 24 | `purchases.payments.disburse`| ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 25 | `sales.customers.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| 26 | `sales.customers.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 27 | `sales.customers.edit` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 28 | `sales.invoices.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| 29 | `sales.invoices.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 30 | `sales.invoices.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 31 | `sales.invoices.cancel` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 32 | `sales.receipts.collect` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 33 | `inventory.stock.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| 34 | `inventory.items.manage` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 35 | `inventory.movements.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ |
| 36 | `inventory.adjustments.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ |
| 37 | `inventory.adjustments.create`| ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 38 | `inventory.transfers.manage` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 39 | `inventory.valuation.view` | ✅ | ✅ | ❌ | ✅ | ❌ | ❌ | ✅ | ❌ |
| 40 | `production.logs.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ |
| 41 | `production.logs.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| 42 | `production.logs.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| 43 | `production.logs.delete` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 44 | `production.reports.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ |
| 45 | `assets.registry.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ |
| 46 | `assets.registry.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 47 | `assets.registry.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 48 | `assets.registry.delete` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 49 | `assets.config.view` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 50 | `assets.config.manage` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 51 | `assets.maintenance.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| 52 | `assets.maintenance.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| 53 | `assets.maintenance.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 54 | `assets.maintenance.pay` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 55 | `assets.documents.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ |
| 56 | `assets.documents.upload` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| 57 | `assets.documents.delete` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 58 | `ledger.daily.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| 59 | `ledger.vouchers.create` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 60 | `ledger.vouchers.edit` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 61 | `ledger.vouchers.reverse` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 62 | `ledger.accounts.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| 63 | `ledger.accounts.manage` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 64 | `ledger.transfers.create` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 65 | `ledger.reconciliation.perform`| ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 66 | `ledger.balance.recalculate`| ✅ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ |
| 67 | `ledger.reports.export` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| 68 | `settings.organisation.view`| ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 69 | `settings.organisation.manage`| ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 70 | `settings.companies.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ✅ | ❌ |
| 71 | `settings.companies.create`| ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 72 | `settings.companies.manage`| ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 73 | `settings.users.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 74 | `settings.users.create` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 75 | `settings.users.edit` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 76 | `settings.users.assign_role`| ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 77 | `settings.users.delete` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 78 | `settings.roles.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 79 | `settings.roles.manage` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 80 | `settings.lookups.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| 81 | `settings.lookups.manage` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 82 | `system.dashboard.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| 83 | `system.reports.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| 84 | `system.reports.export` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| 85 | `system.audit.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| 86 | `system.audit.export` | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ✅ | ❌ |
| 87 | `system.database.backup` | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| 88 | `system.database.restore` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **SUM**| **Total Granted** | **88** | **42** | **73** | **32** | **38** | **14** | **24** | **2** |
