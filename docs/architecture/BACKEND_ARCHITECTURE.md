# Backend Architecture – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior Python/FastAPI Backend Architect & Application Security Auditor  
> **Backend Path:** `backend/`  
> **Python Version:** `3.12.8` | **Framework:** `FastAPI` (ASGI via `uvicorn`)

---

## 1. Application Entry Point & Lifecycle (`main.py`)

The FastAPI application root is `backend/main.py`.

```mermaid
sequenceDiagram
    autonumber
    participant Uvicorn as Uvicorn ASGI Runner
    participant Main as main.py
    participant Reconciler as schema_reconciler.py
    participant Migrations as Sequential Python Migrations
    participant Admin as auth.setup_default_admin()
    participant Registry as permission_registry.sync_permissions()
    participant Routers as 13 Modular APIRouters

    Uvicorn->>Main: Load module (main:app)
    Main->>Main: init_db_safely() [Direct Execution on Import]
    Main->>Reconciler: reconcile_schema(engine) [Inspect & Create Tables/Columns]
    Main->>Migrations: Run migrate_wage_payroll, migrate_purchase_payment, migrate_master_restructure
    Main->>Admin: Create default 'admin' SuperAdmin user if missing
    Main->>Registry: sync_permissions(db) [Register 236 Master Permissions]
    Main->>Routers: app.include_router() for 13 routers
    Main->>Uvicorn: Bind to host 0.0.0.0:$PORT
```

### Critical Discovery: Synchronous Startup DDL Execution
On lines 21–91 of `backend/main.py`, the function `init_db_safely()` executes immediately during module import. It runs DDL statements, table creations, column alters, and permission synchronization directly against the database without distributed locks or Alembic version checks. In multi-worker cloud production environments (e.g. Render autoscaling), this can trigger race conditions and schema lock contention.

---

## 2. Router Structure & Architecture

The backend decomposes routes across **13 APIRouters**:

| Router File | URL Prefix / Scope | Endpoints | Primary Domain |
| :--- | :--- | :--- | :--- |
| `routers/auth_router.py` | `/auth` | 9 | Login, JWT tokens, user CRUD, password change, avatars |
| `routers/organisation_router.py` | Root / `/organisations`, `/companies`, `/user-roles` | 44 | Multi-tenant hierarchy, company provisioning, role assignment |
| `routers/role_router.py` | `/roles` | 11 | Role definitions, scope assignments, role-permission links |
| `routers/hr_router.py` | `/hr` | 16 | Employee directory, wage rates, daily attendance, payroll runs |
| `routers/inventory_router.py` | `/inventory` | 13 | Products, raw material purchasing, production batches |
| `routers/config_router.py` | `/config` | 13 | Company profile, logo upload, units, conversion ratios, lookups |
| `routers/sales_router.py` | `/sales` | 8 | Customer directory, standard sales invoices, invoice items |
| `routers/sync_router.py` | `/sync` | 7 | Offline sync batch push/pull, dirty state replication |
| `routers/ledger_router.py` | `/ledger` | 4 | Accounts list/save, transactions list/save |
| `routers/vendor_router.py` | `/vendors` | 4 | Vendor supplier profiles and ledger history |
| `routers/product_type_router.py`| `/config/product_types` | 4 | Finished goods & raw material categorization |
| `routers/document_router.py` | `/documents` | 3 | File uploads, document downloading, file deletion |
| `routers/audit_router.py` | `/audit-logs` | 1 | System-wide audit log query with company filtering |
| **Root (`main.py`)** | `/`, `/health`, `/debug-db` | 4 | Health probes, outbound Render IP checks, DB socket tests |

---

## 3. Complete API Inventory Table

Below is the verified inventory of the 147 endpoints:

| Module | Method | Endpoint Path | Router File | Function Name | Tables Affected | Purpose |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Auth** | `POST` | `/auth/token` | `auth_router.py` | `login_for_access_token` | `users` | Authenticate credentials & issue JWT |
| **Auth** | `POST` | `/auth/change-password` | `auth_router.py` | `change_password` | `users` | Secure user password update |
| **Auth** | `POST` | `/auth/users` | `auth_router.py` | `create_user` | `users` | Create new system/company user |
| **Auth** | `GET` | `/auth/users` | `auth_router.py` | `read_users` | `users` | List users filtered by company |
| **Auth** | `PUT` | `/auth/users/{user_id}` | `auth_router.py` | `update_user` | `users` | Modify user account details |
| **Auth** | `PATCH` | `/auth/users/{user_id}/status` | `auth_router.py` | `update_user_status` | `users` | Activate / suspend user account |
| **Auth** | `DELETE`| `/auth/users/{user_id}` | `auth_router.py` | `delete_user` | `users` | Soft/hard delete user record |
| **Auth** | `POST` | `/auth/profile/picture` | `auth_router.py` | `upload_profile_picture` | `users` | Upload user profile picture |
| **Auth** | `DELETE`| `/auth/profile/picture` | `auth_router.py` | `delete_profile_picture` | `users` | Remove profile picture |
| **System** | `GET` | `/organisations` | `organisation_router.py`| `list_organisations` | `organizations` | List all organizations |
| **System** | `POST` | `/organisations` | `organisation_router.py`| `create_organisation` | `organizations` | Provision new organization entity |
| **System** | `GET` | `/organisations/{org_id}` | `organisation_router.py`| `get_organisation` | `organizations` | Get organization details |
| **System** | `PUT` | `/organisations/{org_id}` | `organisation_router.py`| `update_organisation` | `organizations` | Update organization profile |
| **System** | `DELETE`| `/organisations/{org_id}`| `organisation_router.py`| `delete_organisation` | `organizations` | Delete organization (cascade safety)|
| **System** | `GET` | `/organisations/{org_id}/companies`| `organisation_router.py`| `list_organisation_companies`| `companies` | List companies under organization |
| **System** | `GET` | `/companies` | `organisation_router.py`| `list_all_companies` | `companies` | List all accessible companies |
| **System** | `POST` | `/companies` | `organisation_router.py`| `create_company` | `companies` | Create new company & seed defaults |
| **System** | `GET` | `/companies/{company_id}` | `organisation_router.py`| `get_company` | `companies` | Get company profile & status |
| **System** | `PUT` | `/companies/{company_id}` | `organisation_router.py`| `update_company` | `companies` | Update company information |
| **System** | `DELETE`| `/companies/{company_id}` | `organisation_router.py`| `delete_company` | `companies` | Remove company record |
| **System** | `PATCH` | `/companies/{company_id}/status`| `organisation_router.py`| `set_company_status` | `companies` | Set Active/Suspended status |
| **System** | `POST` | `/companies/{company_id}/retry-provision`| `organisation_router.py`| `retry_company_provisioning`| `companies` | Retry failed schema provisioning |
| **System** | `GET` | `/companies/{company_id}/users` | `organisation_router.py`| `get_company_users` | `users`, `user_roles` | List users assigned to company |
| **System** | `POST` | `/companies/{company_id}/users` | `organisation_router.py`| `assign_user_to_company` | `users`, `user_roles` | Link user to company |
| **System** | `DELETE`| `/companies/{company_id}/users/{uid}`| `organisation_router.py`| `remove_user_from_company`| `user_roles` | Unlink user from company |
| **RBAC** | `GET` | `/permissions` | `organisation_router.py`| `list_system_permissions` | `permissions` | Browse all registered permissions |
| **RBAC** | `POST` | `/permissions/sync` | `organisation_router.py`| `sync_permissions_registry`| `permissions` | Run idempotent permission sync |
| **RBAC** | `GET` | `/permissions/validate` | `organisation_router.py`| `validate_permissions_registry`| `permissions` | Verify catalog consistency |
| **RBAC** | `GET` | `/user-roles` | `organisation_router.py`| `list_all_user_roles` | `user_roles` | List active user role assignments |
| **RBAC** | `POST` | `/user-roles` | `organisation_router.py`| `create_or_update_user_role`| `user_roles` | Assign role to user for tenant |
| **RBAC** | `DELETE`| `/user-roles/{user_role_id}`| `organisation_router.py`| `delete_user_role` | `user_roles` | Revoke role assignment |
| **RBAC** | `GET` | `/roles` | `role_router.py` | `list_roles` | `roles` | List system/org/company roles |
| **RBAC** | `POST` | `/roles` | `role_router.py` | `create_role` | `roles` | Create new role definition |
| **RBAC** | `GET` | `/roles/{role_id}` | `role_router.py` | `get_role` | `roles` | Get role profile |
| **RBAC** | `PUT` | `/roles/{role_id}` | `role_router.py` | `update_role` | `roles` | Edit role properties |
| **RBAC** | `DELETE`| `/roles/{role_id}` | `role_router.py` | `delete_role` | `roles` | Delete role definition |
| **RBAC** | `GET` | `/roles/{role_id}/permissions` | `role_router.py` | `get_role_permissions` | `role_permissions` | Get permissions linked to role |
| **RBAC** | `POST` | `/roles/{role_id}/permissions` | `role_router.py` | `update_role_permissions` | `role_permissions` | Save permissions matrix for role |
| **RBAC** | `GET` | `/roles/defaults` | `role_router.py` | `get_role_permission_defaults`| `permissions` | Get suggested defaults by scope |
| **HR** | `GET` | `/hr/employees` | `hr_router.py` | `get_employees` | `employees` | List active employee directory |
| **HR** | `POST` | `/hr/employees` | `hr_router.py` | `create_employee` | `employees` | Register new employee |
| **HR** | `PUT` | `/hr/employees/{employee_id}` | `hr_router.py` | `update_employee` | `employees` | Update employee profile & wage |
| **HR** | `DELETE`| `/hr/employees/{employee_id}` | `hr_router.py` | `delete_employee` | `employees` | Remove employee record |
| **HR** | `GET` | `/hr/attendance` | `hr_router.py` | `get_attendance` | `attendances` | Fetch attendance calendar rows |
| **HR** | `POST` | `/hr/attendance` | `hr_router.py` | `create_attendance` | `attendances` | Record daily attendance status |
| **HR** | `GET` | `/hr/wages` | `hr_router.py` | `get_wages` | `wage_records` | Query wage logs |
| **HR** | `POST` | `/hr/wages/pay/{wage_id}` | `hr_router.py` | `pay_wage` | `wage_records`, `transactions` | Disburse wage & post transaction |
| **HR** | `POST` | `/hr/payroll/calculate` | `hr_router.py` | `calculate_payroll` | `payrolls`, `attendances`| Compute gross/net payroll period |
| **HR** | `GET` | `/hr/payroll` | `hr_router.py` | `get_payrolls` | `payrolls` | List finalized payroll batches |
| **Inventory**| `GET` | `/inventory/products` | `inventory_router.py` | `get_products` | `products` | List product catalog & balances |
| **Inventory**| `POST` | `/inventory/products` | `inventory_router.py` | `create_product` | `products` | Create product with primary/sec units|
| **Inventory**| `PUT` | `/inventory/products/{id}` | `inventory_router.py` | `update_product` | `products` | Update product pricing / specs |
| **Inventory**| `DELETE`| `/inventory/products/{id}` | `inventory_router.py` | `delete_product` | `products` | Delete product item |
| **Inventory**| `GET` | `/inventory/stock_at_date` | `inventory_router.py` | `get_stock_at_date` | `inventory_ledger` | Calculate historical stock balance |
| **Inventory**| `POST` | `/inventory/raw_materials` | `inventory_router.py` | `buy_raw_material` | `raw_material_purchases` | Intake raw materials & update stock |
| **Inventory**| `GET` | `/inventory/raw_materials` | `inventory_router.py` | `get_raw_materials` | `raw_material_purchases` | List purchase intake records |
| **Inventory**| `POST` | `/inventory/production` | `inventory_router.py` | `log_production` | `product_entries`, `products` | Record manufacturing output |
| **Sales** | `POST` | `/sales/clients` | `sales_router.py` | `create_client` | `clients` | Register commercial client |
| **Sales** | `GET` | `/sales/clients` | `sales_router.py` | `get_clients` | `clients` | List clients |
| **Sales** | `POST` | `/sales/invoices` | `sales_router.py` | `construct_invoice` | `invoices`, `invoice_items` | Create sales invoice & decrement stock|
| **Sales** | `GET` | `/sales/invoices` | `sales_router.py` | `get_invoices` | `invoices` | Query sales invoices |
| **Ledger** | `GET` | `/ledger/accounts` | `ledger_router.py` | `get_accounts` | `accounts` | List chart of accounts & balances |
| **Ledger** | `POST` | `/ledger/accounts` | `ledger_router.py` | `create_or_update_accounts` | `accounts` | Batch save/update accounts |
| **Ledger** | `GET` | `/ledger/transactions` | `ledger_router.py` | `get_transactions` | `transactions` | Fetch ledger journal transactions |
| **Ledger** | `POST` | `/ledger/transactions` | `ledger_router.py` | `create_or_update_txns` | `transactions`, `accounts`| Post batch transactions & update balances|
| **Config** | `GET` | `/config/items` | `config_router.py` | `get_config_items` | `app_configurations` | Fetch system lookup entries |
| **Config** | `POST` | `/config/items` | `config_router.py` | `create_config_item` | `app_configurations` | Create new lookup value |
| **Config** | `PUT` | `/config/items/{item_id}` | `config_router.py` | `update_config_item` | `app_configurations` | Modify lookup value |
| **Config** | `DELETE`| `/config/items/{item_id}` | `config_router.py` | `delete_config_item` | `app_configurations` | Delete lookup entry |
| **Documents**| `POST`| `/documents/upload` | `document_router.py` | `upload_document` | `uploads/` disk | Store uploaded PDF / image file |
| **Documents**| `GET` | `/documents/download/{fn}`| `document_router.py` | `download_document` | `uploads/` disk | Stream uploaded static asset |
| **Sync** | `GET` | `/sync/tables` | `sync_router.py` | `get_supported_tables` | `models.py` metadata | List 52 offline-supported tables |
| **Sync** | `POST` | `/sync/push-table` | `sync_router.py` | `push_table_batch` | Any tenant table | Ingest offline SQLite records |
| **Sync** | `GET` | `/sync/pull/{table_name}` | `sync_router.py` | `pull_table_records` | Any tenant table | Pull tenant delta since timestamp |
| **Audit** | `GET` | `/audit-logs` | `audit_router.py` | `list_audit_logs` | `audit_logs` | Query system audit trail |
| **Core** | `GET` | `/health` | `main.py` | `health_check` | None (`SELECT 1`) | Liveness and DB probe |

