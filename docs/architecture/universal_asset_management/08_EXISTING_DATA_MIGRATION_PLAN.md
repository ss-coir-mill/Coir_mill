# Existing Data Migration Plan – Universal Asset Management

> **Audit & Migration Date:** October 31, 2026  
> **Auditor Role:** Senior MySQL Database Architect & Data Migration Specialist  
> **Target Scope:** 100% Lossless Migration of Existing Vehicles, Machinery, Documents, and Historical Expenses  
> **Strict Rule:** Never drop, truncate, or alter existing legacy tables during migration. Maintain dual-read compatibility with full rollback capability.

---

## 1. Verified Legacy Data Baseline (Production Inventory)

From the verified live production database backup (`live_database_backup_20261022.sql`), the exact records to be migrated are:

| Legacy Source Table | Verified Live Records | Status / Nature of Data |
| :--- | :--- | :--- |
| `assets` | **1 record** (`id=1`) | Base asset record linked to the company's primary fleet vehicle. |
| `vehicles` | **1 record** (`id=1`, `asset_id=1`) | Eicher Lorry (`TN-33-AX-1234`), Driver: Murugan, FC & Insurance dates. |
| `vehicle_documents` | **2 records** (`vehicle_id=1`) | Uploaded RC and Insurance certificate files. |
| `asset_expenses` | **1 record** (`asset_id=1`) | Operational diesel expense logged against the vehicle. |
| `factory_assets` | **0 records** | Empty table in production backup. |
| `vehicle_maintenance_records` | **0 records** | Empty table (maintenance was recorded in `asset_maintenance`). |
| `factory_maintenance_records` | **0 records** | Empty table in production backup. |
| `asset_maintenance` | **0 records** | Empty table in production backup. |
| `asset_maintenance_parts` | **0 records** | Empty table in production backup. |
| `transactions` | **6 records** | Financial journal containing linked debits with `source_module = 'VEHICLE_MANAGEMENT'`. |

---

## 2. Comprehensive Field-by-Field Migration Mapping

```mermaid
flowchart LR
    subgraph Legacy["Existing Legacy Tables"]
        V["vehicles (id=1, vehicle_number, fuel_type, current_km, fc_expiry...)"]
        A["assets (id=1, name, purchase_cost, purchase_date, status...)"]
        VD["vehicle_documents (id=1,2, file_path, expiry_date...)"]
        AE["asset_expenses (id=1, amount, date, description...)"]
    end

    subgraph Pipeline["Migration Transformation Engine (Idempotent Python Script)"]
        SEED["Step 1: Seed Asset Types & Field Definitions ('VEHICLE', 'MACHINERY')"]
        MAP_AST["Step 2: Migrate Core Entity into 'assets' Table (Preserving ID=1)"]
        MAP_VAL["Step 3: Extract & Insert Dynamic Attributes into 'asset_field_values'"]
        MAP_DOC["Step 4: Migrate Documents into 'asset_documents'"]
        MAP_TXN["Step 5: Verify 'transactions' Source Module Compatibility"]
    end

    subgraph Target["Proposed Universal Schema"]
        U_AST[("assets (id=1, asset_code='TN-33-AX-1234', name='Eicher Lorry')")]
        U_VAL[("asset_field_values (current_km=45000, fc_expiry='2027-03-31')")]
        U_DOC[("asset_documents (file_path, document_type)")]
        U_LEG[("asset_legacy_mappings (legacy_table, legacy_id, new_asset_id)")]
    end

    V --> MAP_AST
    A --> MAP_AST
    V --> MAP_VAL
    VD --> MAP_DOC
    AE --> MAP_TXN

    SEED --> MAP_AST
    MAP_AST --> U_AST
    MAP_AST --> U_LEG
    MAP_VAL --> U_VAL
    MAP_DOC --> U_DOC
```

### Transformation Mapping Details:

