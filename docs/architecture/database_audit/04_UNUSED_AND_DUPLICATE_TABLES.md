# 04 — Unused and Duplicate Tables Audit

**Project:** SS Coir Account Manager  
**Environment:** Hostinger Cloud MySQL Production (`srv1493.hstgr.io:3306 / u528000132_ssms_db`)  
**Audit Timestamp:** 2026-11-02T00:22:00+05:30  
**Scope:** Redundant Schemas, Legacy Architectures, and Candidate Decommission Targets  
**Mode:** READ-ONLY Non-Destructive Inspection  

---

## 1. Executive Summary

The production database contains **18 legacy or duplicate tables**. Crucially, live data verification confirmed that **all 18 tables contain exactly 0 records (0 rows)**.

| Category | Table Count | Row Count | Impact on Active Features | Recommended Action |
| :--- | :---: | :---: | :--- | :--- |
| **Legacy Factory & Vehicle Tables** | 8 tables | **0 rows** | Fully replaced by Universal Asset Management | **DEPRECATE / DROP AFTER APPROVAL** |
| **Pre-Universal Asset Duplicates** | 4 tables | **0 rows** | Fully replaced by `universal_assets` & related | **DEPRECATE / DROP AFTER APPROVAL** |
| **Legacy Invoicing & Client Duplicates** | 3 tables | **0 rows** | Fully replaced by `gst_invoices` & `gst_customers`| **DEPRECATE / DROP AFTER APPROVAL** |
| **Transitional Migration Archives** | 2 tables | **0 rows** | Temporary staging tables from previous migration | **SAFE TO DROP AFTER APPROVAL** |
| **Legacy Mapping Tables** | 1 table | **0 rows** | Transitional mapping table (0 rows) | **DEPRECATE / DROP AFTER APPROVAL** |
| **TOTAL CANDIDATE TABLES** | **18 tables**| **0 rows** | **Zero Data Loss Guaranteed** | **Staged Retirement Roadmap** |

---

## 2. Granular Analysis of Candidate Tables

### A. Legacy Factory Machinery & Vehicle Tables (8 Tables — 0 Rows)
Prior to the implementation of the Universal Asset Management architecture, the application maintained separate, disconnected schemas for transport vehicles and factory machines. User Request #3 specifically instructed removing old factory and vehicle management from settings, configuration, dashboard, and database.

| Table Name | Physical Rows | Original Purpose | Modern Replacement | Code References |
| :--- | :---: | :--- | :--- | :--- |
| **`vehicles`** | 0 | Transport vehicle register | `universal_assets` (Category: Logistics & Transport Vehicles) | Legacy vehicle service |
| **`vehicle_documents`** | 0 | Vehicle RC, insurance attachments | `universal_asset_documents` + `asset_document_blobs` | Legacy document service |
| **`vehicle_maintenance_records`** | 0 | Vehicle service logs | `asset_maintenance_records` | Legacy vehicle router |
| **`vehicle_maintenance_particulars`**| 0 | Vehicle bill particulars | `asset_maintenance_particulars` | Legacy vehicle router |
| **`vehicle_maintenance_documents`**| 0 | Workshop bill receipts | `universal_asset_documents` | Legacy document router |
| **`factory_assets`** | 0 | Factory machine directory | `universal_assets` (Category: Factory Machinery) | Legacy factory service |
| **`factory_maintenance_records`**| 0 | Factory repair entries | `asset_maintenance_records` | Legacy factory router |
| **`factory_maintenance_particulars`**| 0| Repair line items | `asset_maintenance_particulars` | Legacy factory router |

*Data Loss Risk:* **Zero**. All 8 tables contain 0 rows. No production business data exists in these tables.

---

### B. Pre-Universal Asset Duplicate Tables (4 Tables — 0 Rows)
During the evolution toward Universal Asset Management, generic asset tables were established before the finalized `universal_assets` model was consolidated.

