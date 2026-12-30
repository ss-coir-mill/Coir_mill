# Database Table & Column Naming Review

**Scope Audited:** `96` base tables + `1` SQL view (`organisations`), `1,453` columns, `149` declared Foreign Keys (`database_schema.csv`, `database_relationships.csv`), plus backend SQLAlchemy models (`models.py`, `models2.py`, `models_assets.py`), `routers/*.py`, `services/*.py`, Alembic migrations, and `frontend/lib/**/*.dart`.

---

## 1. Purpose Check: Sales Orders vs GST Invoices & Purchases

Before recommending ANY rename or merge, code and live-row inspection verified that the apparently overlapping Sales/Customer/Purchase pairs are **NOT identical duplicates** — they represent active or complementary workflows:

| Table Pair | Live Rows | Actual Purpose in Application (`models.py`, `sales_router.py`, `inventory_router.py`) | Naming Verdict |
|---|---:|---|---|
| `clients` vs `gst_customers` | `13` vs `26` | `clients` = Party Management / Sales Order customers (`invoices.client_id -> clients.id`, bank/UPI JSON, customer group). `gst_customers` = Tax/GST billing master used by GST Invoices (`14` rows in Coir Mill, `12` in SS Exports). Many names overlap (`ManiKandan`, `Anbu`, `Rasu.Semmadai`) with drifted IDs (`clients.id=10` vs `gst_customers.id=19`). | **Keep both active for now**; clarify business naming (`clients` -> `customers` / Sales Orders, `gst_customers` -> consolidated customer master in long-term roadmap only after data reconciliation). |
| `invoices` vs `gst_invoices` & `invoice_items` vs `gst_invoice_items` | `13` vs `13` | `invoices` = **Sales Orders / Sales Entries** (`date`, `client_id`, `total_amount`, `paid_amount`; `12` cols). `gst_invoices` = **Tax/GST Invoices** (`63` cols, stores `sale_id` linking directly to `invoices.id = 20..23`, invoice numbers `INV/2612/0001..`, CGST/SGST/IGST, e-way bill, IRN). `invoice_payments.invoice_type = 'gst_invoice'` and `source_order_id -> invoices.id`. | **HIGH-PRIORITY LOGICAL CLARITY ISSUE:** `invoices` is actually `sales_orders` while `gst_invoices` is the actual `sales_invoices`! Look how confusing this is in Billing & Operations: `invoice_items` holds order items while `gst_invoice_items` holds billed items. Keep existing table names or use compatibility views during any future rename (`invoices` -> `sales_orders`, `gst_invoices` -> `sales_invoices`). |
| `raw_material_purchases` vs `purchase_invoices` | `0` vs `0` | `raw_material_purchases` = Simple/legacy purchase entries (`20` cols, `handled_by_employee_id`). `purchase_invoices` + `purchase_invoice_items` = Modern itemized vendor purchase invoices (`55` cols, optional `purchase_id -> raw_material_purchases.id`, GST/freight/payment mode/account). | **Both active in `inventory_router.py`** (0 rows today because Company `100008` cleared test purchases). Clarify naming (`raw_material_purchases` = purchase orders/entries; `purchase_invoices` = billed purchase invoices). |

---

## 2. Organisation vs Organization Spelling Split

There is a systematic **US (`organization`) vs UK (`organisation`)** naming split across base tables, views, and columns:

| Category | Exact Names in Schema | Count |
|---|---|---:|
| Base table | `organizations` (PK **`organization_id`**, name **`org_name`**) | 1 |
| SQL View | `organisations` (aliases `organization_id AS id`, `org_name AS name`, `is_active` CASE `status`) | 1 |
| Columns using UK `organisation_id` | `app_configurations`, `audit_chain_heads`, `audit_logs`, `companies`, `daily_ledger_balances`, `financial_periods`, `idempotency_keys`, `in_app_notifications`, `notification_action_configs`, `period_closing_snapshots`, `period_opening_balances`, `recycle_bin_items`, `stored_media_blobs` | 13 |
| Columns using US `organization_id` | `organizations` (PK), `companies` (**DUPLICATE COLUMN** alongside `organisation_id`!), `roles`, `user_roles`, `users`, `holidays`, `notifications`, `asset_types`, `asset_lookup_fields`, `universal_assets` | 10 |

**Critical Hazard on `companies`:**
The `companies` table has **BOTH** `organization_id` (populated with `301`, `100000` on all 4 rows, FK to `organizations.organization_id`) **AND** `organisation_id` (`NULL` on all 4 live rows!). Routers frequently write `Company.organisation_id == oid` in SQL (`role_router.py`, `audit_router.py`, `dashboard_router.py`) vs `(Company.organization_id == oid) | (Company.organisation_id == oid)` (`tenant_db_manager.py`, `organisation_router.py`). Look at `role_router.py L1269` (`models.Company.organisation_id != role.organisation_id`) or `audit_router.py L62` (`models.Company.organisation_id == user_org`): **queries checking only `companies.organisation_id` fail to match live rows because only `companies.organization_id` is populated!**

