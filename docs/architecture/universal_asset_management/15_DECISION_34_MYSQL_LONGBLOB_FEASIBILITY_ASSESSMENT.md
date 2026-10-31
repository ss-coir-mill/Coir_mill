# Decision 34 — Technical Architecture Assessment: MySQL LONGBLOB Document Storage Feasibility

**Project:** SS Coir Account Manager — Universal Asset Management  
**Status:** Feasibility Assessment & Architecture Specification (Strictly Read-Only)  
**Date:** 2026-10-31  
**Confirmed Foundation:** Decision 33: Option A — MySQL LONGBLOB Storage  
**Target File:** `docs/architecture/universal_asset_management/15_DECISION_34_MYSQL_LONGBLOB_FEASIBILITY_ASSESSMENT.md`  

---

## Executive Summary

Following the confirmation of **Option A (MySQL LONGBLOB Storage)** for the **Universal Asset Management** document architecture, this technical assessment evaluates the feasibility, system limits, operational risks, and architectural prerequisites for storing asset documents, maintenance records, warranties, insurance policies, and compliance certificates directly within MySQL.

The evaluation was conducted against the active source code (Flutter frontend and FastAPI backend) and live database metrics queried directly from the production MariaDB database hosted on Hostinger.

### Core Feasibility Verdict

> **FEASIBILITY VERDICT: TECHNICALLY FEASIBLE WITH STRICT ARCHITECTURAL SAFEGUARDS**  
> Storing documents as `LONGBLOB` in MySQL is viable for the business scale of SS Coir Account Manager, **provided** that binary data is physically decoupled from metadata tables, upload sizes are strictly capped (recommended 5 MB, maximum 10 MB), client-side image compression is enforced in Flutter, and database connection pools are isolated so that multi-megabyte document transfers do not block accounting transactions.

### Summary of Live Verified Evidence

1. **Hostinger Remote Database Metrics (Verified via Live SQL Inspection):**
   - **Database Engine:** `11.8.9-MariaDB-log` (Full `LONGBLOB` support up to 4 GB).
   - **Server `max_allowed_packet`:** `1,073,741,824` bytes (**1,024 MB / 1 GB**). Server packet capacity is fully adequate.
   - **Current Total Database Size:** **4.41 MB** across 56 tables. (The entire financial and configuration database is currently under 5 MB).
   - **Active Document Records in Live DB:** **0 records** across `vehicle_documents`, `vehicle_maintenance_documents`, `asset_documents`, and `expense_attachments`. (The 2 records present in the October 22 backup referenced un-uploaded local Android cache files `/data/user/0/...` and have been archived).
2. **Client-Side Timeout Constraint (Verified in `backend/database.py` lines 17–19):**
   - PyMySQL is configured with:
     `connect_timeout: 4`, `read_timeout: 15`, `write_timeout: 15`.
   - **Crucial Finding:** While MariaDB server timeouts allow 30–60 seconds, PyMySQL client timeouts abort any query taking more than **15 seconds**. Over WAN between Render (backend) and Hostinger (database), transferring an uncompressed 12 MB file over a congested link will breach this 15-second limit and raise socket read/write timeouts.
3. **Database Connection Pool Bottleneck (Verified in `backend/tenant_db_manager.py` lines 61–64):**
   - `pool_size = 5`, `max_overflow = 10`.
   - If document uploads/downloads share the primary database pool, 5 concurrent 8 MB transfers will occupy all pooled connections for several seconds, causing daily accounting transactions (invoices, ledger entries, logins) to block or fail with `QueuePool limit exceeded`.

---

## 1. Existing Document Architecture & Dependency Audit

### 1.1 Existing Document Tables (`backend/models.py`)

The existing database contains four document-related tables:

```mermaid
classDiagram
    class VehicleDocument {
        +int id
        +int company_id
        +int vehicle_id
        +string document_type
        +string provider
        +string document_number
        +string effective_date
        +string expiry_date
        +string status
        +string comments
        +string file_path
        +string file_name
        +string created_at
        +string offline_id
    }
    class VehicleMaintenanceDocument {
        +int id
        +int company_id
        +int maintenance_id
        +string file_path
        +string file_name
        +string upload_date
        +string offline_id
    }
    class AssetDocument {
        +int id
        +int company_id
        +int asset_id
        +string document_type
        +string file_path
        +string file_name
        +string description
        +string upload_date
        +string created_at
        +string updated_at
        +string offline_id
    }
    class ExpenseAttachment {
        +int id
        +int company_id
        +int expense_id
        +string file_path
        +string file_name
        +string uploaded_at
    }
```

