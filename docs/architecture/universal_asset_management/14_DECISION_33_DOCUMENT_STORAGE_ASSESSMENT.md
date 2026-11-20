# Decision 33 — Read-Only Architecture Assessment: Asset Document Storage

**Project:** SS Coir Account Manager — Universal Asset Management  
**Status:** Architecture Assessment & Technical Specification (Strictly Read-Only)  
**Date:** 2026-10-31  
**Target File:** `docs/architecture/universal_asset_management/14_DECISION_33_DOCUMENT_STORAGE_ASSESSMENT.md`  

---

## Executive Summary

This architecture assessment evaluates the complete document storage, upload, download, and file lifecycle architecture of the **SS Coir Account Manager** application. The investigation examines how asset documents, maintenance attachments, warranty cards, vehicle compliance certificates (RC, Insurance, Pollution, Fitness), and general business receipts are currently processed across Flutter, FastAPI, MySQL, Render (backend hosting), and Hostinger (database hosting), and establishes the architectural blueprint for the new **Universal Asset Management** system.

### Key Audit Findings

1. **Critical Infrastructure Vulnerability (Ephemeral Filesystem on Render):**  
   The FastAPI backend is deployed on Render using a standard container configuration (`render.yaml`). The current code saves uploaded files to the local disk at `uploads/documents/company_{company_id}/`. **Render web services operate on an ephemeral container filesystem by default.** Without an attached Render Persistent Disk, every backend deployment, container restart, or rebuild wipes all uploaded files in `/uploads/` completely and permanently.

2. **Security Hole in Backend Static File Mount:**  
   In `backend/main.py` (lines 124–126), the application executes:
   ```python
   app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")
   ```
   While `document_router.py` implements an authenticated endpoint `/documents/download/{filename}` with company directory partitioning, the `/uploads` static mount exposes the entire upload directory publicly without any authentication, token verification, or multi-tenant authorization. Anyone who knows or guesses a file's name or path can download sensitive company invoices, vehicle RCs, or contracts directly.

3. **Existing Broken File References in Live Database:**  
   Inspection of `live_database_backup_20261022.sql` reveals that `vehicle_documents` currently holds 2 records. Both records contain local mobile file paths:
   `/data/user/0/com.example.frontend/cache/file_picker/1792408851480/screen_scrolled.png`
   These local cache paths exist only on the specific Android device that selected them; they were never uploaded to the server and cannot be viewed by any other device or user. They are already cataloged in `duplicate_repair_logs` as `CATALOG_UNUPLOADED_CACHE_PATH`.

4. **Identified Frontend Bug in `deleteAssetDocument`:**  
   In `frontend/lib/services/api_service.dart` line 15159, the asset document deletion method contains an incomplete URL:
   ```dart
   final uri = Uri.parse('/documents/'); // Missing $_baseUrl and filename!
   ```
   While `deleteVehicleDocument` (line 10707) correctly constructs `$_baseUrl/documents/$filename`, `deleteAssetDocument` fails silently or throws an exception upon execution.

5. **Architectural Recommendation:**  
   - **Phase 1 (Immediate / Stabilization):** Remove the public `/uploads` static file mount; configure a Render Persistent Disk (`/var/data/uploads`) or proxy download endpoints strictly through authenticated routes; fix the `deleteAssetDocument` URL bug; flag un-uploaded Android cache paths in the UI.  
   - **Phase 2 (Target Production Architecture for Universal Asset Management):** Adopt **External S3-Compatible Cloud Object Storage** (specifically **Cloudflare R2** for zero egress fees and high durability, or **AWS S3 / Wasabi**) paired with a unified `asset_documents` metadata table in MySQL. Access should be mediated via FastAPI pre-signed URLs or streaming proxies with strict multi-tenant RBAC enforcement.

---

## 1. Verified Existing Architecture & Source Code Inspection

### 1.1 Frontend Implementation (Flutter)

The Flutter frontend handles documents through dedicated dialogs, utility methods in `ApiService`, and platform plugins for picking and viewing files.