**Standard Recommendation:** Pick **`organisation_id` (or `organization_id`) consistently** across all multi-org columns via a **safe two-phase additive + sync + view compatibility rollout**, NEVER dropping an active column before all routers/clients stop referencing it. (Given `organizations.organization_id` is the PK + referenced by FKs, standardizing SQL FK columns on `organization_id` or exposing unified generated/compat views while consolidating `companies.organisation_id` -> `companies.organization_id` causes zero PK churn.)

---

## 3. Primary Key & Column Convention Inconsistencies

### A. Non-`id` Primary Keys (5 Objects)
All 92 standard base tables use `id` (`INT` or `BIGINT` auto-increment). Exceptions:
- `organizations`: PK is **`organization_id`** (whereas `organisations` view exposes **`id`**!).
- `user_roles`: PK is **`user_role_id`**.
- `in_app_notification_watermarks`: PK is **`user_id`** (natural 1:1 PK).
- `alembic_version`: PK is **`version_num`** (Alembic standard).
- `organisations` (VIEW): no PK constraint.

### B. Duplicate / Redundant Columns & Naming Drift
- `companies`: both `organization_id` and `organisation_id`; both `status` (`'Active'`) and `is_active` (`1`).
- `users`, `roles`, `employees`, `clients`, `vendors`, `universal_assets`, `user_roles`: carry both `status` (varchar) and `is_active` (`tinyint(1)`); risk of partial updates making `status='Inactive'` while `is_active=1`.
- `accounts`: uses **`active`** (`tinyint(1)` instead of `is_active`, and `-1` soft-delete sentinel in `sync_router.py L1754`!).
- `gst_invoices` & `purchase_invoices`: carry `status` (`Paid`/`Unpaid`), `payment_account`, `payment_account_id`, `payment_method` alongside `invoice_payments` child ledger.
- `audit_logs` uses `user_id`/`username`, whereas `asset_maintenance_payments` uses `created_by_user_id`, `period_opening_balances` uses `updated_by`, `recycle_bin_items` uses `deleted_by_user_id`/`deleted_by_username`, `asset_type_versions` uses `published_by_user_id`.

### C. Data Type Inconsistencies (Financial Amounts & Dates)
- **Floating-point money & quantity risk:** `150` monetary/quantity columns use single-precision **`float`** (e.g., `payrolls.*`, `invoices.total_amount`, `gst_invoices.grand_total`, `wage_records.amount`, `purchase_invoices.grand_total`, `inventory_ledger.*`), `5` use **`double`** (`accounts.opening_balance`, `accounts.current_balance`, `transactions.amount`, `invoice_payments.amount`, `invoice_payments.discount_amount`), and only `10` newer governance/period columns use **`decimal(15,2)`** (`daily_ledger_balances.*`, `period_opening_balances.*`, `period_closing_snapshots.*`, `period_opening_balance_audits.*`). Single-precision `float` causes binary rounding drift on currency amounts above ~1.6 lakh!
- **String-typed dates/timestamps:** **`74` date/timestamp columns use `varchar(20..255)`** (e.g., `transactions.txn_date` `varchar(255)`, `payrolls.from_date`/`to_date`/`payment_date` `varchar(255)`, `employees.joining_date` `varchar(255)`, `gst_invoices.date` stores `dd/MM/yyyy` strings like `'1/12/2026'` while `invoices.date` stores ISO timestamps `'2026-12-01T00:00:00'`, `invoice_payments.payment_date` stores `'2026-12-04'`). This blocks native SQL date indexing, sorting, and range queries!
- **Mixed-type user IDs (`updated_by`):** `3` columns (`notification_action_configs.updated_by`, `period_opening_balances.updated_by`, `stock_adjustments.updated_by`) are `int(11)` while `period_opening_balance_audits.changed_by` is `varchar`/`int` — easy to confuse with datetime columns in regex scans, and lacks FK to `users.id`.

---

## 4. Proposed Future Standard Naming Conventions (For Phased Migration Only)

1. **Tenant Keys:** Use a single canonical org FK column name (`organization_id`, eliminating dual `companies.organisation_id`) with explicit `INDEX` + `FOREIGN KEY` to `organizations.organization_id`, and `company_id` with `INDEX` + `FOREIGN KEY` to `companies.id`.
2. **Primary Keys:** Standardize surrogate PKs to `id` (`BIGINT`/`INT` auto-increment).
3. **Money & Quantity Types:** Standardize monetary amounts to `DECIMAL(15,2)` and physical quantities/rates to `DECIMAL(15,4)` (via additive dual-column or verified conversion, preserving `double`/`float` compatibility during transition).
4. **Temporal Columns:** Standardize business dates (`DATE`) and audit timestamps (`created_at`, `updated_at` as `DATETIME`) consistently across new/refactored tables.
5. **Logical Table Clarity (Without Breaking Running Code):** Keep current names intact in Phase 1–2 migrations; only add clarifying documentation or compatibility `VIEW`s (`sales_orders` / `sales_invoices`) until backend ORM & Flutter offline SQLite sync agree on a versioned cutover.