#### Verified Source Locations:
- `VehicleDocument`: `backend/models.py` lines 752–766
- `VehicleMaintenanceDocument`: `backend/models.py` lines 792–799
- `AssetDocument`: `backend/models.py` lines 968–979
- `ExpenseAttachment`: `backend/models.py` lines 1048–1056

### 1.2 Existing Endpoint Architecture (`backend/routers/document_router.py`)

- `POST /documents/upload` (lines 19–77):  
  Accepts `file: UploadFile`, enforces whitelist `ALLOWED_EXTENSIONS` (`.pdf`, `.png`, `.jpg`, `.jpeg`, `.webp`, `.doc`, `.docx`, `.txt`, `.csv`, `.xlsx`, `.xls`), enforces a 15 MB cap (`MAX_FILE_SIZE = 15 * 1024 * 1024`), and writes to the local ephemeral directory `uploads/documents/company_{company_id}/{unique_name}`.
- `GET /documents/download/{filename}` (lines 79–110):  
  Resolves the file in `uploads/documents/company_{company_id}/`, with fallback to `uploads/documents/` and `uploads/`. Streams the file via FastAPI `FileResponse`.
- `DELETE /documents/{filename}` (lines 111–130):  
  Deletes the file from `uploads/documents/company_{company_id}/`.
- **Public Static Mount in `backend/main.py` lines 124–126:**  
  ```python
  if not os.path.exists("uploads"):
      os.makedirs("uploads")
  app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")
  ```
  **Vulnerability:** This mount allows unauthenticated, direct access to any file stored in `/uploads`, bypassing company isolation.

### 1.3 Flutter Client Document Workflow

- **File Selection:** Uses `file_picker: ^13.1.0` in `VehicleDocumentDialog` (`frontend/lib/widgets/vehicle_document_dialog.dart` lines 96–104).
- **Upload Transmission:** `ApiService.uploadDocument()` (`frontend/lib/services/api_service.dart` lines 5565–5625) transmits the file as `multipart/form-data` with `Bearer <JWT>` and `X-Company-ID` headers (45-second timeout).
- **Download and Caching:** `ApiService.resolveOrDownloadDocument()` (`frontend/lib/services/api_service.dart` lines 5633–5733) checks if the file exists locally; if remote, it downloads the bytes into `getTemporaryDirectory()` and passes the path to `OpenFile.open()` (`open_file: ^4.0.0`).
- **Identified Frontend Bug:** In `ApiService.deleteAssetDocument()` (`frontend/lib/services/api_service.dart` line 15159):
  `final uri = Uri.parse('/documents/');`
  The URI lacks `$_baseUrl` and `$filename`, causing asset document deletions to fail.

---

## 2. MySQL LONGBLOB Feasibility & System Parameters

To evaluate `LONGBLOB` feasibility, live server parameters were queried directly from Hostinger MySQL:

```sql
SELECT 
    @@version AS mysql_version,
    @@max_allowed_packet AS max_allowed_packet,
    @@wait_timeout AS wait_timeout,
    @@interactive_timeout AS interactive_timeout,
    @@net_read_timeout AS net_read_timeout,
    @@net_write_timeout AS net_write_timeout,
    @@innodb_buffer_pool_size AS innodb_buffer_pool_size,
    @@innodb_log_file_size AS innodb_log_file_size;
```

### Verified Live Parameter Findings

