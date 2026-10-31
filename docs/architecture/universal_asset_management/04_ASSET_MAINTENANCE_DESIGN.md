# Asset Maintenance Design – SS Coir Account Manager

> **Audit & Design Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, Operations Analyst & Systems Designer  
> **Primary Module:** `Dashboard → Assets → Assets Maintenance`  
> **Target Scope:** Universal Lifecycle Servicing, Preventive Maintenance & Expense Itemization across all Asset Types

---

## 1. Overview & Operational Responsibilities

The **Assets Maintenance** module provides a unified servicing and repair framework for all registered assets. Whether managing an oil change on a 10-wheeler lorry, rewinding a 50HP motor on a coir decorticator, or inspecting a factory transformer, the maintenance engine enforces:
1. **Accurate Itemization:** Multi-line cost breakdowns distinguishing spare parts, lubricants, outside lathe work, and internal/external labour.
2. **Preventive Scheduling:** Tracking upcoming and overdue maintenance based on dates, odometer kilometers, or machine operating hours.
3. **Financial Synchrony:** Direct integration with the Central Transaction Engine without generating duplicate ledger debits.
4. **Document Archiving:** Attaching physical vendor workshop invoices, tax receipts, and replaced parts photos directly to the service batch.

---

## 2. Common Core vs Type-Specific Maintenance Attributes

```mermaid
flowchart TD
    subgraph Core["Universal Core Maintenance Attributes (Every Asset)"]
        A1["Asset Identification (asset_id)"]
        A2["Service Date & Workshop Vendor"]
        A3["Financials: Total Cost, Paid Amount, Unpaid Balance"]
        A4["Payment Account (Cash, Bank)"]
        A5["Status: Scheduled, In Progress, Completed, Overdue"]
        A6["Next Due Reminder: Date / Odometer / Operating Hours"]
    end

    subgraph Parts["Particulars Breakdown (Line Items)"]
        P1["Spare Parts Catalog Link (spare_parts table)"]
        P2["Labour & Technician Charges"]
        P3["Consumables (Grease, Engine Oil, Belts)"]
        P4["Quantity, Unit Price, Total"]
    end

    subgraph TypeFields["Type-Specific Dynamic Fields"]
        TF1["Vehicle: Current Odometer (KM), Next Service KM, Tyre Serial No"]
        TF2["Machinery: Machine Operating Hours, Bearing Number, Motor Rewind Spec"]
        TF3["Electrical: Resistance Ohms, Voltage Reading, Insulation Test"]
    end

    Core --> Parts
    Core --> TypeFields
```

---

## 3. Maintenance Particulars (Line-Item Cost Breakdown)

Every maintenance record itemizes expenses via `asset_maintenance_particulars`:

| Particular Field | Data Type | Purpose & Business Logic |
| :--- | :--- | :--- |
| `id` | `Integer` (PK) | Unique line item identifier |
| `maintenance_id` | `Integer` (FK) | Parent maintenance record link (`asset_maintenance.id`) |
| `category` | `String(100)` | Categorization: `Spare Part`, `Labour Charge`, `Consumable`, `Outside Workshop / Lathe` |
| `spare_part_id` | `Integer` (FK Nullable) | Optional link to standard catalog in `spare_parts` table |
| `particular_name`| `String(255)` | Plain-English description (e.g., 'Heavy Duty Pillow Bearing 316', 'Greasing & Oil Filter') |
| `unit` | `String(50)` | Measurement unit (e.g. `Nos`, `Litre`, `Sets`, `Hours`) |
| `quantity` | `Decimal(10, 2)` | Quantity utilized |
| `unit_price` | `Decimal(15, 2)` | Cost per individual unit |
| `total_cost` | `Decimal(15, 2)` | Computed: `quantity * unit_price` |

### Validation Invariant:
$$\text{Total Maintenance Cost} = \sum (\text{Particulars } \text{total\_cost}) + \text{Other Minor Charges} - \text{Discount}$$
The UI automatically recalculates `total_amount` whenever a particular line item is inserted, edited, or removed.

