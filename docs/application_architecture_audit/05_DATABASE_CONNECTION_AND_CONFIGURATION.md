# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 05. Database Connection & Configuration

---

### 1. Dual-Database Paradigm

The SSMS Account Manager utilizes a **dual-database paradigm**:
1. **Frontend Local SQLite Database (`ssms.db`):** Embedded relational database residing directly on the client device (Android mobile, Windows desktop). Managed through the Flutter `sqflite` plugin via [`DatabaseHelper`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart).
2. **Backend Central MySQL Database (`u528000132_ssms_db`):** Cloud-hosted relational database running MySQL 8.0 on Hostinger remote infrastructure. Managed through Python's `SQLAlchemy 2.0` ORM via [`backend/database.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/database.py).
3. **Local Developer SQLite (`sql_app.db`):** A file-based SQLite database located in `backend/sql_app.db` used for offline backend unit testing and legacy fallback when no MySQL connection string is supplied.

---

### 2. Backend Database Engine & Connection Tracing

#### Connection String Assembly
In [`backend/database.py:5`](file:///c:/work/SampleApps/ssms_account_manager/backend/database.py#L5):
```python
SQLALCHEMY_DATABASE_URL = os.getenv(
    "DATABASE_URL", 
    "mysql+pymysql://<user>:<password>@193.203.184.96:3306/u528000132_ssms_db"
)
```

#### Precedence Hierarchy
1. **System Environment Variables:** Set by Render Cloud PaaS in container runtime (`DATABASE_URL`).
2. **Local Environment File (`.env`):** Loaded via `python-dotenv` during local startup or test execution.
3. **Code Default Fallback:** Hardcoded connection string in `backend/database.py` line 5 pointing to Hostinger MySQL IP `193.203.184.96:3306`.
4. **SQLite Detection:** If the connection string starts with `sqlite:`, SQLite specific arguments (`connect_args={"check_same_thread": False}`) are injected. Otherwise, MySQL connection pooling is initialized.

#### Connection Pooling & Pool Health
When connected to MySQL:
```python
engine = create_engine(
    SQLALCHEMY_DATABASE_URL, 
    pool_pre_ping=True, 
    pool_recycle=3600
)
```
* **`pool_pre_ping=True`:** Issues a lightweight `SELECT 1` heartbeat probe before checking out a connection from the pool. This prevents `MySQL server has gone away (CR_SERVER_GONE_ERROR)` errors caused by Hostinger VPS or cloud firewalls dropping idle TCP connections.
* **`pool_recycle=3600`:** Enforces connection recycling every 1 hour (3600 seconds), well below MySQL's default 8-hour `wait_timeout`.

#### Session Dependency Injection
```python
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
```
* Every FastAPI request receives a clean session via `db: Session = Depends(database.get_db)`.
* Sessions remain open for the duration of the endpoint handler.
* The `finally` block guarantees session closure and returns the connection to the SQLAlchemy pool even if an unhandled exception occurs.

---

### 3. Frontend SQLite Database Tracing

#### Initialization & Path Resolution
In [`frontend/lib/services/database_helper.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart#L24):
* **Database Path:** Resolves path via `getDatabasesPath()`, creating or opening `ssms.db`.
* **Current Version:** `15` (enforces schema upgrades from v1 through v15).
* **Concurrency Model:** Flutter's `sqflite` serializes write queries through a single FIFO worker thread to eliminate file-locking contention.
* **Schema Integrity Checks (`_onOpen`):** On every app launch, `DatabaseHelper` executes dynamic column verification (`_safeAddColumns`) across all 46 tables to guarantee missing columns are automatically added without wiping user data.

---

### 4. Database Connection Summary Table

| Parameter | Frontend Client Database | Backend Production Database | Backend Dev Fallback |
| :--- | :--- | :--- | :--- |
| **Engine / DBMS** | SQLite 3 (`sqflite` plugin) | MySQL 8.0 Community | SQLite 3 (`sqlite3`) |
| **Host / Location** | Client filesystem (`ssms.db`) | Hostinger VPS (`193.203.184.96`) | File: `backend/sql_app.db` |
| **Port** | In-process embedded | `3306` | In-process embedded |
| **Driver / Client** | Platform Native C Binding | PyMySQL (`mysql+pymysql`) | Python standard `sqlite3` |
| **Database Name** | `ssms.db` | `u528000132_ssms_db` | `sql_app.db` |
| **User / Role** | N/A (Local device sandbox) | `u528000132_ssms_user` (Redacted) | N/A |
| **Connection Pooling** | Single worker queue (sqflite) | `QueuePool` (pre-ping, recycle 3600s)| `NullPool` / Static |
| **Transaction Scope** | Explicit `db.transaction()` | Session per HTTP request | Session per HTTP request |
| **Configuration Source**| Hardcoded in `DatabaseHelper` | `DATABASE_URL` in `.env` / Render | Fallback string in `database.py` |
| **Active Status** | **ACTIVE (Local Storage)** | **ACTIVE (Cloud Source of Truth)**| **INACTIVE (Local file only)**|

---

### 5. Migration Mechanism & History

#### Backend Alembic Migrations (`backend/alembic/versions/`)
1. **`a1792f6ffacb_baseline.py`:** Baseline migration capturing original un-scoped schema.
2. **`7f85de35e35e_multi_tenant_company_id.py`:** Added `company_id` foreign key columns referencing `companies(id)` across core tables for multi-tenancy.
3. **`1685a197e064_add_offline_id.py`:** Added indexed `offline_id` columns across all syncable tables to support client-generated deterministic UUIDs.
4. **`d3b19b35e35f_add_permission_rate.py`:** Added `permission_rate` column to `employees` table.

#### Backend Standalone Migration Scripts
* [`migrate_wage_payroll.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/migrate_wage_payroll.py): Executed automatically in [`main.py:12`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py#L12) on startup to ensure payroll columns exist.
* [`migrate_purchase_payment.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/migrate_purchase_payment.py): Executed in [`main.py:14`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py#L14) to add `paid_amount`, `discount`, `payment_status`, `payment_date`, `payment_account` to purchases and invoices.
* [`migrate_bank_fields.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/migrate_bank_fields.py): Adds bank account JSON columns to clients and vendors.
* Hostinger MySQL Migration: Added `extra_data TEXT` and `is_dirty INT` to MySQL `accounts` table.

#### Frontend SQLite Migrations (`DatabaseHelper._onUpgrade`)
* **v2:** Added payment tracking columns to `invoices` and `raw_material_purchases`.
* **v3:** Created `gst_invoices` and `gst_invoice_items` tables.
* **v4-v5:** Created `attendances` table and added `is_closed` flag.
* **v6-v7:** Created `job_work_entries` and `payrolls` tables.
* **v8:** Purged stale attendance and wage mock data.
* **v9:** Added GSTIN and state to `vendors` and `clients`.
* **v10:** Added `sale_id` link to `gst_invoices`.
* **v11-v13:** Asset management, vehicle fleet, and machinery maintenance tables.
* **v14:** Spare parts catalog master tables.
* **v15:** Centralized `app_configurations` and unified `accounts` tables.
