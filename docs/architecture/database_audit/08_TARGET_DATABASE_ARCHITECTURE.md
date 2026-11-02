# 08 — Target Database Architecture

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Single-Source-of-Truth  
**Audit Timestamp:** 2026-11-02T00:35:00+05:30  
**Scope:** Consolidated Target Schema, Multi-Tenant Hierarchy, Functional Domain Mapping  
**Mode:** Architectural Design Specification  

---

## 1. Architectural Blueprint & Core Principles

The target database architecture consolidates the SS Coir Account Manager database into a unified, high-integrity schema on Hostinger MySQL:

1. **Strict 3-Tier Hierarchy:** `Organization -> Company -> Operational Domains`.
2. **Online Cloud-First:** All database interaction flows through `FastAPI Backend -> Hostinger MySQL`. Zero local SQLite, zero client-side direct database drivers.
3. **Universal Asset Unification:** All physical assets (Vehicles, Factory Machines, IT/Electronics, Real Estate, Solar, Pumps) are managed under the unified `universal_assets` engine.
4. **Central Ledger Financial Integrity:** Every monetary transaction (GST invoices, raw material purchases, worker wages, asset maintenance payments, utility expenses) posts an immutable entry to `transactions`.
5. **Granular RBAC:** 4 tiers of access control (System, Organization, Company, Read-Only) mapped through `roles`, `user_roles`, `role_permissions`, and `permissions`.

---