#### Dependencies (`frontend/pubspec.yaml`)
- `file_picker: ^13.1.0` (Cross-platform file picking for desktop, mobile, and web)
- `image_picker: ^1.2.1` (Camera and photo gallery picking)
- `open_file: ^4.0.0` (Native document viewer invocation)
- `path_provider: ^2.1.5` (Temporary and local document directory paths)
- `http: ^1.6.0` (Multipart file upload requests)

#### Document Upload Flow (`frontend/lib/services/api_service.dart`)
Lines 5565–5625 define `uploadDocument(String localFilePath)`:
```dart
Future<Map<String, dynamic>?> uploadDocument(String localFilePath) async {
  try {
    final file = File(localFilePath);
    if (!file.existsSync()) return null;

    await initBaseUrl();
    final uri = Uri.parse('$_baseUrl/documents/upload');
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';
    final companyId = prefs.getInt('company_id') ?? 1;

    final request = http.MultipartRequest('POST', uri);
    request.headers['Authorization'] = 'Bearer $token';
    request.headers['X-Company-ID'] = companyId.toString();
    request.files.add(await http.MultipartFile.fromPath('file', localFilePath));

    final streamedRes = await request.send().timeout(const Duration(seconds: 45));
    final res = await http.Response.fromStream(streamedRes);

    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      if (data is Map<String, dynamic>) {
        return data;
      }
    }
  } catch (e) {
    debugPrint("[ApiService] Error uploading document: $e");
  }
  return null;
}
```
**Key Frontend Behaviors:**
1. Upload sends a standard `multipart/form-data` POST request.
2. The authorization header includes `Bearer <JWT>` and `X-Company-ID`.
3. The timeout is set to 45 seconds.
4. On success, it returns backend JSON containing `file_url`, `unique_name`, `file_name`, and `storage_path`.

#### Document Download and Cache Resolution (`frontend/lib/services/api_service.dart`)
Lines 5633–5733 define `resolveOrDownloadDocument(String? filePath)`:
```dart
Future<String?> resolveOrDownloadDocument(String? filePath) async {
  if (filePath == null || filePath.trim().isEmpty) return null;
  final trimmed = filePath.trim();

  // 1. If it's already a local file that exists on this device
  try {
    final localFile = File(trimmed);
    if (localFile.existsSync()) return trimmed;
  } catch (_) {}

  // 2. If it's a backend or remote file reference
  try {
    await initBaseUrl();
    String downloadUrl;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      downloadUrl = trimmed;
    } else if (trimmed.startsWith('/documents/download/')) {
      downloadUrl = '$_baseUrl$trimmed';
    } else if (trimmed.startsWith('/uploads/') || trimmed.startsWith('uploads/')) {
      final clean = trimmed.startsWith('/') ? trimmed : '/$trimmed';
      downloadUrl = '$_baseUrl$clean';
    } else {
      downloadUrl = '$_baseUrl/documents/download/${p.basename(trimmed)}';
    }

    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';
    final companyId = prefs.getInt('company_id') ?? 1;

    final res = await http.get(
      Uri.parse(downloadUrl),
      headers: {
        'Authorization': 'Bearer $token',
        'X-Company-ID': companyId.toString(),
      },
    ).timeout(const Duration(seconds: 30));

    if (res.statusCode == 200) {
      final tempDir = await getTemporaryDirectory();
      final localTarget = File('${tempDir.path}/${p.basename(trimmed)}');
      await localTarget.writeAsBytes(res.bodyBytes);
      return localTarget.path;
    }
  } catch (e) {
    debugPrint("[ApiService] Error downloading document: $e");
  }
  return trimmed;
}
```
**Key Download Behaviors:**
1. Resolves whether a path is local, a full URL, or a relative backend endpoint.
2. Downloads the binary stream into the device's temporary cache directory using `getTemporaryDirectory()`.
3. Passes the resulting temporary local file path to `OpenFile.open(resolved)` in `vehicle_management_screen.dart` (line 758) and `asset_dialogs.dart` (line 567) to open it in the OS-native viewer.

#### Existing Frontend Document Screens & Dialogs
1. **`VehicleDocumentDialog` (`frontend/lib/widgets/vehicle_document_dialog.dart`):**  
   - Allows users to select Document Type (RC, Insurance, Pollution, Battery Document), Provider, Document Number, Effective Date, Expiry Date, Status, Comments, and Attachment (`_pickFile()` using `FilePicker.pickFiles()`).
   - On save, if a local file was picked, `ApiService.uploadDocument()` is invoked, replacing `file_path` with the returned remote URL (e.g. `/documents/download/1730000_abc12345_rc.pdf`).
   - Inserts or updates into MySQL table `vehicle_documents`.
