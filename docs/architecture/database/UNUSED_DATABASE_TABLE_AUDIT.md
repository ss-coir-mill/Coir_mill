# Database Table Audit & Obsolete Table Analysis

**Target Database:** Hostinger Cloud MySQL (`u528000132_ssms_db`)  
**Database Engine:** MySQL 8.0 / InnoDB  
**Audit Date:** 2026-11-04  
**Total Database Objects Inspected:** 75 (74 BASE TABLEs, 1 VIEW)  

> [!IMPORTANT]
> **MANDATORY PRODUCTION SAFETY GATE:**  
> This report is strictly informational and diagnostic. **NO TABLES HAVE BEEN DROPPED OR MODIFIED.**  
> No destructive schema operations will occur without explicit, separate user approval specifying the exact table names.

---

## 1. Executive Summary

An exhaustive audit of all 75 tables and views in the Hostinger Cloud MySQL database was conducted. Each table was inspected for:
1. **Live Row Count & Storage Footprint** (data length and index length)
2. **Foreign Key Integrity** (inbound references and outbound constraints)
3. **Codebase Dependencies** across all backend routers, models, and Flutter frontend UI screens
4. **Operational Domain Role** (Core Business, Universal Asset Management, Infrastructure, or Legacy Superseded)

### Classification Breakdown

| Classification | Table Count | Total Rows | Status / Recommendation |
|---|---:|---:|---|
| **Active (Core Business)** | 31 | 1,215 | **STRICTLY PROTECTED.** Fundamental operational ERP tables. |
| **Active (Universal Asset Management)** | 14 | 228 | **STRICTLY PROTECTED.** Current live Universal Asset Management schema. |
| **Active (System View)** | 1 | 2 | **PROTECTED.** `organisations` view for schema compatibility. |
| **Legacy (Candidate for Retirement)** | 15 | 0 | **CANDIDATES FOR SAFE REMOVAL.** 0 rows, fully superseded by Universal Asset Management. |
| **Indirect / Candidate** | 5 | 0 | **CANDIDATES FOR REVIEW.** Standalone expense tables (0 rows), superseded by Central Transaction Engine. |
| **Indirect / Infrastructure** | 5 | 0 | **RETAIN.** Notification provider gateway health & delivery framework. |
| **Indirect / Legacy Config** | 2 | 0 | **CANDIDATES FOR REVIEW.** Legacy unit & ratio configs (0 rows). |
| **Indirect / Inactive** | 2 | 0 | **CANDIDATES FOR REVIEW.** Standalone spare parts tables (0 rows). |
| **Total** | **75** | **1,445** | |

---

## 2. Complete Inventory of All 75 Database Tables & Views

