# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 14. Test Coverage & Verification Checklist

---

### 1. Existing Automated Test Audit

#### Backend Tests (`backend/`)
| Test File | Framework | Scope & Coverage | Execution Status |
| :--- | :--- | :--- | :--- |
| [`backend/test_security.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/test_security.py) | Pytest + FastAPI `TestClient` | 1. Verifies Company 1 exists.<br/>2. Verifies user in Company 1 receives `403 Forbidden` accessing Company 2.<br/>3. Verifies Company 1 receives `200 OK` on `/ledger/accounts`.<br/>4. Verifies transaction sync idempotency. | **Executable in local test environment with test database.** |
| [`backend/test_api.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/test_api.py) | Python `urllib` script | Ad-hoc script testing multipart logo upload to `http://127.0.0.1:8000/config/company/logo`. | **Manual developer script (not part of automated CI).** |
| [`backend/test_db_logic.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/test_db_logic.py) | Python standalone | Tests legacy SQLite queries. | **Legacy development script.** |

#### Frontend Tests (`frontend/test/`)
| Test File | Framework | Scope & Coverage |
| :--- | :--- | :--- |
| [`frontend/test/widget_test.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/test/widget_test.dart) | Flutter Test | Smoke test asserting that `MyApp` builds with `MultiProvider` without crashing on startup. |
| [`frontend/test/asset_management_test.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/test/asset_management_test.dart) | Dart Unit Test | Unit tests for [`SparePartsCatalog`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/spare_parts_catalog.dart): verifies categories, vehicle types (Lorry, Car, Auto, Two-Wheeler), and spare part mappings. |
| [`frontend/test/invoice_pdf_test.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/test/invoice_pdf_test.dart) | Dart Unit Test | Unit tests asserting PDF builder generates byte buffers without throwing exceptions. |

#### Automated Coverage Verdict
* **Coverage Gap:** Automated tests currently cover <15% of the codebase. Critical business logic paths—such as payroll calculation formulas, GST freight allocation rules, SQLite schema upgrade routines (v1-v15), and bidirectional conflict resolution—are verified manually rather than via comprehensive CI/CD unit test suites.

---

### 2. Comprehensive System Verification Checklist

The following 10-phase verification checklist is provided for QA, staging validation, and pre-release audits:

#### Phase 1: Authentication & Access Control
- [ ] **Cloud Login:** Verify logging in with valid cloud credentials returns JWT and loads company profile.
- [ ] **Invalid Credentials:** Verify entering bad password displays "Incorrect username or password" without crashing.
- [ ] **Offline Login:** Disconnect Wi-Fi/Mobile data; verify previously logged-in user can access dashboard via local SQLite cached credentials.
- [ ] **Token Upgrade:** Reconnect internet; verify `SyncService` automatically exchanges offline token for cloud JWT via `reloginWithSavedCredentials()`.
- [ ] **Multi-Tenant Isolation:** Verify changing `X-Company-ID` to an unauthorized company returns HTTP 403.

#### Phase 2: Configuration & Master Data
- [ ] **Company Profile:** Update company phone and GSTIN; verify changes persist in SQLite and sync to MySQL.
- [ ] **Logo Upload:** Upload a PNG logo; verify logo displays in header and appears in generated invoice PDFs.
- [ ] **Unit Definitions:** Add unit configuration (e.g. 1 Ton = 1000 Kg); verify conversion multiplier is active.
- [ ] **Production Ratios:** Configure 1 Coir Fiber Bale = 250 Coconut Husks; verify ratio is saved in `ratio_configs`.

#### Phase 3: Procurement & Raw Materials
- [ ] **Supplier Registry:** Add a new raw material vendor with address and phone.
- [ ] **Purchase Receipt:** Log procurement of 10,000 husks @ ₹3.50/unit (Total = ₹35,000).
- [ ] **Payment Recording:** Set paid amount to ₹20,000 via "Petty Cash"; verify status becomes "Partial".
- [ ] **Ledger Verification:** Verify `transactions` table contains a ₹20,000 Debit entry under module "Purchases".
- [ ] **Stock Increment:** Verify raw material inventory increases by 10,000 units.