2. **`VehicleMaintenanceDialog` (`frontend/lib/services/api_service.dart` lines 10900–10925 & 11050–11080):**  
   - Supports multiple attached documents/invoices for maintenance records.
   - Uploads each picked document sequentially via `uploadDocument()`.
   - Inserts records into MySQL table `vehicle_maintenance_documents`.
3. **`AssetDocumentDialog` (`frontend/lib/widgets/asset_dialogs.dart` & `api_service.dart` lines 15070–15175):**  
   - Manages documents attached to legacy machinery/assets.
   - Inserts records into MySQL table `asset_documents`.

---

### 1.2 Backend Implementation (FastAPI)

Backend document management is located in `backend/routers/document_router.py` and `backend/main.py`.

#### Endpoints in `backend/routers/document_router.py`

| HTTP Method | Route | Parameters | Purpose | Multi-Tenant Enforcement |
| :--- | :--- | :--- | :--- | :--- |
| `POST` | `/documents/upload` | `file: UploadFile`, `company_id: int` | Validates extension & size, saves to disk | Saves to `uploads/documents/company_{company_id}/` |
| `GET` | `/documents/download/{filename}` | `filename: str`, `company_id: int` | Streams file to client | Checks company directory, then falls back to legacy paths |
| `DELETE` | `/documents/{filename}` | `filename: str`, `company_id: int` | Deletes file from disk | Scoped to `uploads/documents/company_{company_id}/` |

#### File Validation Rules
In `backend/routers/document_router.py`:
- **Allowed Extensions (Whitelist):**
  ```python
  ALLOWED_EXTENSIONS = {
      ".pdf", ".png", ".jpg", ".jpeg", ".webp",
      ".doc", ".docx", ".txt", ".csv", ".xlsx", ".xls"
  }
  ```
- **Size Limit:** 15 MB (`MAX_FILE_SIZE = 15 * 1024 * 1024`).
- **Streaming Chunks:** Reads and writes in 64 KB chunks (`1024 * 64`) to prevent memory exhaustion. If the limit is exceeded, the partially written file is deleted and HTTP 413 is returned.
- **Filename Sanitization:** Uses `os.path.basename(file.filename)` and prepends a timestamp + 8-character UUID:
  `unique_name = f"{int(time.time())}_{uuid.uuid4().hex[:8]}_{safe_name}"`
- **Directory Structure:**
  `uploads/documents/company_{company_id}/{unique_name}`

#### Security Weakness in `backend/main.py`
In `backend/main.py` lines 124–126:
```python
if not os.path.exists("uploads"):
    os.makedirs("uploads")
app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")
```
This mounts the entire `uploads` root as an unauthenticated static folder. Because the folder structure is predictable (`/uploads/documents/company_{id}/{filename}`), any unauthenticated external requester who obtains or enumerates the file URL can bypass `download_document()` checks entirely.

---

### 1.3 Database Schema & Live Data Inspection

#### Document Tables in Backend Models (`backend/models.py`)

1. **`vehicle_documents` (Lines 752–766):**
   ```python
   class VehicleDocument(Base):
       __tablename__ = 'vehicle_documents'
       company_id = Column(Integer, ForeignKey('companies.id'))
       id = Column(Integer, primary_key=True, index=True)
       vehicle_id = Column(Integer, ForeignKey('vehicles.id'))
       document_type = Column(String(255))
       provider = Column(String(255))
       document_number = Column(String(255))
       effective_date = Column(String(255))
       expiry_date = Column(String(255))
       status = Column(String(255))
       comments = Column(String(255))
       file_path = Column(String(255))
       file_name = Column(String(255))
       created_at = Column(String(255))
   ```

2. **`vehicle_maintenance_documents` (Lines 792–799):**
   ```python
   class VehicleMaintenanceDocument(Base):
       __tablename__ = 'vehicle_maintenance_documents'
       company_id = Column(Integer, ForeignKey('companies.id'))
       id = Column(Integer, primary_key=True, index=True)
       maintenance_id = Column(Integer)
       file_path = Column(String(255))
       file_name = Column(String(255))
       upload_date = Column(String(255))
   ```

