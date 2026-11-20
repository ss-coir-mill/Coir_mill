# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 12. Security & Data Integrity Audit

---

### 1. Security Findings Overview

This security audit evaluated multi-tenant isolation, cryptographic primitives, authorization dependencies, SQL injection risks, file system security, and offline data handling. All findings are classified using standard severity ratings: **Critical**, **High**, **Medium**, **Low**, and **Informational**.

---

### 2. Detailed Vulnerability Inventory

#### Finding 1: Multi-Tenant IDOR in Sales & Vendor Routers
* **Severity:** **CRITICAL**
* **Source Location:** [`backend/routers/sales_router.py:25-85`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L25-L85) and [`backend/routers/vendor_router.py:25-50`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py#L25-L50)
* **Technical Evidence:**
  In `sales_router.py`:
  ```python
  @router.get("/clients", response_model=list[schemas.Client])
  def get_clients(db: Session = Depends(database.get_db)):
      return db.query(models.Client).all() # No company_id filter!
  
  @router.delete("/invoices/{invoice_id}")
  def delete_invoice(invoice_id: int, db: Session = Depends(database.get_db)):
      inv = db.query(models.Invoice).filter(models.Invoice.id == invoice_id).first()
      # Deletes invoice regardless of which company owns it!
  ```
  Similarly, `vendor_router.py` queries `db.query(models.Vendor).all()` without checking company ownership.
* **Potential Impact:** In a multi-tenant cloud environment where multiple mills share the database, Company A can list, read, edit, and delete clients, invoices, and vendors belonging to Company B (Insecure Direct Object Reference - IDOR).
* **Recommended Fix:** Inject `company_id: int = Depends(auth.get_current_company_id)` into all sales and vendor endpoints, and filter all queries by `models.Client.company_id == company_id`.

---

#### Finding 2: Missing `Text` Import in Core Backend Model
* **Severity:** **CRITICAL** (Runtime Defect)
* **Source Location:** [`backend/models.py:309`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py#L309)
* **Technical Evidence:**
  Line 309 specifies:
  ```python
  extra_data = Column(Text, nullable=True)
  ```
  However, line 1 of `models.py` imports only:
  ```python
  from sqlalchemy import Column, Integer, String, Float, ForeignKey, DateTime, Boolean
  ```
  `Text` is not imported from `sqlalchemy`.
* **Potential Impact:** Direct execution of `import models` in Python or fresh Docker/Render restarts triggers an immediate `NameError: name 'Text' is not defined`, preventing FastAPI from starting up.
* **Recommended Fix:** Add `Text` to the `from sqlalchemy import ...` import statement on line 1 of `backend/models.py`.

---

#### Finding 3: Hardcoded Development JWT Secret Key
* **Severity:** **HIGH**
* **Source Location:** [`backend/auth.py:12`](file:///c:/work/SampleApps/ssms_account_manager/backend/auth.py#L12)
* **Technical Evidence:**
  ```python
  SECRET_KEY = "dummy_secret_key_for_local_development"
  ```
  The secret key is hardcoded as a string literal in the source code rather than being loaded strictly from `os.getenv("SECRET_KEY")`.
* **Potential Impact:** Anyone with access to the public GitHub repository can forge valid JWT access tokens for any username (including `admin`) and bypass API authentication entirely.
* **Recommended Fix:** Enforce loading from environment variables:
  ```python
  SECRET_KEY = os.getenv("SECRET_KEY")
  if not SECRET_KEY:
      raise RuntimeError("SECRET_KEY environment variable is mandatory in production!")
  ```

---

#### Finding 4: Default Admin Password (`admin / admin`)
* **Severity:** **HIGH**
* **Source Location:** [`backend/auth.py:38-50`](file:///c:/work/SampleApps/ssms_account_manager/backend/auth.py#L38-L50) and [`backend/main.py:20`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py#L20)
* **Technical Evidence:**
  On application startup, `auth.setup_default_admin(db)` checks if user `admin` exists. If missing, it creates the administrator with:
  ```python
  hashed_password = get_password_hash("admin")
  ```
  Additionally, in the client offline fallback ([`api_service.dart:150`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L150)), `username == 'admin' && password == 'admin'` is hardcoded as an offline bypass.
* **Potential Impact:** An attacker can log in as `admin` on newly deployed instances or offline mobile devices using default credentials.
* **Recommended Fix:** Require an interactive or environment-configured password (`INITIAL_ADMIN_PASSWORD`) upon initial setup; remove hardcoded client-side password bypasses.

---

#### Finding 5: Path Traversal on Logo Upload
* **Severity:** **HIGH**
* **Source Location:** [`backend/routers/config_router.py:13`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L13)
* **Technical Evidence:**
  ```python
  file_location = f"uploads/{file.filename}"
  with open(file_location, "wb+") as file_object:
      file_object.write(file.file.read())
  ```
* **Potential Impact:** A client sending a filename such as `../../etc/cron.d/malicious` can write arbitrary files to the server file system.
* **Recommended Fix:** Sanitize the filename using `os.path.basename(file.filename)` or generate a random UUID filename (e.g. `f"{uuid.uuid4().hex}.png"`).

---

#### Finding 6: Permissive Cross-Origin Resource Sharing (CORS)
* **Severity:** **MEDIUM**
* **Source Location:** [`backend/main.py:28-32`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py#L28-L32)
* **Technical Evidence:**
  ```python
  app.add_middleware(
      CORSMiddleware,
      allow_origins=["*"],
      allow_credentials=True,
      allow_methods=["*"],
      allow_headers=["*"],
  )
  ```
* **Potential Impact:** With `allow_origins=["*"]` combined with `allow_credentials=True`, malicious websites visited by an authenticated user could make cross-origin requests to the API.
* **Recommended Fix:** Restrict `allow_origins` to trusted frontend domains.

---

#### Finding 7: Plaintext Password Caching on Client Device
* **Severity:** **MEDIUM**
* **Source Location:** [`frontend/lib/services/api_service.dart:132, 155`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L132)
* **Technical Evidence:**
  ```dart
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('saved_username', username);
  await prefs.setString('saved_password', password); // Plaintext password!
  ```
* **Potential Impact:** If an Android device is rooted or physical access is compromised, the operator's plaintext password can be read from the unencrypted XML preferences file.
* **Recommended Fix:** Use `flutter_secure_storage` to encrypt saved credentials, or store a long-lived refresh token instead of the raw user password.

---

#### Finding 8: Foreign Key Checks Disabled During Sync Ingestion
* **Severity:** **MEDIUM**
* **Source Location:** [`backend/routers/sync_router.py:103, 222`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L103)
* **Technical Evidence:**
  ```python
  db.execute(text("SET FOREIGN_KEY_CHECKS = 0;"))
  ```
* **Potential Impact:** Disabling foreign key checks during batch push requests allows orphaned child records (e.g., invoices referencing non-existent clients, or maintenance referencing missing vehicles) to be inserted without validation.
* **Recommended Fix:** Rely on strict topological table ordering during push or validate foreign key existence before insertion.

---

### 3. Security Findings Summary Matrix

| Finding ID | Vulnerability Title | Affected Component | Severity | Potential Impact |
| :--- | :--- | :--- | :--- | :--- |
| **SEC-01** | Multi-Tenant IDOR in Sales & Vendors | `sales_router.py`, `vendor_router.py` | **CRITICAL** | Cross-tenant data leakage and unauthorized deletion |
| **SEC-02** | Missing `Text` Import in Model | `models.py:309` | **CRITICAL** | Runtime startup failure (`NameError`) |
| **SEC-03** | Hardcoded JWT Secret Key | `auth.py:12` | **HIGH** | Arbitrary token forgery by third parties |
| **SEC-04** | Default Admin Credentials | `auth.py:41`, `main.py:20` | **HIGH** | Unauthorized administrative takeover |
| **SEC-05** | Path Traversal on Logo Upload | `config_router.py:13` | **HIGH** | Arbitrary server file write |
| **SEC-06** | Overly Permissive CORS Policy | `main.py:28` | **MEDIUM** | Cross-origin request forgery |
| **SEC-07** | Plaintext Password in SharedPreferences | `api_service.dart:132` | **MEDIUM** | Credential theft from compromised devices |
| **SEC-08** | Disabled Foreign Key Constraints | `sync_router.py:103` | **MEDIUM** | Database referential integrity corruption |
