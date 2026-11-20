# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 02. Complete System Architecture

---

### 1. Architectural Style & Design Pattern

The SSMS Account Manager application is architected around an **Offline-First Hybrid Synchronization Pattern**. Unlike traditional thin-client web applications that depend on persistent cloud connectivity for every screen interaction, this system decouples user interaction from network availability:

```
[ User Interaction ] 
        │
        ▼
[ Flutter Screens & Modals ] 
        │ (1. Direct Synchronous Writes & Reads)
        ▼
[ Local SQLite Database (`ssms.db`) ] ───► (Immediate UI Update)
        │ 
        │ (2. Asynchronous Event: is_dirty = 1)
        ▼
[ Background SyncService ] 
        │ 
        │ (3. Debounced HTTPS Batch Push & Pull)
        ▼
[ FastAPI Backend (`https://coir-mill.onrender.com`) ]
        │
        │ (4. SQLAlchemy Connection Pool)
        ▼
[ Cloud Hostinger MySQL (`u528000132_ssms_db`) ]
```

#### Core Architectural Characteristics
1. **Zero-Latency UI:** All CRUD operations for master catalogs, daily production, sales invoices, attendance, and machine maintenance write immediately to the local device SQLite engine via [`DatabaseHelper`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart). Forms submit in <15ms without network spinners.
2. **Offline Resilience:** If internet connectivity drops or the cloud server goes to sleep, the user experiences no errors. Offline tokens ([`offline_token_...`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L151)) allow local authentication using bcrypt-verified cached credentials.
3. **Event-Driven Reconciliation:** When internet connectivity is detected by `connectivity_plus`, [`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart) runs a two-way synchronization: pushing locally mutated rows (`is_dirty = 1`) and tombstones (`deleted_records`), followed by pulling cloud updates and notifying the UI via [`SyncService.dataChangeNotifier`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L40).

---

### 2. End-to-End Data & Execution Lifecycle

Every user operation traverses the following 14 architectural checkpoints:

1. **User Action / Gesture:** The user fills a form (e.g., GST Invoice in [`gst_invoice_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/gst_invoice_screen.dart)) and taps **Save**.
2. **Validation & Calculation:** Local controllers validate mandatory inputs. [`CalculationService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/calculation_service.dart) calculates taxable subtotal, CGST/SGST/IGST, freight allocation, rounding, and net balance.
3. **Local SQLite Persistence:** The service layer ([`InvoiceService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/invoice_service.dart) or [`ApiService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart)) opens a SQLite transaction via [`DatabaseHelper.database`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart#L33), inserts the primary record with `is_dirty = 1`, and inserts child line items.
4. **Side-Effect Accounting:** If the transaction includes a payment, [`TransactionService.saveTransaction`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L35) logs a financial entry into `transactions` and triggers [`recalculatePaymentAccountBalance`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/transaction_service.dart#L189) on the respective bank or petty cash account in `accounts`.
5. **UI Refresh:** The modal closes and the parent screen receives a success signal, refreshing its local data view immediately.
6. **Sync Debounce Trigger:** The service calls `SyncService.triggerAutoSync(debounceSeconds: 1)`. A debounced timer buffers rapid successive edits to prevent server flooding.
7. **Network Verification:** When the timer elapses, [`SyncService._executeAutoSync()`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L97) checks internet connectivity and verifies valid cloud JWT credentials (or executes silent auto-login via `reloginWithSavedCredentials()`).
8. **HTTP Push Request:** [`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L343) queries dirty SQLite rows (`is_dirty = 1`), assigns a unique deterministic `offline_id` (`{deviceId}_{table}_{id}`), serializes to JSON, and executes `POST /sync/push/{table_name}` to the FastAPI backend with `Authorization: Bearer <token>` and `X-Company-ID: <id>`.
9. **Backend Authentication & Tenancy Guard:** FastAPI intercepts the request. [`auth.get_current_user`](file:///c:/work/SampleApps/ssms_account_manager/backend/auth.py#L51) decodes the JWT and validates user existence. [`auth.get_current_company_id`](file:///c:/work/SampleApps/ssms_account_manager/backend/auth.py#L69) verifies that the user belongs to the requested `X-Company-ID` in `company_users`.
10. **Backend Natural-Key Deduplication:** In [`backend/routers/sync_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L117-L191), the handler checks if the entity already exists in MySQL by `offline_id`, server `id`, or unique natural keys (e.g., employee attendance by `(employee_id, date)`, product by `name`, payment account by `(name, company_id)`).
11. **MySQL Upsert:** The router executes an `UPDATE` or `INSERT` within a disabled foreign key check transaction block (`SET FOREIGN_KEY_CHECKS = 0;`), saving to Hostinger MySQL.
12. **Push Confirmation & Dirty Flag Reset:** The backend returns HTTP 200 with `{status: "ok", processed: N}`. [`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L370) marks local SQLite records as clean (`is_dirty = 0`).
13. **Cloud Pull & Reconciliation:** [`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L384) executes `GET /sync/pull/{table_name}`. It merges records created on other devices, ignoring locally deleted items via `deleted_records`.
14. **Reactive Multi-Device UI Broadcast:** If fresh cloud records were pulled, [`SyncService.dataChangeNotifier`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L40) increments, causing all active screens with registered listeners (e.g. `PaymentAccountScreen`) to re-query SQLite and update visually in real time.

---

### 3. Architecture Diagrams

#### Diagram 1: Overall System Architecture

```mermaid
flowchart TB
    subgraph ClientDevice ["Flutter Client Runtime (Mobile / Desktop)"]
        UI["Flutter UI Layer<br/>(21 Screens, Modals, Providers)"]
        CALC["CalculationService<br/>(Pure Math Functions)"]
        TXN_SVC["TransactionService<br/>(Double-Entry Accounting)"]
        INV_SVC["InvoiceService<br/>(Tax & Sequencing Engine)"]
        API_SVC["ApiService<br/>(Central Data Facade)"]
        SQLITE[("Local SQLite Database<br/>(ssms.db - 46 Tables)")]
        SYNC["SyncService<br/>(Dirty Queue & Polling Engine)"]
        
        UI --> CALC
        UI --> API_SVC
        UI --> INV_SVC
        INV_SVC --> TXN_SVC
        API_SVC --> SQLITE
        TXN_SVC --> SQLITE
        API_SVC -. triggers .-> SYNC
        SYNC <--> SQLITE
        SYNC -. notifies .-> UI
    end

    subgraph CloudHosting ["Cloud Infrastructure"]
        GATEWAY["Render PaaS / Nginx Reverse Proxy<br/>(HTTPS / SSL Termination)"]
        FASTAPI["FastAPI Python Backend<br/>(main.py - 74 Endpoints)"]
        AUTH_GUARD["Authentication & Multi-Tenancy Guard<br/>(auth.py - JWT & X-Company-ID)"]
        ROUTERS["Modular Route Handlers<br/>(sync, hr, sales, inventory, config)"]
        ORM["SQLAlchemy ORM Engine<br/>(database.py - Connection Pool)"]
        
        GATEWAY --> FASTAPI
        FASTAPI --> AUTH_GUARD
        AUTH_GUARD --> ROUTERS
        ROUTERS --> ORM
    end

    subgraph DatabaseTier ["Hostinger Managed Database"]
        MYSQL[("MySQL 8.0 Cloud Database<br/>(u528000132_ssms_db - Port 3306)")]
        ORM <-->|TCP / pool_pre_ping| MYSQL
    end

    SYNC <==>|HTTPS / JSON REST API| GATEWAY
```

---

#### Diagram 2: Frontend-to-Backend Request Lifecycle

```mermaid
sequenceDiagram
    autonumber
    actor User as User / Operator
    participant UI as Flutter Screen
    participant DB as SQLite (ssms.db)
    participant Sync as SyncService
    participant API as FastAPI (Render)
    participant Auth as Auth & Tenancy (auth.py)
    participant MySQL as Hostinger MySQL

    User->>UI: Submit Form (e.g. Add Payment Account)
    UI->>DB: INSERT INTO accounts (is_dirty=1, extra_data=...)
    DB-->>UI: Row Inserted (id=12)
    UI->>UI: Update Screen Immediately (0ms latency)
    UI->>Sync: triggerAutoSync(debounceSeconds=1)
    
    Note over Sync: 1s Debounce Timer Expires
    Sync->>DB: SELECT * FROM accounts WHERE is_dirty=1
    DB-->>Sync: Return Dirty Rows
    
    Sync->>API: POST /sync/push/accounts (Headers: JWT, X-Company-ID)
    API->>Auth: Validate JWT & verify Company membership
    Auth-->>API: Authorized (user_id=1, company_id=1)
    
    API->>MySQL: Natural-key lookup (SELECT id FROM accounts WHERE name=?)
    MySQL-->>API: Row found / not found
    API->>MySQL: INSERT / UPDATE accounts (extra_data, current_balance)
    MySQL-->>API: Commit OK
    
    API-->>Sync: HTTP 200 {status: "ok", processed: 1}
    Sync->>DB: UPDATE accounts SET is_dirty=0 WHERE id=12
    
    Sync->>API: GET /sync/pull/accounts
    API->>MySQL: SELECT * FROM accounts WHERE company_id=1
    MySQL-->>API: Cloud Account Rows
    API-->>Sync: HTTP 200 [ {id: 1, name: "...", ...} ]
    
    Sync->>DB: Batch reconcile & update local SQLite
    Sync->>UI: dataChangeNotifier.value++
    UI->>UI: Live refresh with cloud data
```

---

#### Diagram 3: Authentication and Authorization Flow

```mermaid
flowchart TD
    START([User enters Username & Password]) --> ATTEMPT_CLOUD{Internet Available?}
    
    ATTEMPT_CLOUD -- Yes --> POST_CLOUD["POST /auth/token<br/>to FastAPI Server"]
    POST_CLOUD --> VERIFY_PASS{"verify_password()<br/>against MySQL users table"}
    
    VERIFY_PASS -- Success --> GEN_JWT["Generate JWT Token<br/>(HS256, 7-day expiry)"]
    GEN_JWT --> SAVE_PREFS["Store jwt_token, saved_username,<br/>saved_password in SharedPreferences"]
    SAVE_PREFS --> CACHE_SQLITE["Insert/Update user in local SQLite<br/>with hashed password"]
    CACHE_SQLITE --> LOGIN_OK([Enter Application Dashboard])
    
    VERIFY_PASS -- Invalid Password --> CLOUD_FAIL["Display 'Incorrect username or password'"]
    
    ATTEMPT_CLOUD -- No / Network Timeout --> QUERY_SQLITE["Query SQLite users table for username"]
    QUERY_SQLITE --> USER_EXISTS{User cached locally?}
    
    USER_EXISTS -- Yes --> CHECK_LOCAL_PASS{"Check stored password<br/>or default admin/admin"}
    CHECK_LOCAL_PASS -- Match --> GEN_OFFLINE["Generate offline_token_<timestamp><br/>in SharedPreferences"]
    GEN_OFFLINE --> SAVE_CREDS["Save saved_username & saved_password"]
    SAVE_CREDS --> LOGIN_OK
    
    CHECK_LOCAL_PASS -- Mismatch --> LOCAL_FAIL["Display 'Invalid credentials'"]
    USER_EXISTS -- No --> NO_LOCAL["Display 'Cannot reach server. Verify connection.'"]

    subgraph AutoReauth ["Background Re-Authentication"]
        ONLINE_DETECTED([Connectivity Restored]) --> CHECK_TOKEN{"Token is offline_token_?"}
        CHECK_TOKEN -- Yes --> BACKGROUND_LOGIN["Call reloginWithSavedCredentials()<br/>POST /auth/token"]
        BACKGROUND_LOGIN --> UPGRADE_TOKEN["Replace offline token with valid Cloud JWT"]
        UPGRADE_TOKEN --> SYNC_RESUME([Resume Background Sync])
    end
```

---

#### Diagram 4: Database Connection & Transaction Flow

```mermaid
flowchart LR
    subgraph Client ["Client Persistence Flow"]
        CLIENT_CODE["Services / API Service"] -->|DatabaseHelper.database| SQFLITE_LOCK["SQLite Transaction Queue<br/>(Single-Writer Lock)"]
        SQFLITE_LOCK -->|PRAGMA foreign_keys = ON| SQLITE_FILE[("ssms.db File on Device Disk")]
    end

    subgraph Backend ["Backend Persistence Flow"]
        FASTAPI_EP["FastAPI Request Handler"] -->|Depends(get_db)| DB_SESSION["SessionLocal() Yield"]
        DB_SESSION -->|SQLAlchemy ORM / Core| POOL["QueuePool<br/>(pool_pre_ping=True, pool_recycle=3600)"]
        POOL -->|TCP Socket 3306| HOSTINGER_DB[("Hostinger MySQL Server<br/>(u528000132_ssms_db)")]
        FASTAPI_EP -->|Commit on Success| COMMIT["db.commit()"]
        FASTAPI_EP -->|Rollback on Exception| ROLLBACK["db.rollback()"]
        FASTAPI_EP -->|finally block| CLOSE["db.close() to return to pool"]
    end
```

---

#### Diagram 5: Offline/Local Database Synchronization Flow

```mermaid
flowchart TD
    TIMER["Timer (30s) OR Connectivity Change<br/>OR triggerAutoSync()"] --> CHECK_LOCK{Sync currently executing?}
    CHECK_LOCK -- Yes --> SKIP([Skip this cycle])
    CHECK_LOCK -- No --> ACQUIRE_LOCK["Set _isSyncing = true"]
    
    ACQUIRE_LOCK --> CHECK_HEALTH["GET /sync/tables (45s timeout)"]
    CHECK_HEALTH -- Error / Timeout --> RELEASE_ERR["Set SyncStatus.error, unlock"]
    
    CHECK_HEALTH -- OK --> PUSH_DELETIONS["Step 1: Push deleted_records to /sync/delete/{table}"]
    PUSH_DELETIONS --> DELETE_ACK["On HTTP 200: Clear pushed rows from deleted_records"]
    
    DELETE_ACK --> LOOP_PUSH["Step 2: For each table in 45 syncTables"]
    LOOP_PUSH --> QUERY_DIRTY["Query SQLite: WHERE is_dirty = 1"]
    QUERY_DIRTY --> HAS_DIRTY{Dirty rows exist?}
    
    HAS_DIRTY -- Yes --> SANITIZE["Remove is_dirty, assign offline_id<br/>POST /sync/push/{table}"]
    SANITIZE --> PUSH_RESP{HTTP 200?}
    PUSH_RESP -- Yes --> MARK_CLEAN["UPDATE table SET is_dirty = 0"]
    PUSH_RESP -- No --> LOG_ERR["Log error, leave is_dirty = 1 for retry"]
    
    HAS_DIRTY -- No --> STEP_PULL
    MARK_CLEAN --> STEP_PULL
    
    STEP_PULL["Step 3: GET /sync/pull/{table}"]
    STEP_PULL --> PULL_RESP{HTTP 200?}
    PULL_RESP -- Yes --> RECONCILE["Match local row by offline_id OR natural key.<br/>If local is_dirty == 0: batch.update()<br/>If local missing: batch.insert()"]
    RECONCILE --> NEXT_TABLE{More tables?}
    
    NEXT_TABLE -- Yes --> LOOP_PUSH
    NEXT_TABLE -- No --> FINISH_SYNC["Set lastSyncTime = now()<br/>dataChangeNotifier.value++<br/>Set _isSyncing = false"]
    FINISH_SYNC --> SYNC_DONE([Sync Complete])
```

---

#### Diagram 6: File Storage and Document Access Flow

```mermaid
flowchart TD
    subgraph CompanyLogo ["Company Logo Flow (Server Storage)"]
        PICK_LOGO["User picks Logo Image"] --> UPLOAD_LOGO["POST /config/company/logo<br/>(Multipart Form-Data)"]
        UPLOAD_LOGO --> SERVER_SAVE["FastAPI saves to uploads/{filename}"]
        SERVER_SAVE --> STATIC_SERVE["Mounted at /uploads/{filename}<br/>Accessible via HTTP URL"]
    end

    subgraph Documents ["Vehicle / Machine Documents & Attachments (Local Storage)"]
        PICK_DOC["User picks Document (PDF/JPG)<br/>via file_picker"] --> GET_PATH["Retrieve local device absolute path<br/>(e.g. /storage/.../doc.pdf)"]
        GET_PATH --> INSERT_SQLITE["Insert metadata into SQLite<br/>(vehicle_documents / asset_documents)<br/>file_path = local_absolute_path"]
        INSERT_SQLITE --> SYNC_METADATA["SyncService pushes metadata to MySQL<br/>(Note: file_path string is synced, NOT binary content)"]
        
        VIEW_DOC["User taps 'View Document'"] --> OPEN_FILE["OpenFile.open(doc['file_path'])<br/>Opens native PDF viewer / Gallery"]
    end

    subgraph InvoicePDF ["GST Invoice PDF Generation (Runtime In-Memory)"]
        CREATE_INV["User clicks Print / Share Invoice"] --> RUNTIME_PDF["PdfInvoiceService builds document in RAM<br/>using pdf & printing packages"]
        RUNTIME_PDF --> PRINT_DIALOG["Printing.layoutPdf() / Share Sheet"]
    end
```

---

#### Diagram 7: Business Transaction and Daily Ledger Flow

```mermaid
flowchart TD
    subgraph Sources ["Financial Event Sources"]
        SRC_SALES["GST Invoice / Sale Payment<br/>(Credit / Income)"]
        SRC_PURCHASE["Raw Material Purchase Payment<br/>(Debit / Expense)"]
        SRC_WAGE["Employee Advance / Salary Payout<br/>(Debit / Expense)"]
        SRC_VEHICLE["Vehicle Fuel / Service Payment<br/>(Debit / Expense)"]
        SRC_FACTORY["Machine Maintenance Expense<br/>(Debit / Expense)"]
        SRC_MANUAL["Manual Cash / Bank Entry<br/>(Credit or Debit)"]
    end

    SOURCES_UNION["All Financial Actions converge on TransactionService"]
    SRC_SALES --> SOURCES_UNION
    SRC_PURCHASE --> SOURCES_UNION
    SRC_WAGE --> SOURCES_UNION
    SRC_VEHICLE --> SOURCES_UNION
    SRC_FACTORY --> SOURCES_UNION
    SRC_MANUAL --> SOURCES_UNION

    SOURCES_UNION --> SAVE_TXN["saveTransaction()<br/>- Sets source_module, source_record_id<br/>- Checks existing to prevent duplicates<br/>- Inserts/Updates transactions table (is_dirty=1)"]

    SAVE_TXN --> RECALC["recalculatePaymentAccountBalance(accountName)"]
    
    subgraph BalanceMath ["Balance Recalculation Engine"]
        RECALC --> FETCH_ACC["Query accounts table for opening_balance"]
        FETCH_ACC --> SUM_TXNS["SUM(amount WHERE txn_type = 'Credit')<br/>minus<br/>SUM(amount WHERE txn_type = 'Debit')"]
        SUM_TXNS --> NEW_BAL["newBalance = opening_balance + Credits - Debits"]
        NEW_BAL --> UPDATE_ACC["UPDATE accounts SET current_balance = newBalance,<br/>updated_at = now(), is_dirty = 1"]
    end

    UPDATE_ACC --> TRIGGER_SYNC["SyncService.triggerAutoSync(2s)"]
    TRIGGER_SYNC --> DAILY_LEDGER["DailyLedgerScreen / Dashboard<br/>Displays live running balance & statement"]
```
