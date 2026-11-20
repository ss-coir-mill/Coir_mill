# Asset Management Current State Audit – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, Flutter Architect & Database Architect  
> **Focus:** Deep-dive analysis of existing Vehicle and Factory Machinery implementations prior to future universal asset redesign.  
> **Directive:** Document current implementation accurately. Do not design or implement new system yet.

---

## 1. Executive Summary: The Dual Asset Architecture

Asset management in SS Coir Account Manager is currently split into two parallel, independently implemented silos:
1. **Fleet Vehicle Management:** Tracks logistics vehicles (Lorries, Tractors, Pickups, Autos, Two-Wheelers), statutory renewals (FC, Insurance, Pollution), vehicle documents, driver assignments, and vehicle service logs.
2. **Factory Machinery Management:** Tracks manufacturing plant equipment (De-fibering machines, Bale presses, Decorticators, Conveyors, Revolving screens, Curler machines), motor horsepower, breakdown maintenance, and spare part usage.

### The Underlying Schema Triad
In the database, there are **three competing generations of asset tables**:
- **Generation A (Specific Tables):** `vehicles`, `vehicle_documents`, `vehicle_maintenance_records`, `vehicle_maintenance_particulars`, `vehicle_maintenance_documents`.
- **Generation B (Specific Machinery Tables):** `factory_assets`, `factory_maintenance_records`, `factory_maintenance_particulars`.
- **Generation C (Generalized Asset Tables):** `assets`, `asset_maintenance`, `asset_maintenance_parts`, `asset_expenses`, `asset_expense_parts`, `asset_documents`, `expenses`, `expense_cost_fields`.

Currently, the Flutter UI uses a combination of Generation A, B, and C:
- Creating a vehicle writes simultaneously to `assets` and `vehicles`!
- Creating a factory machine writes simultaneously to `assets` and `factory_assets`!
- Maintenance records are written to `vehicle_maintenance_records` and `factory_maintenance_records`, while operational expenses are written to `asset_expenses` and `expenses`.

---

## 2. Complete Asset Component & File Inventory

### A. Frontend Screens & Widgets
| Component Class | File Path | Scope / Purpose |
| :--- | :--- | :--- |
| `AssetManagementScreen` | `frontend/lib/screens/asset_management_screen.dart` | Unified dashboard with summary cards for Vehicles & Machines, maintenance alerts, and tabs. |
| `VehicleManagementScreen`| `frontend/lib/screens/vehicle_management_screen.dart` | Vehicle list, status filters, upcoming FC/insurance expiry, expense & trip logs. |
| `AssetVehicleDetailScreen`| `frontend/lib/screens/asset_vehicle_detail_screen.dart` | Detailed vehicle profile, document viewer, service history, odometer log. |
| `FactoryManagementScreen`| `frontend/lib/screens/factory_management_screen.dart` | Factory machinery directory, motor specs, serial numbers, servicing records. |
| `AssetMachineDetailScreen`| `frontend/lib/screens/asset_machine_detail_screen.dart` | Detailed machine profile, breakdown logs, replaced spare parts list. |
| `SparePartsManagementScreen`| `frontend/lib/screens/spare_parts_management_screen.dart`| Spare parts taxonomy catalog mapped to vehicle/machine types. |
| `AssetDialogs` | `frontend/lib/widgets/asset_dialogs.dart` | Creation and editing dialogs for vehicles, machines, and expenses. |
| `VehicleMaintenanceDialog`| `frontend/lib/widgets/vehicle_maintenance_dialog.dart` | Multi-line service bill entry with payment account selector. |
| `FactoryAssetMaintenanceDialog`| `frontend/lib/widgets/factory_asset_maintenance_dialog.dart`| Servicing dialog with particulars, units, counts, and costs. |
| `VehicleDocumentDialog` | `frontend/lib/widgets/vehicle_document_dialog.dart` | File attachment, document type selector, expiry date picker. |

### B. Frontend Services & Backend Endpoints
- **Frontend Services:**
  - `frontend/lib/services/vm_expense_service.dart` (`VMExpenseService`)
  - `frontend/lib/services/api_service.dart` (Contains `addVehicle`, `updateVehicle`, `deleteVehicle`, `addFactoryAsset`, `saveVehicleMaintenance`, `addAssetExpense` - all executing direct SQL via `DatabaseHelper`).
  - `frontend/lib/services/spare_parts_catalog.dart` (`SparePartsCatalog`)
- **Backend Endpoints:**
  - **ZERO REST ENDPOINTS.** The FastAPI backend has no routers or endpoints for assets, vehicles, machinery, or asset maintenance. All operations run directly from Flutter to MySQL via TCP port 3306.

---

## 3. Existing Asset Architecture Diagram