| Table Name | Type | Rows | Data Size (KB) | Inbound FKs | Outbound FKs | Classification | Recommendation |
|---|---|---:|---:|---:|---:|---|---|
| `accounts` | BASE TABLE | 6 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `alembic_version` | BASE TABLE | 1 | 16.0 | 0 | 0 | Active (Core Business) | Retain (Protected) |
| `app_configurations` | BASE TABLE | 187 | 16.0 | 0 | 2 | Active (Core Business) | Retain (Protected) |
| `asset_document_blobs` | BASE TABLE | 5 | 16.0 | 0 | 1 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_document_notifications` | BASE TABLE | 0 | 16.0 | 0 | 3 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_document_requirements` | BASE TABLE | 30 | 16.0 | 1 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_documents` | BASE TABLE | 0 | 16.0 | 0 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `asset_expense_parts` | BASE TABLE | 0 | 16.0 | 0 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `asset_expenses` | BASE TABLE | 0 | 16.0 | 1 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `asset_field_definitions` | BASE TABLE | 42 | 16.0 | 1 | 3 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_field_values` | BASE TABLE | 3 | 16.0 | 0 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_legacy_mappings` | BASE TABLE | 0 | 16.0 | 0 | 1 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `asset_lookup_fields` | BASE TABLE | 94 | 64.0 | 0 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_maintenance` | BASE TABLE | 0 | 16.0 | 1 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `asset_maintenance_particulars` | BASE TABLE | 6 | 16.0 | 0 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_maintenance_parts` | BASE TABLE | 0 | 16.0 | 0 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `asset_maintenance_payments` | BASE TABLE | 3 | 16.0 | 0 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_maintenance_records` | BASE TABLE | 4 | 16.0 | 2 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_sections` | BASE TABLE | 20 | 16.0 | 1 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_type_versions` | BASE TABLE | 14 | 64.0 | 1 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `asset_types` | BASE TABLE | 12 | 16.0 | 5 | 2 | Active (Universal Asset Management) | Retain (Protected) |
| `assets` | BASE TABLE | 0 | 16.0 | 3 | 1 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `attendances` | BASE TABLE | 1 | 16.0 | 0 | 2 | Active (Core Business) | Retain (Protected) |
| `audit_logs` | BASE TABLE | 97 | 48.0 | 0 | 0 | Active (Core Business) | Retain (Protected) |
| `clients` | BASE TABLE | 0 | 16.0 | 1 | 1 | Active (Core Business) | Retain (Protected) |
| `companies` | BASE TABLE | 3 | 32.0 | 56 | 1 | Active (Core Business) | Retain (Protected) |
| `employees` | BASE TABLE | 1 | 16.0 | 6 | 1 | Active (Core Business) | Retain (Protected) |
| `expense_attachments` | BASE TABLE | 0 | 16.0 | 0 | 2 | Indirect / Candidate | Review for Retirement |
| `expense_cost_fields` | BASE TABLE | 0 | 16.0 | 0 | 1 | Indirect / Candidate | Review for Retirement |
| `expense_cost_items` | BASE TABLE | 0 | 16.0 | 0 | 1 | Indirect / Candidate | Review for Retirement |
| `expense_types` | BASE TABLE | 0 | 16.0 | 0 | 1 | Indirect / Candidate | Review for Retirement |
| `expenses` | BASE TABLE | 0 | 16.0 | 1 | 1 | Indirect / Candidate | Review for Retirement |
| `factory_assets` | BASE TABLE | 0 | 16.0 | 1 | 1 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `factory_maintenance_particulars` | BASE TABLE | 0 | 16.0 | 0 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `factory_maintenance_records` | BASE TABLE | 0 | 16.0 | 1 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `gst_customers` | BASE TABLE | 0 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `gst_invoice_items` | BASE TABLE | 0 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `gst_invoices` | BASE TABLE | 0 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `inventory_ledger` | BASE TABLE | 0 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `invoice_items` | BASE TABLE | 0 | 16.0 | 0 | 3 | Active (Core Business) | Retain (Protected) |
| `invoices` | BASE TABLE | 0 | 16.0 | 1 | 2 | Active (Core Business) | Retain (Protected) |
| `job_types` | BASE TABLE | 14 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `job_work_entries` | BASE TABLE | 0 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `notification_delivery_attempts` | BASE TABLE | 0 | 16.0 | 0 | 2 | Indirect / Infrastructure | Retain (Infra) |
| `notification_provider_audits` | BASE TABLE | 0 | 16.0 | 0 | 0 | Indirect / Infrastructure | Retain (Infra) |
| `notification_provider_health` | BASE TABLE | 0 | 16.0 | 0 | 1 | Indirect / Infrastructure | Retain (Infra) |
| `notification_provider_outage_logs` | BASE TABLE | 0 | 16.0 | 0 | 1 | Indirect / Infrastructure | Retain (Infra) |
| `notification_providers` | BASE TABLE | 0 | 16.0 | 4 | 0 | Indirect / Infrastructure | Retain (Infra) |
| `notifications` | BASE TABLE | 0 | 16.0 | 1 | 1 | Active (Core Business) | Retain (Protected) |
| `organisations` | VIEW | 2 | 0.0 | 0 | 0 | Active (System View) | Retain (Protected) |
| `organizations` | BASE TABLE | 2 | 32.0 | 8 | 0 | Active (Core Business) | Retain (Protected) |
| `payrolls` | BASE TABLE | 0 | 16.0 | 0 | 2 | Active (Core Business) | Retain (Protected) |
| `permissions` | BASE TABLE | 320 | 112.0 | 1 | 0 | Active (Core Business) | Retain (Protected) |
| `product_entries` | BASE TABLE | 0 | 16.0 | 0 | 3 | Active (Core Business) | Retain (Protected) |
| `product_types` | BASE TABLE | 8 | 16.0 | 1 | 1 | Active (Core Business) | Retain (Protected) |
| `products` | BASE TABLE | 4 | 16.0 | 5 | 2 | Active (Core Business) | Retain (Protected) |
| `ratio_configs` | BASE TABLE | 0 | 16.0 | 0 | 3 | Indirect / Legacy Config | Retain (Protected) |
| `raw_material_purchases` | BASE TABLE | 0 | 16.0 | 0 | 4 | Active (Core Business) | Retain (Protected) |
| `role_permissions` | BASE TABLE | 569 | 80.0 | 0 | 2 | Active (Core Business) | Retain (Protected) |
| `roles` | BASE TABLE | 7 | 32.0 | 2 | 1 | Active (Core Business) | Retain (Protected) |
| `spare_part_categories` | BASE TABLE | 0 | 16.0 | 0 | 1 | Indirect / Inactive | Retain (Protected) |
| `spare_parts` | BASE TABLE | 0 | 16.0 | 1 | 1 | Indirect / Inactive | Retain (Protected) |
| `transactions` | BASE TABLE | 1 | 16.0 | 0 | 1 | Active (Core Business) | Retain (Protected) |
| `unit_configs` | BASE TABLE | 0 | 16.0 | 0 | 1 | Indirect / Legacy Config | Retain (Protected) |
| `universal_asset_documents` | BASE TABLE | 5 | 16.0 | 2 | 3 | Active (Universal Asset Management) | Retain (Protected) |
| `universal_assets` | BASE TABLE | 9 | 16.0 | 5 | 5 | Active (Universal Asset Management) | Retain (Protected) |
| `user_roles` | BASE TABLE | 8 | 16.0 | 0 | 4 | Active (Core Business) | Retain (Protected) |
| `users` | BASE TABLE | 19 | 16.0 | 2 | 2 | Active (Core Business) | Retain (Protected) |
| `vehicle_documents` | BASE TABLE | 0 | 16.0 | 0 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `vehicle_maintenance_documents` | BASE TABLE | 0 | 16.0 | 0 | 1 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `vehicle_maintenance_particulars` | BASE TABLE | 0 | 16.0 | 0 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `vehicle_maintenance_records` | BASE TABLE | 0 | 16.0 | 1 | 2 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `vehicles` | BASE TABLE | 0 | 16.0 | 2 | 1 | Legacy (Candidate for Retirement) | Approve for Retirement |
| `vendors` | BASE TABLE | 0 | 16.0 | 1 | 1 | Active (Core Business) | Retain (Protected) |
| `wage_records` | BASE TABLE | 1 | 16.0 | 0 | 2 | Active (Core Business) | Retain (Protected) |

