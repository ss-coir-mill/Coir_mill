# 01 — Production Database Inventory

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Production (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
**Audit Timestamp:** 2026-11-02T00:15:00+05:30  
**Mode:** READ-ONLY Non-Destructive Static & Runtime Inspection  
**Audit Status:** COMPLETE — No production data modified  

---

## 1. Executive Database Overview

An exhaustive, live inspection of the production Hostinger MySQL database was conducted. The schema comprises **74 total database objects**:
- **73 Base Tables** (Engine: InnoDB, Character Set: utf8mb4, Collation: utf8mb4_general_ci / utf8mb4_unicode_ci)
- **1 SQL View** (`organisations` — compatibility view over `organizations`)
- **0 Triggers**
- **0 Stored Procedures / Routines**

### Aggregate Record Statistics
- **Total active records across all tables:** **2,836 rows**
- **Tables containing records (>0 rows):** **23 tables**
- **Tables currently with zero records (0 rows):** **51 tables**
- **Foreign Key constraints active:** **56 explicit InnoDB foreign key constraints**
- **Alembic migration revision:** `f5a1d7b8e9c2`

---

## 2. Comprehensive Inventory by Architectural Domain

Each database object is classified according to the audit criteria:
- **`REQUIRED`**: Actively utilized by current production application features.
- **`LEGACY`**: Predecessor schema replaced by modernized architecture (e.g., legacy vehicle/factory tables replaced by Universal Asset Management).
- **`DUPLICATE`**: Parallel table duplicating responsibility of another primary table.
- **`UNUSED`**: Auxiliary table currently containing 0 rows, unreferenced or transitional.
- **`ORPHANED`**: Contains records referencing deleted or invalid foreign entities.
- **`VIEW / ARCHIVE`**: Read-only compatibility views or historical schema backups.

---

### A. Multi-Tenant Core, User Management & RBAC

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`organizations`** | InnoDB | 2 | `organization_id` (auto_increment) | None | **REQUIRED** | Root multi-tenant entity. Holds top-level corporate organizations (`SS GROUP`, `Test Isolation Org`). |
| **`organisations`** | VIEW | 2 | N/A (Maps to `organizations.organization_id`) | None | **VIEW** | SQL VIEW projecting `organizations` with British English spelling (`id`, `name`) for legacy compatibility. |
| **`companies`** | InnoDB | 3 | `id` (auto_increment) | `organization_id` -> `organizations.organization_id` | **REQUIRED** | Operating company workspaces (`SS COIR MILL`, `SS COIR SUBSTRATES`, `Test Isolation Company`). |
| **`users`** | InnoDB | 19 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED / ORPHANED** | User authentication profiles, credentials, access levels. *Note: 15 records have orphaned `organization_id=1`.* |
| **`roles`** | InnoDB | 7 | `id` (auto_increment) | `organization_id` -> `organizations.organization_id` | **REQUIRED** | System-, organization-, and company-scoped role definitions (`SuperAdmin`, `OrgAdmin`, `Manager`, etc.). |
| **`user_roles`** | InnoDB | 8 | `user_role_id` (auto_increment) | `company_id` -> `companies.id`<br>`role_id` -> `roles.id`<br>`user_id` -> `users.id` | **REQUIRED** | User-to-role assignment junction. Stores company and organization scope of active roles. |
| **`role_permissions`** | InnoDB | 546 | `id` (auto_increment) | `role_id` -> `roles.id`<br>`permission_id` -> `permissions.id` | **REQUIRED** | Granular permission grants linking roles to permission capability codes. |
| **`permissions`** | InnoDB | 312 | `id` (auto_increment) | None | **REQUIRED** | Authoritative system permission catalog (features, screens, tabs, actions). |
| **`_archive_role_companies`** | InnoDB | 0 | None | None | **ARCHIVE** | Legacy transitional table created during role normalization; 0 rows. |
| **`_archive_user_company_permissions`**| InnoDB | 0 | None | None | **ARCHIVE** | Legacy transitional table from permission overhaul; 0 rows. |

---

### B. Universal Asset Management & Dynamic Form Builder

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`universal_assets`** | InnoDB | 0 | `id` (auto_increment) | `asset_type_id` -> `asset_types.id`<br>`company_id` -> `companies.id` | **REQUIRED** | Core universal asset register across all 12 categories (acquisition cost, depreciation, location, status). |
| **`asset_types`** | InnoDB | 96 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`organization_id` -> `organizations.organization_id` | **REQUIRED** | Asset subtype catalog (Desktop Computer, Submersible Pump, Tractor, Coir Dehusker, etc.). |
| **`asset_sections`** | InnoDB | 276 | `id` (auto_increment) | `asset_type_id` -> `asset_types.id` | **REQUIRED** | Dynamic form layout sections (General Details, Engine Specs, Electrical Specs, etc.). |
| **`asset_field_definitions`** | InnoDB | 1,344 | `id` (auto_increment) | `asset_type_id` -> `asset_types.id`<br>`section_id` -> `asset_sections.id`<br>`lookup_field_id` -> `asset_lookup_fields.id` | **REQUIRED** | Dynamic field specifications, validation rules, data types, and options per asset subtype. |
| **`asset_lookup_fields`** | InnoDB | 94 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`organization_id` -> `organizations.organization_id` | **REQUIRED** | Master lookup library: 94+ predefined reusable fields across 12 asset categories. |
| **`asset_field_values`** | InnoDB | 0 | `id` (auto_increment) | `asset_id` -> `universal_assets.id`<br>`field_def_id` -> `asset_field_definitions.id` | **REQUIRED** | EAV table storing typed values (text, number, date, boolean) for registered universal assets. |
| **`universal_asset_documents`**| InnoDB | 0 | `id` (auto_increment) | `asset_id` -> `universal_assets.id` | **REQUIRED** | Document attachment metadata for universal assets (invoices, RC, insurance). |
| **`asset_document_blobs`** | InnoDB | 0 | `id` (auto_increment) | `document_id` -> `universal_asset_documents.id` | **REQUIRED** | Binary MySQL `LONGBLOB` store for uploaded asset documents (Decision 34). |
| **`asset_legacy_mappings`** | InnoDB | 0 | `id` (auto_increment) | None | **LEGACY** | Mapping registry for transitioning old vehicle/factory IDs to universal asset UUIDs. |

---

### C. Legacy Asset & Maintenance Tables (Pre-Universal Architecture)

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`assets`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **DUPLICATE / LEGACY** | Legacy asset register; superseded by `universal_assets`. |
| **`vehicles`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **DUPLICATE / LEGACY** | Isolated vehicle table; superseded by Universal Asset category "Logistics & Transport Vehicles". |
| **`factory_assets`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **DUPLICATE / LEGACY** | Isolated factory machinery table; superseded by Universal Asset category "Factory & Manufacturing Machinery". |
| **`vehicle_documents`** | InnoDB | 0 | `id` (auto_increment) | `vehicle_id` -> `vehicles.id` | **LEGACY** | Legacy vehicle document attachments; superseded by `universal_asset_documents`. |
| **`vehicle_maintenance_documents`**| InnoDB | 0 | `id` (auto_increment) | `maintenance_id` -> `vehicle_maintenance_records.id` | **LEGACY** | Legacy workshop receipts for vehicles; superseded by universal document blobs. |
| **`asset_documents`** | InnoDB | 0 | `id` (auto_increment) | `asset_id` -> `assets.id` | **LEGACY** | Legacy asset document metadata table. |
| **`vehicle_maintenance_records`**| InnoDB | 0 | `id` (auto_increment) | `vehicle_id` -> `vehicles.id`<br>`company_id` -> `companies.id` | **LEGACY** | Old vehicle service entries; superseded by `asset_maintenance_records`. |
| **`vehicle_maintenance_particulars`**| InnoDB| 0 | `id` (auto_increment) | `maintenance_id` -> `vehicle_maintenance_records.id` | **LEGACY** | Detailed bill items for old vehicle services. |
| **`factory_maintenance_records`**| InnoDB | 0 | `id` (auto_increment) | `asset_id` -> `factory_assets.id`<br>`company_id` -> `companies.id` | **LEGACY** | Old machinery service entries; superseded by `asset_maintenance_records`. |
| **`factory_maintenance_particulars`**| InnoDB| 0 | `id` (auto_increment) | `maintenance_id` -> `factory_maintenance_records.id` | **LEGACY** | Detailed repair items for old factory machines. |

---

### D. Asset Maintenance, Service Payments & Spare Parts

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`asset_maintenance_records`**| InnoDB | 0 | `id` (auto_increment) | `asset_id` -> `universal_assets.id`<br>`company_id` -> `companies.id` | **REQUIRED** | Central maintenance records for universal assets (services, breakdowns, schedules). |
| **`asset_maintenance_particulars`**| InnoDB| 0 | `id` (auto_increment) | `record_id` -> `asset_maintenance_records.id` | **REQUIRED** | Line items for maintenance bills (labor charges, oil changes, machining). |
| **`asset_maintenance_payments`**| InnoDB | 0 | `id` (auto_increment) | `maintenance_record_id` -> `asset_maintenance_records.id` | **REQUIRED** | Maintenance payment vouchers linked directly to Central Transaction Ledger. |
| **`asset_maintenance_parts`** | InnoDB | 0 | `id` (auto_increment) | `maintenance_record_id` -> `asset_maintenance_records.id`<br>`spare_part_id` -> `spare_parts.id` | **REQUIRED** | Replaced spare parts tied to maintenance jobs; deducts inventory. |
| **`asset_expenses`** | InnoDB | 0 | `id` (auto_increment) | `asset_id` -> `universal_assets.id`<br>`company_id` -> `companies.id` | **REQUIRED** | Operational expense tracking (fuel, road tax, permit renewals) for assets. |
| **`asset_expense_parts`** | InnoDB | 0 | `id` (auto_increment) | `expense_id` -> `asset_expenses.id`<br>`spare_part_id` -> `spare_parts.id` | **REQUIRED** | Component consumption tracking within asset expenses. |
| **`asset_maintenance`** | InnoDB | 0 | `id` (auto_increment) | `asset_id` -> `universal_assets.id`<br>`company_id` -> `companies.id` | **DUPLICATE** | Parallel legacy maintenance table; superseded by `asset_maintenance_records`. |
| **`spare_parts`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`category_id` -> `spare_part_categories.id` | **REQUIRED** | Inventory catalog for machinery and vehicle spare components. |
| **`spare_part_categories`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Categorization for spare parts (Electrical, Bearings, Hydraulic, Belts). |

---

### E. Financials, Daily Ledger & Central Accounting Engine

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`transactions`** | InnoDB | 1 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Central Transaction Engine. Single source of financial truth for all vouchers, cash, and bank entries. |
| **`accounts`** | InnoDB | 6 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | General Ledger payment accounts (Cash, Bank accounts, Petty cash). |

---

### F. Sales, Invoicing, Customers & Purchases

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`gst_invoices`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`customer_id` -> `gst_customers.id` | **REQUIRED** | Outward sales GST tax invoices (B2B / B2C). |
| **`gst_invoice_items`** | InnoDB | 0 | `id` (auto_increment) | `invoice_id` -> `gst_invoices.id`<br>`product_id` -> `products.id` | **REQUIRED** | Line items for GST invoices (HSN, rate, CGST, SGST, IGST). |
| **`gst_customers`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Customer master records with GSTIN, billing, and shipping details. |
| **`invoices`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`client_id` -> `clients.id` | **DUPLICATE / LEGACY** | Legacy non-GST invoice table; superseded by `gst_invoices`. |
| **`invoice_items`** | InnoDB | 0 | `id` (auto_increment) | `invoice_id` -> `invoices.id` | **DUPLICATE / LEGACY** | Line items for legacy invoices. |
| **`clients`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **DUPLICATE / LEGACY** | Legacy client accounts; superseded by `gst_customers`. |
| **`raw_material_purchases`**| InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`vendor_id` -> `vendors.id` | **REQUIRED** | Coconut husk and raw coir purchase vouchers with moisture/weight metrics. |
| **`vendors`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Vendor accounts for raw material and supplier purchases. |

---

### G. Inventory, Products & Manufacturing Production

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`products`** | InnoDB | 4 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`product_type_id` -> `product_types.id` | **REQUIRED** | Manufactured products and raw material catalog (Coir Fibre, Pith Blocks, etc.). |
| **`product_types`** | InnoDB | 8 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Product classification types (Finished Goods, By-Products, Raw Stock). |
| **`product_entries`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`product_id` -> `products.id` | **REQUIRED** | Finished goods production output entries from defibring and bailing. |
| **`inventory_ledger`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`product_id` -> `products.id` | **REQUIRED** | Perpetual inventory valuation and stock movement register. |
| **`job_types`** | InnoDB | 14 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Production operation types (Dehusking, Pith Washing, Block Pressing). |
| **`job_work_entries`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`job_type_id` -> `job_types.id` | **REQUIRED** | Production shift job-work records. |

---

### H. Human Resources & Payroll

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`employees`** | InnoDB | 1 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Factory staff, workers, drivers, and machine operators. |
| **`attendances`** | InnoDB | 1 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`employee_id` -> `employees.id` | **REQUIRED** | Daily shift attendance, half-day, and overtime tracking. |
| **`wage_records`** | InnoDB | 1 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`employee_id` -> `employees.id` | **REQUIRED** | Piece-rate and daily wage accruals for factory workers. |
| **`payrolls`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`employee_id` -> `employees.id` | **REQUIRED** | Monthly payroll disbursement and deduction statements. |

---

### I. General Operational Expenses

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`expenses`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id`<br>`expense_type_id` -> `expense_types.id` | **REQUIRED** | General administrative and factory utility expenses. |
| **`expense_types`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Expense categorisation (Electricity, Factory Refreshments, Rent). |
| **`expense_attachments`**| InnoDB | 0 | `id` (auto_increment) | `expense_id` -> `expenses.id` | **REQUIRED** | File vouchers attached to expense claims. |
| **`expense_cost_items`** | InnoDB | 0 | `id` (auto_increment) | `expense_id` -> `expenses.id` | **REQUIRED** | Breakdown of multi-item expense bills. |
| **`expense_cost_fields`**| InnoDB | 0 | `id` (auto_increment) | `expense_type_id` -> `expense_types.id` | **REQUIRED** | Dynamic cost parameters for specific expense categories. |

---

### J. Configurations, Conversion Units & Lookups

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`app_configurations`** | InnoDB | 69 | `id` (auto_increment) | None | **REQUIRED** | System, organization, and company key-value settings and preferences. |
| **`unit_configs`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Master measurement units (Kg, Metric Ton, Bales, Bundles). |
| **`ratio_configs`** | InnoDB | 0 | `id` (auto_increment) | `company_id` -> `companies.id` | **REQUIRED** | Conversion ratios (e.g. Husk to Fibre extraction ratio). |

---

### K. Notifications, System Auditing & Infrastructure

| Table Name | Engine | Rows | Primary Key | Foreign Keys | Classification | Purpose & Domain Analysis |
| :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| **`audit_logs`** | InnoDB | 84 | `id` (auto_increment) | None | **REQUIRED** | Security audit trail recording mutations, logins, and permission changes. |
| **`alembic_version`** | InnoDB | 1 | `version_num` | None | **REQUIRED** | Schema migration version tracker (`f5a1d7b8e9c2`). |
| **`notifications`** | InnoDB | 0 | `id` (auto_increment) | None | **REQUIRED** | Outgoing alerts, renewal reminders, and system notifications. |
| **`notification_providers`** | InnoDB | 0 | `id` (auto_increment) | None | **REQUIRED** | SMS, WhatsApp, and Email gateway configurations. |
| **`notification_provider_health`**| InnoDB| 0 | `id` (auto_increment) | `provider_id` -> `notification_providers.id` | **REQUIRED** | Automated health checks, latency, and uptime logs for providers. |
| **`notification_provider_audits`**| InnoDB| 0 | `id` (auto_increment) | `provider_id` -> `notification_providers.id` | **REQUIRED** | Audit log for provider configuration mutations. |
| **`notification_provider_outage_logs`**| InnoDB| 0 | `id` (auto_increment) | `provider_id` -> `notification_providers.id` | **REQUIRED** | Incident tracking for external notification outages. |
| **`notification_delivery_attempts`**| InnoDB| 0 | `id` (auto_increment) | `notification_id` -> `notifications.id`<br>`provider_id` -> `notification_providers.id` | **REQUIRED** | Delivery status and retry history for sent alerts. |

---

## 3. Database Summary Table

| Category | Total Tables | Active (With Rows) | Empty (0 Rows) | Total Rows |
| :--- | :---: | :---: | :---: | :---: |
| **Multi-Tenant & RBAC** | 10 (incl. view & archives) | 7 | 3 | 896 |
| **Universal Asset Management** | 9 | 4 | 5 | 1,810 |
| **Legacy Asset Tables** | 10 | 0 | 10 | 0 |
| **Maintenance & Spare Parts** | 9 | 0 | 9 | 0 |
| **Financials & Central Ledger** | 2 | 2 | 0 | 7 |
| **Sales, Invoicing & Purchases**| 8 | 0 | 8 | 0 |
| **Inventory & Production** | 6 | 3 | 3 | 26 |
| **HR & Payroll** | 4 | 3 | 1 | 3 |
| **General Expenses** | 5 | 0 | 5 | 0 |
| **Configurations & Units** | 3 | 1 | 2 | 69 |
| **Notifications, Audits & Infra**| 8 | 2 | 6 | 85 |
| **TOTAL** | **74** | **22 base + 1 view** | **51** | **2,836** |

