# SSMS Account Manager — Automated Random QA Testing Strategy
**Document Version:** 1.0  
**Target Environment:** Flutter Frontend (Android / Desktop / Web) & FastAPI Backend (Cloud MySQL / Local SQLite Test Bed)  
**Author:** Senior QA Automation Engineer  
**Date:** 2026-10-18  

---

## 1. Test System Objectives

The primary objective of this automated test system is to rigorously stress-test the entire SSMS Account Manager application using:
1. **Deterministic Pseudo-Random Fuzzing:** Configurable seed-based random generators (`Random(seed)`) guaranteeing 100% reproducibility across test runs.
2. **Boundary & Pathological Value Injection:** Testing numeric limits (0, 0.001, ₹10 Crores), negative amounts, leap years, non-ASCII Unicode, Tamil script (`தேங்காய் மட்டை`), SQL/XSS special characters (`O'Connor & Sons "Coir" <test>`), and max string lengths.
3. **End-to-End Business Workflow Simulation:** Validating multi-step cross-module transactions mirroring real mill operations.
4. **Accounting Integrity & Balance Reconciliation:** Verifying double-entry arithmetic, credit/debit consistency, running balance columns, and idempotency across repeated sync attempts.
5. **Multi-Tenant Security & API Isolation:** Ensuring company-scoped data queries and mutations strictly prevent cross-company access and unauthorized document downloads.

---

## 2. Testing Levels & Architecture

```mermaid
graph TD
    A[Random Test Data Generator] --> B[Frontend Flutter Test Suite]
    A --> C[Backend FastAPI Pytest Suite]
    
    B --> B1[Unit & Calculation Math Engine]
    B --> B2[Form Validators & Boundary Fuzzing]
    B --> B3[Cross-Module Business Workflows]
    B --> B4[Accounting Ledger & Balance Reconciliation]
    
    C --> C1[Multi-Tenant Company Isolation]
    C --> C2[Document Upload & Whitelist Security]
    C --> C3[Ledger Sync Idempotency]
    C --> C4[Payroll Calculation Edge Cases]
```

### Level 1: Frontend Unit & Calculation Engine
- **Target:** `CalculationService`, `SparePartsCatalog`, `PdfInvoiceService`.
- **Testing:** Floating point rounding errors, subtotal computations, GST splits (CGST/SGST 50/50 for Intra-State, IGST 100% for Inter-State), attendance wage deductions, overtime.

### Level 2: Form Validation & Boundary Testing
- **Target:** All forms across Sales, Purchases, GST Invoices, HR Attendance, Vehicle Maintenance, Machine Maintenance, Accounts.
- **Testing:** Required field guards, empty string vs whitespace handling, regex formatting (GSTIN, Phone, Vehicle Number), numeric clamp, date parsing.

### Level 3: Cross-Module Business Workflows
- **Workflow 1 (Procurement):** Vendor Purchase -> Raw Material Inventory Entry -> Accounts Debit -> Daily Ledger Entry -> Running Balance Update.
- **Workflow 2 (Sales & Tax Invoicing):** Customer Order -> GST Tax Invoice Generation -> Split Taxes -> Payment Receipt -> Bank Credit -> Ledger Entry -> PDF Byte Generation.
- **Workflow 3 (Workforce Management):** Employee Creation -> Daily Attendance Logging -> Advance Wage Payout -> Period Payroll Generation -> Salary Disbursement -> Ledger Debit.
- **Workflow 4 (Fleet Logistics):** Vehicle Creation -> Document Expiry Compliance -> Maintenance Particulars -> Spare Parts Consumption -> Cash Debit -> Ledger Posting.
- **Workflow 5 (Factory Machinery):** Machine Master -> Maintenance Logging -> Spare Parts Used -> Labour & Other Charges -> Bank Account Debit -> Ledger Posting.

### Level 4: Accounting & Database Integrity
- Double-entry formula: $\text{Current Balance} = \text{Opening Balance} + \sum \text{Credits} - \sum \text{Debits}$.
- Partial payment handling: Total = Paid + Outstanding.
- Multi-payment tracking: Multiple receipts against single invoice across different accounts.
- Transaction reversals and edits: Backing out previous amounts cleanly without balance corruption.
- Idempotency: Duplicate sync calls with same `offline_id` or `(source_module, source_record_id)` update rather than duplicate.

### Level 5: Cloud API & Multi-Tenant Security
- Multi-tenant tenant boundary checks: Company A (ID 1) attempting to access Company B (ID 2) data receives HTTP 403 Forbidden.
- Document storage validation: Allowed extensions (`.pdf`, `.jpg`, `.jpeg`, `.png`), rejection of dangerous extensions (`.exe`, `.sh`, `.bat`).
- Database transaction atomicity: Operations roll back completely upon error.

---

## 3. Reusable Random Test Data Generator Specification

The test data generator is built as a reusable class (`RandomTestDataGenerator`) with deterministic seeds:

```dart
class RandomTestDataGenerator {
  final Random random;
  RandomTestDataGenerator([int seed = 42]) : random = Random(seed);
  
  // Text generators
  String randomTamilText();
  String randomCompanyName();
  String randomGstin({String stateCode = "33"});
  String randomVehicleNumber();
  String randomPunctuationString();
  
  // Numerical & Money generators
  double randomQuantity({double min = 0.1, double max = 100.0});
  double randomRate({double min = 10.0, double max = 50000.0});
  double randomDiscount({required double subtotal});
  
  // Dates
  DateTime randomDate({int startYear = 2024, int endYear = 2027});
  String randomDateString();
}
```

---

## 4. Safety & Isolation Protocol (Phase 8 Compliance)

1. **Zero Production Mutation:** Automated test suites run exclusively against:
   - In-memory mock/isolated SQLite instances in Flutter tests.
   - Temporary isolated SQLite databases (`tempfile.mkstemp(suffix=".db")`) in FastAPI backend tests.
2. **Deterministic Cleanup:** Every test fixtures tears down created records, closes database connections, and deletes temporary files.
3. **No Hardcoded Credentials:** Tokens are dynamically minted within the test session using ephemeral test keys.
