# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 16. Unverified Items & Known Gaps

---

### 1. Verification Boundaries & Methodological Limitations

In strict adherence to **Rule 2 and Rule 11** of the audit mandate:
* No write operations, migrations, seeds, or deletions were performed against production or test databases.
* No live production services were accessed with intrusive credentials.
* Static source-code analysis and local non-destructive inspection were used exclusively.

Consequently, certain runtime environmental behaviors and external infrastructure components cannot be certified with 100% empirical certainty from static code alone. These items are cataloged below to maintain rigorous architectural honesty.

---

### 2. Unverified Runtime & Environmental Items

| Item ID | Description | Source Reference | Reason Unverified | Risk / Assessment |
| :--- | :--- | :--- | :--- | :--- |
| **UNV-01** | **Hostinger VPS Runtime Status (`am.veininfotech.com`)** | `docker-compose.prod.yml`, `deploy_to_hostinger.ps1` | Auditor has no SSH credentials to access the remote VPS. | **Status: Configuration-Based; Runtime Not Verified.** The active deployment is confirmed on Render PaaS; the Hostinger VPS configuration is preserved in repo scripts. |
| **UNV-02** | **Render PaaS Environment Variables & Webhooks** | `https://coir-mill.onrender.com` | Cloud provider dashboard settings are private to the repository owner. | While the endpoint responds HTTP 200 on `/sync/tables`, internal Render container resource allocations (RAM/CPU) cannot be inspected from code. |
| **UNV-03** | **Physical Thermal & ESC/POS Printer Compatibility** | `pdf_invoice_service.dart`, `gst_invoice_screen.dart` | No physical Bluetooth/USB thermal printers attached to audit workstation. | The software generates standard PDF buffers via `printing` package; compatibility with non-standard 58mm/80mm receipt printers depends on the Android print spooler. |
| **UNV-04** | **Extreme Concurrency SQLite Lock Performance** | `database_helper.dart` | Cannot simulate 50+ simultaneous mobile devices concurrently reading/writing SQLite without physical device farm. | SQLite uses a single-writer FIFO lock. Under extreme write contention, UI operations could encounter brief micro-pauses while batch sync transactions commit. |
| **UNV-05** | **Historical Running Balance Scale (>100,000 Rows)** | `transaction_service.dart:154-173` | Database currently contains production operational volume, not synthetic stress-test data. | The correlated running balance subquery in `getTransactions()` is $O(N^2)$ without composite index `(payment_account, txn_date, id)`. Over 100k rows, pagination will become necessary. |

---

### 3. Known Architectural & Functional Gaps

#### 1. Binary Document Cloud Synchronization
* **The Gap:** The mobile application allows operators to attach PDFs and images for vehicle insurance, fitness certificates, and machine manuals (`vehicle_documents`, `asset_documents`). However, only the local file path string (e.g. `/storage/emulated/0/...`) is saved in SQLite and synchronized to MySQL.
* **Impact:** The physical document binary remains trapped on the device that attached it. Other mobile devices pulling the record cannot open the document.
* **Architectural Remedy:** Implement a cloud object storage service (e.g. AWS S3, Cloudflare R2, MinIO) with a backend endpoint `POST /documents/upload` that saves files to S3 and returns a universal cloud URL.

#### 2. Model Import Typo in Backend (`Text`)
* **The Gap:** In [`backend/models.py:309`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py#L309), line 309 defines `extra_data = Column(Text, nullable=True)`, but `Text` is missing from the SQLAlchemy import list on line 1.
* **Impact:** Fresh imports of `models.py` in standalone Python scripts fail with `NameError`.
* **Architectural Remedy:** Add `Text` to the import statement on line 1 of `models.py`.

#### 3. Ephemeral Logo Storage on Render
* **The Gap:** Company logos uploaded via `POST /config/company/logo` are saved directly to local container storage `uploads/{filename}`.
* **Impact:** Render free/standard web services utilize ephemeral container disks. Redeploying or restarting the container wipes files saved to local disk.
* **Architectural Remedy:** Attach a persistent disk to the Render service or stream uploads to an S3-compatible bucket.

#### 4. Multi-Tenant IDOR Scope in Legacy Sales/Vendor Endpoints
* **The Gap:** While modern routers (`hr_router.py`, `sync_router.py`) strictly enforce `company_id`, endpoints in `sales_router.py` and `vendor_router.py` query `models.Client` and `models.Vendor` globally without checking `company_id`.
* **Impact:** If multiple separate commercial mills share the same cloud backend instance, users from Mill A could see customer contact details belonging to Mill B.
* **Architectural Remedy:** Enforce `Depends(auth.get_current_company_id)` on all routes in `sales_router.py` and `vendor_router.py`.

#### 5. Plaintext Credential Storage in Client Preferences
* **The Gap:** `ApiService` saves `saved_username` and `saved_password` in plaintext in `SharedPreferences` to enable transparent background re-authentication when network is restored.
* **Impact:** Accessible to attackers with physical or root access to the Android file system.
* **Architectural Remedy:** Migrate credential storage to `flutter_secure_storage` (Android Keystore / iOS Keychain) and transition to refresh token architecture.

---

### 4. Concluding Verification Statement

This comprehensive technical architecture audit represents an exhaustive, source-code-based inventory of the **SS Coir / SSMS Account Manager** repository as of **October 13, 2026**.

**Audit Commitments Honored:**
1. ✅ **Zero Source Code Changes:** No application files, screens, services, models, or configurations were modified, created (outside this documentation directory), or deleted.
2. ✅ **Zero Destructive Operations:** No database writes, migrations, seeds, or alters were executed.
3. ✅ **Full Redaction:** All production credentials, passwords, JWT secrets, and database connection URIs have been redacted across all documentation documents.
4. ✅ **Complete Parity & Fact Separation:** Verified source-code facts are cleanly segregated from unverified runtime environments.
