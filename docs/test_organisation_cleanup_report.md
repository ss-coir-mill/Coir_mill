# Test Organisation Dependency & Cleanup Proposal Report

**Snapshot Analyzed:** `c:\ssms\database_audit_20261230\table_data\*.csv` (`2026-12-30T05:29:29Z`) & live verification at `2026-12-30T07:19:22Z`  
**Execution Status:** **NO DELETIONS EXECUTED** — Pending explicit user approval at Phase 5 Checkpoint.

---

## 1. Critical Safety Finding: ID Collisions Between Different Tables

Before analyzing any cleanup, observe a critical multi-table ID collision in live production data:

| Entity Type | ID `100008` | ID `100009` | Verdict |
|---|---|---|---|
| `organizations.organization_id` | `OrgA 976a2e` (`ORGA976A2E`, Test Org) | `OrgB 976a2e` (`ORGB976A2E`, Test Org) | **TEST ORGANISATIONS** |
| `companies.id` | **`SS Coir Mill`** (`SS_COIR_MILL`, `org_id=100000`) | **`SS Exports`** (`SS_EXPORTS`, `org_id=100000`) | **GENUINE PRODUCTION COMPANIES — DO NOT TOUCH** |

> [!CAUTION]
> Child tables use `company_id = 100008` (`SS Coir Mill`) and `company_id = 100009` (`SS Exports`). Deleting across child tables by guessing ID `100008` or `100009` without distinguishing `organization_id`/`organisation_id` vs `company_id` would destroy production accounting, payroll, attendance, and invoices! Only **explicit primary-key / foreign-key scoped deletes** verified below may be used.

---

## 2. Inventory of Organisations in Production DB (5 Rows)

| `organization_id` | `org_name` | `code` | `founder_name` | Created (UTC) | Associated Companies | Classification |
|---:|---|---|---|---|---|---|
| `100000` | **SS Group** | `SSCG` | `Saravanan Ganesan` | `2026-11-27T13:37:32` | `100008` (`SS Coir Mill`), `100009` (`SS Exports`) | **GENUINE PRODUCTION — KEEP 100%** |
| `301` | `Granular Test Org` | `GTO` | `NULL` | `2026-12-15T09:55:05` | `301` (`Granular Co 1`), `302` (`Granular Co 2`) | **TEST ORG — REMOVE ON APPROVAL** |
| `100008` | `OrgA 976a2e` | `ORGA976A2E` | `F1` | `2026-12-15T05:40:24` | *(None)* | **TEST ORG — REMOVE ON APPROVAL** |
| `100009` | `OrgB 976a2e` | `ORGB976A2E` | `F2` | `2026-12-15T05:40:24` | *(None)* | **TEST ORG — REMOVE ON APPROVAL** |
| `100015` | `OrgC f33ee0` | `ORGCF33EE0` | `F3` | `2026-12-15T05:41:53` | *(None)* | **TEST ORG — REMOVE ON APPROVAL** |

---

## 3. Complete Dependency Tree for the 4 Test Organisations

A full scan across all `96` base tables confirmed **ZERO rows** in any operational/financial/HR/inventory/asset/document/media table (`transactions`, `accounts`, `employees`, `attendances`, `wage_records`, `payrolls`, `clients`, `gst_customers`, `invoices`, `gst_invoices`, `vendors`, `other_parties`, `products`, `inventory_ledger`, `universal_assets`, `stored_media_blobs`, `recycle_bin_items`, `in_app_notifications`, `financial_periods`, `period_opening_balances`) belong to orgs `301`, `100008`, `100009`, `100015` or companies `301`, `302`.

All test-org footprint exists solely in RBAC, config, and audit tables, in two distinct tiers:

### Tier A — Safe Core Test Entities & Child Config/RBAC Rows (47 Rows Total Across 6 Tables)

Delete in strict **child-to-parent** order:

1. **`app_configurations` (15 rows)** — `company_id = 301` (`id`s `21550`–`21559` Payment Modes seeded `2026-12-15T10:05:13`, and `21583`–`21587` Employee Types seeded `2026-12-29T06:39:58`).
   - *Verified zero overlap:* All `170` SS Coir Mill (`100008`: `134`) and SS Exports (`100009`: `36`) rows + `6` system rows (`company_id IS NULL`) remain untouched.
2. **`user_roles` (5 rows)** — `user_role_id IN (103369, 103370, 103371, 103372, 103373)` (`company_id = 301`, linked to users `1000061, 1000063..1000066` and roles `100122, 100123, 100124, 100126`).
3. **`role_permissions` (2 rows)** — `role_id IN (100123, 100124)` (`1` row each for `Granular Payroll View Role` and `Granular Ledger View Role` in Org `301`).
   - *Note:* Role `100119` (`ROLE_SYS_UNASSIGNED`, `organization_id IS NULL`, `is_system_role = 0`, created `2026-12-15T09:55:06`, `187` `role_permissions` rows) was also created during the `granular_*` test setup on `2026-12-15T09:55:06`, with `0` assigned users — listed separately in **Tier C** for explicit confirmation.