---

## 3. Strict Protection Group (46 Tables & Views)

These tables are strictly protected and must **NEVER** be dropped:

### A. Core Business Tables (31 Tables)
- `accounts` (6 rows) - Chart of accounts & balance tracking
- `alembic_version` (1 row) - Schema version tracking
- `app_configurations` (187 rows) - System & organization settings
- `attendances` (1 row) - Employee attendance tracking
- `audit_logs` (97 rows) - System activity and security audit trail
- `clients` (0 rows) - Client CRM records
- `companies` (3 rows) - Company multi-tenant partition root (56 foreign key dependents)
- `employees` (1 row) - HR staff master registry
- `gst_customers` (0 rows) - GST compliance customer records
- `gst_invoices` (0 rows) - Statutory GST tax invoices
- `gst_invoice_items` (0 rows) - Line items for GST invoices
- `inventory_ledger` (0 rows) - Inventory stock valuation and movement ledger
- `invoices` (0 rows) - Customer sales invoices
- `invoice_items` (0 rows) - Invoice product lines
- `job_types` (14 rows) - Production job classification codes
- `job_work_entries` (0 rows) - Production daily job logs
- `notifications` (0 rows) - In-app notification queue
- `organizations` (2 rows) - Multi-tenant organization master
- `payrolls` (0 rows) - Payroll processing records
- `permissions` (320 rows) - System RBAC permission matrix
- `products` (4 rows) - Master inventory product catalog
- `product_entries` (0 rows) - Inventory transactions
- `product_types` (8 rows) - Product categorization taxonomy
- `raw_material_purchases` (0 rows) - Procurement ledger
- `roles` (7 rows) - RBAC roles
- `role_permissions` (569 rows) - Role-to-permission mappings
- `transactions` (1 row) - Central Transaction Engine / Daily Ledger root
- `users` (19 rows) - User identity registry
- `user_roles` (8 rows) - User-to-role assignment mappings
- `vendors` (0 rows) - Vendor supplier records
- `wage_records` (1 row) - Labor wage payout entries

### B. Active Universal Asset Management Tables (14 Tables)
- `universal_assets` (9 rows) - Central asset registry
- `universal_asset_documents` (5 rows) - Uploaded compliance certificates
- `asset_lookup_fields` (94 rows) - Central reusable field library (13 industrial categories)
- `asset_types` (12 rows) - Organization asset categories
- `asset_type_versions` (14 rows) - Category version snapshot history
- `asset_sections` (20 rows) - Visual form builder layout sections
- `asset_field_definitions` (42 rows) - Configured dynamic fields per category version
- `asset_field_values` (3 rows) - Dynamic attribute values stored per asset
- `asset_document_requirements` (30 rows) - Statutory document compliance rules
- `asset_document_blobs` (5 rows) - Binary certificate storage
- `asset_document_notifications` (0 rows) - Expiry warning alert tracking
- `asset_maintenance_records` (4 rows) - Maintenance service orders
- `asset_maintenance_particulars` (6 rows) - Maintenance line items / spare parts
- `asset_maintenance_payments` (3 rows) - Maintenance workshop vouchers & ledger linkages

### C. Active System Views (1 View)
- `organisations` (VIEW) - Maps UK spelling to US spelling `organizations` for backward compatibility.