| Existing Table & Field | Target Table | Target Field | Data Transformation / Value Mapping | Potential Risk & Safeguard |
| :--- | :--- | :--- | :--- | :--- |
| `vehicles.id = 1` | `assets` | `id` | Preserved as Primary Key `id = 1` to guarantee relational continuity. | If ID conflict exists, map via `asset_legacy_mappings`. Here `assets.id = 1` already matches `vehicles.asset_id = 1`. |
| `vehicles.vehicle_number` | `assets` | `asset_code` | Uppercase trimmed string (`TN-33-AX-1234`). | Unique per company constraint. Checked prior to insertion. |
| `vehicles.vehicle_name` | `assets` | `name` | String (`Eicher Lorry`). If null, default to `vehicle_number`. | None. |
| `vehicles.status` | `assets` | `status` | Normalized to standard status (`Active`). | None. |
| `assets.purchase_cost` | `assets` | `purchase_cost` | Float $\rightarrow$ Decimal(15, 2) (`purchase_cost`). | None. |
| `assets.purchase_date` | `assets` | `purchase_date` | String date parsed to `DATE` format. | None. |
| `vehicles.company_id` | `assets` | `company_id` | Preserved directly (`company_id = 1`). | Verified against `companies` table. |
| `vehicles.vehicle_type` | `asset_field_values` | `value_text` | Mapped to `field_code = 'vehicle_type'` definition ID. | Matches `app_configurations` category `Vehicle Type`. |
| `vehicles.current_km` | `asset_field_values` | `value_number` | Converted to Decimal (`45000.00`). | Field type `number`. |
| `vehicles.fuel_type` | `asset_field_values` | `value_text` | String (`Diesel`). | Field type `dropdown`. |
| `vehicles.driver` | `asset_field_values` | `value_text` | String (`Murugan`). | Field type `text` / `employee_lookup`. |
| `vehicles.insurance_expiry`| `asset_field_values` | `value_date` | Parsed to `DATE` format (`2026-12-31`). | Critical for Dashboard automated reminders. |
| `vehicles.fc_expiry` | `asset_field_values` | `value_date` | Parsed to `DATE` format (`2027-03-31`). | Critical for Dashboard automated reminders. |
| `vehicle_documents.*` | `asset_documents` | `*` | Direct migration: `asset_id = 1`, `file_path`, `file_name`, `expiry_date`. | Physical files on Render disk (`uploads/`) remain untouched. |
| `asset_expenses.*` | `transactions` | `*` | Verified that ledger entry already exists in `transactions`. | Zero financial drift; no duplicate transactions created. |

---

## 3. Legacy ID Mapping & Relational Integrity

To guarantee that historical links in other tables (such as `transactions.source_record_id`) remain 100% resolvable, a dedicated mapping table is created during the migration phase:

```sql
CREATE TABLE asset_legacy_mappings (
    id INT AUTO_INCREMENT PRIMARY KEY,
    legacy_table VARCHAR(50) NOT NULL, -- 'vehicles', 'factory_assets', 'asset_maintenance'
    legacy_id INT NOT NULL,
    new_asset_id INT NOT NULL,
    migrated_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_legacy_map UNIQUE (legacy_table, legacy_id)
);
```

When any screen or report queries an old record, the adapter uses this table to resolve the new universal asset entity instantly.

---

## 4. Multi-Generation Matching & De-Duplication Protocol

In cases where legacy records were entered into both `assets` and `vehicles`:
1. **Primary Match (Relational Link):** If `vehicles.asset_id` matches `assets.id`, the records are joined as a single universal asset.
2. **Secondary Match (Registration / Serial No):** If `vehicles.vehicle_number` matches `assets.asset_code` or `assets.name`, they are merged under the existing `assets.id`.
3. **Unmatched Legacy Records:** If a vehicle has no matching `assets` record, a new `assets` row is generated, and the cross-reference is logged in `asset_legacy_mappings`.
4. **Zero-Deletion Guarantee:** The original `vehicles` and `factory_assets` tables are left untouched as read-only historical archives.

---

## 5. Rollback Strategy & Verification Checkpoints

The migration script will be written in Python (`backend/migrate_to_universal_assets.py`) following strict transactional safety:

```mermaid
sequenceDiagram
    autonumber
    participant Runner as Migration Runner
    participant DB as Cloud MySQL
    participant Log as Migration Audit Log

    Runner->>DB: START TRANSACTION
    Runner->>DB: CREATE TABLE IF NOT EXISTS asset_types, asset_sections, etc.
    Runner->>DB: Seed Predefined Types ('VEHICLE', 'MACHINERY', 'ELECTRICAL')
    Runner->>DB: Migrate vehicles & assets into new schema
    Runner->>DB: Verify Record Counts (Total Migrated == Total Source)
    alt Verification Check Fails
        Runner->>DB: ROLLBACK
        Runner->>Log: Log Verification Error & Abort
    else Verification Check Passes
        Runner->>DB: COMMIT TRANSACTION
        Runner->>Log: Log Migration Success (Audit Timestamp)
    end
```

### Rollback Steps (If Required):
1. Because legacy tables (`vehicles`, `factory_assets`, `vehicle_documents`) are never modified or dropped, rolling back is as simple as dropping the new tables (`asset_field_values`, `asset_field_definitions`, `asset_types`, `asset_legacy_mappings`) and pointing the Flutter frontend back to the legacy screens.
2. Zero data loss risk to core manufacturing, sales, or payroll operations.

