# Database Architecture – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior MySQL Database Architect & Data Integrity Auditor  
> **Database Engine:** MySQL 8.0 (Hostinger Cloud Infrastructure: `srv1493.hstgr.io:3306`)  
> **Target Schema:** `u528000132_ssms_db` | **Mapped ORM Models:** 52 Tables | **Verified Backup Tables:** 55 Tables

---

## 1. Database Architecture Overview

The database uses a single shared MySQL 8.0 schema (`u528000132_ssms_db`) employing a **Discriminator-based Multi-Tenant Pattern** (`company_id` and `organization_id`).

### Connection Architecture & Pool Parameters
- **Backend Connection:** SQLAlchemy `create_engine` with `PyMySQL` driver.
  - `pool_pre_ping=True` (validates socket viability prior to checkout)
  - `pool_recycle=60` (recycles connections every 60 seconds to prevent Hostinger idle disconnects)
  - `connect_timeout=4`, `read_timeout=15`, `write_timeout=15`
- **Mobile Client Connection:** Flutter `mysql_client` directly connects to port 3306 with a pool size of 3–5 connections per active device.

---

## 2. Complete Database Table Inventory

Below is the verified inventory of all 55 tables identified in the codebase and verified production backup:

| Table Name | Primary Key | Multi-Tenancy Scope | Direct Foreign Keys (ORM) | Verified Live Records | Purpose / Domain |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `organizations` | `organization_id` | Global / Org | None | 3 records | Top-level tenant holding company |
| `companies` | `id` | Org-Scoped | `organizations.organization_id` | 6 records | Operating business unit / factory entity |
| `users` | `id` | Multi-Tenant | `companies.id` | 9 records | User accounts & credential hashes |
| `roles` | `id` | Org / System | `organizations.organization_id` | 4 records | RBAC Role definitions (SuperAdmin, Owner, Manager, etc.) |
| `permissions` | `id` | System Global | None | 35 records (236 in code) | Granular feature permission catalog |
| `role_permissions` | `id` | System Global | `roles.id`, `permissions.id` | 71 records | Role-to-permission mapping matrix |
| `user_roles` | `user_role_id` | Multi-Tenant | `companies.id`, `users.id`, `roles.id` | 18 records | Canonical user role assignments |
| `audit_logs` | `id` | Multi-Tenant | None (Loose IDs) | 158 records | System audit events and user action traces |
| `app_configurations` | `id` | Multi-Tenant | `companies.id`, `organizations.org_id` | 278 records | Lookup values (Wage Type, Vehicle Type, etc.) |
| `accounts` | `id` | Company | `companies.id` | 6 records | Financial accounts (Cash, Bank, Petty Cash) |
| `transactions` | `id` | Company | `companies.id` | 6 records | Central financial journal entries (Debit/Credit) |
| `employees` | `id` | Company | `companies.id` | 2 records | Staff directory, wage configuration |
| `attendances` | `id` | Company | `companies.id`, `employees.id` | 2 records | Daily attendance, hours, permission hours |
| `wage_records` | `id` | Company | `companies.id`, `employees.id` | 1 records | Piece-rate & daily wage accrual logs |
| `payrolls` | `id` | Company | `companies.id`, `employees.id` | 1 records | Finalized payroll period calculations |
| `job_types` | `id` | Company | `companies.id` | 14 records | Piece-rate job classifications |
| `job_work_entries` | `id` | Company | `companies.id` | 0 records | Staff piece-rate completion logs |
| `vendors` | `id` | Company | `companies.id` | 2 records | Raw material suppliers & contractors |
| `product_types` | `id` | Company | `companies.id` | 8 records | Categorization for products & raw materials |
| `products` | `id` | Company | `companies.id`, `product_types.id` | 4 records | Finished goods & raw material catalog |
| `raw_material_purchases` | `id` | Company | `companies.id`, `products.id`, `vendors.id` | 4 records | Raw material intake & weighbridge bills |
| `product_entries` | `id` | Company | `companies.id`, `products.id`, `employees.id`| 6 records | Production batch records |
| `inventory_ledger` | `id` | Company | `companies.id` | 6 records | Stock movements ledger |
| `clients` | `id` | Company | `companies.id` | 2 records | Sales clients / buyers |
| `invoices` | `id` | Company | `companies.id`, `clients.id` | 2 records | Standard commercial sales invoices |
| `invoice_items` | `id` | Company | `companies.id`, `invoices.id`, `products.id` | 2 records | Line items for standard sales invoices |
| `gst_customers` | `id` | Company | `companies.id` | 4 records | GST registered customers & state codes |
| `gst_invoices` | `id` | Company | `companies.id` | 2 records | Formal GST tax invoices (55 columns) |
| `gst_invoice_items` | `id` | Company | `companies.id` | 2 records | Line items for GST invoices (HSN, CGST, SGST)|
| `assets` | `id` | Company | `companies.id` | 1 records | Base physical assets (vehicles + machinery) |
| `vehicles` | `id` | Company | `companies.id` | 1 records | Fleet vehicles (asset_id link) |
| `vehicle_documents` | `id` | Company | `companies.id`, `vehicles.id` | 2 records | Fitness, Insurance, Pollution certificates |
| `vehicle_maintenance_records` | `id` | Company | `companies.id`, `vehicles.id` | 0 records | Vehicle service batches |
| `vehicle_maintenance_particulars` | `id` | Company | `companies.id`, `vehicle_maintenance_records.id` | 0 records | Line item costs for vehicle service |
| `vehicle_maintenance_documents` | `id` | Company | `companies.id` | 0 records | Attached bills for vehicle maintenance |
| `factory_assets` | `id` | Company | `companies.id` | 0 records | Machinery & plant equipment (asset_id link)|
| `factory_maintenance_records` | `id` | Company | `companies.id`, `factory_assets.id` | 0 records | Machinery service records |
| `factory_maintenance_particulars`| `id` | Company | `companies.id`, `factory_maintenance_records.id` | 0 records | Line item costs for machine servicing |
| `asset_maintenance` | `id` | Company | `companies.id`, `assets.id` | 0 records | Generalized asset maintenance (Parallel model)|
| `asset_maintenance_parts` | `id` | Company | `companies.id`, `asset_maintenance.id` | 0 records | Generalized maintenance spare parts |
| `asset_expenses` | `id` | Company | `companies.id`, `assets.id` | 1 records | Generalized asset operational expenses |
| `asset_expense_parts` | `id` | Company | `companies.id`, `asset_expenses.id` | 0 records | Generalized expense spare parts |
| `asset_documents` | `id` | Company | `companies.id`, `assets.id` | 0 records | Generalized asset document attachments |
| `expenses` | `id` | Company | `companies.id` | 0 records | Parallel legacy expense table (32 columns) |
| `expense_types` | `id` | Company | `companies.id` | 0 records | Categories for legacy expense table |
| `expense_cost_fields` | `id` | Company | `companies.id` | 0 records | Dynamic cost fields for legacy expenses |
| `expense_cost_items` | `id` | Company | `companies.id` | 0 records | Dynamic cost field values |
| `expense_attachments` | `id` | Company | `companies.id`, `expenses.id` | 0 records | File attachments for legacy expenses |
| `spare_part_categories` | `id` | Company | `companies.id` | 0 records | Taxonomy for spare parts |
| `spare_parts` | `id` | Company | `companies.id` | 0 records | Specific spare parts catalog |
| `unit_configs` | `id` | Company | `companies.id` | 0 records | Measurement units configuration |
| `ratio_configs` | `id` | Company | `companies.id`, `products.id` | 1 records | Raw material to finished product conversion |
| `alembic_version` | `version_num` | System Global | None | 1 records | Tracks current migration revision |
| `duplicate_repair_logs` | `id` | System Global | None | 16 records | Ad-hoc repair script log (Not in models.py) |
| `user_company_permissions` | `id` | Multi-Tenant | Legacy | 6 records | Obsolete permission table (Deprecated) |

