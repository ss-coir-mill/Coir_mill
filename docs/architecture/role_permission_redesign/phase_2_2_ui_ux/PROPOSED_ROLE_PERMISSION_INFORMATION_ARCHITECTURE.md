# Proposed Role & Permission Information Architecture

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** Architecture Specification  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Unified Information Architecture Overview

The redesigned Role & Permission subsystem consolidates the fragmented screens into a **unified, cohesive 3-part Information Architecture**:

```mermaid
graph TD
    ROOT[Settings & Config -> Access Control] --> TAB1[Tab 1: Roles & Permissions]
    ROOT --> TAB2[Tab 2: User Role Assignments]

    subgraph Tab_1_Structure [Tab 1: Roles & Permissions Architecture]
        PART_A[Part A: Role Directory & Selector<br/>Search, Scope Filter, Role Cards, User Counts]
        PART_B[Part B: Role Details & Workflow Editor<br/>Selected Role Header, Access Profile, 9 Business Groups]
        PART_A -->|Selects Active Role| PART_B
    end

    subgraph Tab_2_Structure [Tab 2: User Role Assignments Architecture]
        PART_C[Part C: User Assignment Center<br/>User Directory, Assigned Roles, Company Scope, Authority Guard]
    end
```

---

## 2. Conceptual Clarification: Data Scope vs. Access Profile

A critical architectural correction in this redesign is the strict decoupling of **Data Scope** from **Access Profile**:

```
┌─────────────────────────────────────────────────────────────────────────────────┐
│                           TENANCY & ACCESS TAXONOMY                              │
├───────────────────────────────────────┬─────────────────────────────────────────┤
│ 1. DATA SCOPE (Where you can see)     │ 2. ACCESS PROFILE (What you can do)     │
├───────────────────────────────────────┼─────────────────────────────────────────┤
│ • System Level (Global cloud platform)│ • Standard Operational Profile          │
│ • Organisation Level (Multi-mill group│   (Full read/write/disburse/admin mix)  │
│ • Company Level (Single mill branch)  │ • Read-Only / Auditor Profile           │
│                                       │   (Strictly 0 create/edit/delete/pay)   │
└───────────────────────────────────────┴─────────────────────────────────────────┘
```

### Why Read-Only is NOT a Tenant Scope:
- **Flawed Concept**: Treating "Read-Only" as a fourth scope alongside System, Organisation, and Company created severe logic confusion in earlier drafts.
- **Corrected Architecture**:
  - **Data Scope** defines the **geographic/tenancy boundary** of records:
    - *System Scope*: Access across all tenants.
    - *Organisation Scope*: Access across all mills owned by one enterprise.
    - *Company Scope*: Access strictly confined to one mill.
  - **Access Profile** defines the **nature of authority**:
    - An auditor inspecting an entire conglomerate has **Organisation Scope** with a **Read-Only Profile**.
    - An external statutory tax inspector reviewing a single mill has **Company Scope** with a **Read-Only Profile**.
  - Therefore, Read-Only is an **Access Profile toggle** or **Role Preset**, never a tenant scope.

---

## 3. The 9 Business Workflow Groups (Organizing the 88 Permissions)

Instead of a generic 4-column matrix, permissions are organized around the actual business processes of a coconut coir manufacturing enterprise:

```mermaid
graph TD
    BG[88 Atomic Permissions Catalog]
    
    BG --> G1[1. HR & Labour - 16 perms<br/>Workers, Attendance, Job Work, Advances, Payroll]
    BG --> G2[2. Purchases & Suppliers - 8 perms<br/>Vendors, Husk Inward, Supplier Payments]
    BG --> G3[3. Sales & Billing - 8 perms<br/>Customers, Finished Goods Invoicing, Receipts]
    BG --> G4[4. Inventory & Warehouse - 7 perms<br/>Stock Balances, Movements, Adjustments, Valuation]
    BG --> G5[5. Coir Production - 5 perms<br/>Processing Batches, Yield & Wastage Analytics]
    BG --> G6[6. Universal Asset Management - 13 perms<br/>Register, Dynamic Config, Maintenance, Documents]
    BG --> G7[7. Treasury & Daily Ledger - 10 perms<br/>Ledger, Vouchers, Bank Accounts, Reconciliation]
    BG --> G8[8. Settings & Master Config - 14 perms<br/>Organisation, Mill Companies, Users, Lookups]
    BG --> G9[9. Analytics & Administration - 7 perms<br/>Executive Dashboard, Reports, Audit Trail, Backups]
```

### Detailed Breakdown of Workflows:

#### 1. HR & Labour (16 Permissions)
- **Employee Master**: View directory (`hr.employees.view`), Onboard worker (`create`), Edit details (`edit`), Deactivate worker (`delete`).
- **Attendance & Muster Roll**: View calendar (`hr.attendance.view`), Mark daily presence & overtime (`hr.attendance.mark`).
- **Piece-Rate Job Work**: View logs (`hr.job_work.view`), Log completed units (`hr.job_work.create`), Correct units (`hr.job_work.edit`), Delete ticket (`hr.job_work.delete`).
- **Employee Advances**: View loan records (`hr.advances.view`), Record loan request (`hr.advances.create`), Disburse cash advance (`hr.advances.disburse`).
- **Monthly Payroll**: View wage sheets (`hr.payroll.view`), Run wage calculation (`hr.payroll.calculate`), Disburse bank salary (`hr.payroll.disburse`).