## 2. Multi-Tenant Entity Relationship Diagram

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ COMPANIES : "owns (1:N)"
    ORGANIZATIONS ||--o{ ROLES : "defines org-level roles"
    ORGANIZATIONS ||--o{ USERS : "employs"
    COMPANIES ||--o{ USER_ROLES : "scopes role assignments"
    ROLES ||--o{ USER_ROLES : "assigned to user"
    USERS ||--o{ USER_ROLES : "holds"
    ROLES ||--o{ ROLE_PERMISSIONS : "grants"
    PERMISSIONS ||--o{ ROLE_PERMISSIONS : "defined by"

    COMPANIES ||--o{ UNIVERSAL_ASSETS : "owns assets"
    COMPANIES ||--o{ TRANSACTIONS : "records ledger entries"
    COMPANIES ||--o{ ACCOUNTS : "manages accounts"
    COMPANIES ||--o{ GST_INVOICES : "issues sales"
    COMPANIES ||--o{ RAW_MATERIAL_PURCHASES : "purchases husk/coir"
    COMPANIES ||--o{ EMPLOYEES : "employs workers"
    COMPANIES ||--o{ PRODUCTS : "manufactures"
    COMPANIES ||--o{ EXPENSES : "incurs overhead"

    UNIVERSAL_ASSETS ||--o{ ASSET_FIELD_VALUES : "has custom values"
    UNIVERSAL_ASSETS ||--o{ ASSET_MAINTENANCE_RECORDS : "services"
    UNIVERSAL_ASSETS ||--o{ UNIVERSAL_ASSET_DOCUMENTS : "stores docs"
    UNIVERSAL_ASSET_DOCUMENTS ||--o| ASSET_DOCUMENT_BLOBS : "stores binary"

    ASSET_MAINTENANCE_RECORDS ||--o{ ASSET_MAINTENANCE_PARTICULARS : "line items"
    ASSET_MAINTENANCE_RECORDS ||--o{ ASSET_MAINTENANCE_PARTS : "consumed spares"
    ASSET_MAINTENANCE_RECORDS ||--o{ ASSET_MAINTENANCE_PAYMENTS : "generates voucher"
    ASSET_MAINTENANCE_PAYMENTS ||--|| TRANSACTIONS : "posts to ledger"

    GST_INVOICES ||--o{ GST_INVOICE_ITEMS : "line items"
    GST_CUSTOMERS ||--o{ GST_INVOICES : "billed to"

    EMPLOYEES ||--o{ ATTENDANCES : "records shift"
    EMPLOYEES ||--o{ WAGE_RECORDS : "earns wage"
    EMPLOYEES ||--o{ PAYROLLS : "monthly statement"
```

---

## 3. Functional Domain Architecture & Schema Specifications

The consolidated target architecture consists of **56 pristine functional tables** organized across 10 functional modules:

### Module 1: Multi-Tenant Core & RBAC (7 Tables)
- `organizations`: Root enterprise group entity (`organization_id`, `org_name`, `code`, `is_active`).
- `companies`: Workspace tenant entity (`id`, `organization_id`, `name`, `code`, `gst`, `is_active`).
- `users`: User identity and credentials (`id`, `organization_id`, `company_id`, `username`, `hashed_password`, `is_active`).
- `roles`: Role definitions (`id`, `organization_id`, `name`, `code`, `scope`, `is_system_role`).
- `user_roles`: Multi-tenant user-to-role assignment junction (`user_role_id`, `user_id`, `role_id`, `company_id`, `organization_id`).
- `permissions`: Authoritative permission capabilities catalog (`id`, `permission_code`, `module`, `screen`, `tab_name`, `action`).
- `role_permissions`: Role grants junction (`id`, `role_id`, `permission_id`).

### Module 2: Universal Asset Management & Dynamic Forms (8 Tables)
- `universal_assets`: Core asset register (`id`, `company_id`, `organization_id`, `asset_type_id`, `asset_code`, `name`, `purchase_cost`, `salvage_value`, `status`).
- `asset_types`: 12 universal asset categories and subtypes (`id`, `company_id`, `organization_id`, `name`, `category`, `scope`).
- `asset_sections`: Dynamic layout sections (`id`, `asset_type_id`, `section_name`, `sort_order`).
- `asset_field_definitions`: Field layout configuration (`id`, `asset_type_id`, `section_id`, `field_name`, `field_type`, `is_required`).
- `asset_lookup_fields`: Central 94+ field lookup library (`id`, `category`, `subtype`, `field_code`, `data_type`, `input_control`).
- `asset_field_values`: EAV value storage (`id`, `asset_id`, `field_def_id`, `value_text`, `value_number`, `value_date`, `value_boolean`).
- `universal_asset_documents`: Document metadata (`id`, `asset_id`, `document_type`, `file_name`, `mime_type`).
- `asset_document_blobs`: Binary MySQL `LONGBLOB` storage (`id`, `document_id`, `blob_data`).

### Module 3: Asset Maintenance, Repairs & Spare Parts (7 Tables)
- `asset_maintenance_records`: Maintenance event headers (`id`, `company_id`, `asset_id`, `service_type`, `service_date`, `workshop_name`, `total_amount`).
- `asset_maintenance_particulars`: Line item costs (`id`, `record_id`, `particular_name`, `cost`, `tax_percent`).
- `asset_maintenance_payments`: Payment vouchers (`id`, `maintenance_record_id`, `payment_account_id`, `amount`, `payment_date`).
- `asset_maintenance_parts`: Consumed spare parts (`id`, `maintenance_record_id`, `spare_part_id`, `quantity`, `unit_cost`).
- `asset_expenses`: Fuel, toll, insurance, and statutory expenses (`id`, `company_id`, `asset_id`, `expense_type`, `amount`).
- `asset_expense_parts`: Spare parts tied to operating expenses (`id`, `expense_id`, `spare_part_id`, `quantity`).
- `spare_parts`: Spare part stock balance (`id`, `company_id`, `category_id`, `part_name`, `part_number`, `stock_quantity`, `unit_cost`).
- `spare_part_categories`: Spare categories (`id`, `company_id`, `name`).

### Module 4: Central Ledger & Financial Accounts (2 Tables)
- `transactions`: Central Transaction Engine (`id`, `company_id`, `txn_date`, `txn_type`, `module`, `category`, `amount`, `payment_account`, `source_module`, `source_record_id`).
- `accounts`: Payment accounts (`id`, `company_id`, `name`, `type`, `opening_balance`, `current_balance`, `active`).

### Module 5: Sales, Invoicing & Customers (3 Tables)
- `gst_invoices`: Outward GST sales tax invoices (`id`, `company_id`, `customer_id`, `invoice_number`, `invoice_date`, `total_taxable`, `total_gst`, `grand_total`).
- `gst_invoice_items`: Line items (`id`, `invoice_id`, `product_id`, `hsn_code`, `quantity`, `unit_price`, `cgst_rate`, `sgst_rate`, `igst_rate`).
- `gst_customers`: Customer directory (`id`, `company_id`, `name`, `gstin`, `address`, `state`, `state_code`, `phone`).

### Module 6: Raw Material Purchases & Vendors (2 Tables)
- `raw_material_purchases`: Coconut husk and raw coir purchase logs (`id`, `company_id`, `vendor_id`, `purchase_date`, `loads`, `weight_metric_tons`, `total_cost`).
- `vendors`: Supplier directory (`id`, `company_id`, `name`, `phone`, `gstin`, `address`).

### Module 7: Production & Inventory (6 Tables)
- `products`: Finished coir products and raw inventory items (`id`, `company_id`, `product_type_id`, `name`, `hsn_code`, `unit_price`).
- `product_types`: Product categorization (`id`, `company_id`, `name`).
- `product_entries`: Manufacturing production output (`id`, `company_id`, `product_id`, `production_date`, `quantity_produced`).
- `inventory_ledger`: Stock movements (`id`, `company_id`, `product_id`, `txn_type`, `quantity`, `unit_rate`).
- `job_types`: Factory operations (`id`, `company_id`, `name`, `rate_per_unit`).
- `job_work_entries`: Shift jobwork outputs (`id`, `company_id`, `job_type_id`, `employee_id`, `date`, `units_completed`).

### Module 8: HR & Payroll (4 Tables)
- `employees`: Factory workers, staff, and technicians (`id`, `company_id`, `name`, `designation`, `wage_type`, `daily_rate`, `is_active`).
- `attendances`: Daily attendance logs (`id`, `company_id`, `employee_id`, `date`, `status`, `overtime_hours`).
- `wage_records`: Worker earnings accruals (`id`, `company_id`, `employee_id`, `date`, `amount_earned`, `is_paid`).
- `payrolls`: Monthly payroll statements (`id`, `company_id`, `employee_id`, `month`, `year`, `gross_salary`, `net_salary`, `status`).

### Module 9: General Operational Expenses (5 Tables)
- `expenses`: General factory expense vouchers (`id`, `company_id`, `expense_type_id`, `expense_date`, `amount`, `description`).
- `expense_types`: Expense categories (`id`, `company_id`, `name`).
- `expense_attachments`: Scanned receipt files (`id`, `expense_id`, `file_name`, `file_path`).
- `expense_cost_items`: Multi-item breakdowns (`id`, `expense_id`, `item_name`, `amount`).
- `expense_cost_fields`: Dynamic category fields (`id`, `expense_type_id`, `field_name`).

### Module 10: Infrastructure, Notifications, Settings & Audits (12 Tables)
- `app_configurations`: Master key-value settings (`id`, `company_id`, `organisation_id`, `config_key`, `config_value`).
- `unit_configs`: Measurement units (`id`, `company_id`, `unit_name`, `symbol`).
- `ratio_configs`: Production ratios (`id`, `company_id`, `name`, `ratio_value`).
- `audit_logs`: Security and mutation audit trail (`id`, `company_id`, `organisation_id`, `user_id`, `username`, `action`, `entity_type`, `created_at`).
- `alembic_version`: Migration schema tracker (`version_num`).
- `notifications`: Alerts and reminders (`id`, `company_id`, `user_id`, `title`, `message`, `status`).
- `notification_providers`: Gateway credentials (`id`, `provider_type`, `is_active`).
- `notification_provider_health`: Health monitoring (`id`, `provider_id`, `status`, `latency_ms`).
- `notification_provider_audits`: Mutation log (`id`, `provider_id`, `action`).
- `notification_provider_outage_logs`: Incident logs (`id`, `provider_id`, `outage_start`, `outage_end`).
- `notification_delivery_attempts`: Delivery history (`id`, `notification_id`, `provider_id`, `attempt_number`, `status`).
- `organisations` (SQL VIEW): Read-only compatibility view.

---

## 4. Schema Reduction Metrics

- **Current Hostinger MySQL objects:** **74**
- **Deprecated / Duplicate tables to retire (0 rows):** **18**
- **Target Pristine Hostinger MySQL objects:** **56** (55 base tables + 1 view)
- **Net Schema Reduction:** **24.3% cleaner schema with ZERO data loss**.

