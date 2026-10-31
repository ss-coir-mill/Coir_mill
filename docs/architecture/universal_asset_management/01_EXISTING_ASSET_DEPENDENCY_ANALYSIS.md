# Existing Asset Dependency Analysis – SS Coir Account Manager

> **Audit & Analysis Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, Flutter Architect & Database Architect  
> **Target Scope:** Comprehensive Dependency & Codebase Tracing of Current Vehicle and Factory Machinery Modules  
> **Status:** Strictly Read-Only Investigation. Zero Source Code or Database Modifications.

---

## 1. Executive Summary

The current asset management subsystem is characterized by **structural fragmentation across three competing table generations** and an **architectural duality** where all operational asset persistence completely bypasses the containerized FastAPI backend, executing raw SQL directly from the mobile client over TCP port 3306 into remote MySQL (`srv1493.hstgr.io`).

This document presents the complete codebase tracing of every screen, widget, service, table, query, and transaction boundary currently governing Vehicle and Factory Machinery management.

---

## 2. Dual Data-Access Investigation: Direct MySQL vs FastAPI

### A. The Direct MySQL Channel (`DatabaseHelper` / `mysql_client`)
Every existing asset screen and service interacts with the database through `DatabaseHelper().database` using `MySQLConnectionPool`. 

| Component / File Path | Data Access Mechanism | Operations Executed | Tables Directly Queried / Mutated |
| :--- | :--- | :--- | :--- |
| `frontend/lib/services/api_service.dart` | Direct SQL via `DatabaseHelper` | `INSERT`, `UPDATE`, `DELETE`, `SELECT`, Transactions | `assets`, `vehicles`, `factory_assets`, `asset_maintenance`, `asset_maintenance_parts`, `asset_expenses`, `asset_expense_parts`, `asset_documents`, `vehicle_documents`, `vehicle_maintenance_documents` |
| `frontend/lib/services/vm_expense_service.dart` | Direct SQL via `DatabaseHelper` | Raw CRUD Queries | `expenses`, `expense_types`, `expense_cost_fields` |
| `frontend/lib/services/transaction_service.dart`| Direct SQL via `DatabaseHelper` | Balance calculation & journal logging | `transactions`, `accounts` |
| `frontend/lib/screens/vehicle_management_screen.dart` | Direct SQL via `ApiService` / `DatabaseHelper` | List querying, stats aggregation | `vehicles`, `assets`, `vehicle_documents` |
| `frontend/lib/screens/factory_management_screen.dart` | Direct SQL via `ApiService` / `DatabaseHelper` | List querying, machinery specs | `factory_assets`, `assets` |
| `frontend/lib/screens/asset_vehicle_detail_screen.dart`| Direct SQL via `ApiService` / `DatabaseHelper` | Profile, logs, document inspection | `vehicles`, `assets`, `asset_maintenance`, `vehicle_documents` |
| `frontend/lib/screens/asset_machine_detail_screen.dart`| Direct SQL via `ApiService` / `DatabaseHelper` | Profile, breakdown history | `factory_assets`, `assets`, `asset_maintenance` |
| `frontend/lib/screens/spare_parts_management_screen.dart`| Direct SQL via `ApiService` / `DatabaseHelper` | Taxonomy CRUD | `spare_parts`, `spare_part_categories` |
| `frontend/lib/widgets/asset_dialogs.dart` | Direct SQL via `ApiService` / `DatabaseHelper` | Vehicle/Machine insert dialogs | `assets`, `vehicles`, `factory_assets` |
| `frontend/lib/widgets/vehicle_maintenance_dialog.dart` | Direct SQL via `ApiService` / `DatabaseHelper` | Multi-line service bill creation | `asset_maintenance`, `asset_maintenance_parts`, `vehicle_maintenance_documents` |
| `frontend/lib/widgets/factory_asset_maintenance_dialog.dart`| Direct SQL via `ApiService` / `DatabaseHelper` | Servicing & parts replacement | `asset_maintenance`, `asset_maintenance_parts` |
| `frontend/lib/widgets/vehicle_document_dialog.dart` | Direct SQL via `ApiService` / `DatabaseHelper` | Document metadata persistence | `vehicle_documents` |

