# Universal Asset Database Design – SS Coir Account Manager

> **Audit & Design Date:** October 31, 2026  
> **Auditor Role:** Senior MySQL Database Architect & Systems Designer  
> **Target Schema:** `u528000132_ssms_db` (MySQL 8.0)  
> **Design Pattern:** Hybrid Typed-Core with Normalized Dynamic Metadata Attributes

---

## 1. Database Architectural Strategy: The Hybrid Typed-Core Model

When building a universal asset management system that supports diverse categories (Vehicles, Factory Machinery, Electrical Systems, Agriculture Tools, IT Assets, Real Estate), traditional database designs face a dilemma:
- **Approach 1 (One Table per Category):** Creates schema bloat (e.g. `vehicles`, `factory_assets`, `electrical_assets`), duplicate maintenance tables, and requires DDL alters every time a business adds a new asset category.
- **Approach 2 (Pure Key-Value / EAV):** Stores all data as un-typed string rows, destroying query performance, preventing database-level data integrity, and complicating SQL reporting.
- **Approach 3 (Monolithic JSON Blobs):** Drops all custom fields into a single `JSON` column. While flexible, it prevents foreign key constraints (e.g. referencing employees or vendors), hinders cross-tenant indexing, and complicates reporting.

### The Recommended Solution: Hybrid Typed-Core + Normalized Field Values
1. **Core Base Table (`assets`):** Retains fundamental, universal attributes shared across 100% of physical assets (`id`, `company_id`, `organization_id`, `asset_type_id`, `asset_code`, `name`, `status`, `purchase_date`, `purchase_cost`, `location`, `assigned_employee_id`). These are strictly typed and indexed for high-speed search and filtering.
2. **Metadata Catalog (`asset_types`, `asset_sections`, `asset_field_definitions`):** Defines the categories, UI layout sections, field types, validation rules, and dropdown options.
3. **Dynamic Field Values (`asset_field_values`):** Stores dynamic and category-specific attributes (`odometer_km`, `motor_hp`, `serial_number`, `voltage`) in a strongly-typed normalized value table.
4. **Maintenance & Servicing (`asset_maintenance`, `asset_maintenance_particulars`, `asset_maintenance_documents`):** Extends the core table to record universal maintenance events, spare parts, and invoices.

---

## 2. Complete Entity Specification Table

| Table Name | Business Responsibility | Primary Key | Foreign Keys | Tenant Ownership | Unique Constraints | Indexes | Migration Source |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `asset_types` | Master catalog of asset categories (Vehicle, Machinery, IT, Electrical...) | `id` (INT AUTO_INCREMENT) | `organization_id -> organizations.organization_id`, `company_id -> companies.id` | `organization_id` (NULL = System Template), `company_id` (NULL = Org-wide) | `uq_asset_type_scope_code` (`company_id`, `code`) | `(company_id, is_active)`, `(code)` | New Seed / Config |
| `asset_sections` | UI form groupings (General Specs, Operational Details, Insurance, Engine...) | `id` (INT AUTO_INCREMENT) | `asset_type_id -> asset_types.id` | Inherited via `asset_types` | `uq_asset_section_type_name` (`asset_type_id`, `name`) | `(asset_type_id, sort_order)` | New Config |
| `asset_field_definitions` | Dynamic field specifications, types, validation rules, dropdown options | `id` (INT AUTO_INCREMENT) | `section_id -> asset_sections.id`, `asset_type_id -> asset_types.id` | Inherited via `asset_types` | `uq_field_def_type_code` (`asset_type_id`, `field_code`) | `(asset_type_id, is_active)`, `(field_code)` | New Config |
| `assets` | Authoritative physical asset registry (Core universal columns) | `id` (INT AUTO_INCREMENT) | `company_id -> companies.id`, `asset_type_id -> asset_types.id`, `assigned_to_id -> employees.id` | `company_id` (NOT NULL), `organization_id` (Indexed) | `uq_asset_company_code` (`company_id`, `asset_code`) | `(company_id, asset_type_id, status)`, `(asset_code)`, `(purchase_date)` | `assets`, `vehicles`, `factory_assets` |
| `asset_field_values` | Dynamic attribute values for specific assets | `id` (INT AUTO_INCREMENT) | `asset_id -> assets.id` (ON DELETE CASCADE), `field_def_id -> asset_field_definitions.id` | Inherited via `assets.company_id` | `uq_asset_field_val` (`asset_id`, `field_def_id`) | `(asset_id)`, `(field_def_id)`, `(value_text(50))`, `(value_number)` | Specific columns in `vehicles`, `factory_assets` |
| `asset_documents` | Attachments, contracts, RC, insurance policies, photos | `id` (INT AUTO_INCREMENT) | `asset_id -> assets.id` (ON DELETE CASCADE), `company_id -> companies.id` | `company_id` (NOT NULL) | None | `(asset_id, document_type)`, `(expiry_date)` | `vehicle_documents`, `asset_documents` |
| `asset_maintenance` | Universal service logs, repair batches, inspections | `id` (INT AUTO_INCREMENT) | `asset_id -> assets.id` (ON DELETE RESTRICT), `company_id -> companies.id`, `payment_account_id -> accounts.id` | `company_id` (NOT NULL) | None | `(company_id, asset_id, maintenance_date)`, `(next_due_date)` | `asset_maintenance`, `vehicle_maintenance_records` |
| `asset_maintenance_particulars` | Line-item breakdowns (Spare parts, labour charges, oil, lathe work) | `id` (INT AUTO_INCREMENT) | `maintenance_id -> asset_maintenance.id` (ON DELETE CASCADE), `spare_part_id -> spare_parts.id` | Inherited via `asset_maintenance` | None | `(maintenance_id)` | `asset_maintenance_parts`, `vehicle_maintenance_particulars` |
| `asset_maintenance_documents` | Invoices, workshop bills, replaced part photos | `id` (INT AUTO_INCREMENT) | `maintenance_id -> asset_maintenance.id` (ON DELETE CASCADE), `company_id -> companies.id` | `company_id` (NOT NULL) | None | `(maintenance_id)` | `vehicle_maintenance_documents` |
| `asset_maintenance_field_definitions` | Dynamic fields specific to maintenance events per asset type | `id` (INT AUTO_INCREMENT) | `asset_type_id -> asset_types.id` | Inherited via `asset_types` | `uq_maint_field_code` (`asset_type_id`, `field_code`) | `(asset_type_id)` | New Config |
| `asset_maintenance_field_values` | Dynamic maintenance values (e.g. Odometer reading at service, engine hours)| `id` (INT AUTO_INCREMENT) | `maintenance_id -> asset_maintenance.id`, `field_def_id -> asset_maintenance_field_definitions.id` | Inherited via `asset_maintenance` | `uq_maint_field_val` (`maintenance_id`, `field_def_id`) | `(maintenance_id)` | New Config |

