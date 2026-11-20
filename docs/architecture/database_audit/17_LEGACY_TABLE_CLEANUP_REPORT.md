# 17 - SS Coir Account Manager: Legacy Table Cleanup Report

## 1. Executive Summary

During the initial production database inventory, 18 tables were identified as obsolete, duplicate, or historical staging artifacts from prior development iterations. These included old vehicle tables, legacy factory assets, pre-universal asset structures, legacy invoice drafts, and temporary migration archives.

Prior to execution:
- Every candidate table was inspected and confirmed to contain **0 rows**.
- Foreign key dependencies were mapped across the entire database to ensure child-to-parent deletion order.
- A pre-implementation backup was verified and preserved (`db_backup_pre_implementation_20261102_002801.sql` / `.json`).
- Backward compatibility objects (`organisations` SQL VIEW and `companies.organisation_id`) were explicitly retained.

Alembic migration revision `c9d3e5f2a1b4` was executed against Hostinger Cloud MySQL, safely retiring all obsolete tables with zero business data loss.

---

## 2. Retired Legacy Tables Inventory

| Table Name | Pre-Drop Row Count | Category | Replacement Modern Structure |
| :--- | :---: | :--- | :--- |
| `_archive_role_companies` | 0 | Migration Archive | `user_roles` (multi-tenant junction) |
| `_archive_user_company_permissions` | 0 | Migration Archive | `user_roles` (multi-tenant junction) |
| `asset_legacy_mappings` | 0 | Mapping Table | `asset_types`, `asset_field_definitions` |
| `vehicle_maintenance_documents` | 0 | Legacy Vehicles | `universal_asset_documents` |
| `vehicle_maintenance_particulars` | 0 | Legacy Vehicles | `universal_asset_maintenance_records` |
| `vehicle_documents` | 0 | Legacy Vehicles | `universal_asset_documents` |
| `vehicle_maintenance_records` | 0 | Legacy Vehicles | `universal_asset_maintenance_records` |
| `vehicles` | 0 | Legacy Vehicles | `universal_assets` (Asset Type: Vehicle) |
| `factory_maintenance_particulars` | 0 | Legacy Factory | `universal_asset_maintenance_records` |
| `factory_maintenance_records` | 0 | Legacy Factory | `universal_asset_maintenance_records` |
| `factory_assets` | 0 | Legacy Factory | `universal_assets` (Asset Type: Machine/Factory) |
| `asset_maintenance_particulars` | 0 | Pre-Universal Assets | `universal_asset_maintenance_records` |
| `asset_maintenance_payments` | 0 | Pre-Universal Assets | `universal_asset_maintenance_records` |
| `asset_maintenance_parts` | 0 | Pre-Universal Assets | `universal_asset_maintenance_records` |
| `asset_expense_parts` | 0 | Pre-Universal Assets | `universal_asset_maintenance_records` |
| `asset_expenses` | 0 | Pre-Universal Assets | `universal_asset_maintenance_records` |
| `asset_maintenance_records` | 0 | Pre-Universal Assets | `universal_asset_maintenance_records` |
| `asset_documents` | 0 | Pre-Universal Assets | `universal_asset_documents` |
| `asset_maintenance` | 0 | Pre-Universal Assets | `universal_asset_maintenance_records` |
| `assets` | 0 | Pre-Universal Assets | `universal_assets` (Universal Asset Register) |
| `invoice_items` | 0 | Legacy Invoicing | `gst_invoice_items` |
| `invoices` | 0 | Legacy Invoicing | `gst_invoices` |
| `clients` | 0 | Legacy Invoicing | `gst_customers` |

---

## 3. Post-Cleanup Database Metrics

- **Total Tables/Views Before**: 74
- **Total Tables/Views After**: 51
- **Preserved Views**: `organisations` (SQL VIEW) intact for backward compatibility.
- **Financial Ledgers**:
  - `transactions`: 1 row (Sum: 2000.0) [100% INTACT]
  - `accounts`: 6 rows (Balance Sum: -2000.0) [100% INTACT]
- **Tenant Entities**:
  - `organizations`: 2 [INTACT]
  - `companies`: 3 [INTACT]
  - `users`: 19 [INTACT]
  - `roles`: 7 [INTACT]
  - `user_roles`: 8 [INTACT]
- **Current Alembic Head**: `c9d3e5f2a1b4`