### B. The FastAPI REST Channel
- **FastAPI Endpoints for Assets:** **ZERO ENDPOINTS.**
  FastAPI has no routers or endpoints for assets, vehicles, machinery, or maintenance.
- **The Only FastAPI Touchpoint:** File storage via `POST /documents/upload` (`backend/routers/document_router.py`). When an invoice or RC document is attached, `ApiService.uploadDocument()` transmits the raw file via HTTP multipart to FastAPI, which saves the file on Render disk (`uploads/`) and returns the filename. The returned URL/filename is then written by the Flutter client directly into MySQL via raw SQL!

---

## 3. Detailed Tracing of the Three Table Generations

The database schema hosts three overlapping generations of asset entities:

```mermaid
graph TD
    subgraph GenC["Generation C (Generalized Asset Models)"]
        AST[("assets (id, asset_type, asset_code, name, purchase_cost...)")]
        AM[("asset_maintenance (id, asset_id, maintenance_type, cost...)")]
        AMP[("asset_maintenance_parts (id, maintenance_id, spare_part, cost...)")]
        AE[("asset_expenses (id, asset_id, expense_type, amount...)")]
        AD[("asset_documents (id, asset_id, document_type, file_path...)")]
    end

    subgraph GenA["Generation A (Specific Vehicle Models)"]
        VEH[("vehicles (id, asset_id, vehicle_number, vehicle_type, current_km...)")]
        VDOC[("vehicle_documents (id, vehicle_id, document_type, expiry_date...)")]
        VMREC[("vehicle_maintenance_records (id, vehicle_id, total_amount...)")]
        VMPART[("vehicle_maintenance_particulars (id, maintenance_id, particular...)")]
        VMDOC[("vehicle_maintenance_documents (id, maintenance_id, file_path...)")]
    end

    subgraph GenB["Generation B (Specific Factory Machine Models)"]
        FAC[("factory_assets (id, asset_id, asset_number, serial_number, motor_hp...)")]
        FMREC[("factory_maintenance_records (id, factory_asset_id, total_amount...)")]
        FMPART[("factory_maintenance_particulars (id, record_id, particular...)")]
    end

    AST -.->|asset_id FK| VEH
    AST -.->|asset_id FK| FAC
    AST -->|Primary Link| AM
    AM --> AMP
```

### Direct Code Inspection Findings:
1. **Dual Write Behavior on Asset Creation:**
   - In `ApiService.addVehicle()`: Flutter opens a client-side SQL transaction. It first inserts into `assets` (`asset_type = 'Vehicle'`), obtaining generated `asset_id`. Then it inserts into `vehicles` storing `asset_id`.
   - In `ApiService.addFactoryAsset()`: It first inserts into `assets` (`asset_type = 'Factory Machinery'`), obtaining `asset_id`. Then it inserts into `factory_assets` storing `asset_id`.
2. **Maintenance Table Redirection:**
   - Despite the existence of `vehicle_maintenance_records` (Gen A) and `factory_maintenance_records` (Gen B), `ApiService.saveVehicleMaintenance()` and `ApiService.addFactoryAssetMaintenance()` **write directly to `asset_maintenance` (Gen C)** and `asset_maintenance_parts` (Gen C)!
   - `vehicle_maintenance_records` and `factory_maintenance_records` contain **0 records** in the live production database backup (`live_database_backup_20261022.sql`). They are legacy artifacts!
3. **Document Inconsistencies:**
   - Statutory vehicle documents (FC, RC, Insurance) are written to `vehicle_documents` (referencing `vehicle_id`).
   - Vehicle maintenance invoice attachments are written to `vehicle_maintenance_documents` (referencing `maintenance_id`).
   - Machinery documents are written to `asset_documents` (referencing `asset_id`).
4. **Expense Duplication:**
   - Vehicle operational expenses (diesel, oil) are written via `VMExpenseService` to `expenses` and `expense_cost_items`, while `ApiService.addAssetExpense()` writes to `asset_expenses` and `asset_expense_parts`.