| Configuration Parameter | Verified Live Value | System Implications for LONGBLOB |
| :--- | :--- | :--- |
| **Database Version** | `11.8.9-MariaDB-log` | Supports `LONGBLOB` up to 4 GB per field. Fully compliant with modern MariaDB binary storage. |
| **`max_allowed_packet`** | `1,073,741,824` bytes (**1,024 MB**) | Server allows up to 1 GB SQL packet sizes. Packets will NOT be rejected by the server for documents under 50 MB. |
| **`wait_timeout`** | `20` seconds | Idle connections close after 20 seconds. PyMySQL's `pool_recycle=60` must be reduced to `15` to prevent stale connection errors. |
| **`net_read_timeout`** | `30` seconds | Server waits 30 seconds for incoming data packets over the socket. |
| **`net_write_timeout`** | `60` seconds | Server waits 60 seconds when transmitting data packets back to the client. |
| **PyMySQL `read_timeout`** | `15` seconds (Client) | **Client-side limit.** If reading a large document over WAN takes >15s, PyMySQL throws `OperationalError (2013)`. |
| **PyMySQL `write_timeout`** | `15` seconds (Client) | **Client-side limit.** If writing a large document over WAN takes >15s, PyMySQL throws `OperationalError (2013)`. |
| **`innodb_buffer_pool_size`** | `107,803,049,984` bytes (**~100.4 GB**) | Hostinger shared/cloud server has a massive 100 GB buffer pool. Buffer pool capacity is not an immediate bottleneck. |
| **`innodb_log_file_size`** | `32,212,254,720` bytes (**~30 GB**) | Redo log size is ample for large binary transactions without log-flush stalls. |

### Storage Engine Architecture (InnoDB Off-Page Storage)

1. **Row Storage (`ROW_FORMAT=DYNAMIC`):**
   In MariaDB 11.8, InnoDB stores variable-length BLOB data off-page.
   - For `LONGBLOB` columns, InnoDB stores only a **20-byte pointer** on the clustered index page, while the binary content resides on separate overflow pages.
   - **Crucial Rule:** Even though off-page storage protects B-tree page density, executing `SELECT * FROM documents` forces MySQL to fetch all overflow pages into memory and send them across the network.
   - **Mandatory Architecture:** The binary data **must never** be placed in the primary metadata table. Storing BLOBs in a dedicated 1:1 satellite table (`asset_document_blobs`) ensures that standard asset and maintenance list queries load only lightweight metadata (kilobytes) rather than gigabytes of document binaries.

---

## 3. Backend Upload & Download Architecture for LONGBLOB

### 3.1 Memory & Streaming Limitations of PyMySQL

1. **Protocol Constraint:**
   Unlike HTTP streaming, the standard MySQL client-server protocol (implemented in Python by `pymysql`) does **not** support streaming multipart chunks directly into a `LONGBLOB` column via streaming sockets. An SQL statement:
   `INSERT INTO asset_document_blobs (document_id, file_data) VALUES (%s, %s)`
   requires PyMySQL to format the query packet in memory before transmitting it to MySQL.
2. **Memory Footprint Calculation:**
   - Client uploads 10 MB PDF $\rightarrow$ FastAPI buffers 10 MB in memory / spool.
   - PyMySQL encodes binary bytes for SQL statement $\rightarrow$ additional 10–20 MB allocation.
   - Total backend memory consumption during insert: **~30–40 MB per 10 MB document**.
3. **Render Instance Sizing:**
   Render's free and starter web instances are capped at **512 MB RAM**.
   - If 10 concurrent users upload 10 MB files simultaneously, backend memory consumption reaches 300–400 MB, creating an acute risk of an Out-Of-Memory (OOM) process kill by Render.
   - **Mitigation:** Enforce a strict **5 MB file size limit** (or maximum 10 MB) in FastAPI before reading the request stream.

### 3.2 Backend Processing Architecture

```mermaid
sequenceDiagram
    autonumber
    actor Flutter as Flutter Mobile / Desktop
    participant API as FastAPI Backend (Render)
    participant Sec as Validation & Hash Service
    participant DocDB as Dedicated Document Session (Hostinger)

    Flutter->>API: POST /api/v1/assets/documents/upload<br/>(Multipart Form: file, asset_id, category, title)
    API->>API: 1. Verify JWT & Company Tenant ID
    API->>API: 2. Check RBAC (assets.documents.upload)
    API->>API: 3. Verify Content-Length <= 5 MB
    API->>Sec: 4. Read stream in 64 KB chunks, compute SHA-256
    Sec->>Sec: 5. Verify File Magic Signature (PDF / PNG / JPEG)
    
    API->>DocDB: 6. INSERT INTO asset_documents (metadata...)
    DocDB-->>API: Returns document_id
    API->>DocDB: 7. INSERT INTO asset_document_blobs (document_id, file_data)
    DocDB-->>API: Success
    
    API-->>Flutter: 201 Created {document_id, title, file_size, checksum}
```