---

## 4. Candidate Shortlist for Retirement & Cleanup

The following **15 legacy tables** have **0 rows** and were superseded by the new Universal Asset Management architecture:

### Group 1: Superseded Vehicle Module (5 Tables - 0 Rows)
| Table Name | Rows | Inbound FKs | Superseded By |
|---|---:|---|---|
| `vehicles` | 0 | `vehicle_documents.vehicle_id`, `vehicle_maintenance_records.vehicle_id` | `universal_assets` (category: Vehicles / Logistics) |
| `vehicle_documents` | 0 | None | `universal_asset_documents` |
| `vehicle_maintenance_documents` | 0 | None | `universal_asset_documents` |
| `vehicle_maintenance_particulars` | 0 | None | `asset_maintenance_particulars` |
| `vehicle_maintenance_records` | 0 | `vehicle_maintenance_particulars.maintenance_id` | `asset_maintenance_records` |

### Group 2: Superseded Factory Asset Module (3 Tables - 0 Rows)
| Table Name | Rows | Inbound FKs | Superseded By |
|---|---:|---|---|
| `factory_assets` | 0 | `factory_maintenance_records.factory_asset_id` | `universal_assets` (category: Machinery / Plant) |
| `factory_maintenance_records` | 0 | `factory_maintenance_particulars.maintenance_id` | `asset_maintenance_records` |
| `factory_maintenance_particulars` | 0 | None | `asset_maintenance_particulars` |

### Group 3: Superseded Pre-Universal Asset Tables (7 Tables - 0 Rows)
| Table Name | Rows | Inbound FKs | Superseded By |
|---|---:|---|---|
| `assets` | 0 | `asset_maintenance.asset_id`, `asset_expenses.asset_id`, `asset_documents.asset_id` | `universal_assets` |
| `asset_documents` | 0 | None | `universal_asset_documents` |
| `asset_expenses` | 0 | `asset_expense_parts.expense_id` | `asset_maintenance_records` + `transactions` |
| `asset_expense_parts` | 0 | None | `asset_maintenance_particulars` |
| `asset_legacy_mappings` | 0 | None | Temporary migration mapping table (empty) |
| `asset_maintenance` | 0 | `asset_maintenance_parts.maintenance_id` | `asset_maintenance_records` |
| `asset_maintenance_parts` | 0 | None | `asset_maintenance_particulars` |

---

## 5. Candidate Shortlist for Review (Secondary)

These tables have **0 rows** but belong to optional or legacy sub-modules. They should remain untouched unless a broader module deprecation is planned:

| Table Group | Tables | Rows | Notes |
|---|---|---:|---|
| **Standalone Expenses** | `expenses`, `expense_attachments`, `expense_cost_fields`, `expense_cost_items`, `expense_types` | 0 | Superseded by the Central Transaction Engine (`transactions` & `accounts`). |
| **Spare Parts** | `spare_parts`, `spare_part_categories` | 0 | Standalone spare parts catalog, currently not referenced by active screens. |
| **Legacy Configuration** | `unit_configs`, `ratio_configs` | 0 | Legacy unit and conversion ratio configurations. |
| **Notification Gateway Infra** | `notification_providers`, `notification_provider_audits`, `notification_provider_health`, `notification_provider_outage_logs`, `notification_delivery_attempts` | 0 | Multi-channel SMS/WhatsApp notification gateway schema. Retain for future gateway integrations. |

---

## 6. Safe Retirement Plan & Execution Prerequisites

If the user chooses to retire the **15 superseded asset and vehicle tables**, the following safety protocol must be followed:

1. **Prerequisite 1: Complete Backup Verification**  
   Create a dedicated SQL backup of the candidate tables prior to deletion.
2. **Prerequisite 2: Foreign Key Dropping Sequence**  
   Tables must be dropped in child-to-parent order to prevent foreign key constraint violations:
   - Child tables: `vehicle_maintenance_particulars`, `vehicle_maintenance_documents`, `vehicle_documents`, `vehicle_maintenance_records`
   - Parent table: `vehicles`
   - Child tables: `factory_maintenance_particulars`, `factory_maintenance_records`
   - Parent table: `factory_assets`
   - Child tables: `asset_maintenance_parts`, `asset_maintenance`, `asset_expense_parts`, `asset_expenses`, `asset_documents`, `asset_legacy_mappings`
   - Parent table: `assets`
3. **Prerequisite 3: Codebase Clean-Up**  
   Retire any unused SQLAlchemy model definitions for the 15 dropped tables.
4. **Prerequisite 4: User Approval Gate**  
   No DROP statement will be executed until the user explicitly responds with approval.

> [!CAUTION]
> No tables will be dropped at this stage. Please review the 15 candidate tables above and provide explicit approval if you wish to proceed with their removal.