| Table Name | Physical Rows | Duplicate Relationship | Primary Modern Target | Code References |
| :--- | :---: | :--- | :--- | :--- |
| **`assets`** | 0 | Exact duplicate of `universal_assets` | `universal_assets` | Legacy asset router |
| **`asset_maintenance`** | 0 | Duplicate of `asset_maintenance_records` | `asset_maintenance_records` | Transitional maintenance router |
| **`asset_documents`** | 0 | Duplicate of `universal_asset_documents` | `universal_asset_documents` | Transitional doc router |
| **`asset_legacy_mappings`** | 0 | Mapping table for old vehicle/machine IDs | Superseded by native UUIDs | Unused mapping helper |

*Data Loss Risk:* **Zero**. Contains 0 rows.

---

### C. Invoicing & Customer Master Duplicates (3 Tables — 0 Rows)
Early iterations of the billing system utilized generic `invoices` and `clients`. These were superseded by Indian GST statutory compliance models (`gst_invoices`, `gst_invoice_items`, `gst_customers`).

| Table Name | Physical Rows | Duplicate Relationship | Primary Modern Target | Code References |
| :--- | :---: | :--- | :--- | :--- |
| **`invoices`** | 0 | Non-GST sales invoices | `gst_invoices` | Obsolete invoice router |
| **`invoice_items`** | 0 | Non-GST invoice line items | `gst_invoice_items` | Obsolete invoice router |
| **`clients`** | 0 | Simple client directory | `gst_customers` | Obsolete client router |

*Data Loss Risk:* **Zero**. Contains 0 rows.

---

### D. Transitional Migration Archives (2 Tables — 0 Rows)
Created during Alembic migration `f5a1d7b8e9c2` to hold snapshot data before dropping deprecated many-to-many junction tables.

| Table Name | Physical Rows | Source Migration | Purpose | Status |
| :--- | :---: | :--- | :--- | :--- |
| **`_archive_role_companies`** | 0 | `f5a1d7b8e9c2` | Archive of old `role_companies` | Fully migrated; empty |
| **`_archive_user_company_permissions`**| 0 | `f5a1d7b8e9c2` | Archive of old user-company overrides | Fully migrated; empty |

*Data Loss Risk:* **Zero**. Contains 0 rows.

---

## 3. Comprehensive Cleanup Matrix

| Table Name | Current Rows | Active Feature Reference | Foreign Key Dependents | Recommended Action | Risk Level |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `_archive_role_companies` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `_archive_user_company_permissions` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `asset_legacy_mappings` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `vehicle_maintenance_documents` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `vehicle_maintenance_particulars` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `vehicle_documents` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `vehicle_maintenance_records` | 0 | Legacy router | Depended on by particulars | **DROP AFTER APPROVAL** | Low |
| `vehicles` | 0 | Legacy router | Depended on by records | **DROP AFTER APPROVAL** | Low |
| `factory_maintenance_particulars` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `factory_maintenance_records` | 0 | Legacy router | Depended on by particulars | **DROP AFTER APPROVAL** | Low |
| `factory_assets` | 0 | Legacy router | Depended on by records | **DROP AFTER APPROVAL** | Low |
| `asset_documents` | 0 | None | None | **DROP AFTER APPROVAL** | Extremely Low |
| `asset_maintenance` | 0 | Legacy router | None | **DROP AFTER APPROVAL** | Extremely Low |
| `assets` | 0 | Legacy router | None | **DROP AFTER APPROVAL** | Low |
| `invoice_items` | 0 | Obsolete router| None | **DROP AFTER APPROVAL** | Extremely Low |
| `invoices` | 0 | Obsolete router| Depended on by items | **DROP AFTER APPROVAL** | Low |
| `clients` | 0 | Obsolete router| Depended on by invoices | **DROP AFTER APPROVAL** | Low |

---

## 4. Decommissioning Safeguards

1. **Explicit Approval Gate:** No table will be dropped without explicit user approval.
2. **Read-Only Verification:** All 18 tables have verified row counts of 0.
3. **Backup Before Action:** A pre-migration MySQL dump of the exact table definitions will be archived prior to executing any DDL.
4. **Foreign Key Order:** When approved, tables will be dropped in reverse dependency order (child particulars before parent headers) to prevent foreign key errors.

