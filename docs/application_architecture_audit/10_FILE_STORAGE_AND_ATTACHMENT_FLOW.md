# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 10. File Storage & Attachment Flow

---

### 1. Attachment Classification & Storage Mechanisms

The application handles five distinct categories of files and documents across its client and server components:

| Category | Typical Files | Selection Mechanism | Storage Mechanism | Database Representation | Cloud Synchronization |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Company Logo** | JPEG, PNG images | Flutter `file_picker` / `image_picker` | Server Local Disk (`backend/uploads/`) | `company_profile.logo_filename` | Direct HTTP multipart upload |
| **Vehicle Documents** | Insurance, RC, Fitness, Permits (PDF/Images) | Flutter `file_picker` | Client Device Sandbox / Storage | `vehicle_documents.file_path` | **Metadata only** (binary stays local) |
| **Asset Documents** | Machine user manuals, service reports | Flutter `file_picker` | Client Device Sandbox / Storage | `asset_documents.file_path` | **Metadata only** (binary stays local) |
| **Expense Receipts** | Purchase receipts, workshop bills | Flutter `file_picker` | Client Device Sandbox / Storage | `expense_attachments.file_path` | **Metadata only** (binary stays local) |
| **Tax Invoice PDFs** | Formal GST Invoices, Delivery Challans | Runtime calculation | In-Memory RAM buffer (Dart `pdf` package) | Ephemeral / Shared via OS Share sheet | Not stored (generated deterministically on demand) |

---

### 2. File Upload & Processing Workflows

#### 1. Company Logo Upload (Server Disk Flow)
* **Frontend Invocation:** In [`config_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config_screen.dart), the operator selects a logo image.
* **HTTP Endpoint:** `POST /config/company/logo` in [`backend/routers/config_router.py:11`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L11).
* **Backend Processing:**
  ```python
  @router.post("/company/logo")
  def upload_logo(
      file: UploadFile = File(...), 
      company_id: int = Depends(auth.get_current_company_id), 
      db: Session = Depends(database.get_db)
  ):
      file_location = f"uploads/{file.filename}"
      with open(file_location, "wb+") as file_object:
          file_object.write(file.file.read())
      # Updates company_profile.logo_filename in MySQL
  ```
* **Serving Mechanism:** Mounted as a static mount in [`backend/main.py:47`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py#L47):
  ```python
  app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")
  ```
  Clients access the logo via `GET https://coir-mill.onrender.com/uploads/{logo_filename}`.

#### 2. Fleet & Asset Documents (Client Local File Flow)
* **Frontend Invocation:** In [`vehicle_document_dialog.dart:132`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/vehicle_document_dialog.dart#L132) or [`asset_dialogs.dart:4292`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/asset_dialogs.dart#L4292).
* **Storage Reality:**
  1. The user picks a file using `FilePicker.platform.pickFiles()`.
  2. The application extracts the local operating system path (e.g. `/data/user/0/com.example.frontend/cache/...` on Android or `C:\Users\...` on Windows).
  3. The local absolute path string is stored in SQLite columns `vehicle_documents.file_path` or `asset_documents.file_path`.
* **Viewing Mechanism:** When viewing a document, [`OpenFile.open(doc['file_path'])`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/widgets/asset_dialogs.dart#L540) launches the native Android or Windows default viewer.
* **Crucial Architectural Limitation:** During cloud synchronization, [`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart) synchronizes the table row containing the `file_path` string to MySQL. **The underlying physical file is NOT transferred to the cloud or second devices.** If Device B pulls the document record, attempting to open it fails because the file path does not exist on Device B's file system.

#### 3. Invoice PDF Generation (In-Memory Flow)
* **Source:** [`PdfInvoiceService.generateInvoicePdf`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/pdf_invoice_service.dart).
* **Storage Reality:**
  * Invoices are not saved as persistent `.pdf` files on server disks.
  * When the user requests a print or PDF share, `PdfInvoiceService` gathers line items, GST amounts, and company logo from SQLite, constructs the document programmatically using the `pdf` package, and streams the raw byte buffer to `Printing.layoutPdf()`.
  * This eliminates PDF file storage bloat and guarantees that if an invoice is edited, newly generated PDFs reflect updated details immediately.

---

### 3. File Security & Resilience Findings

1. **Path Traversal Risk on Logo Upload:**  
   In `config_router.py` line 13, `file_location = f"uploads/{file.filename}"` uses the client-supplied `file.filename` directly without sanitization via `os.path.basename` or `werkzeug.utils.secure_filename`. A malicious request with `filename = "../../malicious.sh"` could attempt to escape the uploads directory.
2. **Unauthenticated Static File Serving:**  
   The static mount `app.mount("/uploads", StaticFiles(directory="uploads"))` serves files without checking JWT authentication or company authorization. Any file in `uploads/` is publicly accessible if the filename is known.
3. **Container Ephemerality on Cloud PaaS (Render):**  
   While `docker-compose.prod.yml` defines a persistent volume mount (`./backend/uploads:/app/uploads`), the active deployment on Render does not have an attached persistent disk configured. If the Render container restarts or deploys a new commit, any uploaded logo in `uploads/` will be wiped unless configured with external cloud object storage (e.g. AWS S3, Cloudflare R2).