---

## 3. Proposed Database Entity-Relationship Diagram (ERD)

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ ASSET_TYPES : "configures_global"
    COMPANIES ||--o{ ASSET_TYPES : "customizes"
    ASSET_TYPES ||--o{ ASSET_SECTIONS : "contains"
    ASSET_SECTIONS ||--o{ ASSET_FIELD_DEFINITIONS : "groups"
    ASSET_TYPES ||--o{ ASSET_FIELD_DEFINITIONS : "defines"
    ASSET_TYPES ||--o{ ASSET_MAINTENANCE_FIELD_DEFINITIONS : "configures"

    COMPANIES ||--o{ ASSETS : "owns"
    ASSET_TYPES ||--o{ ASSETS : "categorizes"
    EMPLOYEES ||--o{ ASSETS : "custody_of"

    ASSETS ||--o{ ASSET_FIELD_VALUES : "holds"
    ASSET_FIELD_DEFINITIONS ||--o{ ASSET_FIELD_VALUES : "defines_type_for"

    ASSETS ||--o{ ASSET_DOCUMENTS : "has_files"
    
    ASSETS ||--o{ ASSET_MAINTENANCE : "serviced_under"
    ACCOUNTS ||--o{ ASSET_MAINTENANCE : "debited_from"
    
    ASSET_MAINTENANCE ||--o{ ASSET_MAINTENANCE_PARTICULARS : "itemizes"
    SPARE_PARTS ||--o{ ASSET_MAINTENANCE_PARTICULARS : "references_spare"
    
    ASSET_MAINTENANCE ||--o{ ASSET_MAINTENANCE_DOCUMENTS : "attaches_bill"
    ASSET_MAINTENANCE ||--o{ ASSET_MAINTENANCE_FIELD_VALUES : "holds_event_data"
    ASSET_MAINTENANCE_FIELD_DEFINITIONS ||--o{ ASSET_MAINTENANCE_FIELD_VALUES : "defines_field_for"

    ASSET_MAINTENANCE ||--o{ TRANSACTIONS : "posts_ledger_debit"
```

---

## 4. Detailed Column Schema & Type Definitions

### A. Table: `assets` (Core Entity)
```sql
CREATE TABLE assets (
    id INT AUTO_INCREMENT PRIMARY KEY,
    company_id INT NOT NULL,
    organization_id INT NULL,
    asset_type_id INT NOT NULL,
    asset_code VARCHAR(100) NOT NULL,
    name VARCHAR(255) NOT NULL,
    description TEXT NULL,
    model VARCHAR(255) NULL,
    serial_number VARCHAR(255) NULL,
    location VARCHAR(255) NULL,
    purchase_date DATE NULL,
    purchase_cost DECIMAL(15, 2) DEFAULT 0.00,
    status VARCHAR(50) DEFAULT 'Active', -- 'Active', 'Under Maintenance', 'Breakdown', 'Decommissioned', 'Disposed'
    assigned_to_id INT NULL,             -- FK to employees.id
    primary_image_url VARCHAR(500) NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    
    CONSTRAINT fk_assets_company FOREIGN KEY (company_id) REFERENCES companies(id) ON DELETE RESTRICT,
    CONSTRAINT fk_assets_org FOREIGN KEY (organization_id) REFERENCES organizations(organization_id) ON DELETE SET NULL,
    CONSTRAINT fk_assets_type FOREIGN KEY (asset_type_id) REFERENCES asset_types(id) ON DELETE RESTRICT,
    CONSTRAINT fk_assets_employee FOREIGN KEY (assigned_to_id) REFERENCES employees(id) ON DELETE SET NULL,
    CONSTRAINT uq_assets_company_code UNIQUE (company_id, asset_code)
);
```

### B. Table: `asset_field_definitions`
```sql
CREATE TABLE asset_field_definitions (
    id INT AUTO_INCREMENT PRIMARY KEY,
    asset_type_id INT NOT NULL,
    section_id INT NOT NULL,
    field_code VARCHAR(100) NOT NULL,    -- e.g., 'fuel_type', 'fc_expiry', 'motor_hp'
    field_name VARCHAR(150) NOT NULL,    -- Display label (e.g. 'Fitness Certificate Expiry')
    field_type VARCHAR(50) NOT NULL,     -- 'text', 'number', 'decimal', 'currency', 'date', 'dropdown', 'checkbox', 'multiline'
    is_required BOOLEAN DEFAULT FALSE,
    default_value TEXT NULL,
    lookup_category VARCHAR(100) NULL,   -- Links to app_configurations.category if dropdown
    options_json JSON NULL,              -- Inline custom options list ['Diesel', 'Petrol', 'EV']
    validation_regex VARCHAR(255) NULL,
    sort_order INT DEFAULT 0,
    is_active BOOLEAN DEFAULT TRUE,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    
    CONSTRAINT fk_afd_type FOREIGN KEY (asset_type_id) REFERENCES asset_types(id) ON DELETE CASCADE,
    CONSTRAINT fk_afd_section FOREIGN KEY (section_id) REFERENCES asset_sections(id) ON DELETE CASCADE,
    CONSTRAINT uq_afd_type_code UNIQUE (asset_type_id, field_code)
);
```

### C. Table: `asset_field_values`
```sql
CREATE TABLE asset_field_values (
    id INT AUTO_INCREMENT PRIMARY KEY,
    asset_id INT NOT NULL,
    field_def_id INT NOT NULL,
    value_text TEXT NULL,
    value_number DECIMAL(15, 4) NULL,
    value_date DATE NULL,
    value_boolean BOOLEAN NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    
    CONSTRAINT fk_afv_asset FOREIGN KEY (asset_id) REFERENCES assets(id) ON DELETE CASCADE,
    CONSTRAINT fk_afv_def FOREIGN KEY (field_def_id) REFERENCES asset_field_definitions(id) ON DELETE CASCADE,
    CONSTRAINT uq_afv_asset_def UNIQUE (asset_id, field_def_id)
);
```

---

## 5. Justification for EAV vs JSON Attributes

| Architectural Criterion | Normalized Typed EAV (`asset_field_values`) | Monolithic JSON Column (`assets.custom_fields`) | Chosen Approach |
| :--- | :--- | :--- | :--- |
| **Cross-Asset Indexing & Filtering** | **Superior:** Direct indexes on `(field_def_id, value_date)` enable instant queries for statutory reminders (e.g. FC/Insurance expiring in next 30 days). | **Inferior:** Requires functional indexes on virtual generated columns, creating MySQL maintenance overhead. | **Normalized EAV** |
| **Referential Integrity** | **Superior:** Foreign keys enforce that deleting an asset type or field cleanly cascades or restricts deletion. | **Poor:** Zero relational enforcement; orphaned JSON keys persist forever. | **Normalized EAV** |
| **Multi-Tenant Reporting** | **Superior:** Standard SQL joins allow group-by aggregates across custom fields (e.g. total fuel spent by Vehicle Type). | **Complex:** Requires proprietary MySQL `JSON_EXTRACT()` queries that are prone to type coercion bugs. | **Normalized EAV** |
| **Form Layout & Options** | Supported cleanly in metadata table `asset_field_definitions`. | Can store lightweight non-indexed UI options in `options_json`. | **Hybrid** |