#### Phase 4: Factory Production & Material Depletion
- [ ] **Production Entry:** Log production of 40 Finished Fiber Bales using the configured 1:250 ratio.
- [ ] **Automatic Material Depletion:** Verify raw material stock decreases by 10,000 husks ($40 \times 250$).
- [ ] **Finished Goods Stock:** Verify finished goods stock increases by 40 bales.
- [ ] **Inventory Ledger Audit:** Verify two rows appear in `inventory_ledger`: RM Out (-10,000) and FG In (+40).

#### Phase 5: Commercial Sales & GST Tax Invoicing
- [ ] **Sequential Invoice Numbering:** Verify new invoice generates next sequence number `INV/YYMM/XXXX`.
- [ ] **Intra-State GST:** Select customer in same state; verify tax is divided 50/50 into CGST and SGST.
- [ ] **Inter-State GST:** Select customer in different state; verify tax is assigned 100% to IGST.
- [ ] **Buyer Freight Charges:** Select Freight Paid By "Buyer"; verify loading and freight are added to taxable subtotal.
- [ ] **Company Freight Charges:** Select Freight Paid By "Company"; verify customer is not billed for freight.
- [ ] **Invoice Payment Integration:** Record ₹15,000 payment on invoice; verify Credit entry in `transactions` and bank balance increment.
- [ ] **PDF Rendering:** Tap "Print Invoice"; verify PDF displays company logo, customer GSTIN, HSN codes, and amount in words.

#### Phase 6: Human Resources & Attendance
- [ ] **Attendance Logging:** Mark 5 employees "Present", 1 "Overtime" (2 hours), 1 "Permission" (1.5 hours).
- [ ] **Wage Advances:** Issue ₹1,000 advance to Employee A from "Cash Desk"; verify ₹1,000 Debit in ledger.
- [ ] **Payroll Generation:** Run automated payroll calculation for the date range.
- [ ] **Permission Deduction Math:** Verify Employee with 1.5 permission hours has exact deduction deducted: $1.5 \times \text{Hourly Rate}$.
- [ ] **Advance Deduction:** Verify ₹1,000 advance is deducted from net salary.
- [ ] **Arrears Roll-Forward:** Verify unpaid balance from prior payroll is carried forward into gross salary.

#### Phase 7: Financial Accounting & Payment Accounts
- [ ] **Account Creation:** Add "HDFC Current Account" with opening balance ₹50,000 in `PaymentAccountScreen`.
- [ ] **Bank Details Storage:** Verify bank name, account number, IFSC, and branch are saved in `extra_data`.
- [ ] **Running Balance Statement:** Open `DailyLedgerScreen`; verify running balance column calculates chronologically.
- [ ] **Multi-Device Parity:** Open app on second device; tap "Sync Now"; verify HDFC Current Account appears with matching ₹50,000 balance and bank details.

#### Phase 8: Fleet & Machinery Maintenance
- [ ] **Vehicle Registry:** Register new truck with registration number and vehicle type.
- [ ] **Document Expiry Warning:** Enter insurance expiring in 5 days; verify expiry badge displays in red.
- [ ] **Service Logging:** Record oil change and brake shoe replacement; verify spare parts are chosen from catalog and cost is debited in ledger.

#### Phase 9: Offline & Synchronization Resilience
- [ ] **Offline Creation:** Turn on Airplane Mode; create an invoice, log attendance, and record an expense.
- [ ] **Local Verification:** Verify all items appear on screen immediately without error spinners.
- [ ] **Reconnection & Push:** Turn off Airplane Mode; verify background sync triggers within 1-2 seconds.
- [ ] **Cloud Verification:** Check cloud database; verify offline-created records are present with matching `offline_id`.
- [ ] **Deletion Sync:** Delete a record offline; reconnect; verify cloud row is deleted and tombstone in `deleted_records` is cleared.

#### Phase 10: Performance & Error Recovery
- [ ] **Server Wake-Up:** Simulate sleeping cloud server; verify app waits up to 45 seconds on sync without throwing user crash dialogs.
- [ ] **Rapid Form Submission:** Rapidly save three items; verify debounce timer consolidates requests into a single sync batch.