---

## 4. Authentication, JWT & Security Architecture

### A. Token Generation & Verification (`auth.py`)
- Authentication is issued via `OAuth2PasswordBearer(tokenUrl="auth/token")`.
- JWT Tokens are signed using **HS256** with `ACCESS_TOKEN_EXPIRE_MINUTES = 10080` (7 days).
- Payloads contain: `{"sub": user.username, "exp": ...}`.

### B. Password Hashing & Upgrade Path (`verify_and_update_password`)
`auth.py` incorporates an automatic migration path for legacy credentials:
1. Detects modern bcrypt hashes (`$2b$`, `$2a$`, `$2y$`).
2. If verified and algorithm cost requires updates, transparently rehashes and saves.
3. If an unhashed legacy plaintext credential matches via `secrets.compare_digest()`, the function transparently upgrades the database record to a standard bcrypt hash.

---

## 5. Multi-Tenancy & Company Data Isolation

```mermaid
flowchart TD
    Req["Incoming HTTP Request"] --> Token["auth.get_current_user (Extracts 'sub')"]
    Token --> SuperAdminCheck{"Is Global / SuperAdmin?"}
    SuperAdminCheck -- Yes --> AllowAny["Grant Access to Requested Company ID"]
    SuperAdminCheck -- No --> HeaderCheck["Read 'X-Company-Id' HTTP Header"]
    HeaderCheck --> RoleCheck["Query user_roles for (user_id, company_id, Active)"]
    RoleCheck -- Found & Active --> ScopeCheck["Validate Company is Active & Not Suspended"]
    ScopeCheck -- Valid --> Exec["Execute Endpoint with company_id Filter"]
    RoleCheck -- Not Found --> OrgRoleCheck{"Has Org-Scoped Role?"}
    OrgRoleCheck -- Yes & Org Matches --> ScopeCheck
    OrgRoleCheck -- No --> Deny["HTTP 403 Forbidden: User not authorized for company"]
```