3. **`asset_documents` (Lines 968–979):**
   ```python
   class AssetDocument(Base):
       __tablename__ = 'asset_documents'
       company_id = Column(Integer, ForeignKey('companies.id'))
       id = Column(Integer, primary_key=True, index=True)
       asset_id = Column(Integer, ForeignKey('assets.id'))
       document_type = Column(String(255))
       file_path = Column(String(255))
       file_name = Column(String(255))
       description = Column(String(255))
       upload_date = Column(String(255))
       created_at = Column(String(255))
       updated_at = Column(String(255))
   ```

4. **`expense_attachments` (Lines 1048–1056):**
   ```python
   class ExpenseAttachment(Base):
       __tablename__ = 'expense_attachments'
       company_id = Column(Integer, ForeignKey('companies.id'))
       id = Column(Integer, primary_key=True, index=True)
       expense_id = Column(Integer, ForeignKey('expenses.id'))
       file_path = Column(String(255))
       file_name = Column(String(255))
       uploaded_at = Column(String(255))
   ```

#### Live Database Status (`live_database_backup_20261022.sql`)

| Table Name | Live Record Count | Stored File Path Format | Verified Status |
| :--- | :--- | :--- | :--- |
| `vehicle_documents` | 2 | `/data/user/0/.../screen_scrolled.png` | **Broken local paths** (Cataloged in repair logs) |
| `vehicle_maintenance_documents` | 0 | None | Verified empty |
| `asset_documents` | 0 | None | Verified empty |
| `expense_attachments` | 0 | None | Verified empty |

**Detailed Live Record Inspection:**
Both records in `vehicle_documents` reference an internal Android app sandbox directory:
```sql
INSERT INTO `vehicle_documents` (`company_id`, `id`, `vehicle_id`, `document_type`, `provider`, `document_number`, `effective_date`, `expiry_date`, `status`, `comments`, `file_path`, `file_name`, `created_at`, `offline_id`) 
VALUES (1, 1, 3, 'FC', 'Company 1', '1020', '2025-03-05', '2026-10-14', 'Active', '[ARCHIVED_DUPLICATE] [PENDING_REUPLOAD] Un-uploaded Android cache path (/data/user/0/com.example.frontend/cache/file_picker/1792408851480/screen_scrolled.png). Needs re-attachment.', '/data/user/0/com.example.frontend/cache/file_picker/1792408851480/screen_scrolled.png', 'screen_scrolled.png', NULL, 'archived_dup_vd_1');

INSERT INTO `vehicle_documents` (`company_id`, `id`, `vehicle_id`, `document_type`, `provider`, `document_number`, `effective_date`, `expiry_date`, `status`, `comments`, `file_path`, `file_name`, `created_at`, `offline_id`) 
VALUES (1, 2, 3, 'FC', 'Company 1', '1020', '2025-03-05', '2026-10-14', 'Active', '[PENDING_REUPLOAD] Un-uploaded Android cache path (/data/user/0/com.example.frontend/cache/file_picker/1792408851480/screen_scrolled.png). Needs manual re-upload.', '/data/user/0/com.example.frontend/cache/file_picker/1792408851480/screen_scrolled.png', 'screen_scrolled.png', NULL, 'mob_95504_vehicle_documents_1');
```
Because these are sandbox paths on a single physical mobile device, opening these documents on any Windows desktop or web client fails.

---

## 2. Infrastructure & Hosting Environment Assessment

### 2.1 Render Hosting Environment

The backend is configured in `render.yaml`:
```yaml
services:
  - type: web
    name: ssms-account-manager-backend
    env: python
    rootDir: backend
    buildCommand: pip install -r requirements.txt
    startCommand: uvicorn main:app --host 0.0.0.0 --port $PORT
    healthCheckPath: /health
    autoDeploy: true
    envVars:
      - key: PYTHON_VERSION
        value: 3.12.8
      - key: DATABASE_URL
        sync: false
      - key: SECRET_KEY
        sync: false
      - key: ALGORITHM
        value: HS256
      - key: ACCESS_TOKEN_EXPIRE_MINUTES
        value: 10080
```