### 3.3 File Validation & Security Verification Rules

1. **Magic Number (MIME-Type) Verification:**
   Do not trust the user-supplied `Content-Type` header or file extension. Inspect the initial bytes:
   - **PDF:** Must begin with `%PDF-` (`0x25 0x50 0x44 0x46 0x2D`)
   - **PNG:** Must begin with `\x89PNG\r\n\x1a\n` (`0x89 0x50 0x4E 0x47`)
   - **JPEG:** Must begin with `\xFF\xD8\xFF`
   - Files failing binary signature checks must be rejected with HTTP 400.
2. **SHA-256 Integrity Checksum:**
   Compute the SHA-256 hash during ingestion. Store `checksum_sha256` in the metadata table. On download, verify that the retrieved BLOB matches the stored hash to detect database corruption.
3. **Streaming Downloads:**
   FastAPI should download the BLOB using a database generator and stream it to Flutter via `StreamingResponse(chunk_generator, media_type=mime_type)` with headers:
   `Content-Disposition: inline; filename="sanitized_filename.pdf"`

---

## 4. Database Design Requirements for LONGBLOB Storage

### 4.1 Normalized Two-Table Schema

To achieve high performance, metadata and binary storage are physically decoupled:

```mermaid
erDiagram
    COMPANIES ||--o{ ASSET_DOCUMENTS : owns
    ASSETS ||--o{ ASSET_DOCUMENTS : associates
    ASSET_MAINTENANCE_RECORDS ||--o{ ASSET_DOCUMENTS : attaches
    ASSET_DOCUMENTS ||--|| ASSET_DOCUMENT_BLOBS : contains

    ASSET_DOCUMENTS {
        int id PK
        int company_id FK
        int asset_id FK "nullable"
        int maintenance_id FK "nullable"
        string document_category
        string document_type
        string title
        string document_number
        string provider
        date issue_date
        date effective_date
        date expiry_date
        string status
        string original_file_name
        int file_size_bytes
        string mime_type
        string checksum_sha256
        int version_number
        int parent_document_id FK "nullable"
        boolean is_archived
        int created_by_user_id
        timestamp created_at
        timestamp updated_at
    }

    ASSET_DOCUMENT_BLOBS {
        int id PK
        int document_id FK "UNIQUE"
        longblob file_data
        timestamp created_at
    }
```

### 4.2 SQL DDL Specification