---

## 4. Scheduled, Completed & Overdue Maintenance Tracking

The maintenance lifecycle incorporates state transitions based on calendar dates and usage thresholds:

```mermaid
stateDiagram-v2
    [*] --> Scheduled: Record Planned Future Service
    Scheduled --> InProgress: Work Commences
    InProgress --> Completed: Work Finished & Invoiced
    
    Scheduled --> Overdue: Current Date > Due Date (Without Completion)
    InProgress --> Overdue: Delayed beyond Due Date
    
    Overdue --> Completed: Service Logged & Finalized
    Completed --> [*]
```

### Overdue Evaluation Logic:
1. **Date-Based Assets (Vehicles, Machinery, Electrical):**
   $$\text{Is Overdue} \iff (\text{status} \neq \text{'Completed'}) \land (\text{next\_due\_date} < \text{CURRENT\_DATE})$$
2. **Odometer-Based Assets (Vehicles):**
   $$\text{Is Overdue} \iff (\text{current\_km} \ge \text{next\_due\_km})$$
3. **Hours-Based Assets (Factory Machines, Generators):**
   $$\text{Is Overdue} \iff (\text{operating\_hours} \ge \text{next\_due\_hours})$$

The Flutter frontend surfaces these states through dynamic badge colors:
- **Green:** Completed
- **Blue:** Scheduled (Within window)
- **Amber:** Due within 7 days
- **Red:** Overdue

---

## 5. Maintenance Document Handling

Vendor invoices and workshop vouchers are uploaded through the standard document gateway:
1. User selects document from camera or storage via `file_picker` / `image_picker`.
2. Client transmits file to `POST /documents/upload` on FastAPI backend.
3. Server generates UUID-prefixed secure filename on disk (`uploads/`), returning `file_url`.
4. The URL is saved in `asset_maintenance_documents` (`maintenance_id`, `file_name`, `file_path`, `upload_date`).
5. In the UI, tapping any document chip renders a full-screen preview (for JPG/PNG) or launches the native PDF viewer (for PDF tax invoices).

---

## 6. Duplicate Maintenance Transaction Safeguards

When recording or editing maintenance, the application must prevent duplicate financial debits in the Central Transaction Ledger:

```mermaid
sequenceDiagram
    autonumber
    participant UI as Maintenance Screen / Dialog
    participant Svc as MaintenanceService
    participant TS as TransactionService
    participant DB as Cloud MySQL

    UI->>Svc: Save Maintenance (Record ID, Paid Amount, Payment Account)
    Svc->>DB: Upsert asset_maintenance & particulars
    
    rect rgb(245, 255, 245)
    Note over Svc,TS: Idempotent Ledger Transaction Check
    Svc->>TS: getTransactionBySource('ASSET_MANAGEMENT', recordId, 'ASSET_MAINTENANCE')
    alt Transaction Already Exists
        TS->>DB: UPDATE transactions SET amount = newPaidAmount, payment_account = newAccount
        TS->>TS: recalculatePaymentAccountBalance(oldAccount & newAccount)
    else New Transaction
        TS->>DB: INSERT INTO transactions (module='Assets', txn_type='Debit', source_record_id=recordId...)
        TS->>TS: recalculatePaymentAccountBalance(newAccount)
    end
    end
    Svc-->>UI: Success Confirmation
```

### Deletion & Reversal Protocol:
If an erroneous maintenance record is deleted:
1. Deletes linked `asset_maintenance_particulars` and `asset_maintenance_documents`.
2. Deletes `asset_maintenance` record.
3. Calls `TransactionService.deleteTransaction(sourceModule: 'ASSET_MANAGEMENT', sourceRecordId: recordId)`.
4. `deleteTransaction` reverses the debit and restores the account balance via `recalculatePaymentAccountBalance()`.