4. **`users` (7 rows)** — `id IN (1000060, 1000061, 1000062, 1000063, 1000064, 1000065, 1000066)` (`granular_sys_admin`, `granular_org_admin`, `granular_co_user`, `granular_sales_user`, `granular_payroll_user`, `granular_ledger_user`, `granular_empty_user`, all `organization_id = 301`, `company_id = 301`, created `2026-12-15T09:55:08..14`).
   - *Verified:* Even `1000060` (`is_global_admin = 1`) is explicitly scoped to `organization_id = 301`, `company_id = 301`, has `0` audit logs and `0` created business records. Wait: confirm `audit_logs.user_id` check showed `631` and `632` HAVE `user_id = 1000060` (`username = 'granular_sys_admin'`). Because `audit_logs` has no FK to `users`, those logs either stay intact (historical) or move to Tier B.
5. **`roles` (7 rows)** — `id IN (100120, 100121, 100122, 100123, 100124, 100125, 100126)` (all `organization_id = 301`, `ROLE_ORG_UNASSIGNED` .. `ROLE_EMPTY_ZERO_PERMS`).
6. **`companies` (2 rows)** — `id IN (301, 302)` (`Granular Co 1`, `Granular Co 2`, `organization_id = 301`).
7. **`organizations` (4 rows)** — `organization_id IN (301, 100008, 100009, 100015)` (`Granular Test Org`, `OrgA 976a2e`, `OrgB 976a2e`, `OrgC f33ee0`).

---

### Tier B — Test Artifacts in `audit_logs` (Requires Explicit Decision: Archive/Purge vs Preserve Append-Only)

Full analysis of all `866` rows in `audit_logs`:
- **742 rows**: `organisation_id = 100000` (SS Group production records — **KEEP**).
- **24 rows**: `organisation_id IS NULL` for genuine `SS Coir Mill` (`100008`: `15` transaction + `4` purchase_invoices deletes) and `admin`/`saravanan` genuine role operations (`5` rows: `314, 315, 318, 319, 340`) (**KEEP**).
- **3 rows** directly referencing the 4 live test orgs/companies (`id IN (588, 631, 632)`):
  - `588`: `organisation_id = 100015`, `CREATE_ORGANISATION` `OrgC f33ee0`
  - `631, 632`: `company_id = 301`, `granular_sys_admin` updating `1000061`
- **70 rows** with **orphaned `organisation_id`s** (`100002`..`100102`, none exist in `organizations`) from `2026-12-15`–`2026-12-20` automated RBAC test runs.
- **27 rows** (`organisation_id IS NULL`, `entity_type = 'app_configuration'`, `action = 'UPDATE_GLOBAL_FORMAT_SETTINGS'`) switching EUR `dd-MM-yyyy` and back during the same automated test runs (`2026-12-15`–`2026-12-20`: IDs `587, 592, 594, 602, 604, 610, 612, 617, 619, 628, 630, 636, 638, 643, 645, 650, 652, 657, 659, 664, 666, 675, 677, 803, 805, 869, 871`).

**Recommendation:** Because `audit_logs` is an append-only compliance history (`SHA-256` hash-chain design), recommend **preserving** or **archiving to a separate cold archive table/JSON** rather than deleting `audit_logs` unless you explicitly approve purging the `100` test-artifact `audit_logs` rows (`3 + 70 + 27`).

---

### Tier C — Ambiguous / Shared-Org Test Entities (Hold Unless Explicitly Confirmed)

These sit outside org `301`/`100008`/`100009`/`100015` and therefore **MUST NOT be deleted automatically**:

1. **`users` IDs `1000028` (`test_company_staff`) & `1000029` (`test_read_only_user`):**
   - Created `2026-12-14T07:08:25` and `07:08:35`.
   - Linked to **genuine `organization_id = 100000` (`SS Group`)** and **genuine `company_id = 100008` (`SS Coir Mill`)**!
   - `0` rows in `user_roles`, `0` rows in `audit_logs`, `0` transactions/records authored.
   - *Action required:* Confirm whether to deactivate (`is_active = 0`) or delete `1000028` and `1000029`.
2. **`roles` ID `100119` (`ROLE_SYS_UNASSIGNED`, `code = 'ROLE_SYS_UNASSIGNED'`, `organization_id IS NULL`) + `187` `role_permissions` rows:**
   - Created `2026-12-15T09:55:06` at the exact second `Granular Test Org` (`301`) was seeded. Has `0` users in `user_roles`.
   - *Action required:* Confirm whether to remove alongside Org `301`.
3. **Unknown non-production `app_configurations` (`company_id IS NULL`, `id = 14956` `default_locked_fields` containing `["chassis_vin_number_test"]`):** Keep the configuration key (`14956`), optionally clean only if desired via UI.

---

## 4. Shared Records Verification Summary

- Any records shared between test orgs (`301, 100008, 100009, 100015`) and `SS Group` (`100000`)? **None (0 rows).**
- Any production uploaded files or DB blobs (`uploads/`, `stored_media_blobs`, `asset_document_blobs`) belonging to test orgs? **None (0 files/blobs).**
- Production `SS Group` (`100000`), `SS Coir Mill` (`company_id=100008`), `SS Exports` (`company_id=100009`), users (`1, 1000013, 1000016, 1000017`), and all genuine operational tables remain **100% untouched**.