```sql
-- Table 1: Lightweight Metadata Table (Queried by UI lists and reports)
CREATE TABLE `asset_documents` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `company_id` INT NOT NULL,
  `asset_id` INT NULL COMMENT 'Nullable: documents can link to maintenance or vendors without direct asset',
  `maintenance_id` INT NULL COMMENT 'Nullable: links service bills, job cards, part receipts',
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
  `provider` VARCHAR(255) NULL,
  `issue_date` DATE NULL,
  `effective_date` DATE NULL,
  `expiry_date` DATE NULL,
  `status` ENUM('ACTIVE', 'EXPIRING_SOON', 'EXPIRED', 'SUPERSEDED', 'CANCELLED') NOT NULL DEFAULT 'ACTIVE',
  `original_file_name` VARCHAR(255) NOT NULL,
  `file_size_bytes` INT NOT NULL,
  `mime_type` VARCHAR(100) NOT NULL,
  `checksum_sha256` CHAR(64) NOT NULL,
  `version_number` INT NOT NULL DEFAULT 1,
  `parent_document_id` INT NULL COMMENT 'Links renewed versions to superseded parent documents',
  `is_archived` TINYINT(1) NOT NULL DEFAULT 0,
  `comments` TEXT NULL,
  `created_by_user_id` INT NULL,
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  INDEX `idx_asset_doc_company` (`company_id`),
  INDEX `idx_asset_doc_asset` (`asset_id`),
  INDEX `idx_asset_doc_maint` (`maintenance_id`),
  INDEX `idx_asset_doc_expiry` (`expiry_date`, `status`),
  CONSTRAINT `fk_asset_doc_company` FOREIGN KEY (`company_id`) REFERENCES `companies` (`id`) ON DELETE RESTRICT,
  CONSTRAINT `fk_asset_doc_parent` FOREIGN KEY (`parent_document_id`) REFERENCES `asset_documents` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Table 2: Dedicated Binary Satellite Table (Only accessed on explicit download/preview)
CREATE TABLE `asset_document_blobs` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `document_id` INT NOT NULL UNIQUE,
  `file_data` LONGBLOB NOT NULL,
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT `fk_blob_document` FOREIGN KEY (`document_id`) REFERENCES `asset_documents` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

### 4.3 Preservation & Soft Delete Rules
- **No Cascading Deletion from Business Records:** Deleting an asset or a maintenance record **must never** cascade-delete documents. Foreign keys from `asset_documents` to `assets` and `maintenance_records` must use `ON DELETE SET NULL`.
- **Soft Deletion / Archival:** When a user deletes a document in Flutter, the application sets `is_archived = 1` and `status = 'CANCELLED'`. Physical BLOB deletion is restricted to Super Administrators via a dedicated archival retention procedure.

---

## 5. Database Growth, Backup & Recovery Assessment

### 5.1 Database Growth Projection

- **Current State:** Total database size on Hostinger is **4.41 MB** across 56 tables.
- **Estimated Growth Model:**
  - 50 Universal Assets (Factory machinery, vehicles, electrical equipment).
  - Average of 8 documents per asset over 2 years (Invoice, RC/Deed, Annual Insurance, Pollution certificates, Warranty, Service bills).
  - Total document count: $50 \times 8 = 400\text{ documents}$.
  - At an enforced **2 MB average size** (with client compression):  
    $400 \times 2\text{ MB} = \mathbf{800\text{ MB}}$.
  - The database size will expand from **4.41 MB to ~805 MB** (an 18,000% increase over raw financial text data).

### 5.2 Backup & Recovery Implications

1. **Current Backup Duration:**  
   The current 4.41 MB database is dumped via `mysqldump` in less than **2 seconds**.
2. **Impact of 800 MB BLOB Data on `mysqldump`:**  
   Dumping 800 MB of base64/hex SQL data over Hostinger remote WAN (`srv1493.hstgr.io`) will take **12 to 25 minutes**.
   - If the database dump script runs during business hours, reading 800 MB of BLOBs locks tables or stresses the InnoDB buffer pool, causing accounting lag.
   - Restoring an 800 MB text SQL dump during disaster recovery will take **30 to 45 minutes**, breaching standard Recovery Time Objectives (RTO).
3. **Mandatory Split Backup Strategy:**  
   Backups must be segregated into two scheduled jobs:
   - **Daily Operational Backup (Financial & Config):**  
     Runs hourly/daily, explicitly ignoring the BLOB table:  
     `mysqldump ... --ignore-table=u528000132_ssms_db.asset_document_blobs > core_db_backup.sql`  
     Size: ~5 MB. Duration: 2 seconds. RTO: 5 seconds.
   - **Weekly / Incremental Document Archive Backup:**  
     Dumps `asset_document_blobs` during off-peak weekend hours:  
     `mysqldump ... u528000132_ssms_db asset_document_blobs > document_blobs_backup.sql`

---

## 6. Existing Document Migration Assessment

### 6.1 Audit of Existing Document Records

| Database / Storage Location | Verified Findings | Recoverability Status |
| :--- | :--- | :--- |
| **Live Database (`vehicle_documents`)** | **0 records** on Hostinger | No active records to migrate. |
| **Live Database (`asset_documents`)** | **0 records** on Hostinger | No active records to migrate. |
| **Live Database (`vehicle_maintenance_documents`)** | **0 records** on Hostinger | No active records to migrate. |
| **Live Database (`expense_attachments`)** | **0 records** on Hostinger | No active records to migrate. |
| **Backup SQL (`live_database_backup_20261022.sql`)** | 2 records in `vehicle_documents`: IDs 1 & 2 reference `/data/user/0/.../screen_scrolled.png` | **Unrecoverable on server.** These paths represent local Android app cache on a single mobile device. The binary was never uploaded to Render or Hostinger. |
| **Backend Local Storage (`backend/uploads/`)** | Contains 4 static files: `SS Logo.png` (865 KB), `1000000033.png` (865 KB), `logo_hq.png` (368 KB), `test.jpg` (1.1 KB). | Static images only; no asset documents. |
| **Backend Document Directory (`backend/uploads/documents/`)** | **Empty directory** (0 bytes) | No legacy server documents exist. |

### 6.2 Migration Feasibility Conclusion

Because there are **zero live document binaries** on the server or in the database, **no complex data migration or binary backfilling is required**. The new normalized schema (`asset_documents` and `asset_document_blobs`) can be deployed cleanly without risk of legacy document data loss.

For the 2 historical rows cataloged in the October 22 backup, the UI will display a `[PENDING_REUPLOAD]` badge, allowing users to re-attach the document if desired.

---

## 7. Performance & Operational Risks Assessment

```mermaid
flowchart TD
    subgraph "Identified Operational Risks"
        R1[Risk 1: 15s PyMySQL Socket Timeout]
        R2[Risk 2: DB Connection Pool Starvation]
        R3[Risk 3: Render Container OOM Memory Spike]
        R4[Risk 4: Uncompressed Mobile Photo Uploads]
    end

    subgraph "Mandatory Architectural Mitigations"
        M1[Dedicated Document DB Session with 60s Timeouts]
        M2[Separate Dedicated Pool for BLOB Transfers]
        M3[Enforce 5 MB Upload Cap in FastAPI]
        M4[Flutter Client-Side Image Compression before Upload]
    end

    R1 --> M1
    R2 --> M2
    R3 --> M3
    R4 --> M4
