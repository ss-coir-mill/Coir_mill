# Implementation Phases & Quality Assurance Test Plan

> **Audit & Planning Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect, QA Lead & Systems Integrator  
> **Scope:** 12-Phase Structured Implementation Sequence & End-to-End Verification Test Matrix  
> **Directive:** Strict Phased Execution. Zero Interruption to Live Factory Operations.

---

## 1. Structured 12-Phase Implementation Roadmap

The implementation is sequenced to guarantee zero disruption to live operations. Each phase has explicit prerequisites, deliverables, and acceptance criteria:

```mermaid
flowchart TD
    P1["Phase 1: Existing Asset Dependency Audit\n(COMPLETED - Documents 01-09)"] --> P2["Phase 2: Database Schema & Alembic Migration\n(Create asset_types, field_defs, values, etc.)"]
    P2 --> P3["Phase 3: Deployment & Migration Safety\n(Move DDL out of main.py import into Pre-Deploy)"]
    P3 --> P4["Phase 4: Dynamic Field Configuration\n(Settings & Config UI & Predefined Templates)"]
    P4 --> P5["Phase 5: Add Assets List & Dynamic Forms\n(Registration, Type Filters, Form Renderer)"]
    P5 --> P6["Phase 6: Assets Maintenance Hub\n(Servicing Logs, Particulars, Workshop Invoices)"]
    P6 --> P7["Phase 7: Accounting Integration\n(Connect to TransactionService & Daily Ledger)"]
    P7 --> P8["Phase 8: Asset Reports & Export Engine\n(Register, Overdue, TCO, PDF/Excel Exports)"]
    P8 --> P9["Phase 9: RBAC & Multi-Tenancy Hardening\n(Register 15 Permissions & Audit 4 Scopes)"]
    P9 --> P10["Phase 10: Legacy Data Migration & Reconciliation\n(Dry-Run & Dual-Read Verification)"]
    P10 --> P11["Phase 11: Regression & Security Testing\n(Cross-tenant checks, Financial balance audit)"]
    P11 --> P12["Phase 12: Production Cutover & Sign-off\n(Retire legacy menus, activate new routes)"]
```

---

## 2. Phase-by-Phase Technical Specifications

### Phase 1: Existing Asset Dependency Audit (Completed)
- **Status:** Complete.
- **Deliverables:** Architectural analysis of `DatabaseHelper`, `ApiService`, `TransactionService`, `models.py`, and verified backup records.

### Phase 2: Final Database Design & Alembic Migration
- **Tasks:**
  - Create Alembic revision script defining new normalized tables: `asset_types`, `asset_sections`, `asset_field_definitions`, `asset_field_values`, `asset_documents`, `asset_maintenance`, `asset_maintenance_particulars`, `asset_maintenance_documents`, `asset_legacy_mappings`.
  - Add canonical SQLAlchemy models in `backend/models.py`.
- **Safety Rule:** Do not touch or modify existing `vehicles`, `factory_assets`, `assets`, or `asset_maintenance` tables.

### Phase 3: Deployment & Startup Migration Safety
- **Tasks:**
  - Refactor `backend/main.py` to remove synchronous DDL execution during module import.
  - Implement a standalone release command (`python -m alembic upgrade head`) configured in `render.yaml` pre-deploy step.
  - Guarantees multi-worker Uvicorn runners do not cause database deadlocks on startup.

### Phase 4: Asset Types & Dynamic Field Configuration
- **Tasks:**
  - Build backend endpoints for `/asset-types`, `/asset-sections`, `/asset-fields`.
  - Build Flutter configuration screen: `Dashboard → Settings & Config → Asset Configuration`.
  - Seed predefined templates (`VEHICLE`, `MACHINERY`, `ELECTRICAL`, `IT_ASSET`).

### Phase 5: Add Assets List & Dynamic Form Renderer
- **Tasks:**
  - Build `GET /assets`, `POST /assets`, `PUT /assets/{id}` endpoints with Pydantic validation.
  - Build Flutter `AssetListTab` and `AssetFormScreen`.
  - Implement `DynamicFormRenderer` generating typed inputs from active field definitions.

### Phase 6: Assets Maintenance Hub
- **Tasks:**
  - Build `GET /asset-maintenance`, `POST /asset-maintenance`, `PUT /asset-maintenance/{id}`.
  - Implement `AssetMaintenanceTab` (Scheduled, Completed, Overdue filters).
  - Build `MaintenanceFormDialog` supporting line-item particulars and document attachment.