```mermaid
flowchart TD
    subgraph UI["Flutter Frontend Screens"]
        AMS["AssetManagementScreen (Hub)"]
        VMS["VehicleManagementScreen"]
        FMS["FactoryManagementScreen"]
        VDS["AssetVehicleDetailScreen"]
        MDS["AssetMachineDetailScreen"]
        
        AMS --> VMS
        AMS --> FMS
        VMS --> VDS
        FMS --> MDS
    end

    subgraph Dialogs["Data Entry Dialogs"]
        VD["AssetDialogs.showAddVehicleDialog"]
        MD["AssetDialogs.showAddMachineDialog"]
        VMD["VehicleMaintenanceDialog"]
        FMD["FactoryAssetMaintenanceDialog"]
        ED["AssetDialogs.showAddExpenseDialog"]
    end

    subgraph ClientService["Client Data Layer (Direct Cloud SQL)"]
        AS["ApiService (Direct SQL Methods)"]
        VMES["VMExpenseService"]
        TS["TransactionService"]
        DH["DatabaseHelper (Direct TCP to MySQL)"]
        
        AS --> DH
        VMES --> DH
        TS --> DH
    end

    subgraph DatabaseTables["Cloud MySQL Tables (u528000132_ssms_db)"]
        T_AST[("assets table")]
        T_VEH[("vehicles table")]
        T_FAC[("factory_assets table")]
        T_VDOC[("vehicle_documents table")]
        T_VMREC[("vehicle_maintenance_records table")]
        T_VMPART[("vehicle_maintenance_particulars table")]
        T_FMREC[("factory_maintenance_records table")]
        T_FMPART[("factory_maintenance_particulars table")]
        T_AEXP[("asset_expenses table")]
        T_TXN[("transactions table (Daily Ledger)")]
        T_ACC[("accounts table")]
    end

    VMS --> VD
    FMS --> MD
    VDS --> VMD
    MDS --> FMD
    VDS --> ED

    VD -->|txn.insert assets + vehicles| AS
    MD -->|txn.insert assets + factory_assets| AS
    VMD -->|insert vehicle_maintenance_records| AS
    VMD -->|Debit Payment| TS
    FMD -->|insert factory_maintenance_records| AS
    FMD -->|Debit Payment| TS
    ED -->|insert asset_expenses| AS
    ED -->|Debit Payment| TS

    AS --> T_AST
    AS --> T_VEH
    AS --> T_FAC
    AS --> T_VDOC
    AS --> T_VMREC
    AS --> T_VMPART
    AS --> T_FMREC
    AS --> T_FMPART
    AS --> T_AEXP
    TS --> T_TXN
    TS --> T_ACC
```

---

## 4. Detailed Workflow Tracing: Current Implementation

### A. Vehicle Asset Lifecycle

#### 1. Vehicle Creation (`ApiService.addVehicle`)
1. User enters vehicle details: Vehicle Number (e.g., `TN-33-AX-1234`), Vehicle Name, Vehicle Type (from lookup: `Lorry`, `Tractor`, etc.), Driver, Fuel Type, Current KM, Insurance Expiry, FC Expiry, Pollution Expiry.
2. Checks for duplicate vehicle number via direct SQL:
   ```sql
   SELECT id FROM vehicles WHERE vehicle_number = ?
   ```
3. Executes a client-side SQL transaction:
   - **Step 1:** Inserts base record into `assets`:
     ```sql
     INSERT INTO assets (asset_type, asset_code, name, company_id, status, purchase_cost, purchase_date)
     VALUES ('Vehicle', 'VH-xxx', vehicle_number, company_id, status, cost, date)
     ```
   - **Step 2:** Inserts specialized record into `vehicles`, saving `asset_id` returned from Step 1:
     ```sql
     INSERT INTO vehicles (asset_id, vehicle_number, vehicle_name, vehicle_type, current_km, driver, fuel_type, insurance_expiry, fc_expiry, pollution_expiry, status, company_id)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
     ```

#### 2. Vehicle Editing & Deletion
- **Edit:** Updates both `vehicles` table and linked `assets` table via `db.update()`.
- **Delete (`ApiService.deleteVehicle`):**
  - Cascades manually in Dart: deletes `vehicle_documents`, `vehicle_maintenance_particulars`, `vehicle_maintenance_records`, `vehicles`, and finally `assets` record where `id = vehicle.asset_id`.

#### 3. Vehicle Maintenance & Servicing (`VehicleMaintenanceDialog`)
1. User enters: Service Date, Workshop/Vendor, Bill Number, Payment Account (`Petty Cash`, `Bank`), Total Amount, Paid Amount.
2. User adds multiple line items (particulars): Type (`Spare Part`, `Labour`, `Oil Change`), Description, Amount.
3. Client executes SQL:
   - Inserts header into `vehicle_maintenance_records`.
   - Inserts each line item into `vehicle_maintenance_particulars` (`maintenance_id = record_id`).
   - If `paid_amount > 0`, calls `TransactionService.saveTransaction()`:
     - `txn_type`: `Debit`
     - `module`: `Vehicle Management`
     - `category`: `Vehicle Maintenance`
     - `amount`: `paid_amount`
     - `payment_account`: Selected account name
     - `source_module`: `vehicle_maintenance`
     - `source_record_id`: `vehicle_maintenance_records.id`.