---

## 4. Current Primary Source of Truth Matrix

| Domain Entity | Primary Source of Truth | Secondary / Duplicate Table | Linking Column | Unsynchronized Fields |
| :--- | :--- | :--- | :--- | :--- |
| **Vehicles** | `vehicles` (1 live record) | `assets` (1 live record) | `vehicles.asset_id == assets.id` | `vehicles` has `current_km`, `fuel_type`, `driver`, `fc_expiry`; `assets` has `purchase_cost`, `purchase_date`. |
| **Machinery** | `factory_assets` (0 records) | `assets` (1 record) | `factory_assets.asset_id == assets.id` | `factory_assets` has `motor_hp`, `serial_number`, `particulars`. |
| **Maintenance**| `asset_maintenance` (0 records)| `vehicle_maintenance_records`, `factory_maintenance_records` | `asset_maintenance.asset_id == assets.id` | Gen A and B tables are completely unused by active code. |
| **Documents** | `vehicle_documents` | `asset_documents`, `vehicle_maintenance_documents` | `vehicle_id` vs `asset_id` vs `maintenance_id` | Highly fragmented across 3 tables. |
| **Expenses** | `transactions` (Authoritative) | `asset_expenses`, `expenses` | `transactions.source_record_id` | `transactions` holds the balance impact; `asset_expenses` holds itemized cost. |

---

## 5. Transaction Boundaries & Financial Flow

Every asset maintenance or expense operation that records a non-zero payment triggers `TransactionService.saveTransaction()`:

```mermaid
sequenceDiagram
    autonumber
    participant UI as Maintenance Dialog
    participant API as ApiService (Client SQL)
    participant TS as TransactionService
    participant DB as Cloud MySQL (srv1493.hstgr.io)

    UI->>API: saveVehicleMaintenance(data, particulars, docs)
    API->>DB: BEGIN TRANSACTION
    API->>DB: INSERT INTO asset_maintenance (...) -> recordId
    API->>DB: INSERT INTO asset_maintenance_parts (maintenance_id=recordId)
    API->>DB: INSERT INTO vehicle_maintenance_documents (maintenance_id=recordId)
    API->>DB: COMMIT TRANSACTION
    
    rect rgb(240, 248, 255)
    Note over API,TS: Financial Transaction Boundary
    API->>TS: saveTransaction(sourceModule='VEHICLE_MANAGEMENT', sourceRecordId=recordId, amount=paid)
    TS->>DB: INSERT INTO transactions (module='Vehicle Management', txn_type='Debit', ...)
    TS->>TS: recalculatePaymentAccountBalance(accountName)
    TS->>DB: UPDATE accounts SET current_balance = ? WHERE name = ?
    end
```

### Critical Dependency Notice:
`transactions.source_module` is set to `'VEHICLE_MANAGEMENT'` (or `'FACTORY_MANAGEMENT'`), and `transactions.source_record_id` is set to `asset_maintenance.id`.
**Any migration or redesign that changes `source_module` or resets `asset_maintenance.id` will break historical ledger reconciliation and duplicate transaction detection.**

---

## 6. Migration Strategy to FastAPI Backend

To transition from this insecure, fragmented direct-SQL model to a robust Universal Asset Management system:
1. **Preserve Database Compatibility:** Existing tables (`assets`, `vehicles`, `factory_assets`, `asset_maintenance`) must remain intact and read-accessible until all legacy records are migrated and verified.
2. **Implement Universal Asset API in FastAPI:** Build a dedicated `asset_router.py` that encapsulates all business rules, multi-tenant company filtering, and RBAC authorization server-side.
3. **Adapter for Central Transaction Engine:** The new system will call `TransactionService.saveTransaction()` using a unified source signature (`source_module = 'ASSET_MANAGEMENT'`), with backwards-compatible lookups for legacy `'VEHICLE_MANAGEMENT'` and `'FACTORY_MANAGEMENT'` records.

