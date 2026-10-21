# Multi-Tenant & Multi-Organisation Operations, Deployment & Runbook Guide

## 1. Architecture Overview

```
                      +-----------------------------+
                      |   Flutter Client (Mobile)   |
                      |   - CompanySelectScreen     |
                      |   - CompanyProvider         |
                      |   - JWT Token + X-Company-ID|
                      +--------------+--------------+
                                     |
                                     v
                      +-----------------------------+
                      |   FastAPI Backend Server    |
                      |   (Render / Cloud VM)       |
                      +--------------+--------------+
                                     |
                +--------------------+--------------------+
                |                                         |
                v                                         v
   +-------------------------+               +-------------------------+
   | Central Registry DB     |               | Dynamic Tenant Pool     |
   | (u528000132_ssms_db)    |               | (TenantDatabaseManager) |
   | - organisations         |               +------------+------------+
   | - companies             |                            |
   | - users & memberships   |        +-------------------+-------------------+
   | - permissions & RBAC    |        |                                       |
   +-------------------------+        v                                       v
                        +---------------------------+       +---------------------------+
                        | Company 1 DB (SS Coir Mill)|      | Company 2 DB (Provisioned)|
                        | - ledger & accounts       |       | - ledger & accounts       |
                        | - sales, gst & inventory  |       | - sales, gst & inventory  |
                        | - hr, vehicles, assets    |       | - hr, vehicles, assets    |
                        +---------------------------+       +---------------------------+
```

---

## 2. Production Deployment Procedure

### 2.1 Backend Server (Render / VPS) Deployment

#### Step 1: Set Server Environment Variables
In your Render / VPS dashboard or `.env` configuration:
```bash
# 1. Central Registry Database Connection (Hostinger MySQL)
DATABASE_URL="mysql+pymysql://u528000132_ssms_user:Saravaa100%25@193.203.184.96:3306/u528000132_ssms_db"

# 2. Administrative MySQL Provisioning Connection (Optional: for auto-creating new MySQL databases)
# If omitted or not privileged, the provisioning service safely provisions local isolated tenant SQLite databases.
MYSQL_ADMIN_DATABASE_URL="mysql+pymysql://root:<ROOT_PASSWORD>@193.203.184.96:3306"

# 3. Security & JWT Settings
SECRET_KEY="<YOUR_EXISTING_SECRET_KEY>"
ALGORITHM="HS256"
ACCESS_TOKEN_EXPIRE_MINUTES="10080"
```

#### Step 2: Run Central Registry Migration
The migration script is completely idempotent and safe to run multiple times. It detects existing columns and tables and never drops data:
```bash
cd backend
python migrate_registry.py
```
**What this performs:**
1. Creates new registry tables: `organisations`, `organisation_users`, `permissions`, `role_permissions`, `user_company_permissions`, `audit_logs`.
2. Adds multi-tenant routing columns to `companies`: `organisation_id`, `code`, `db_name`, `db_host`, `db_port`, `db_user`, `status`, `schema_version`, `provisioning_error`.
3. Seeds standard permissions for all 7 modules (sales, billing, ledger, vendor, hr, inventory, config).
4. Seeds default role permission mappings (`CompanyAdmin`, `Manager`, `Accountant`, `Staff`).
5. Seeds default Organisation: `"SS Coir Group"` (`code: "SSCG"`).
6. Links existing Company 1 (`"SS Coir Mill"`) to `"SS Coir Group"` with status `"Active"`.

#### Step 3: Start FastAPI Application
```bash
uvicorn main:app --host 0.0.0.0 --port 8000
```
On startup, `main.py` automatically invokes `migrate_registry.migrate_registry()`, ensuring automated schema alignment on new deployments.

---

### 2.2 Flutter Mobile Client Deployment

#### Step 1: Verify Dependencies & Code
```bash
cd frontend
flutter pub get
flutter test
```

#### Step 2: Build Release Bundle
For Android APK / App Bundle:
```bash
flutter build apk --release
# or
flutter build appbundle --release
```

#### Step 3: First-Time User Experience
1. **User Login:** Users log in with their existing credentials.
2. **Single Company Assigned:** If user has access to exactly one company (`SS Coir Mill`), they are automatically routed into the `DashboardScreen` without extra prompts.
3. **Multiple Companies Assigned:** If user has access to multiple companies, `CompanySelectScreen` displays all companies with status chips and role badges.
4. **Company Switching:** Users can tap "Switch Company" in the Drawer at any time to switch active books.

