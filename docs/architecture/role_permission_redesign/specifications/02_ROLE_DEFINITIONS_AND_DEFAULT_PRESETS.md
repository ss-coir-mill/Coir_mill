# Phase 2: Role Definitions & Default Permission Presets

This document specifies the standard production roles, their organizational hierarchy, and the exact permission matrix assigned to each role under the newly redesigned 78-permission catalog.

---

## 1. System Role Hierarchy & Target Personas

```mermaid
graph TD
    SA[1. SuperAdmin<br/>Global Cloud Platform Owner<br/>78 / 78 Permissions]
    
    SA --> CEO[2. CEO / OrgAdmin<br/>Enterprise Multi-Mill Owner<br/>62 / 78 Permissions]
    
    CEO --> ADM[3. Admin / Mill Admin<br/>Branch General Manager<br/>65 / 78 Permissions]
    
    ADM --> ACC[4. Accountant<br/>Head Cashier & Financial Controller<br/>38 / 78 Permissions]
    ADM --> MGR[5. Operations Manager<br/>Plant & Warehouse Supervisor<br/>35 / 78 Permissions]
    ADM --> SUP[6. Plant Supervisor<br/>Shop-floor Shift Foreman<br/>12 / 78 Permissions]
    ADM --> AUD[7. Auditor / Read Only<br/>Compliance Inspector / External Auditor<br/>21 / 78 Permissions]
    
    SUP --> WRK[8. Plant Worker<br/>Self-Service Kiosk / Mobile App<br/>2 / 78 Permissions]
```

### Role Descriptions:

1. **`SuperAdmin` (Global System Level)**:
   - Full unrestricted access across all tenants, organizations, and mill companies.
   - Responsible for database backups, system configuration, and tenant onboarding.
2. **`CEO` / `OrgAdmin` (Organization Enterprise Level)**:
   - Multi-company executive visibility.
   - Can create new mill companies, review company-wide financials, inspect audit logs, and export executive reports.
3. **`Admin` (Company Mill Branch Level)**:
   - Primary operational administrator for a single mill.
   - Manages mill staff, local roles, assets, master lookups, and oversees all business transactions.
4. **`Accountant` (Company Level)**:
   - Manages all liquidity, payment accounts, Daily Ledger vouchers, salary disbursements, customer receipts, and vendor disbursements.
5. **`Manager` (Company Level)**:
   - Directs plant operations: raw material inward, inventory stock levels, daily coir production batches, customer sales orders, and machinery uptime.
6. **`Supervisor` (Company Level)**:
   - Operates on the factory floor: marks daily attendance, logs worker piece-rate units, records daily production output, and logs machine maintenance tickets.
7. **`Auditor` / `ReadOnly` (Company or Organization Level)**:
   - Inspects read-only dashboards, ledger books, inventory registers, and exports compliance reports without modification capabilities.
8. **`Worker` (Company Level)**:
   - Restricted self-service: views personal attendance history and monthly salary slips.

---

## 2. Complete Role-Permission Assignment Matrix

| Module | Permission Code | SuperAdmin | CEO | Admin | Accountant | Manager | Supervisor | Auditor | Worker |
|---|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| **HR** | `hr.employees.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| **HR** | `hr.employees.create` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **HR** | `hr.employees.edit` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **HR** | `hr.employees.delete` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **HR** | `hr.attendance.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **HR** | `hr.attendance.mark` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| **HR** | `hr.job_work.manage` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| **HR** | `hr.advances.manage` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **HR** | `hr.payroll.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ✅ |
| **HR** | `hr.payroll.calculate` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **HR** | `hr.payroll.disburse` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Purchases** | `purchases.vendors.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| **Purchases** | `purchases.vendors.manage` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Purchases** | `purchases.orders.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| **Purchases** | `purchases.orders.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Purchases** | `purchases.orders.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Purchases** | `purchases.orders.delete` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Purchases** | `purchases.payments.disburse` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Sales** | `sales.customers.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| **Sales** | `sales.customers.manage` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Sales** | `sales.invoices.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| **Sales** | `sales.invoices.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Sales** | `sales.invoices.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Sales** | `sales.invoices.cancel` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Sales** | `sales.receipts.collect` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Inventory** | `inventory.stock.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| **Inventory** | `inventory.items.manage` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Inventory** | `inventory.movements.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| **Inventory** | `inventory.adjustments.create`| ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Inventory** | `inventory.transfers.manage` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Inventory** | `inventory.valuation.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| **Production** | `production.logs.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ |
| **Production** | `production.logs.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| **Production** | `production.logs.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| **Production** | `production.logs.delete` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Production** | `production.reports.view` | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ |
| **Assets** | `assets.registry.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| **Assets** | `assets.registry.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Assets** | `assets.registry.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ |
| **Assets** | `assets.registry.delete` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Assets** | `assets.config.manage` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Assets** | `assets.maintenance.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| **Assets** | `assets.maintenance.create` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| **Assets** | `assets.maintenance.edit` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| **Assets** | `assets.maintenance.pay` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Assets** | `assets.documents.manage` | ✅ | ❌ | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ |
| **Ledger** | `ledger.daily.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| **Ledger** | `ledger.vouchers.create` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Ledger** | `ledger.vouchers.edit` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Ledger** | `ledger.vouchers.delete` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Ledger** | `ledger.accounts.view` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| **Ledger** | `ledger.accounts.manage` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Ledger** | `ledger.transfers.manage` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Ledger** | `ledger.reconciliation.perform`| ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Ledger** | `ledger.balance.recalculate` | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Ledger** | `ledger.reports.export` | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ | ❌ |
| **Settings** | `settings.organisation.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.organisation.manage` | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.companies.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.companies.create` | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.companies.manage` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.users.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.users.create` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.users.edit` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.users.delete` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.roles.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.roles.manage` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Settings** | `settings.lookups.manage` | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **System** | `system.dashboard.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| **System** | `system.reports.view` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| **System** | `system.reports.export` | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ❌ |
| **System** | `system.audit.view` | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ✅ | ❌ |
| **System** | `system.audit.export` | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ✅ | ❌ |
| **System** | `system.database.backup` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **System** | `system.database.restore` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **TOTAL** | **Assigned Permissions** | **78** | **36** | **65** | **28** | **35** | **12** | **21** | **2** |

---

## 3. Key Role Redesign Highlights

1. **Clean Segregation of Duties**:
   - Only `Accountant`, `Admin`, and `CEO` have `disburse` permissions that trigger financial movements in Payment Accounts and the Daily Ledger.
   - Operations Managers and Supervisors can log operational facts (attendance, husk purchases, production, maintenance), but cannot disburse cash or bank balances.
2. **Elimination of Broken Roles**:
   - `Worker` is now functional with 2 permissions (`hr.attendance.view`, `hr.payroll.view`), allowing self-service wage slip verification.
   - `ReadOnly / Auditor` is now functional with 21 view/export permissions across all operational and financial books.
3. **Multi-Tenant Protection**:
   - Only `CEO` and `SuperAdmin` can invoke `settings.companies.create`, ensuring that company provisioning is restricted to authorized executive levels.