#### Fatal Risk: Ephemeral Disk on Render
1. Render runs containers on Docker instances.
2. In the free or standard web service configuration without persistent disks, **the local filesystem is ephemeral**.
3. Every Git push, automatic redeployment, manual restart, or container crash-restart replaces the root disk image.
4. Any document written to `uploads/` inside the running container is permanently destroyed on redeploy.
5. In addition, free tier instances spin down after 15 minutes of inactivity. When spinning up again, the container starts from the clean base image.

#### Render Persistent Disk Constraints
To attach a disk on Render:
- Requires a paid instance (Starter instance at \$7/month + \$0.25/GB/month for SSD disk).
- Requires modifying `render.yaml` to specify `disk: { name: uploads_disk, mountPath: /var/data/uploads, sizeGB: 10 }`.
- **Horizontal Scaling Limitation:** Render persistent disks can only be mounted to a single service instance. If the backend is scaled horizontally to 2 or more instances, persistent disks cannot be shared across instances.

### 2.2 Hostinger Remote Infrastructure

Hostinger is currently utilized exclusively for MySQL database hosting (`srv1493.hstgr.io:3306`).

#### Storage Feasibility on Hostinger
1. **No Native S3/Object API:** Hostinger cPanel / hPanel shared hosting provides standard web hosting, FTP/SFTP, and MySQL. It does not provide an S3-compatible cloud object storage API.
2. **FTP/SFTP from FastAPI:** Uploading files from FastAPI on Render to Hostinger shared hosting via FTP or SFTP introduces significant network latency, requires managing secondary FTP credentials in environment variables, has no built-in CDN, and lacks atomic operations.
3. **Database BLOB Storage:** Storing raw file binaries directly inside Hostinger MySQL is technically possible via `LONGBLOB`, but carries severe performance consequences.

---

## 3. Storage Architecture Comparison

| Evaluation Criteria | Option A: Database BLOB Storage (MySQL `LONGBLOB`) | Option B: Render Persistent Disk | Option C: S3-Compatible Cloud Object Storage (Cloudflare R2 / AWS S3) |
| :--- | :--- | :--- | :--- |
| **Architecture** | Documents stored directly as binary records in MySQL tables | Documents stored on a persistent SSD volume attached to the Render container | Documents stored in Cloudflare R2 / AWS S3; metadata stored in MySQL |
| **Storage Capacity** | Severely limited. DB size grows uncontrollably | 10 GB – 1000 GB (Paid Render disk tiers) | Virtually unlimited (Petabyte scale) |
| **Performance Impact on MySQL** | **Catastrophic.** Huge DB queries, buffer pool pollution, high remote network latency over Hostinger WAN | **Zero impact** on MySQL performance. DB holds only short strings | **Zero impact** on MySQL performance. DB holds only URLs and metadata |
| **Network & Latency** | Files travel through database connection pool, saturating DB connections | Files served directly from FastAPI container | Files downloaded directly from edge CDN via pre-signed URLs (bypassing backend) |
| **Container Scalability** | Backend scales freely | **Blocked.** Disk can only mount to a single instance | **Fully scalable.** Backend is completely stateless |
| **Cost** | Consumes expensive Hostinger DB quota | \$7/mo instance + \$0.25/GB/mo disk | **Cloudflare R2: \$0 egress fees.** \$0.015/GB/mo storage. First 10 GB free |
| **Backup & Recovery** | SQL dump size explodes (gigabytes); dump/restore times extend from seconds to hours | Render disk snapshots (manual/paid) | Automatic cloud versioning, 99.999999999% durability, lifecycle policies |
| **Security & Access Control** | Secured via SQL queries | Local OS permissions; requires custom FastAPI streaming auth | Secure pre-signed URLs (temporary 15-minute validity) or token auth |
| **Complexity to Implement** | Low initial code, extreme operational maintenance | Low (requires `render.yaml` disk config & path update) | Moderate (requires S3 client in FastAPI / pre-signed URLs) |

### Comparative Analysis Verdict

1. **Option A (MySQL BLOBs) is STRONGLY DISCOURAGED:**  
   Storing PDFs and high-resolution images in remote MySQL on Hostinger will drastically degrade database response times, choke Flutter's connection pool, violate the maximum packet size (`max_allowed_packet`), and make daily database backups unwieldy.