#### 4. Vehicle Documents (`VehicleDocumentDialog`)
1. User uploads document: Type (RC, Insurance, FC, Pollution), Policy Number, Expiry Date, Provider/Company.
2. Attachment handling: File is picked via `file_picker` / `image_picker`.
3. If online, uploaded via `ApiService.uploadDocument()` targeting backend `/documents/upload` which writes to backend disk `uploads/`. The returned filename is saved into `vehicle_documents.file_path`.

---

### B. Factory Machinery Lifecycle

#### 1. Machine Creation (`ApiService.addFactoryAsset`)
1. User enters: Asset Number (e.g. `MC-001`), Category (`De-fibering`, `Bale Press`), Name, Serial Number, Installation Date, Motor HP, Location, Purchase Cost, Status.
2. Checks for duplicate asset number.
3. Executes client-side transaction:
   - **Step 1:** Inserts into `assets` (`asset_type = 'Factory Machinery'`).
   - **Step 2:** Inserts into `factory_assets` (`asset_id = asset.id`, `category`, `serial_number`, `installation_date`, `motor_hp`, `status`, `company_id`).

#### 2. Machine Servicing (`FactoryAssetMaintenanceDialog`)
1. Records: Maintenance Date, Payment Account, Service Description, Spare Parts replaced, Labour charges.
2. Inserts into `factory_maintenance_records` and `factory_maintenance_particulars`.
3. Posts `Debit` transaction to `transactions` table, deducting from the selected payment account.

---

## 5. Company Data Isolation & Permissions in Assets

### A. Company Data Isolation
- Both `vehicles` and `factory_assets` tables contain a `company_id` column.
- Every client-side query in `vehicle_management_screen.dart` and `factory_management_screen.dart` explicitly injects:
  ```dart
  final companyId = Provider.of<CompanyProvider>(context, listen: false).currentCompanyId;
  where: 'company_id = ?', whereArgs: [companyId]
  ```
- **Vulnerability:** Company isolation is enforced **exclusively by client-side code**. Because the queries bypass the FastAPI backend, no server-side middleware guarantees tenant isolation on asset queries.

### B. Role-Based Permissions
UI action buttons evaluate permissions cached in `CompanyProvider`:
- `vehicles.create` / `assets.create`: Renders "Add Vehicle" / "Add Machine" FAB.
- `vehicles.edit` / `assets.edit`: Renders Edit icon.
- `vehicles.delete` / `assets.delete`: Renders Delete action.
- `vehicles.maintenance` / `assets.maintenance`: Renders "Log Service" button.

---

## 6. Critical Dependencies & Risks for Future Universal Asset Redesign

When redesigning Asset Management into a universal dynamic asset system, the following dependencies must be carefully preserved:

| Dependency Area | Existing Table / Field | Risk / Impact on Redesign | Required Migration Safeguard |
| :--- | :--- | :--- | :--- |
| **Financial Ledger** | `transactions.source_module = 'vehicle_maintenance'` or `'machine_maintenance'` | Renaming source modules will break duplicate checks (`getTransactionBySource`) and orphan historical ledger entries. | Maintain legacy `source_module` mappings in the new transaction adapter. |
| **Account Balances** | `transactions.amount` linked to maintenance records | Deleting or altering historical maintenance records during migration will alter linked `accounts.current_balance`. | Do not truncate or drop maintenance records; migrate data into unified maintenance schema with matching IDs. |
| **Document Files** | `vehicle_documents.file_path` | References physical files on Render backend disk `/uploads/`. | Preserve exact file paths and document types during migration to universal document schema. |
| **Spare Parts Taxonomy**| `spare_parts.asset_type`, `spare_parts.vehicle_type` | Currently hardcoded to strings `'Vehicle'` or `'Machine'`. | Generalize `asset_type_id` foreign key to point to dynamic asset types. |
| **Statutory Reminders**| `vehicles.insurance_expiry`, `vehicles.fc_expiry` | Hardcoded column names in `vehicles` table used by Dashboard expiry alerts. | Expose dynamic date fields with reminder triggers in the new universal asset system. |
| **Dual Insertion** | `assets` table and `vehicles` table | Existing records in `vehicles` reference `asset_id` pointing to `assets.id`. | The live database contains 1 record in `assets` and 1 in `vehicles`. These must be unified cleanly. |

