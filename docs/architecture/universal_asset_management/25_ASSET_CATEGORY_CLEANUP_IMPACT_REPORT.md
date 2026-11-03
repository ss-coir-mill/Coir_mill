# Universal Asset Management – Category Cleanup & UI Replacement Impact Report
**Document ID:** 25_ASSET_CATEGORY_CLEANUP_IMPACT_REPORT  
**Author:** Software Architecture & Engineering Team  
**Date:** November 3, 2026  
**Status:** DRAFT / PENDING APPROVAL GATE  
**Target Environment:** Hostinger Cloud MySQL Production (`u528000132_ssms_db`) & FastAPI / Flutter Client

---

## Executive Summary

This report documents the comprehensive **READ-ONLY production database audit**, **backup creation and integrity verification**, **deletion dependency analysis**, and **UI replacement architecture** for the Universal Asset Management module.

A planned cleanup has been requested to remove obsolete auto-seeded default categories (96 company-scoped duplicate categories across 12 tenant companies), the test organization categories (including `Test Org Category` and `Heavy Earth Movers`), and replace the legacy configuration and asset management UI with a modern category-driven, organization-first architecture.

### Key Audit Findings:
1. **Zero Operational Asset Data at Risk**:
   The production database currently contains **0 operational assets** (`universal_assets`, `vehicles`, `factory_assets`, `assets`), **0 uploaded documents** (`asset_documents`, `universal_asset_documents`, `asset_document_blobs`), **0 maintenance records**, and **0 asset expenses**. No live operational business records will be affected or deleted.
2. **Configuration Clutter Identified**:
   - `asset_types`: **98 rows** total (96 legacy company-scoped duplicates, 2 organization categories: `Test Org Category` [ID 98] and `Heavy Earth Movers` [ID 104]).
   - `asset_sections`: **277 rows** (275 legacy sections, 1 for ID 98, 1 for ID 104).
   - `asset_field_definitions`: **1,346 rows** (1,344 legacy field definitions, 1 for ID 98, 1 for ID 104).
   - `asset_document_requirements`: **3 rows** (1 for ID 98, 2 for ID 104).
   - `asset_type_versions`: **3 rows** (2 for ID 98, 1 for ID 104).
3. **Reusable Default Field Library**:
   - `asset_lookup_fields`: **94 rows** across 13 industry standards. **STRICTLY PRESERVED**.
4. **Verified Production Backup**:
   - Consistent transactional snapshot created and verified:  
     `c:\work\SampleApps\ssms_account_manager\backups\prod_backup_asset_mgmt_20261103_103401.sql` (612.02 KB, 32 tables, 100% row match).

---

## 1. Identified Category & Configuration Tables & Record Counts

| Table Name | Current Count | Classification | Purpose & Dependency Role |
|---|---|---|---|
| `asset_types` | 98 | **DELETE CANDIDATE** (98) | Stores asset categories. 96 are old auto-seeded company-scoped duplicates; 2 are test org categories (IDs 98, 104). |
| `asset_type_versions` | 3 | **DELETE CANDIDATE** (3) | Version snapshots (JSON schema) of categories. IDs 6, 7 (for ID 98) and ID 8 (for ID 104). |
| `asset_sections` | 277 | **DELETE CANDIDATE** (277) | Form layout sections attached to categories. Inherited FK to `asset_types`. |
| `asset_field_definitions` | 1,346 | **DELETE CANDIDATE** (1,346) | Field definitions attached to categories/sections. |
| `asset_document_requirements` | 3 | **DELETE CANDIDATE** (3) | Compliance document rules attached to categories (IDs 11, 12, 13). |
| `asset_lookup_fields` | 94 | **PRESERVE** (94) | **Central Reusable Field Library**. Defines the 94 industry fields available to all categories. |
| `universal_assets` | 0 | **PRESERVE** (0) | Universal asset registry. Currently empty. |
| `asset_field_values` | 0 | **PRESERVE** (0) | EAV dynamic field values for assets. Currently empty. |
| `universal_asset_documents` | 0 | **PRESERVE** (0) | Asset document instances. Currently empty. |
| `asset_documents` | 0 | **PRESERVE** (0) | Legacy document metadata table. Currently empty. |
| `asset_document_blobs` | 0 | **PRESERVE** (0) | Binary document blob chunks. Currently empty. |
| `asset_document_notifications`| 0 | **PRESERVE** (0) | Expiry alert notifications queue. Currently empty. |
| `asset_maintenance_records` | 0 | **PRESERVE** (0) | Maintenance tickets and logs. Currently empty. |
| `asset_maintenance_payments`| 0 | **PRESERVE** (0) | Maintenance financial vouchers. Currently empty. |
| `asset_expenses` | 0 | **PRESERVE** (0) | Operational asset expenses. Currently empty. |
| `vehicles` | 0 | **PRESERVE** (0) | Legacy vehicle table. Currently empty. |
| `factory_assets` | 0 | **PRESERVE** (0) | Legacy factory machine table. Currently empty. |
| `assets` | 0 | **PRESERVE** (0) | Legacy asset master table. Currently empty. |