```

### Risk Matrix & Mitigations

| Risk Factor | Root Cause | Impact | Mitigation Strategy |
| :--- | :--- | :--- | :--- |
| **Socket Read/Write Timeout** | `read_timeout: 15` and `write_timeout: 15` in `backend/database.py` lines 18–19. | Uploads/downloads over 8 MB abort with `Lost connection to MySQL server` during network latency. | Create a dedicated database engine for document operations with `read_timeout: 60` and `write_timeout: 60`. |
| **Connection Pool Starvation** | Primary pool in `tenant_db_manager.py` has `pool_size: 5`. | 5 concurrent document downloads block invoice generation and user logins. | Create an isolated `document_engine` connection pool (`pool_size: 3`) strictly separated from the accounting pool. |
| **Backend Container OOM** | Render container has 512 MB RAM; PyMySQL buffers binary SQL packets in memory. | Concurrent large uploads trigger Render container restart. | Enforce a strict **5 MB limit** in FastAPI before reading body streams; reject larger files with HTTP 413. |
| **Mobile Bandwidth Saturation** | Modern smartphone cameras produce 8–15 MB raw JPEG files. | Uploads fail on factory mobile connections; database balloons rapidly. | Use Flutter's `flutter_image_compress` or native compression to reduce camera photos to $\le 1.5\text{ MB}$ before upload. |
| **Database Bloat & Dump Stalls** | Hostinger remote database backups include gigabytes of BLOBs. | Daily backups take 20+ minutes and degrade live accounting queries. | Implement split backup policy: daily financial tables backup (excludes BLOBs); weekly off-peak BLOB backup. |

---

## 8. Security, RBAC & Multi-Tenant Isolation

### 8.1 Elimination of Public Static Mount

The public static file mount in `backend/main.py`:
```python
app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")
```
**Must be decommissioned.** With MySQL `LONGBLOB` storage, files no longer reside on the filesystem. All document access will be routed through authenticated FastAPI endpoints.

### 8.2 Tenant-Aware Authorization & RBAC

Every document query must enforce multi-tenant isolation:
```python
@router.get("/documents/{document_id}/download")
def download_document_blob(
    document_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    # 1. Permission check
    require_permission("assets.documents.view", current_user, company_id, db)

    # 2. Strict company isolation query
    doc = db.query(AssetDocument).filter(
        AssetDocument.id == document_id,
        AssetDocument.company_id == company_id,
        AssetDocument.is_archived == False
    ).first()

    if not doc:
        raise HTTPException(status_code=404, detail="Document not found or access denied.")

    # 3. Retrieve binary from satellite table
    blob_record = db.query(AssetDocumentBlob).filter(
        AssetDocumentBlob.document_id == document_id
    ).first()

    if not blob_record or not blob_record.file_data:
        raise HTTPException(status_code=404, detail="Document binary not found.")

    # 4. Stream response
    return Response(
        content=blob_record.file_data,
        media_type=doc.mime_type,
        headers={
            "Content-Disposition": f'inline; filename="{doc.original_file_name}"',
            "X-Checksum-SHA256": doc.checksum_sha256
        }
    )
```

### 8.3 Audit Logging

Every document operation must generate an entry in `audit_logs`:
- `ACTION_DOCUMENT_UPLOAD`: Logged with document ID, title, size, and user ID.
- `ACTION_DOCUMENT_DOWNLOAD`: Logged with document ID, timestamp, and user ID.
- `ACTION_DOCUMENT_ARCHIVE`: Logged when a document status changes to archived/cancelled.

---

## 9. Final Technical Recommendations & Implementation Plan

### 9.1 Summary Verdict

MySQL `LONGBLOB` document storage is **feasible and operationally sound** for SS Coir Account Manager under the following verified conditions:
1. The MariaDB server `max_allowed_packet` is already configured to **1,024 MB**, fully supporting multi-megabyte binary transfers.
2. The current database holds **0 live document binaries**, allowing a clean, risk-free schema rollout.
3. Separation of metadata and BLOB storage into two tables ensures zero performance degradation for standard application workflows.

### 9.2 Required Database Modifications (Described Only — Strictly Read-Only)

1. Create `asset_documents` (metadata table) with multi-entity linkages (`asset_id`, `maintenance_id`), document categories, status, checksum, and audit fields.
2. Create `asset_document_blobs` (binary satellite table) linked via 1:1 foreign key with `ON DELETE CASCADE`.
3. Establish foreign keys from `asset_documents` to `assets` and `vehicle_maintenance_records` with `ON DELETE SET NULL` to preserve compliance history.

### 9.3 Required Backend Modifications (FastAPI)

1. Remove `app.mount("/uploads", ...)` in `backend/main.py`.
2. Create a dedicated database engine/session for document operations with 60-second read/write timeouts to prevent WAN socket aborts.
3. Update `POST /documents/upload` to validate magic bytes, compute SHA-256, insert metadata into `asset_documents`, and insert binary into `asset_document_blobs`.
4. Update `GET /documents/{id}/download` and `/preview` to stream binary from `asset_document_blobs` with strict company tenant checks.
5. Fix the deletion endpoint and integrate audit logging.

### 9.4 Required Frontend Modifications (Flutter)

1. Update `ApiService.uploadDocument()` to send the file directly to the unified endpoint and accept structured metadata.
2. Implement client-side image compression in `VehicleDocumentDialog` and `AssetDocumentDialog` to compress photos to $\le 1.5\text{ MB}$ before network transmission.
3. Fix the syntax error in `ApiService.deleteAssetDocument()` (`lib/services/api_service.dart:15159`).
4. Update `ApiService.resolveOrDownloadDocument()` to fetch binaries from the authenticated `/documents/{id}/download` endpoint and cache them locally in `getTemporaryDirectory()`.

### 9.5 Upload Size Policy Recommendation

- **Recommended Upload Limit:** **5 MB per file** (Covers 99% of scanned multi-page PDFs and compressed JPEG/PNG images).
- **Absolute Maximum System Limit:** **10 MB per file** (Only for high-detail architectural/machinery schematics).
- Any request exceeding the configured limit must be rejected at the FastAPI gateway level before reading the body payload into memory.

### 9.6 Open Questions for Confirmation Prior to Implementation

1. **Hostinger Database Storage Quota:**  
   What is the total disk quota allocated to MySQL database `u528000132_ssms_db` on Hostinger? (The current database uses 4.41 MB; an 800 MB document archive will easily fit within standard 5 GB–10 GB plans, but exact hosting plan limits should be confirmed in the Hostinger dashboard).
2. **Mobile Camera Resolution Policy:**  
   Should Flutter automatically resize/compress camera photos to a standard 1080p resolution (approx. 500 KB–1 MB) to save bandwidth on factory mobile connections?
3. **Historical Document Retention Window:**  
   What is the statutory retention requirement for tax invoices and vehicle fitness certificates (e.g. 7 years)? Should superseded insurance policies be permanently purged after a defined retention period?