#### 2. Purchases & Suppliers (8 Permissions)
- **Supplier Directory**: View vendors (`purchases.vendors.view`), Onboard supplier (`create`), Edit terms & GSTIN (`edit`).
- **Raw Material Procurement**: View inward orders (`purchases.orders.view`), Record husk truck inward (`create`), Edit purchase order (`edit`), Cancel purchase entry (`cancel`).
- **Supplier Settlement**: Disburse vendor payment (`purchases.payments.disburse`).

#### 3. Sales & Billing (8 Permissions)
- **Customer Directory**: View buyers (`sales.customers.view`), Register buyer (`create`), Edit credit limits (`edit`).
- **Invoicing & Dispatch**: View invoices (`sales.invoices.view`), Generate bill & dispatch stock (`create`), Edit unpaid bill (`edit`), Cancel bill (`cancel`).
- **Payment Collection**: Collect customer payment receipt (`sales.receipts.collect`).

#### 4. Inventory & Warehouse (7 Permissions)
- **Stock Balances**: View real-time quantities (`inventory.stock.view`).
- **Item Master**: Manage items, SKU codes, units (`inventory.items.manage`).
- **Movements**: View stock movement ledger (`inventory.movements.view`).
- **Physical Count Adjustments**: View adjustment history (`inventory.adjustments.view`), Record count adjustment for shrinkage/damage (`inventory.adjustments.create`).
- **Transfers & Valuation**: Manage inter-mill transfers (`inventory.transfers.manage`), View financial valuation (`inventory.valuation.view`).

#### 5. Coir Production & Processing (5 Permissions)
- **Daily Processing Logs**: View yield logs (`production.logs.view`), Log daily processing batch (`create`), Edit batch details (`edit`), Delete batch entry (`delete`).
- **Yield Analytics**: View conversion efficiency & wastage analytics (`production.reports.view`).

#### 6. Universal Asset Management (13 Permissions)
- **Asset Register**: View registry (`assets.registry.view`), Register machinery/vehicle (`create`), Edit specs & dynamic values (`edit`), Retire asset (`delete`).
- **Dynamic Category Configuration**: View category schemas (`assets.config.view`), Configure custom attributes & validations (`assets.config.manage`).
- **Maintenance & Servicing**: View maintenance history (`assets.maintenance.view`), Log service ticket (`create`), Edit ticket details (`edit`), Pay repair bills (`assets.maintenance.pay`).
- **Compliance Documents**: View documents (`assets.documents.view`), Upload warranty/RC (`create`), Delete document (`delete`).

#### 7. Treasury & Daily Ledger (10 Permissions)
- **Daily Ledger**: View chronological cash/bank book (`ledger.daily.view`).
- **Financial Vouchers**: Post direct voucher (`ledger.vouchers.create`), Edit voucher details (`edit`), Reverse voucher via contra entry (`reverse`).
- **Payment Accounts Master**: View bank accounts & balances (`ledger.accounts.view`), Manage bank master & opening balances (`ledger.accounts.manage`).
- **Account Transfers**: Record transfer between bank and cash (`ledger.transfers.create`).
- **Reconciliation & Balances**: Perform daily book closing (`ledger.reconciliation.perform`), Force balance synchronization (`ledger.balance.recalculate`), Export financial statements (`ledger.reports.export`).

#### 8. Settings & Master Configuration (14 Permissions)
- **Organization Profile**: View profile (`settings.organisation.view`), Manage organization defaults (`manage`).
- **Mill Companies**: View mill companies (`settings.companies.view`), Provision new mill company (`create`), Manage mill profile (`manage`).
- **User Management**: View user directory (`settings.users.view`), Add new user (`create`), Edit user profile & reset password (`edit`), Assign or change roles (`assign_role`), Deactivate user (`delete`).
- **Roles & Permissions**: View roles (`settings.roles.view`), Manage roles and permission matrix (`manage`).
- **Master Lookups & Units**: View dropdown lookups (`settings.lookups.view`), Manage lookups, units, and conversion ratios (`manage`).

#### 9. Analytics & Administration (7 Permissions)
- **Executive Dashboard**: View executive KPIs (`system.dashboard.view`).
- **Business Reports**: View analytical reports (`system.reports.view`), Export reports to Excel/PDF (`export`).
- **Audit Trail**: View audit trail logs (`system.audit.view`), Export audit logs for compliance (`export`).
- **Database Maintenance**: Create backup snapshot (`system.database.backup`), Restore database snapshot (`system.database.restore`).

---

## 4. Key Usability Innovations

1. **No Technical Keys in Primary View**: Administrators see *"Disburse Salary Payments"* and *"Release Advance Cash"*, not `hr.payroll.disburse` or `hr.advances.disburse`.
2. **Visual Risk Classification**: Each permission card displays an explicit color-coded classification badge:
   - 🟢 **Operational**: Standard data entry.
   - 🟡 **Sensitive / Admin**: Configuration & master data.
   - 🔴 **Financial**: Monetary outflow/inflow affecting bank balances.
   - 🟣 **Destructive / Cancellation**: Permanent deletions or financial reversals.
3. **Independent Business Capabilities**: Actions like "Calculate Payroll" or "Reverse Voucher" appear as dedicated cards with clear explanations, rather than being squeezed into a generic checkbox grid.
