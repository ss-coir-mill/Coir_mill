# Cross-Module Dependencies & Data Flow Analysis

This document maps all inter-module relationships, functional couplings, data dependencies, financial linkages, and permission cascade behaviors across the **SS Coir Account Manager**.

---

## 1. Global Inter-Module Dependency Architecture

```mermaid
flowchart TD
    subgraph Master_Config [Master Data & Settings]
        ORG[Organization / Company]
        CONFIG[Units & Ratios]
        LOOKUP[Lookup Tables]
    end

    subgraph HR_Domain [HR & Payroll]
        EMP[Employees]
        ATT[Attendance]
        JW[Job Work]
        ADV[Salary Advances]
        PAY[Payroll Run]
    end

    subgraph Operations [Plant Operations]
        PUR[Purchases / Raw Material]
        PROD[Production / BOM Yield]
        INV[Inventory Warehouse]
        SALES[Sales & Invoicing]
    end

    subgraph Assets_Domain [Universal Asset Management]
        ACONF[Asset Category Config]
        ASSET[Asset Master]
        MAINT[Asset Maintenance]
        DOCS[Document Attachments]
    end

    subgraph Treasury_Core [Treasury & CTE Core]
        CTE[Central Transaction Engine]
        ACCTS[Payment Accounts]
        LEDGER[Daily Ledger]
    end

    %% Master Data Flow
    ORG --> EMP & PUR & SALES & ASSET & ACCTS
    CONFIG --> INV & PROD & PUR & SALES
    LOOKUP --> EMP & MAINT & ACCTS

    %% HR Dependencies
    EMP --> ATT & JW & ADV & PAY
    ATT --> PAY
    JW --> PAY
    ADV -->|Deduction & Recovery| PAY
    ADV -->|Cash Outflow| CTE
    PAY -->|Salary Disbursement| CTE

    %% Operations Dependencies
    PUR -->|Stock Addition| INV
    PUR -->|Vendor Payment| CTE
    PROD -->|Raw Material Deduct| INV
    PROD -->|Finished Goods Add| INV
    SALES -->|Finished Goods Deduct| INV
    SALES -->|Customer Payment Receipt| CTE

    %% Asset Dependencies
    ACONF -->|Dynamic Fields| ASSET
    ASSET --> MAINT
    MAINT --> DOCS
    MAINT -->|Service Expenses Payment| CTE

    %% Financial Convergence
    CTE -->|Atomic Balance Recalculation| ACCTS
    CTE -->|Journal Line Insertion| LEDGER
```

---

## 2. Detailed Dependency Chains

### 2.1 The HR & Payroll Convergence Chain
- **Primary Dependencies**:
  - `Attendance` $\rightarrow$ `Payroll`: Computes regular days, absent days, half-days, and overtime wages.
  - `JobWork` $\rightarrow$ `Payroll`: Accumulates piece-rate earnings per worker.
  - `SalaryAdvances` $\rightarrow$ `Payroll`: Identifies outstanding employee debt and deducts installment amounts from net payable.
- **Financial Convergence**:
  - `SalaryAdvances` $\rightarrow$ `Central Transaction Engine`: Disbursing an advance immediately creates a ledger debit and decrements account balance.
  - `Payroll` $\rightarrow$ `Central Transaction Engine`: Processing monthly salary payment triggers ledger debits, updates payment account balances, and writes repayment entries into `salary_advances`.
- **Permission Gap Risk**:
  - If a user has `hr.payroll.pay` permission but **lacks** `ledger.daily.create` or `ledger.accounts.manage`, what happens?
  - *Current backend behavior*: The API endpoint `POST /hr/payroll/disburse` performs the transaction using backend service credentials inside a database transaction block. It does **not** evaluate whether the user has explicit `ledger.*` permissions. This creates an authorization bypass where payroll operators can move ledger balances without direct ledger permissions.

### 2.2 The Asset Maintenance & Dynamic Schema Chain
- **Primary Dependencies**:
  - `AssetConfig` $\rightarrow$ `UniversalAsset`: Asset registration reads category configuration to dynamically render and validate custom attributes.
  - `UniversalAsset` $\rightarrow$ `AssetMaintenance`: Maintenance tickets must reference a valid asset ID and inherit asset metadata (odometer, machine hours, department).
  - `AssetMaintenance` $\rightarrow$ `Central Transaction Engine`: When maintenance bills are settled with a payment entry, CTE debits the selected payment account.
  - `AssetMaintenance` $\rightarrow$ `DocumentService`: Maintenance bills, GST invoices, and service inspection reports are uploaded to `asset_documents` linked by `maintenance_id`.
- **Data Consistency Constraints**:
  - Modifying category fields in `AssetConfig` does not invalidate existing asset custom attributes; historical fields are preserved.
  - Deleting an asset is blocked if maintenance logs exist.