---

## 2. Specific Investigation: Heavy Earth Movers (ID 104)

Audit details for the recently created unified workflow category:

- **Entity Record**:
  - `id`: 104
  - `name`: `"Heavy Earth Movers"`
  - `code`: `"HEAVY_EARTH_MOVERS"`
  - `scope`: `"organization"`
  - `organization_id`: `1031` (SS Group of Companies)
  - `company_id`: `NULL`
  - `category`: `"Machinery"`
  - `icon`: `"precision_manufacturing"`
  - `current_version`: 1
  - `is_active`: 1
  - `created_at`: `2026-11-03 02:56:23`
- **Category Version Records**:
  - `id`: 8 (`asset_type_id`: 104, `version_number`: 1, `published_by_user_id`: 1, `is_published`: 1)
  - `schema_snapshot_json`: Contains complete snapshot of 1 section, 1 field, and 2 document requirements.
- **Configured Sections & Fields**:
  - Section ID 281: `"General Specifications"` (`section_code`: `"general_specs"`)
  - Field ID 1356: `"Agricultural Asset Subtype"` (`field_code`: `"agri_subtype"`, `field_type`: `"dropdown"`, section: 281)
- **Document Requirements**:
  - DocReq ID 12: `"Registration Certificate (RC)"` (`code`: `registration_certificate_rc`, required: 1, alert: 30d)
  - DocReq ID 13: `"Commercial Insurance Policy"` (`code`: `commercial_insurance_policy`, required: 1, alert: 45d)
- **Associated Operational Assets**: **0** (no rows in `universal_assets` reference `asset_type_id = 104`)
- **Uploaded Documents**: **0** (no rows in `universal_asset_documents`)
- **Financial / Maintenance History**: **0** (no records in maintenance or expenses)

---

## 3. Investigation: Legacy Auto-Seeded Default Categories (IDs 1–96) & Test Org Category (ID 98)

- **Legacy Company Categories (IDs 1–96)**:
  - 8 standard templates were historically auto-seeded per company across 12 company IDs:
    - Company 1: IDs 1–8
    - Company 101: IDs 9–16
    - Company 102: IDs 17–24
    - Company 103: IDs 25–32
    - Company 201: IDs 33–40
    - Company 202: IDs 41–48
    - Company 301: IDs 49–56
    - Company 302: IDs 57–64
    - Company 1031: IDs 65–72
    - Company 1032: IDs 73–80
    - Company 8890: IDs 81–88
    - Company 8891: IDs 89–96
  - Associated records:
    - 275 layout sections (approx. 2–4 sections per type).
    - 1,344 field definitions (approx. 14 fields per type).
    - 0 document requirements.
    - 0 version snapshots.
    - 0 linked assets.
- **Test Org Category (ID 98)**:
  - Created during initial testing of organization-scope categories.
  - Name: `"Test Org Category"`, Code: `"TEST_ORG_CAT"`, Org ID: 1031, Version: 3.
  - Associated records: 2 version snapshots (IDs 6, 7), 1 section (ID 279), 1 field definition (ID 1355), 1 document requirement (ID 11: `"Pollution Certificate (PUC)"`).

---

## 4. Reusable Default Field Library (`asset_lookup_fields`) – Preservation Audit

The **Default Field Library** consists of **94 system-standard fields** across 13 industrial categories:

1. `Common Asset Fields`: 25 definitions (Asset Tag, Serial Number, Purchase Cost, Salvage Value, Warranty, etc.)
2. `Logistics & Transport Vehicles`: 11 definitions (Chassis Number, Engine Number, Seating Capacity, Fuel Type, etc.)
3. `Electronics, IT & Surveillance`: 11 definitions (MAC Address, IP Address, OS, Storage, RAM, etc.)
4. `Pipelines, Pumps & Utility Networks`: 9 definitions (Pipe Material, Flow Rate, Pressure Rating, Pump Type, etc.)
5. `Factory & Manufacturing Machinery`: 6 definitions (Motor Power, Production Capacity, Voltage, RPM, etc.)
6. `Real Estate, Land & Facilities`: 5 definitions (Survey Number, Land Area, Built-up Area, Zoning, etc.)
7. `Agriculture & Coconut Plantation`: 4 definitions (Cultivar, Palm Count, Average Yield, Subtype, etc.)
8. `Electrical & Power Equipment`: 4 definitions (KVA Rating, Phase, Transformer Type, etc.)
9. `Furniture, Tools & Yard Equipment`: 3 definitions (Material, Dimensions, Condition)
10. `Safety, Fire & Security Equipment`: 4 definitions (Extinguisher Type, Inspection Agency, Coverage Area, etc.)
11. `Material Handling & Storage Equipment`: 4 definitions (Forklift Type, Load Capacity, Lift Height, etc.)
12. `Laboratory & Quality Control Equipment`: 4 definitions (Measurement Range, Accuracy, Calibration Standard, etc.)
13. `Water, Waste & Environmental Equipment`: 4 definitions (Treatment Capacity, Discharge Standard, Filter Type, etc.)

> [!IMPORTANT]
> **PRESERVATION MANDATE:** The `asset_lookup_fields` table is completely independent of individual category instances. Removing categories (`asset_types`) does **NOT** require deleting or modifying any records in `asset_lookup_fields`. All 94 library definitions will remain intact.

---

## 5. Foreign Key & Logical Dependency Relationships

