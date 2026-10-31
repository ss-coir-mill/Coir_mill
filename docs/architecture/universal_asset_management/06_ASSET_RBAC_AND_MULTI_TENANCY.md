# RBAC & Multi-Tenancy Architecture for Universal Assets

> **Audit & Design Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect & Application Security Auditor  
> **Implementation Files:** `backend/rbac.py`, `backend/permission_registry.py`, `frontend/lib/providers/company_provider.dart`  
> **Core Directive:** Integrate with existing 236 Master Permissions catalog. Follow Deny-by-Default and multi-tenant isolation rules.

---

## 1. Multi-Tenant Isolation & Anti-ID Spoofing Rules

In a multi-tenant manufacturing enterprise, tenant boundary integrity is paramount. A user logged into *Company A (SS Coir Mill)* must never be able to inspect, edit, or delete an asset belonging to *Company B (Sri Sakthi Coir)* simply by changing an `asset_id` in an API call or query.

```mermaid
flowchart TD
    Req["Incoming API Request: GET/PUT/DELETE /assets/{asset_id}"] --> Auth["auth.get_current_user (Extract User & JWT)"]
    Auth --> CompDep["auth.get_current_company_id (Resolves Active Company ID)"]
    CompDep --> RBAC["require_permission('assets', 'read/update/delete')"]
    RBAC -- Denied --> D403["HTTP 403 Forbidden: Missing Permission"]
    RBAC -- Granted --> Query["SQLAlchemy Query: filter(assets.id == asset_id)"]
    Query --> Check{"assets.company_id == current_company_id?"}
    Check -- Yes --> Exec["Execute Asset Operation & Return Data"]
    Check -- No (Different Tenant) --> D404["HTTP 404 Not Found: Asset does not exist (Prevents Tenant Probing)"]
```

### Security Safeguards:
1. **Double Filter Invariant:** Every backend database query on `assets`, `asset_maintenance`, `asset_documents`, and `asset_field_values` includes `company_id == current_company.id`.
2. **Generic 404 for Cross-Tenant Probing:** If a user attempts to access an `asset_id` belonging to another company, the API returns `HTTP 404 Not Found` rather than `403 Forbidden`. This prevents attackers from enumerating valid asset IDs across rival tenants.
3. **SuperAdmin Fast-Path:** Only verified SuperAdmins (`user.is_global_admin == True` or `user.username == 'admin'`) can inspect assets across all tenants.

---

## 2. Universal Asset Management Permissions Catalog

To integrate with `backend/permission_registry.py`, 15 standard permissions are registered in the master catalog:

| Permission Code | Plain-English Name | Action | Scope | Description |
| :--- | :--- | :--- | :--- | :--- |
| `assets.view` | View Assets Registry | `read` | `company` | Inspect registered asset lists, specifications, locations, and statuses. |
| `assets.create` | Register New Asset | `create` | `company` | Register new assets, configure initial values, and assign custodial employees. |
| `assets.edit` | Edit Asset Information | `update` | `company` | Modify asset specifications, model numbers, locations, and operational status. |
| `assets.delete` | Delete Asset Record | `delete` | `company` | Decommission or permanently remove assets from the company register. |
| `assets.details.view`| View Asset Comprehensive Profile | `read` | `company` | Access complete technical profile, maintenance logs, and financial history. |
| `assets.documents.manage` | Manage Asset Documents | `manage` | `company` | Upload, download, and delete RC, insurance, warranty, and invoice files. |
| `assets.maintenance.view` | View Maintenance Records | `read` | `company` | Browse service logs, breakdown history, and upcoming maintenance schedules. |
| `assets.maintenance.create` | Log Service & Maintenance | `create` | `company` | Record completed or scheduled maintenance batches, costs, and replaced parts. |
| `assets.maintenance.edit` | Modify Maintenance Record | `update` | `company` | Update service dates, particular costs, invoices, or service notes. |
| `assets.maintenance.delete` | Delete Maintenance Log | `delete` | `company` | Remove erroneous maintenance records and reverse associated financial debits. |
| `assets.types.manage` | Manage Asset Types | `configure`| `organisation`| Create and manage custom asset categories (Vehicle, Machine, Electrical, IT). |
| `assets.sections.configure` | Configure Form Sections | `configure`| `organisation`| Define layout sections and field groupings for dynamic asset forms. |
| `assets.fields.configure` | Configure Dynamic Fields | `configure`| `organisation`| Add, reorder, or toggle custom typed fields and dropdown options. |
| `assets.reports.view` | View Asset Reports | `read` | `company` | Access Asset Register, Maintenance Overdue, and Cost Breakdown reports. |
| `assets.reports.export` | Export Asset Reports | `export` | `company` | Export printable PDFs and Excel/CSV spreadsheets of asset reports. |

---

## 3. Four Scope Levels Enforcement Matrix

| Administrative Tier | `assets.view` & `details.view` | `assets.create` / `edit` / `delete` | `assets.maintenance.*` | `assets.types.manage` & `fields.configure` | `assets.reports.*` |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **System** (`system`) | Universal access across all organizations and companies. | Allowed across any tenant. | Full universal access. | Manages System-level Predefined Templates. | Universal access & export. |
| **Organisation** (`organisation`) | Access across all companies under parent organization. | Allowed across all companies under parent organization. | Full access within organization companies. | Configures Organization-wide custom types and standard fields. | Organization consolidated reports. |
| **Company** (`company`) | Restricted to assigned `company_id`. | Restricted to assigned `company_id`. | Restricted to assigned `company_id`. | Can customize field active toggles and add company-specific fields. | Company-level reports & export. |
| **Read Only** (`read_only` / `viewer`)| Allowed (within company). | **STRICTLY PROHIBITED (403 Forbidden)** | Prohibited from mutations (`create`, `edit`, `delete`). | **PROHIBITED** | View allowed; export subject to `reports.export`. |

---

## 4. Frontend UI Gating Architecture

In the Flutter client, permissions are evaluated using `CompanyProvider.hasPermission(module, action)`:

```dart
// 1. Navigation Drawer Gating
if (company.hasPermission('assets', 'view'))
  _buildDrawerItem(
    icon: Icons.precision_manufacturing,
    label: "Assets & Maintenance",
    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UniversalAssetHomeScreen())),
  );

// 2. Action Button Gating (Add Asset FAB)
floatingActionButton: company.hasPermission('assets', 'create')
    ? FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text("Add Asset"),
        onPressed: () => _openAddAssetDialog(context),
      )
    : null,

// 3. Maintenance Record Gating
trailing: company.hasPermission('assets.maintenance', 'create')
    ? IconButton(
        icon: const Icon(Icons.build),
        tooltip: "Log Service",
        onPressed: () => _openLogServiceDialog(asset),
      )
    : null,
```

### Screen Protection via `CustomScaffold`:
Every asset screen wraps its contents in `CustomScaffold`:
```dart
return CustomScaffold(
  title: "Asset Register",
  requiredModule: "assets",
  requiredAction: "view",
  body: _buildAssetList(),
);
```
If the user lacks `assets.view`, `CustomScaffold` automatically intercepts rendering and displays `AccessDeniedScreen`.