2. **Option B (Render Persistent Disk) is a VIABLE SHORT-TERM STEP:**  
   It provides an immediate safety net against container wipes with minimal code changes, but limits backend horizontal scalability.
3. **Option C (Cloudflare R2 / S3 Object Storage) is the STRONGLY RECOMMENDED PRODUCTION ARCHITECTURE:**  
   Cloudflare R2 is fully S3-compatible, charges **\$0 for egress bandwidth** (unlimited downloads), offers 10 GB free storage, keeps the FastAPI backend 100% stateless, and enables high-speed global document delivery via temporary pre-signed URLs.

---

## 4. Security, RBAC & Multi-Tenant Isolation Audit

### 4.1 Identified Vulnerabilities

```mermaid
graph TD
    subgraph "Current Security Posture"
        A[Client Request] -->|1. /documents/download| B[FastAPI Endpoint]
        B -->|Checks JWT + Company Dir| C[File Stream]
        A -->|2. /uploads/... Public URL| D[FastAPI StaticFiles Mount]
        D -->|NO AUTH - Direct Disk Read| E[Exposed Documents]
        F[Legacy Fallback] -->|Checks root uploads/| G[Cross-Tenant Leak Risk]
    end
```

1. **Public Static Files Mount (`backend/main.py:126`):**  
   The mount `app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")` bypasses all authentication. If an attacker knows or discovers a filename (e.g. `1730000000_a1b2c3d4_tax_invoice.pdf`), they can download it directly without a JWT or company check.
2. **Legacy Path Fallback in `download_document` (`document_router.py:100–108`):**  
   When a file is not found in the company directory (`uploads/documents/company_{id}`), the endpoint falls back to:
   ```python
   general_doc_path = os.path.join("uploads", "documents", safe_filename)
   legacy_upload_path = os.path.join("uploads", safe_filename)
   ```
   If legacy files from multiple companies were placed in the root `uploads/` directory, any authenticated user from *any* company could download them.
3. **Missing Fine-Grained Permissions (RBAC):**  
   Currently, any authenticated user with a valid company token can download or delete documents. Universal Asset Management requires role-based permission checks:
   - `assets.documents.view` (e.g. Operators can view machine manuals, but not purchase invoices)
   - `assets.documents.upload`
   - `assets.documents.delete` (restricted to Administrators)
4. **Syntax Bug in `deleteAssetDocument` (`frontend/lib/services/api_service.dart:15159`):**  
   `final uri = Uri.parse('/documents/');` fails because the base URL and filename parameter are omitted.

---

## 5. Universal Asset Management Document Storage Architecture

### 5.1 Document Categorization & Requirements

Universal Asset Management requires managing five primary document categories:

```mermaid
flowchart TD
    Asset[Universal Asset] --> Cat1[1. Asset Acquisition & Identity]
    Asset --> Cat2[2. Maintenance & Service Records]
    Asset --> Cat3[3. Statutory & Regulatory Compliance]
    Asset --> Cat4[4. Warranty & AMC Contracts]
    Asset --> Cat5[5. Operational Manuals & SOPs]

    Cat1 --> Doc1[Purchase Invoices, RC Book, Bill of Sale]
    Cat2 --> Doc2[Job Cards, Vendor Invoices, Replaced Parts Receipts]
    Cat3 --> Doc3[Pollution, Fitness, Road Tax, Insurance Policies]
    Cat4 --> Doc4[OEM Warranty Cards, AMC Agreements, Service Contracts]
    Cat5 --> Doc5[User Manuals, Schematics, Safety Guidelines]
```

### 5.2 Unified Database Schema: `asset_documents`

To replace fragmented tables (`vehicle_documents`, `vehicle_maintenance_documents`, and legacy `asset_documents`), Universal Asset Management will utilize a unified, polymorphic metadata table:

```sql
CREATE TABLE `asset_documents` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `company_id` INT NOT NULL,
  `asset_id` INT NOT NULL,
  `maintenance_id` INT NULL,
  `document_category` ENUM(
      'ACQUISITION', 
      'MAINTENANCE', 
      'COMPLIANCE', 
      'WARRANTY_AMC', 
      'TECHNICAL_MANUAL', 
      'GENERAL'
  ) NOT NULL DEFAULT 'GENERAL',
  `document_type` VARCHAR(100) NOT NULL COMMENT 'RC, Insurance, Invoice, Fitness, Pollution, AMC, etc.',
  `title` VARCHAR(255) NOT NULL,
  `document_number` VARCHAR(100) NULL,
  `provider` VARCHAR(255) NULL COMMENT 'Insurance company, Vendor, Government authority',
  `issue_date` DATE NULL,
  `effective_date` DATE NULL,
  `expiry_date` DATE NULL,
  `status` ENUM('ACTIVE', 'EXPIRING_SOON', 'EXPIRED', 'SUPERSEDED', 'CANCELLED') NOT NULL DEFAULT 'ACTIVE',
  `storage_provider` ENUM('LOCAL_DISK', 'CLOUDFLARE_R2', 'AWS_S3') NOT NULL DEFAULT 'LOCAL_DISK',
  `file_key` VARCHAR(500) NOT NULL COMMENT 'Unique object key or relative disk path',
  `file_url` VARCHAR(500) NOT NULL COMMENT 'API access URL or pre-signed URL',
  `original_file_name` VARCHAR(255) NOT NULL,
  `file_size_bytes` INT NOT NULL,
  `mime_type` VARCHAR(100) NOT NULL,
  `checksum_sha256` CHAR(64) NULL,
  `comments` TEXT NULL,
  `created_by_user_id` INT NULL,
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  INDEX `idx_asset_doc_company` (`company_id`),
  INDEX `idx_asset_doc_asset` (`asset_id`),
  INDEX `idx_asset_doc_maintenance` (`maintenance_id`),
  INDEX `idx_asset_doc_expiry` (`expiry_date`, `status`),
  CONSTRAINT `fk_asset_doc_company` FOREIGN KEY (`company_id`) REFERENCES `companies` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

---

## 6. Cloud Object Storage Blueprint (Target Architecture)

### 6.1 Cloudflare R2 Integration Architecture

```mermaid
sequenceDiagram
    autonumber
    actor User as Flutter Client
    participant API as FastAPI Backend (Render)
    participant DB as MySQL (Hostinger)
    participant R2 as Cloudflare R2 (S3-Compatible)

    Note over User,R2: Secure Pre-Signed Upload Flow
    User->>API: POST /api/v1/assets/documents/request-upload<br/>{asset_id, file_name, file_size, mime_type}
    API->>API: Authenticate JWT, Verify RBAC & Company Tenancy
    API->>API: Generate unique object key:<br/>companies/{cid}/assets/{aid}/{uuid}_{filename}
    API->>R2: Request Pre-Signed Upload URL (PUT, expires in 15 mins)
    R2-->>API: Pre-Signed Upload URL
    API-->>User: {upload_url, file_key, headers}
    
    User->>R2: PUT binary stream directly to Pre-Signed Upload URL
    R2-->>User: 200 OK (ETag returned)

    User->>API: POST /api/v1/assets/documents/confirm-upload<br/>{asset_id, file_key, original_name, size, metadata}
    API->>DB: INSERT INTO asset_documents (...)
    DB-->>API: Success (doc_id)
    API-->>User: 201 Created (Complete Document Object)

    Note over User,R2: Secure Download Flow
    User->>API: GET /api/v1/assets/documents/{id}/download-url
    API->>API: Verify User has assets.documents.view permission
    API->>R2: Generate Pre-Signed Download URL (GET, expires in 15 mins)
    R2-->>API: Pre-Signed Download URL
    API-->>User: {download_url, expires_in: 900}
    User->>R2: GET download_url (Directly from Edge CDN, 0 backend load)
    R2-->>User: Stream File Binary (Viewed via open_file)
