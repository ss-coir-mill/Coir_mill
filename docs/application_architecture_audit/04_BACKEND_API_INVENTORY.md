# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 04. Backend API Inventory

---

### 1. Inventory Summary

The FastAPI backend exposes **74 active endpoints** across **9 router modules** plus static and documentation endpoints.

```text
FastAPI Router Breakdown:
├── main.py                     : 1 endpoint (Root welcome)
├── auth_router.py              : 5 endpoints (JWT token, user management)
├── config_router.py            : 10 endpoints (Company, logo, ratios, units)
├── hr_router.py                : 15 endpoints (Attendance, employees, wages, payroll)
├── inventory_router.py         : 13 endpoints (Raw materials, production, stock)
├── ledger_router.py            : 4 endpoints (Direct ledger sync)
├── product_type_router.py      : 4 endpoints (Product categories)
├── sales_router.py             : 8 endpoints (Clients, commercial invoices)
├── sync_router.py              : 6 endpoints (Universal sync engine, wipe)
├── vendor_router.py            : 4 endpoints (Vendor catalog)
└── Static / OpenAPI            : 4 endpoints (/uploads, /docs, /openapi.json, /redoc)
Total Endpoints: 74
```

---

### 2. Complete Endpoint Inventory by Module

#### 1. Core & Root Endpoints
| HTTP Method | URL Path | Handler Function | Source File | Auth Dependency | Company Guard | Request Model | Response Model | Description |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `GET` | `/` | `read_root` | [`backend/main.py:50`](file:///c:/work/SampleApps/ssms_account_manager/backend/main.py#L50) | None | None | None | `dict` | Returns API status welcome message. |
| `GET` | `/docs` | `swagger_ui_html` | Auto-generated | None | None | None | HTML | Interactive OpenAPI documentation. |
| `GET` | `/openapi.json` | `openapi` | Auto-generated | None | None | None | JSON | OpenAPI schema specification. |
| `GET` | `/redoc` | `redoc_html` | Auto-generated | None | None | None | HTML | ReDoc documentation. |

---

#### 2. Authentication Router (`auth_router.py`)
* **Prefix:** `/auth` | **Tags:** `auth` | **Source:** [`backend/routers/auth_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/auth_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `POST` | `/auth/token` | `login_for_access_token` | [L15](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/auth_router.py#L15) | None (Public) | None | `OAuth2PasswordRequestForm` | `schemas.Token` | Validates credentials against `users` table via bcrypt; returns 7-day JWT token with `sub: username`. |
| `POST` | `/auth/users` | `create_user` | [L36](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/auth_router.py#L36) | `get_current_user` | None | `schemas.UserCreate` | `schemas.User` | Registers new user. Hashes password with bcrypt. Links user to current company in `company_users`. |
| `GET` | `/auth/users` | `read_users` | [L60](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/auth_router.py#L60) | `get_current_user` | `X-Company-ID` | None | `list[schemas.User]` | Lists all users associated with the authenticated company. |
| `PUT` | `/auth/users/{user_id}` | `update_user` | [L75](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/auth_router.py#L75) | `get_current_user` | None | `schemas.UserUpdate` | `schemas.User` | Updates user profile, role, designation, or password hash. |
| `DELETE` | `/auth/users/{user_id}` | `delete_user` | [L92](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/auth_router.py#L92) | `get_current_user` | None | None | `dict` | Deletes user record and clears company membership. |

---

#### 3. Configuration Router (`config_router.py`)
* **Prefix:** `/config` | **Tags:** `config` | **Source:** [`backend/routers/config_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `POST` | `/config/company` | `create_or_update_company` | [L20](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L20) | `get_current_user` | `X-Company-ID` | `schemas.CompanyProfileBase` | `schemas.CompanyProfile` | Creates or updates company name, address, GSTIN, phone, and owner details in `company_profile`. |
| `GET` | `/config/company` | `get_company` | [L38](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L38) | `get_current_user` | `X-Company-ID` | None | `schemas.CompanyProfile` | Retrieves company profile for current company ID. |
| `POST` | `/config/company/logo` | `upload_logo` | [L11](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L11) | `get_current_user` | `X-Company-ID` | `UploadFile = File(...)` | `dict` | Saves uploaded image to `uploads/{filename}` and updates `company_profile.logo_filename`. |
| `POST` | `/config/product_types/`| `create_product_type` | [L48](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L48) | `get_current_user` | `X-Company-ID` | `schemas.ProductTypeBase` | `schemas.ProductType` | Adds a new product classification type. |
| `GET` | `/config/product_types/`| `get_product_types` | [L56](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L56) | `get_current_user` | `X-Company-ID` | None | `list[schemas.ProductType]` | Lists product types scoped to current company. |
| `PUT` | `/config/product_types/{type_id}` | `update_product_type` | [L65](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L65) | `get_current_user` | `X-Company-ID` | `schemas.ProductTypeBase` | `schemas.ProductType` | Renames or updates product type record. |
| `DELETE` | `/config/product_types/{type_id}` | `delete_product_type` | [L75](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L75) | `get_current_user` | `X-Company-ID` | None | `dict` | Deletes product type record. |
| `POST` | `/config/ratios` | `create_ratio` | [L88](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L88) | `get_current_user` | `X-Company-ID` | `schemas.RatioConfigBase` | `schemas.RatioConfig` | Defines raw material consumption ratio per finished good. |
| `GET` | `/config/ratios` | `get_ratios` | [L97](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L97) | `get_current_user` | `X-Company-ID` | None | `list[schemas.RatioConfig]` | Lists all ratio configs for company. |
| `PUT` | `/config/ratios/{ratio_id}` | `update_ratio` | [L106](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L106) | `get_current_user` | `X-Company-ID` | `schemas.RatioConfigBase` | `schemas.RatioConfig` | Modifies ratio quantities or conversion factors. |
| `DELETE` | `/config/ratios/{ratio_id}` | `delete_ratio` | [L116](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L116) | `get_current_user` | `X-Company-ID` | None | `dict` | Deletes production ratio config. |
| `POST` | `/config/units` | `create_unit` | [L128](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L128) | `get_current_user` | `X-Company-ID` | `schemas.UnitConfigBase` | `schemas.UnitConfig` | Adds unit configuration (primary/secondary units and multiplier). |
| `GET` | `/config/units` | `get_units` | [L136](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/config_router.py#L136) | `get_current_user` | `X-Company-ID` | None | `list[schemas.UnitConfig]` | Lists unit configurations for company. |

---

#### 4. HR & Payroll Router (`hr_router.py`)
* **Prefix:** `/hr` | **Tags:** `hr` | **Source:** [`backend/routers/hr_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `POST` | `/hr/employees` | `create_employee` | [L28](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L28) | `get_current_user` | `X-Company-ID` | `schemas.EmployeeBase` | `schemas.Employee` | Adds an employee with wage type, base rate, and permission rate. |
| `GET` | `/hr/employees` | `get_employees` | [L40](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L40) | `get_current_user` | `X-Company-ID` | None | `list[schemas.Employee]` | Lists all active employees for current company. |
| `GET` | `/hr/employees/{employee_id}` | `get_employee` | [L50](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L50) | `get_current_user` | `X-Company-ID` | None | `schemas.Employee` | Retrieves single employee record. |
| `PUT` | `/hr/employees/{employee_id}` | `update_employee` | [L60](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L60) | `get_current_user` | `X-Company-ID` | `schemas.EmployeeBase` | `schemas.Employee` | Updates employee details or wage parameters. |
| `DELETE` | `/hr/employees/{employee_id}` | `delete_employee` | [L75](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L75) | `get_current_user` | `X-Company-ID` | None | `dict` | Deletes employee record. |
| `POST` | `/hr/attendance` | `create_attendance` | [L90](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L90) | `get_current_user` | `X-Company-ID` | `schemas.AttendanceBase` | `schemas.Attendance` | Logs employee daily attendance, status, overtime, permission hours. |
| `GET` | `/hr/attendance` | `get_attendance` | [L105](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L105) | `get_current_user` | `X-Company-ID` | Query params: `employee_id`, `date` | `list[schemas.Attendance]` | Retrieves attendance records filtered by date or employee. |
| `GET` | `/hr/wage-types` | `get_wage_types` | [L125](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L125) | `get_current_user` | `X-Company-ID` | None | `list[schemas.WageType]` | Lists configured wage types (Hourly, Daily, Monthly, Piece-rate). |
| `POST` | `/hr/wage-types` | `create_wage_type` | [L135](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L135) | `get_current_user` | `X-Company-ID` | `schemas.WageTypeBase` | `schemas.WageType` | Creates custom wage type rule. |
| `PUT` | `/hr/wage-types/{wage_type_id}` | `update_wage_type` | [L145](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L145) | `get_current_user` | `X-Company-ID` | `schemas.WageTypeBase` | `schemas.WageType` | Updates wage type definition. |
| `DELETE` | `/hr/wage-types/{wage_type_id}` | `delete_wage_type` | [L158](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L158) | `get_current_user` | `X-Company-ID` | None | `dict` | Removes wage type. |
| `GET` | `/hr/wages` | `get_wages` | [L170](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L170) | `get_current_user` | `X-Company-ID` | Query params: `employee_id` | `list[schemas.WageRecord]` | Retrieves employee wage history and advances. |
| `POST` | `/hr/wages/pay/{wage_id}` | `pay_wage` | [L185](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L185) | `get_current_user` | `X-Company-ID` | None | `schemas.WageRecord` | Marks wage record as paid (`is_paid = 1`). |
| `POST` | `/hr/payroll/calculate` | `calculate_payroll` | [L205](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L205) | `get_current_user` | `X-Company-ID` | `schemas.PayrollCalculationRequest` | `list[schemas.Payroll]` | Calculates salary from attendance, overtime, permission deductions, advances, arrears. |
| `GET` | `/hr/payroll` | `get_payrolls` | [L280](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L280) | `get_current_user` | `X-Company-ID` | Query params: `from_date`, `to_date` | `list[schemas.Payroll]` | Lists generated payroll batches. |
| `GET` | `/hr/payroll/{payroll_id}` | `get_payroll` | [L295](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/hr_router.py#L295) | `get_current_user` | `X-Company-ID` | None | `schemas.Payroll` | Retrieves individual payslip details. |

---

#### 5. Inventory & Production Router (`inventory_router.py`)
* **Prefix:** `/inventory` | **Tags:** `inventory` | **Source:** [`backend/routers/inventory_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `POST` | `/inventory/raw_materials` | `buy_raw_material` | [L25](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L25) | `get_current_user` | `X-Company-ID` | `schemas.RawMaterialPurchaseBase` | `schemas.RawMaterialPurchase` | Records raw material receipt from vendor; updates inventory stock. |
| `GET` | `/inventory/raw_materials` | `get_raw_materials` | [L45](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L45) | `get_current_user` | `X-Company-ID` | None | `list[schemas.RawMaterialPurchase]` | Lists raw material purchase history. |
| `PUT` | `/inventory/raw_materials/{purchase_id}` | `update_raw_material` | [L58](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L58) | `get_current_user` | `X-Company-ID` | `schemas.RawMaterialPurchaseBase` | `schemas.RawMaterialPurchase` | Edits raw material purchase entry. |
| `DELETE` | `/inventory/raw_materials/{purchase_id}` | `delete_raw_material` | [L72](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L72) | `get_current_user` | `X-Company-ID` | None | `dict` | Deletes purchase entry. |
| `POST` | `/inventory/production` | `log_production` | [L88](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L88) | `get_current_user` | `X-Company-ID` | `schemas.ProductEntryBase` | `schemas.ProductEntry` | Logs finished good production; automatically decrements raw materials using configured ratio. |
| `GET` | `/inventory/production` | `get_production_entries` | [L125](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L125) | `get_current_user` | `X-Company-ID` | None | `list[schemas.ProductEntry]` | Lists production log entries. |
| `PUT` | `/inventory/production/{entry_id}` | `update_production` | [L138](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L138) | `get_current_user` | `X-Company-ID` | `schemas.ProductEntryBase` | `schemas.ProductEntry` | Modifies production run entry. |
| `DELETE` | `/inventory/production/{entry_id}` | `delete_production` | [L152](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L152) | `get_current_user` | `X-Company-ID` | None | `dict` | Reverses production run. |
| `POST` | `/inventory/products` | `create_product` | [L168](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L168) | `get_current_user` | `X-Company-ID` | `schemas.ProductBase` | `schemas.Product` | Adds product to catalog. |
| `GET` | `/inventory/products` | `get_products` | [L180](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L180) | `get_current_user` | `X-Company-ID` | None | `list[schemas.Product]` | Lists products for company. |
| `PUT` | `/inventory/products/{product_id}` | `update_product` | [L192](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L192) | `get_current_user` | `X-Company-ID` | `schemas.ProductBase` | `schemas.Product` | Updates product units and metadata. |
| `DELETE` | `/inventory/products/{product_id}` | `delete_product` | [L205](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L205) | `get_current_user` | `X-Company-ID` | None | `dict` | Removes product. |
| `GET` | `/inventory/stock_at_date` | `get_stock_at_date` | [L220](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/inventory_router.py#L220) | `get_current_user` | `X-Company-ID` | Query param: `date` | `dict` | Aggregates stock on hand at specified historical date. |

---

#### 6. Financial Ledger Router (`ledger_router.py`)
* **Prefix:** `/ledger` | **Tags:** `ledger` | **Source:** [`backend/routers/ledger_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/ledger_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `POST` | `/ledger/accounts` | `sync_accounts` | [L39](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/ledger_router.py#L39) | `get_current_user` | `X-Company-ID` | `list[schemas.AccountBase]` | `list[schemas.Account]` | Batch synchronization of accounts matching by name. |
| `GET` | `/ledger/accounts` | `get_accounts` | [L66](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/ledger_router.py#L66) | `get_current_user` | `X-Company-ID` | None | `list[schemas.Account]` | Lists all accounts for company. |
| `POST` | `/ledger/transactions` | `sync_transactions` | [L71](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/ledger_router.py#L71) | `get_current_user` | `X-Company-ID` | `list[schemas.TransactionBase]`| `list[schemas.Transaction]` | Batch synchronization of financial transactions matching by offline_id. |
| `GET` | `/ledger/transactions` | `get_transactions` | [L85](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/ledger_router.py#L85) | `get_current_user` | `X-Company-ID` | None | `list[schemas.Transaction]` | Lists all transactions for company. |

---

#### 7. Sales & Clients Router (`sales_router.py`)
* **Prefix:** `/sales` | **Tags:** `sales` | **Source:** [`backend/routers/sales_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `POST` | `/sales/clients` | `create_client` | [L15](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L15) | `get_current_user` | `X-Company-ID` | `schemas.ClientBase` | `schemas.Client` | Registers customer in client directory. |
| `GET` | `/sales/clients` | `get_clients` | [L25](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L25) | `get_current_user` | `X-Company-ID` | None | `list[schemas.Client]` | Lists clients for company. |
| `PUT` | `/sales/clients/{client_id}` | `update_client` | [L35](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L35) | `get_current_user` | `X-Company-ID` | `schemas.ClientBase` | `schemas.Client` | Updates client contact details. |
| `DELETE` | `/sales/clients/{client_id}` | `delete_client` | [L45](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L45) | `get_current_user` | `X-Company-ID` | None | `dict` | Deletes client record. |
| `POST` | `/sales/invoices` | `construct_invoice` | [L52](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L52) | `get_current_user` | `X-Company-ID` | `schemas.InvoiceCreate` | `schemas.Invoice` | Creates sales invoice with line items. |
| `GET` | `/sales/invoices` | `get_invoices` | [L62](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L62) | `get_current_user` | `X-Company-ID` | None | `list[schemas.Invoice]` | Lists sales invoices. |
| `PUT` | `/sales/invoices/{invoice_id}` | `update_invoice` | [L70](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L70) | `get_current_user` | `X-Company-ID` | `schemas.InvoiceCreate` | `schemas.Invoice` | Updates commercial invoice. |
| `DELETE` | `/sales/invoices/{invoice_id}` | `delete_invoice` | [L80](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sales_router.py#L80) | `get_current_user` | `X-Company-ID` | None | `dict` | Deletes invoice. |

---

#### 8. Vendors Router (`vendor_router.py`)
* **Prefix:** `/vendors` | **Tags:** `vendors` | **Source:** [`backend/routers/vendor_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `POST` | `/vendors/` | `create_vendor` | [L15](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py#L15) | `get_current_user` | `X-Company-ID` | `schemas.VendorBase` | `schemas.Vendor` | Adds raw material supplier to vendor directory. |
| `GET` | `/vendors/` | `get_vendors` | [L25](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py#L25) | `get_current_user` | `X-Company-ID` | None | `list[schemas.Vendor]` | Lists suppliers for company. |
| `PUT` | `/vendors/{vendor_id}` | `update_vendor` | [L35](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py#L35) | `get_current_user` | `X-Company-ID` | `schemas.VendorBase` | `schemas.Vendor` | Updates vendor details. |
| `DELETE` | `/vendors/{vendor_id}` | `delete_vendor` | [L45](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/vendor_router.py#L45) | `get_current_user` | `X-Company-ID` | None | `dict` | Deletes vendor record. |

---

#### 9. Universal Synchronization Router (`sync_router.py`)
* **Prefix:** `/sync` | **Tags:** `sync` | **Source:** [`backend/routers/sync_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py)

| Method | URL Path | Handler Function | Line | Auth Required | Company Guard | Request Schema | Response Schema | Description & Business Logic |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `GET` | `/sync/tables` | `get_supported_tables` | [L57](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L57) | None (Public) | None | None | `{"tables": list}` | Returns list of 45 tables registered for synchronization. |
| `GET` | `/sync/stats` | `get_sync_stats` | [L61](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L61) | `get_current_user` | `X-Company-ID` | None | `dict[str, int]` | Returns row count for each table in company database. |
| `POST` | `/sync/push/{table_name}` | `push_table_records` | [L81](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L81) | `get_current_user` | `X-Company-ID` | `list[dict]` | `dict` | Ingests client records; introspects valid columns, disables foreign keys, applies natural-key deduplication, upserts rows. |
| `GET` | `/sync/pull/{table_name}` | `pull_table_records` | [L302](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L302) | `get_current_user` | `X-Company-ID` | None | `list[dict]` | Returns all rows for specified table scoped to current company. |
| `POST` | `/sync/delete/{table_name}` | `delete_table_records` | [L229](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L229) | `get_current_user` | `X-Company-ID` | `list[dict]` | `dict` | Propagates tombstones; deletes rows by `offline_id`, `id`, or natural key. |
| `POST` | `/sync/wipe-user-data` | `wipe_user_data` | [L360](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L360) | `get_current_user` | `X-Company-ID` | None | `dict` | Development utility to purge user transactional data. |