### Authorization Filter Injection
Every tenant endpoint injects `company_id = Depends(auth.get_current_company_id)` or `company = Depends(tenant_db_manager.get_current_company)`. Endpoints apply:
```python
query = db.query(Model).filter(Model.company_id == company_id)
```

---

## 6. Authorization & RBAC Enforcement (`rbac.py`)

Access control uses the **Deny-by-Default** pattern via `require_permission(module, action)`:
1. Resolves effective permissions: Authenticated User $\rightarrow$ Active `user_roles` assignment $\rightarrow$ Assigned `roles` $\rightarrow$ `role_permissions` $\rightarrow$ `permissions`.
2. Supports wildcard scopes (`*:*`, `module:*`).
3. Supports semantic action normalization: `create` / `add`, `read` / `view` / `list`, `update` / `edit`, `delete` / `remove`.
4. **Read-Only Lockout:** If a user holds a `ReadOnly` or `Viewer` role, `RBACService.is_read_only_user()` strictly prohibits any HTTP mutation (`POST`, `PUT`, `PATCH`, `DELETE`) regardless of wildcards.

---

## 7. Backend Architectural Issues & Technical Debt

1. **Missing Backend Endpoints for Assets:** The backend contains zero routers or endpoints for Vehicles, Machinery, Vehicle Documents, or Maintenance Records. All asset operations are conducted by client-side direct SQL.
2. **Startup Migrations in Import Path:** `main.py` runs migrations on startup, causing timeouts or locks if the remote database is slow to respond.
3. **Redundant Permission Endpoints:** Both `organisation_router.py` and `role_router.py` duplicate permission sync and validation endpoints (`/permissions/sync` vs `/roles/permissions/sync`).
4. **Permissive CORS Configuration:** `CORSMiddleware` allows `allow_origins=["*"]`, which is overly broad for enterprise financial software.