---

## 3. Database Provisioning Runbook

### 3.1 Provisioning a New Company via API / Mobile UI
1. **Permission Required:** Must be `SuperAdmin` or `OrgAdmin` in the target organisation.
2. **From Mobile App:**
   - Tap "New Company" on the `CompanySelectScreen`.
   - Enter Company Name (e.g. `"SS Coir Exports"`) and Code (e.g. `"SSCE"`).
   - Tap "Provision Company".
3. **Provisioning Pipeline Steps (Automated):**
   - Step 1: Create company entry in registry with status `"Provisioning"`.
   - Step 2: Generate sanitized database name (e.g. `comp_ssce`).
   - Step 3: Create dedicated database (`CREATE DATABASE IF NOT EXISTS ...`).
   - Step 4: Run company schema creation excluding Central Registry tables.
   - Step 5: Seed default accounts: `Petty Cash`, `Cash`, `Bank Account`.
   - Step 6: Seed company profile and system configurations.
   - Step 7: Verify connectivity and table integrity.
   - Step 8: Update status to `"Active"`.

### 3.2 Troubleshooting Provisioning Failures
If provisioning encounters an error (e.g. MySQL user lacks `CREATE DATABASE` privileges):
1. The company status will be set to `"Failed"` with a detailed error logged in `provisioning_error`.
2. The user will see a red `"Failed"` badge and a `"Retry Provisioning"` button.
3. In shared hosting environments without root privileges:
   - Database administrators can manually create the database in cPanel / phpMyAdmin (e.g. `u528000132_ssce`).
   - Update `companies.db_name = 'u528000132_ssce'` in the registry database.
   - Tap `"Retry Provisioning"` in the UI or call `POST /companies/{id}/retry-provision`. The service will connect to the existing database, create the tables, seed default accounts, and activate it.

---

## 4. RBAC Administration Guide

### 4.1 Role Hierarchy
- **`SuperAdmin`:** Full access across all organisations, companies, databases, and users.
- **`OrgAdmin`:** Can create and provision companies under their organisation, manage organisation users and permissions.
- **`CompanyAdmin` / `Manager`:** Full operational access to all modules within their specific company.
- **`Accountant`:** Full access to `ledger.*`, `sales.*`, `billing.*`, and `vendor.*`. Read-only access to `inventory.*`.
- **`Staff`:** Limited operational access to `sales.read`, `sales.create`, `inventory.read`.

### 4.2 Module Permissions Matrix
| Module | Permissions Available |
| :--- | :--- |
| **Sales** | `sales.create`, `sales.read`, `sales.update`, `sales.delete`, `sales.*` |
| **Billing & GST** | `billing.create`, `billing.read`, `billing.update`, `billing.delete`, `billing.*` |
| **Daily Ledger** | `ledger.create`, `ledger.read`, `ledger.update`, `ledger.delete`, `ledger.*` |
| **Vendors & Purchases** | `vendor.create`, `vendor.read`, `vendor.update`, `vendor.delete`, `vendor.*` |
| **HR & Payroll** | `hr.create`, `hr.read`, `hr.update`, `hr.delete`, `hr.*` |
| **Inventory** | `inventory.create`, `inventory.read`, `inventory.update`, `inventory.delete`, `inventory.*` |
| **Asset Management** | `assets.create`, `assets.read`, `assets.update`, `assets.delete`, `assets.*` |
| **Config & Settings** | `config.read`, `config.update`, `config.*` |

---

## 5. Rollback & Disaster Recovery Runbook

### 5.1 Zero-Downtime Rollback Plan
If you need to temporarily roll back to the single-company backend behavior:
1. **Preservation Guarantee:** All legacy tables in `u528000132_ssms_db` retain their original column names, primary keys, and data. The added columns to `companies` (`organisation_id`, `code`, `db_name`, etc.) are nullable and do not impact legacy queries.
2. **Reverting Backend:**
   - Deploy previous Git commit.
   - The legacy backend will ignore the newly added registry tables and continue reading from `u528000132_ssms_db` directly.
3. **Database Health Verification:**
   ```sql
   -- Verify legacy company and records are intact
   SELECT id, company_name FROM company_profile WHERE id = 1;
   SELECT COUNT(*) FROM transactions WHERE company_id = 1 OR company_id IS NULL;
   SELECT COUNT(*) FROM invoices WHERE company_id = 1 OR company_id IS NULL;
   ```
   No data rollback or dropping of tables is required.