```

### 6.2 Key Advantages of Cloudflare R2
1. **Zero Egress Fees:** Cloudflare charges \$0.00 for data egress, eliminating download bandwidth costs.
2. **Direct Client-to-Edge Transfers:** Large document uploads and downloads do not transit through the FastAPI container on Render, eliminating memory and compute bottlenecks.
3. **High Security:** Documents in the bucket remain completely private. Access is granted exclusively through short-lived (15-minute) pre-signed URLs generated by FastAPI after multi-tenant authentication.

---

## 7. Existing Data Remediation Strategy

### 7.1 Handling the 2 Broken Android Cache Records
1. **Current State:**  
   `vehicle_documents` records with ID 1 and 2 contain `/data/user/0/.../screen_scrolled.png`.
2. **Safe Remediation Plan:**
   - **Do NOT delete the rows.** They contain valuable business metadata (FC Doc 1020, Provider: Company 1, Effective: 2025-03-05, Expiry: 2026-10-14).
   - In Flutter, if `file_path` starts with `/data/user/` or is flagged with `[PENDING_REUPLOAD]`, display an orange warning chip in the UI:
     `"Attachment Missing on Cloud — Tap to Re-attach File"`
   - Allow the user to upload the correct certificate file, which will update the row with a valid remote URL.

---

## 8. Step-by-Step Implementation Roadmap

```mermaid
flowchart LR
    P1[Phase 1: Stabilization & Hardening] --> P2[Phase 2: R2 Cloud Object Storage]
    P2 --> P3[Phase 3: Universal Asset Docs UI]
    P3 --> P4[Phase 4: Expiry Alerts & Retention]

    subgraph "Phase 1: Zero External Dependencies"
        P1A[Remove public /uploads static mount]
        P1B[Attach Render Persistent Disk]
        P1C[Fix deleteAssetDocument URI bug]
    end

    subgraph "Phase 2: Enterprise Cloud Storage"
        P2A[Configure Cloudflare R2 Bucket]
        P2B[Add boto3 to FastAPI backend]
        P2C[Implement Pre-Signed Upload/Download]
    end

    subgraph "Phase 3: Unified Flutter Experience"
        P3A[Create Universal Document Tab in Flutter]
        P3B[Support Multi-File & Drag-Drop Upload]
        P3C[Built-in PDF / Image Previewer]
    end
```

### Implementation Checklist

| Phase | Task Description | Safety Impact | Target Components |
| :--- | :--- | :--- | :--- |
| **Phase 1** | Remove unauthenticated `app.mount("/uploads", ...)` in `main.py` | Security hardening | `backend/main.py` |
| **Phase 1** | Route all file access strictly through `GET /documents/download/{filename}` | Access control | `backend/routers/document_router.py` |
| **Phase 1** | Fix syntax error in `api_service.dart` line 15159 (`deleteAssetDocument`) | Bug fix | `frontend/lib/services/api_service.dart` |
| **Phase 1** | Declare persistent disk mount in `render.yaml` (`mountPath: /var/data/uploads`) | Data loss prevention | `render.yaml` |
| **Phase 2** | Provision Cloudflare R2 bucket with private bucket policy | Infrastructure setup | Cloudflare Dashboard |
| **Phase 2** | Add `boto3` to `backend/requirements.txt` and implement `S3StorageService` | Backend service | `backend/services/storage_service.py` |
| **Phase 2** | Create pre-signed upload and download endpoints in FastAPI | Backend API | `backend/routers/document_router.py` |
| **Phase 3** | Deploy unified `asset_documents` table in MySQL | Database schema | Remote MySQL (Hostinger) |
| **Phase 3** | Integrate Universal Document Management tab into Flutter asset screens | UI feature | `frontend/lib/screens/universal_asset_screen.dart` |
| **Phase 4** | Automated document expiry reminders (30/15/7 days before expiry) | Business automation | Scheduled cron / background task |

---

## 9. Conclusion & Final Recommendation

The current document architecture contains two critical vulnerabilities:
1. **Container data loss** caused by running an ephemeral disk on Render without persistent volume declarations.
2. **Public exposure** of documents through the unauthenticated static mount `/uploads`.

Universal Asset Management requires a robust, scalable document architecture. The recommended architectural path is:
- **Immediate action:** Secure the existing static route and attach a Render persistent disk to protect any interim uploads.
- **Production foundation:** Implement **Option C (Cloudflare R2 Object Storage with MySQL metadata)**. This architecture ensures zero egress bandwidth fees, 100% stateless backend scaling, strict multi-tenant isolation, and high-performance direct edge delivery for all asset documents, warranty certificates, and maintenance records.