### 2.3 The Procurement, Inventory & Financial Chain
- **Primary Dependencies**:
  - `Vendor` $\rightarrow$ `RawMaterialPurchase`: Every purchase requires an active supplier record.
  - `RawMaterialPurchase` $\rightarrow$ `Inventory`: Incoming truckloads automatically increment raw husk or fiber stock quantities.
  - `RawMaterialPurchase` $\rightarrow$ `Central Transaction Engine`: Immediate cash or bank payments trigger CTE expense transactions.
- **Cascade Behavior**:
  - If a purchase transaction is reversed or cancelled, inventory balance is decremented and CTE issues a reverse ledger entry or updates the original transaction status.

### 2.4 The Sales, Inventory & Receivables Chain
- **Primary Dependencies**:
  - `Customer` $\rightarrow$ `SalesInvoice`: Invoicing requires an active customer record and respects credit terms.
  - `SalesInvoice` $\rightarrow$ `Inventory`: Dispatched items (fiber bales, pith blocks) are deducted from finished goods inventory.
  - `SalesInvoice` $\rightarrow$ `Central Transaction Engine`: Cash/bank collections trigger CTE income transactions and update customer outstanding balances.

---

## 3. Financial Transaction Workflows & CTE Coupling

### 3.1 Central Transaction Engine (CTE) Hub
All five transactional modules converge into the Central Transaction Engine (`sync_router.py` / `TransactionService`):

| Source Module | Trigger Event | Transaction Type | Daily Ledger Impact | Account Balance Impact |
|---|---|---|---|---|
| **HR Advances** | Issue salary loan | `EXPENSE` (`SALARY_ADVANCE`) | Debit Cash/Bank | Account balance decreases |
| **HR Payroll** | Disburse monthly salary | `EXPENSE` (`SALARY_PAYMENT`) | Debit Cash/Bank | Account balance decreases |
| **Purchases** | Buy raw materials | `EXPENSE` (`PURCHASE`) | Debit Cash/Bank | Account balance decreases |
| **Sales** | Customer invoice collection | `INCOME` (`SALES_RECEIPT`) | Credit Cash/Bank | Account balance increases |
| **Asset Maintenance**| Pay repair invoice | `EXPENSE` (`MAINTENANCE`) | Debit Cash/Bank | Account balance decreases |
| **Daily Ledger** | Manual voucher (Office, Fuel) | `EXPENSE` / `INCOME` | Direct debit/credit | Account balance adjusted |
| **Daily Ledger** | Cash deposit / withdrawal | `TRANSFER` | Source debit, Dest credit | Inter-account reallocation |

### 3.2 Idempotency and Balance Integrity
- All CTE postings execute inside an atomic database session.
- Balance recalculation executes the formula:
  $$\text{Closing Balance} = \text{Opening Balance} + \sum \text{Posted Credits} - \sum \text{Posted Debits}$$
- Non-completed transactions (`PENDING`, `CANCELLED`, `FAILED`) are excluded from balance summation.

---

## 4. Permission Dependencies & Failure Modes

### 4.1 Upstream vs. Downstream Permissions Matrix

| If User Has Permission To: | But Lacks Permission To: | Operational Consequence / Failure Mode |
|---|---|---|
| `hr.payroll.calculate` | `hr.payroll.pay` | User can calculate wages and view payroll summary, but the "Disburse" button is hidden/disabled. |
| `hr.payroll.pay` | `ledger.daily.view` | User can disburse salary (cash moves in backend CTE), but cannot view the resulting transaction in Daily Ledger. |
| `purchases.create` | `inventory.manage` | User can create a purchase entry; inventory stock increases via backend trigger, but user cannot manually adjust or view the warehouse balance. |
| `assets.maintenance.create` | `documents.upload` | User can save the maintenance log and record expense, but cannot attach the vendor repair bill. |
| `ledger.daily.create` | `ledger.accounts.view` | User can record an expense voucher, but cannot see the opening or closing balance of the payment account. |

### 4.2 Cross-Module Permission Recommendations for Redesign
1. **Module-Scoped Financial Autonomy**:
   - Decouple source module transactional actions (e.g., `hr.payroll.disburse`, `assets.maintenance.pay`, `purchases.pay`) from generic `ledger.*` permissions.
   - The user who is authorized to disburse payroll should be authorized by the payroll permission itself, with the backend automatically creating the required financial vouchers.
2. **Read-Only Ledger Visibility**:
   - Introduce a dedicated permission (`ledger.daily.view_restricted`) that allows managers to see ledger entries originating *only* from their respective functional area (e.g., HR seeing only payroll transactions).
3. **Lookup Independence**:
   - Decouple lookup values (departments, units, vehicle types) from explicit permission gates so that standard users can create operational records without requiring administrator permissions on lookup tables.