The MySQL foreign key dependency graph for category cleanup is as follows:

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ ASSET_TYPES : "organization_id"
    COMPANIES ||--o{ ASSET_TYPES : "company_id"
    ASSET_TYPES ||--o{ ASSET_TYPE_VERSIONS : "asset_type_id"
    ASSET_TYPES ||--o{ ASSET_SECTIONS : "asset_type_id"
    ASSET_TYPES ||--o{ ASSET_FIELD_DEFINITIONS : "asset_type_id"
    ASSET_SECTIONS ||--o{ ASSET_FIELD_DEFINITIONS : "section_id"
    ASSET_TYPES ||--o{ ASSET_DOCUMENT_REQUIREMENTS : "asset_type_id"
    ASSET_TYPES ||--o{ UNIVERSAL_ASSETS : "asset_type_id"
    ASSET_TYPE_VERSIONS ||--o{ UNIVERSAL_ASSETS : "category_version_id"
    ASSET_FIELD_DEFINITIONS ||--o{ ASSET_FIELD_VALUES : "field_def_id"
    ASSET_DOCUMENT_REQUIREMENTS ||--o{ UNIVERSAL_ASSET_DOCUMENTS : "requirement_id"
```

### Exact Foreign Key Constraints in Production:
1. `fk_doc_req_type`: `asset_document_requirements.asset_type_id` -> `asset_types.id`
2. `asset_sections_ibfk_1`: `asset_sections.asset_type_id` -> `asset_types.id`
3. `asset_field_definitions_ibfk_1`: `asset_field_definitions.asset_type_id` -> `asset_types.id`
4. `asset_field_definitions_ibfk_2`: `asset_field_definitions.section_id` -> `asset_sections.id`
5. `fk_asset_version_type`: `asset_type_versions.asset_type_id` -> `asset_types.id`
6. `universal_assets_ibfk_3`: `universal_assets.asset_type_id` -> `asset_types.id`
7. `fk_universal_asset_category_version`: `universal_assets.category_version_id` -> `asset_type_versions.id`
8. `universal_asset_documents_ibfk_2`: `universal_asset_documents.requirement_id` -> `asset_document_requirements.id`
9. `asset_field_values_ibfk_2`: `asset_field_values.field_def_id` -> `asset_field_definitions.id`

---

## 6. Operational Impact Assessment

- **Operational Assets Affected**: **0**
- **Uploaded Documents Affected**: **0**
- **Financial & Accounting History Affected**: **0**
- **Payroll, HR, Purchase, Sales, Ledger Impact**: **None**. No ledger transactions or purchase orders reference asset configuration tables.
- **Multi-Tenant Integrity**: No company or organization records are modified.

---

## 7. Verified Backup & Restoration Procedure

### Backup Metadata
- **Storage Location**: `c:\work\SampleApps\ssms_account_manager\backups\prod_backup_asset_mgmt_20261103_103401.sql`
- **Creation Timestamp**: `2026-11-03 10:34:10`
- **File Size**: `612.02 KB` (`626,706 bytes`)
- **Tables Included (32)**:
  `asset_document_blobs`, `asset_document_notifications`, `asset_document_requirements`, `asset_documents`, `asset_expense_parts`, `asset_expenses`, `asset_field_definitions`, `asset_field_values`, `asset_legacy_mappings`, `asset_lookup_fields`, `asset_maintenance`, `asset_maintenance_particulars`, `asset_maintenance_parts`, `asset_maintenance_payments`, `asset_maintenance_records`, `asset_sections`, `asset_type_versions`, `asset_types`, `assets`, `companies`, `factory_assets`, `organizations`, `permissions`, `role_permissions`, `roles`, `universal_asset_documents`, `universal_assets`, `vehicle_documents`, `vehicle_maintenance_documents`, `vehicle_maintenance_particulars`, `vehicle_maintenance_records`, `vehicles`.

### Verification Methodology
- Complete structural validation passed: All 32 `CREATE TABLE` and `DROP TABLE IF EXISTS` statements verified present.
- Data integrity verification passed: Dumped row counts match 100% against live database rows (1,346 field definitions, 277 sections, 98 types, 94 lookup fields, 3 doc requirements, 3 versions).
- Character encoding: UTF-8 / `utf8mb4`.
- Transaction safety: Wrapped with `SET FOREIGN_KEY_CHECKS = 0;`, `START TRANSACTION;`, and `COMMIT;`.

### Restoration Procedure
In the event that restoration is required:
```powershell
# Restore procedure using Hostinger MySQL connection
python -c "
import sys, pymysql
sys.path.insert(0, r'c:\work\SampleApps\ssms_account_manager\backend')
from database import SQLALCHEMY_DATABASE_URL
from urllib.parse import urlparse, unquote

p = urlparse(SQLALCHEMY_DATABASE_URL.replace('mysql+pymysql://', 'mysql://'))
conn = pymysql.connect(host=p.hostname, port=p.port or 3306, user=p.username, password=unquote(p.password), database=p.path.lstrip('/'), client_flag=pymysql.constants.CLIENT.MULTI_STATEMENTS)

with open(r'c:\work\SampleApps\ssms_account_manager\backups\prod_backup_asset_mgmt_20261103_103401.sql', 'r', encoding='utf-8') as f:
    sql = f.read()

with conn.cursor() as cur:
    cur.execute(sql)
conn.commit()
conn.close()
print('Database restored successfully from verified backup.')
"
```

---

## 8. Proposed Deletion Strategy & Strict Execution Order

To respect foreign key constraints without triggering FK violation errors, any approved deletion must execute in the following reverse-dependency order:

```mermaid
flowchart TD
    Step1["Step 1: Delete from asset_document_requirements (3 rows)"] --> Step2["Step 2: Delete from asset_field_definitions (1,346 rows)"]
    Step2 --> Step3["Step 3: Delete from asset_sections (277 rows)"]
    Step3 --> Step4["Step 4: Delete from asset_type_versions (3 rows)"]
    Step4 --> Step5["Step 5: Delete from asset_types (98 rows)"]
    Step5 --> Step6["Step 6: PRESERVE asset_lookup_fields (94 rows intact)"]
```

1. **Step 1**: Delete all rows in `asset_document_requirements` (3 rows: IDs 11, 12, 13).
2. **Step 2**: Delete all rows in `asset_field_definitions` (1,346 rows).
3. **Step 3**: Delete all rows in `asset_sections` (277 rows).
4. **Step 4**: Delete all rows in `asset_type_versions` (3 rows: IDs 6, 7, 8).
5. **Step 5**: Delete all rows in `asset_types` (98 rows).
6. **Step 6**: Validate that `asset_lookup_fields` has exactly 94 rows remaining.

---

## 9. File-Level UI Replacement Plan

### A. Asset Management Replacement (`UniversalAssetHomeScreen`)

File: [`frontend/lib/screens/assets/universal_asset_home_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/universal_asset_home_screen.dart)

Replace existing 3-tab layout (`Asset List`, `Maintenance`, `Reports`) with the modern 5-view category-driven architecture:

1. **Tab 1: Asset Overview**:
   - High-level KPIs: Total Assets, Active vs Inactive, Total Asset Valuation, Active Alerts count.
   - Category distribution cards showing asset counts by category.
2. **Tab 2: All Assets**:
   - Universal searchable/filterable asset register.
   - Filter chips by category, status, and company.
   - Direct link to `AssetFormScreen` (Register Asset).
3. **Tab 3: Asset Categories**:
   - Visual catalog of active Organization & Company categories.
   - Shows Version badge (e.g. `V1`), fields count, and document rules count.
   - Direct shortcut to `+ Create Asset Category` ([`AssetCategoryCreateScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_category_create_screen.dart)).
4. **Tab 4: Documents**:
   - Master compliance document explorer across all assets.
   - Filter by document type (RC, Insurance, FC, PUC, Warranties, etc.).
   - Status indicators (Valid, Expiring Soon, Expired, Missing).
5. **Tab 5: Expiry Monitoring**:
   - Multi-stage countdown view:
     - 🔴 **Critical** ($\le 7$ days or expired)
     - 🟠 **Warning** ($\le 30-45$ days)
     - 🟡 **Upcoming** ($\le 60$ days)
   - One-click notification trigger and renewal upload action.

### B. Asset Configuration Replacement (`AssetConfigurationScreen`)

File: [`frontend/lib/screens/config/asset_configuration_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_configuration_screen.dart)

Replace current screen with streamlined 5-tab configuration workspace:

1. **Tab 1: Categories**:
   - Organization standard and company custom categories list.
   - Actions per category:
     - **View Details**: Inspect category metadata and assigned scope.
     - **Edit Category**: Opens edit mode; saving automatically drafts a new configuration version ($V_{N+1}$) without altering historical asset records.
     - **Delete Category**: Protected by strict backend dependency check (blocks deletion if linked assets exist; otherwise purges version/section/field children).
   - Floating Action Button: Dedicated navigation to the verified full-page [`AssetCategoryCreateScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/config/asset_category_create_screen.dart).
2. **Tab 2: Form Fields**:
   - Layout section builder & drag-and-drop / sort order reordering.
   - Field property toggles: Visibility switch, Mandatory switch, and Custom Field creation inline.
3. **Tab 3: Document Requirements**:
   - Statutory compliance rules per category.
   - Set expiry tracking, mandatory flags, and alert lead times (15, 30, 45, 60, 90 days).
4. **Tab 4: Default Field Library**:
   - Central reusable repository of 94 industry fields.
   - Browse by industry category, search keywords, and add new reusable definitions to the organization library.
5. **Tab 5: Version History**:
   - Complete audit trail of category versions (`AssetTypeVersion`).
   - Inspect JSON schema snapshot diffs between versions ($V_1$, $V_2$, etc.).
   - Shows publishing user, timestamp, and change summary.

### C. Legacy Screens to Retire & Remove from Navigation

| Legacy File | Current Purpose | Recommended Action |
|---|---|---|
| [`asset_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_management_screen.dart) | Old 2-tab screen (Vehicles & Machines only) | **Deprecate / Remove**. Replaced by `UniversalAssetHomeScreen`. |
| [`vehicle_management_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/vehicle_management_screen.dart) | Standalone vehicle list | **Deprecate / Remove**. Replaced by Universal Assets filtered by category. |
| [`asset_vehicle_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_vehicle_detail_screen.dart) | Hardcoded vehicle detail view | **Deprecate / Remove**. Replaced by dynamic [`AssetDetailScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_detail_screen.dart). |
| [`asset_machine_detail_screen.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/asset_machine_detail_screen.dart) | Hardcoded machine detail view | **Deprecate / Remove**. Replaced by dynamic [`AssetDetailScreen`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/screens/assets/asset_detail_screen.dart). |

---

## 10. Risks & Mitigation Plan

| Risk | Impact | Mitigation Strategy |
|---|---|---|
| Accidental deletion of operational assets | Severe | Audited and verified: 0 rows exist in `universal_assets`, `vehicles`, `factory_assets`, `assets`. No live operational assets exist. |
| Loss of reusable field definitions | Moderate | `asset_lookup_fields` (94 rows) is explicitly marked **PRESERVE** and excluded from deletion queries. |
| Accidental destruction of tenant hierarchies | Critical | `companies` and `organizations` tables are excluded from deletion queries. Only category configuration rows are targeted. |
| Database restoration failure | Severe | Consistent backup was generated and validated for structure, foreign keys, and row counts prior to any proposed changes. |
| Flutter compile/runtime navigation breakage | Moderate | Navigation routes in `CustomScaffold` and `DashboardScreen` point to `UniversalAssetHomeScreen`, which will cleanly handle empty category lists with guided "Create Your First Category" banners. |

---

## 11. Approval Gate

> [!CAUTION]
> **GATE STATUS: PENDING EXPLICIT USER APPROVAL**  
> In accordance with safety rules, **NO DATABASE MODIFICATIONS OR DELETIONS HAVE BEEN EXECUTED**.  
> The system is currently in a 100% read-only state. Execution of the proposed deletion and UI replacement will only proceed upon receiving explicit approval.