### Phase 7: Asset Accounting Integration
- **Tasks:**
  - Connect maintenance finalization to `TransactionService.saveTransaction()`.
  - Implement duplicate prevention via `findExistingAssetTransaction()`.
  - Verify real-time balance recalculation in `accounts` table and presentation in `DailyLedgerScreen`.

### Phase 8: Asset Reports & Export Engine
- **Tasks:**
  - Implement reporting endpoints for Asset Register, Overdue Maintenance, and TCO.
  - Build Flutter `AssetReportsTab` with date and category filters.
  - Integrate PDF generator (`PdfInvoiceService`) and CSV export.

### Phase 9: RBAC & Permission Registration
- **Tasks:**
  - Register the 15 Universal Asset permissions in `backend/permission_registry.py`.
  - Audit and verify all 4 scopes: System, Organisation, Company, Read-Only.
  - Verify client UI gating via `CustomScaffold` and action button hiding.

### Phase 10: Legacy Data Migration & Reconciliation
- **Tasks:**
  - Execute `backend/migrate_to_universal_assets.py` with `--dry-run` flag.
  - Verify migrated vehicle and machine records match source data 100%.
  - Populate `asset_legacy_mappings` cross-reference table.

### Phase 11: Regression & Security Testing
- **Tasks:**
  - Execute end-to-end integration and security test suites.
  - Verify that Purchases, Sales, HR, Payroll, and Inventory remain 100% unaffected.

### Phase 12: Production Cutover & Sign-Off
- **Tasks:**
  - Update `CustomScaffold` sidebar menu to point to `UniversalAssetHomeScreen`.
  - Deprecate old standalone vehicle and machine screens.
  - Verify operational sign-off with business stakeholders.

---

## 3. Comprehensive Verification & Quality Assurance Test Plan

| Test ID | Test Category | Scenario / Action Under Test | Expected Result | Pass / Fail Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **SEC-T01** | Multi-Tenancy | Company A user calls `GET /assets/{company_b_asset_id}`. | API returns `HTTP 404 Not Found`. | Pass if 404 returned; Fail if 200 or data exposed. |
| **SEC-T02** | RBAC Scope | `ReadOnly` user attempts `POST /assets` or `POST /asset-maintenance`. | API returns `HTTP 403 Forbidden: Mutation prohibited`. | Pass if mutation blocked; Fail if record inserted. |
| **SEC-T03** | Auth Header | Request sent without `Authorization` or `X-Company-Id`. | API returns `HTTP 401 Unauthorized` / `403 Forbidden`. | Pass if unauthenticated access rejected. |
| **FIN-T01** | Accounting Sync| Log ₹3,500 maintenance bill paid via Petty Cash. | `transactions` table gains 1 Debit record; Petty Cash balance drops by ₹3,500. | Pass if transaction posted and balance exact. |
| **FIN-T02** | Account Switch | Edit bill: change payment account from Petty Cash to SBI Bank. | Petty Cash balance increases by ₹3,500; SBI balance decreases by ₹3,500. | Pass if both accounts balance perfectly. |
| **FIN-T03** | Duplicate Guard| Re-save maintenance record without changing amounts. | Existing transaction updated; zero duplicate rows created. | Pass if `COUNT(transactions) == 1`. |
| **FIN-T04** | Deletion Reversal| Delete maintenance record. | Linked transaction deleted; ₹3,500 restored to payment account. | Pass if balance fully restored. |
| **DYN-T01** | Dynamic Fields | Create custom field 'GPS Tracking ID' on Vehicle type. | Field appears automatically in Add Vehicle form; saves into `asset_field_values`. | Pass if value persisted and retrieved. |
| **DYN-T02** | Field Invariant | Mark 'GPS Tracking ID' as inactive in configuration. | Existing saved assets still display value in read-only audit; new form hides field. | Pass if zero historical data lost. |
| **MIG-T01** | Data Migration | Run migration script on production backup. | Eicher Lorry (`TN-33-AX-1234`) migrated with 100% matching specs, KM, and documents. | Pass if all attributes and docs match. |
| **REP-T01** | Report Anti-Dup| Generate Asset Register report. | Eicher Lorry appears exactly once; valuation not duplicated. | Pass if count and sums are accurate. |
| **REG-T01** | Regression | Execute raw material purchase intake in `PurchaseTab`. | Purchase completes, stock updates, ledger debited without error. | Pass if unrelated modules unaffected. |

