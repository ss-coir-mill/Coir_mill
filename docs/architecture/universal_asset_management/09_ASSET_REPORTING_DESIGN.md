# Asset Reporting Architecture – Universal Asset Management

> **Audit & Design Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, BI & Financial Reporting Analyst  
> **Target Module:** `Dashboard → Assets → Asset Reports`  
> **Core Guarantee:** 100% De-duplicated Aggregation across Core & Dynamic Attributes

---

## 1. Overview & Reporting Responsibilities

The **Asset Reports** subsystem provides executive dashboards, statutory compliance audits, and maintenance cost analysis for factory management and accountants. It operates as the third primary tab of `UniversalAssetHomeScreen`.

### Anti-Double-Counting Invariant:
> [!IMPORTANT]
> Because legacy data existed across both `assets` and `vehicles`, reporting queries must join via `assets.id` and never execute union queries that count the same physical asset twice. All reports query the unified `assets` table as the single source of truth.

---

## 2. Comprehensive Asset Report Catalog

The system provides **11 specialized reports**:

| Report Title | Target Audience | Primary Metric / Output | Filters Supported | Export Formats |
| :--- | :--- | :--- | :--- | :--- |
| **1. Complete Asset Register** | Factory Owners, Auditors | Comprehensive physical asset ledger with acquisition date, capitalized cost, location, custodian. | Asset Type, Status, Date Range, Location | PDF, CSV, Excel |
| **2. Asset Type-wise Summary** | Executive Management | Asset counts, total valuation, and active operational percentage grouped by category. | Company, Active Only | PDF, Visual Chart |
| **3. Asset Status & Health** | Operations Manager | Operational breakdown: Active, Under Maintenance, Breakdown, Decommissioned. | Asset Type, Location | PDF, Screen Badges |
| **4. Asset 360° Life-Cycle Ledger** | Maintenance Engineer | Complete chronological timeline for a single asset: Purchase $\rightarrow$ Services $\rightarrow$ Breakdown repairs $\rightarrow$ Total spend. | Asset Picker, Date Range | Comprehensive PDF |
| **5. Itemized Maintenance Report** | Accounts, Workshop Lead | Service batches itemized by Spare Parts, Labour, Outside Lathe Work, and Lubricants. | Workshop/Vendor, Asset Type, Date Range | CSV, Excel, PDF |
| **6. Maintenance History Log** | Factory Supervisor | Chronological log of all completed service events across the enterprise. | Asset, Date Range, Service Type | PDF, Screen Grid |
| **7. Upcoming Maintenance Schedule**| Fleet & Plant Supervisor | Scheduled preventive servicing due within next 7, 15, or 30 days. | Days Window (7/15/30), Type | PDF, Push Alerts |
| **8. Overdue Maintenance Audit** | Plant Head, Safety Auditor | Critical alerts: Assets exceeding due dates, mileage thresholds, or operating hours. | Urgency, Asset Type | PDF, Urgent Alert Banner |
| **9. Total Cost of Ownership (TCO)**| CFO, Financial Controller | Net Asset Investment: $\text{Purchase Cost} + \sum \text{Maintenance} + \sum \text{Fuel/Operating Expenses}$. | Asset Type, Financial Year | Excel, PDF Graph |
| **10. Capital Acquisition (CAPEX)** | Accountants, Tax Auditors | Annual and quarterly physical asset additions for depreciation and balance sheet reporting. | Financial Year, Asset Type | Excel, PDF |
| **11. Statutory Compliance & Expiry**| Compliance Officer | Vehicle FC, Insurance policies, Pollution certificates, and Boiler/Pressure Vessel fitness. | Expiring in 30/60 Days, Expired | PDF, Action Table |

---

## 3. Reporting Data Flow Architecture

```mermaid
flowchart TD
    subgraph UI["Flutter Reports UI (AssetReportsTab)"]
        FILTER["Filter Bar: Asset Type, Status, Date Range, Search"]
        SELECTOR["Report Type Selector (Register, Maintenance, TCO, Overdue)"]
        GRID["Interactive Data Table & KPI Summary Cards"]
        EXPORT_BTN["Export Action (PDF / Excel)"]
    end

    subgraph Backend["FastAPI Reporting Engine (routers/asset_router.py)"]
        EP_REG["GET /asset-reports/register"]
        EP_MNT["GET /asset-reports/maintenance"]
        EP_TCO["GET /asset-reports/tco"]
        EP_OD["GET /asset-reports/maintenance-overdue"]
    end

    subgraph DB["MySQL Database (Single Source of Truth)"]
        T_AST[("assets (Core Attributes & Valuations)")]
        T_VAL[("asset_field_values (Dynamic Custom Attributes)")]
        T_MNT[("asset_maintenance (Service Records)")]
        T_PART[("asset_maintenance_particulars (Line Costs)")]
        T_TXN[("transactions (Audited Ledger Expenses)")]
    end

    subgraph Output["Generated Outputs"]
        PDF_OUT["Thermal & A4 Formatted PDF (via 'pdf' package)"]
        CSV_OUT["Formatted CSV / Excel Spreadsheet"]
    end

    SELECTOR --> FILTER
    FILTER --> Backend
    Backend --> DB

    T_AST --> Backend
    T_VAL --> Backend
    T_MNT --> Backend
    T_PART --> Backend
    T_TXN --> Backend

    Backend --> GRID
    GRID --> EXPORT_BTN
    EXPORT_BTN --> PDF_OUT
    EXPORT_BTN --> CSV_OUT
```

---

## 4. Query & Aggregation Specifications

### A. Total Cost of Ownership (TCO) Formulation
For any selected asset or asset category:
$$\text{Total Cost of Ownership} = \text{purchase\_cost} + \sum_{i} \text{maintenance\_cost}_i + \sum_{j} \text{operating\_expense}_j$$
- Maintenance costs are aggregated from `asset_maintenance.cost`.
- Operating expenses (e.g. diesel, oil) are joined from `transactions` where `source_module = 'ASSET_MANAGEMENT'` and `source_record_id = asset_id`.

### B. High-Speed Compliance Reminders Query
Statutory expiry dates stored in `asset_field_values` (such as `fc_expiry` or `insurance_expiry`) are retrieved via indexed date filtering:
```sql
SELECT 
    a.id, a.asset_code, a.name, at.name AS asset_type,
    afd.field_name AS compliance_item,
    afv.value_date AS expiry_date,
    DATEDIFF(afv.value_date, CURRENT_DATE) AS days_remaining
FROM assets a
JOIN asset_types at ON a.asset_type_id = at.id
JOIN asset_field_values afv ON a.id = afv.asset_id
JOIN asset_field_definitions afd ON afv.field_def_id = afd.id
WHERE a.company_id = :company_id
  AND afd.field_type = 'date'
  AND afd.field_code IN ('fc_expiry', 'insurance_expiry', 'pollution_expiry', 'inspection_due_date')
  AND afv.value_date <= DATE_ADD(CURRENT_DATE, INTERVAL 30 DAY)
ORDER BY afv.value_date ASC;
```

---

## 5. Export Capabilities (PDF & Excel)

1. **PDF Generation (`PdfInvoiceService` / `pdf` & `printing`):**
   - Incorporates company letterhead, logo, GSTIN, and current tenant details from `CompanyProvider`.
   - Generates multi-page A4 landscape documents with clean table grids, zebra striping, and column totals.
2. **CSV / Excel Generation (`csv` package):**
   - Outputs standardized UTF-8 CSV files with formatted currency values, dates, and sanitized strings.
   - Triggers native OS file sharing via `open_file` or mobile download intents.