---

## 3. Database Entity-Relationship Diagram (ERD)

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ COMPANIES : "owns"
    ORGANIZATIONS ||--o{ ROLES : "defines"
    COMPANIES ||--o{ USERS : "employs"
    USERS ||--o{ USER_ROLES : "assigned"
    ROLES ||--o{ USER_ROLES : "assigned_to"
    ROLES ||--o{ ROLE_PERMISSIONS : "has"
    PERMISSIONS ||--o{ ROLE_PERMISSIONS : "granted"

    COMPANIES ||--o{ ACCOUNTS : "maintains"
    ACCOUNTS ||--o{ TRANSACTIONS : "posts"
    COMPANIES ||--o{ TRANSACTIONS : "records"

    COMPANIES ||--o{ EMPLOYEES : "employs"
    EMPLOYEES ||--o{ ATTENDANCES : "logs"
    EMPLOYEES ||--o{ WAGE_RECORDS : "earns"
    EMPLOYEES ||--o{ PAYROLLS : "receives"

    COMPANIES ||--o{ PRODUCTS : "stocks"
    PRODUCT_TYPES ||--o{ PRODUCTS : "classifies"
    COMPANIES ||--o{ VENDORS : "buys_from"
    VENDORS ||--o{ RAW_MATERIAL_PURCHASES : "supplies"
    PRODUCTS ||--o{ RAW_MATERIAL_PURCHASES : "purchased_as"
    PRODUCTS ||--o{ PRODUCT_ENTRIES : "manufactured"
    EMPLOYEES ||--o{ PRODUCT_ENTRIES : "produced_by"

    COMPANIES ||--o{ CLIENTS : "sells_to"
    CLIENTS ||--o{ INVOICES : "billed"
    INVOICES ||--o{ INVOICE_ITEMS : "contains"
    PRODUCTS ||--o{ INVOICE_ITEMS : "sold_in"

    COMPANIES ||--o{ GST_CUSTOMERS : "bills"
    COMPANIES ||--o{ GST_INVOICES : "issues"
    GST_INVOICES ||--o{ GST_INVOICE_ITEMS : "contains"

    COMPANIES ||--o{ ASSETS : "owns"
    ASSETS ||--o{ VEHICLES : "specialized_as"
    ASSETS ||--o{ FACTORY_ASSETS : "specialized_as"
    VEHICLES ||--o{ VEHICLE_DOCUMENTS : "has"
    VEHICLES ||--o{ VEHICLE_MAINTENANCE_RECORDS : "serviced"
    VEHICLE_MAINTENANCE_RECORDS ||--o{ VEHICLE_MAINTENANCE_PARTICULARS : "items"
    FACTORY_ASSETS ||--o{ FACTORY_MAINTENANCE_RECORDS : "serviced"
    FACTORY_MAINTENANCE_RECORDS ||--o{ FACTORY_MAINTENANCE_PARTICULARS : "items"
```

---

## 4. Database Schema Inconsistencies & Technical Debt

### A. Triplicate Asset & Expense Architecture
The database suffers from three competing generations of asset models that exist simultaneously:
1. **Specific Vehicle Tables:** `vehicles`, `vehicle_documents`, `vehicle_maintenance_records`, `vehicle_maintenance_particulars`, `vehicle_maintenance_documents`.
2. **Specific Factory Machinery Tables:** `factory_assets`, `factory_maintenance_records`, `factory_maintenance_particulars`.
3. **Generalized Asset Tables:** `assets`, `asset_maintenance`, `asset_maintenance_parts`, `asset_expenses`, `asset_expense_parts`, `asset_documents`.
4. **Generic Expense Tables:** `expenses`, `expense_types`, `expense_cost_fields`, `expense_cost_items`, `expense_attachments`.

*Impact:* `vehicles` and `factory_assets` both contain an `asset_id` column, but they are populated inconsistently. In the live database backup, `vehicles` has 1 record, `assets` has 1 record, and `factory_assets` has 0 records. If a unified dynamic asset system is introduced, these redundant tables must be consolidated.

### B. Missing Foreign Key Constraints (Loose IDs)
Several high-volume financial tables use loose integers without `FOREIGN KEY` constraints:
- `gst_invoices.customer_id` (references `gst_customers.id` without FK)
- `gst_invoices.sale_id` (references `invoices.id` without FK)
- `gst_invoices.payment_account_id` (references `accounts.id` without FK)
- `gst_invoice_items.invoice_id` (references `gst_invoices.id` without FK)
- `transactions.related_record_id` and `transactions.source_record_id` (polymorphic integers without relational constraints)
- `inventory_ledger.item_id` and `inventory_ledger.source_record_id` (polymorphic integers without relational constraints)

*Risk:* Hard deletes on parent records (such as deleting an invoice or account) leave unreferenced orphan financial entries in `transactions` and `gst_invoice_items`.

### C. Inconsistent Table Naming: British vs American
- Database table name: `organizations` (created in migration `f5a1d7b8e9c2`)
- Pre-existing legacy table: `organisations` (British spelling)
- `models.py` uses alias `Organisation = Organization` to maintain backward compatibility.

### D. Missing Migration Version Locking
`main.py` contains inline calls to 6 independent migration scripts (`migrate_wage_payroll.py`, `migrate_purchase_payment.py`, `migrate_registry.py`, `migrate_consolidation.py`, `migrate_org_company_credentials.py`, `migrate_master_restructure.py`). These scripts run outside the standard Alembic version graph (`alembic_version`), causing schema drift between Alembic revisions and production execution.

