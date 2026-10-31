# Flutter & FastAPI Implementation Plan – Universal Asset Management

> **Audit & Design Date:** October 31, 2026  
> **Auditor Role:** Senior Flutter Architect & FastAPI Backend Architect  
> **Target Scope:** Blueprint for New Screens, Widgets, Services, API Endpoints, and Pydantic Schemas  
> **Directive:** Planning and architectural design ONLY. Do not implement code yet.

---

## 1. Proposed Flutter Screen Architecture

The new Universal Asset Management module replaces fragmented screens with a unified, cohesive navigation structure:

```mermaid
graph TD
    Nav["Sidebar: Assets & Maintenance (assets.view)"] --> Hub["UniversalAssetHomeScreen\n(Tabbed Controller)"]
    
    Hub --> Tab1["1. Add Assets List Tab (AssetListTab)\n- Filter by Asset Type, Status, Date\n- Asset Cards & Summary KPIs\n- Add Asset FAB"]
    Hub --> Tab2["2. Assets Maintenance Tab (AssetMaintenanceTab)\n- Scheduled, Completed, Overdue Tabs\n- Line-item Particulars Preview\n- Log Service Action"]
    Hub --> Tab3["3. Asset Reports Tab (AssetReportsTab)\n- Asset Register, Cost Analysis\n- Overdue Reminders, Document Audits\n- Export to PDF / Excel"]

    Tab1 --> Form["AssetFormScreen (Add/Edit)\n- Dynamic Section Renderer\n- Dynamic Typed Field Validations\n- Photo & Document Attachment"]
    Tab1 --> Detail["AssetDetailScreen\n- Complete Technical Profile\n- Maintenance & Expense History\n- Document Gallery Preview"]

    Tab2 --> MForm["MaintenanceFormDialog\n- Particulars Itemizer\n- Spare Parts Catalog Dropdown\n- Payment Account & CTE Integration"]
    Tab2 --> MDetail["MaintenanceDetailScreen\n- Line-item Breakdown\n- Workshop Invoice Preview\n- Linked Ledger Transaction"]

    ConfigNav["Settings & Config → Asset Configuration"] --> Config["AssetConfigurationScreen\n(5 Tabs: Types, Sections, Fields, Maint Fields, Templates)"]
```

---

## 2. Screen Component Specifications

| Screen / Widget | File Location | Primary Purpose | State Management | Required Permissions | API Endpoints |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `UniversalAssetHomeScreen` | `screens/assets/universal_asset_home_screen.dart` | Main scaffold hosting the 3 operational tabs: Assets List, Maintenance, Reports. | Ephemeral `TabController` | `assets.view` | None |
| `AssetListTab` | `screens/assets/tabs/asset_list_tab.dart` | Searchable asset registry with category filters, status chips, and pagination. | `ChangeNotifier` / Provider | `assets.view` | `GET /assets` |
| `AssetFormScreen` | `screens/assets/asset_form_screen.dart` | Dynamic asset creation/editing form rendering sections and custom typed fields. | Form State + `SchemaCache` | `assets.create` / `assets.edit` | `GET /asset-types/{id}/schema`, `POST /assets`, `PUT /assets/{id}` |
| `AssetDetailScreen` | `screens/assets/asset_detail_screen.dart` | Full profile: specs, maintenance logs, operational expenses, documents. | FutureBuilder / Ephemeral | `assets.details.view` | `GET /assets/{id}/details` |
| `AssetMaintenanceTab` | `screens/assets/tabs/asset_maintenance_tab.dart` | Servicing hub with Scheduled, Completed, and Overdue tracking. | Ephemeral State | `assets.maintenance.view` | `GET /asset-maintenance` |
| `MaintenanceFormDialog` | `screens/assets/dialogs/maintenance_form_dialog.dart` | Log repairs, line-item particulars, spare parts, and payment account debit. | `GlobalKey<FormState>` | `assets.maintenance.create` | `POST /asset-maintenance`, `GET /spare-parts` |
| `MaintenanceDetailScreen` | `screens/assets/maintenance_detail_screen.dart` | Inspect workshop bill, particular costs, and linked ledger transaction. | FutureBuilder | `assets.maintenance.view` | `GET /asset-maintenance/{id}` |
| `AssetReportsTab` | `screens/assets/tabs/asset_reports_tab.dart` | Executive reports: Asset Register, Maintenance Overdue, Total Cost of Ownership. | Ephemeral State | `assets.reports.view` | `GET /asset-reports/*` |
| `AssetConfigurationScreen`| `screens/admin/asset_configuration_screen.dart` | Administrative setup for Types, Sections, Dynamic Fields, and Templates. | Provider | `assets.fields.configure` | `GET/POST /asset-types`, `GET/POST /asset-fields` |

---

## 3. Proposed FastAPI Backend Endpoint Inventory

All new asset endpoints will be encapsulated in a dedicated backend router: `backend/routers/asset_router.py`.

| HTTP Method | Endpoint Path | Function Name | Purpose | Request Body Schema | Response Schema | Required Permission |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `GET` | `/assets` | `list_assets` | Query company assets with filters (type, status, search) | Query Params | `List[AssetSummaryOut]` | `assets.view` |
| `POST` | `/assets` | `create_asset` | Register new physical asset with dynamic field values | `AssetCreateIn` | `AssetDetailOut` | `assets.create` |
| `GET` | `/assets/{asset_id}` | `get_asset_detail` | Fetch complete asset profile with custom field values | None | `AssetDetailOut` | `assets.details.view` |
| `PUT` | `/assets/{asset_id}` | `update_asset` | Update core specifications and custom field values | `AssetUpdateIn` | `AssetDetailOut` | `assets.edit` |
| `DELETE`| `/assets/{asset_id}` | `delete_asset` | Soft-delete / decommission asset record | None | `MessageOut` | `assets.delete` |
| `POST` | `/assets/{asset_id}/documents` | `attach_document` | Attach RC, insurance, or contract file to asset | `AssetDocumentIn` | `AssetDocumentOut` | `assets.documents.manage` |
| `DELETE`| `/assets/{asset_id}/documents/{doc_id}` | `delete_document` | Remove attached document | None | `MessageOut` | `assets.documents.manage` |
| `GET` | `/asset-maintenance` | `list_maintenance` | List service records filtered by asset, status, date | Query Params | `List[MaintenanceSummaryOut]`| `assets.maintenance.view` |
| `POST` | `/asset-maintenance` | `create_maintenance` | Record servicing, line-item particulars & post transaction | `MaintenanceCreateIn` | `MaintenanceDetailOut` | `assets.maintenance.create` |
| `GET` | `/asset-maintenance/{id}` | `get_maintenance` | Fetch itemized service record & particulars | None | `MaintenanceDetailOut` | `assets.maintenance.view` |
| `PUT` | `/asset-maintenance/{id}` | `update_maintenance` | Edit maintenance particulars & synchronize ledger | `MaintenanceUpdateIn` | `MaintenanceDetailOut` | `assets.maintenance.edit` |
| `DELETE`| `/asset-maintenance/{id}` | `delete_maintenance` | Remove maintenance log & reverse financial debit | None | `MessageOut` | `assets.maintenance.delete` |
| `GET` | `/asset-types` | `list_asset_types` | List available asset categories (System + Org + Company)| Query Params | `List[AssetTypeOut]` | `assets.view` |
| `POST` | `/asset-types` | `create_asset_type` | Create custom company/org asset category | `AssetTypeCreateIn` | `AssetTypeOut` | `assets.types.manage` |
| `GET` | `/asset-types/{id}/form-schema`| `get_form_schema` | Return sections and fields for dynamic UI rendering | None | `AssetFormSchemaOut` | `assets.view` |
| `POST` | `/asset-types/{id}/fields` | `create_field_definition`| Add dynamic custom field to asset type | `FieldDefinitionIn` | `FieldDefinitionOut` | `assets.fields.configure` |
| `GET` | `/asset-reports/register` | `report_asset_register` | Generate complete multi-column asset register | Query Params | `List[AssetRegisterRowOut]` | `assets.reports.view` |
| `GET` | `/asset-reports/maintenance-overdue` | `report_overdue` | Query upcoming & overdue servicing schedules | Query Params | `List[MaintenanceOverdueOut]`| `assets.reports.view` |
| `GET` | `/asset-reports/expenses` | `report_asset_expenses` | Aggregated Total Cost of Ownership by asset type | Query Params | `AssetExpenseSummaryOut` | `assets.reports.view` |

---

## 4. Pydantic Data Contracts (Request & Response Schemas)

### A. Asset Creation Contract (`AssetCreateIn`)
```python
class DynamicFieldValueIn(BaseModel):
    field_def_id: int
    value_text: Optional[str] = None
    value_number: Optional[float] = None
    value_date: Optional[str] = None
    value_boolean: Optional[bool] = None

class AssetCreateIn(BaseModel):
    asset_type_id: int
    asset_code: str
    name: str
    description: Optional[str] = None
    model: Optional[str] = None
    serial_number: Optional[str] = None
    location: Optional[str] = None
    purchase_date: Optional[str] = None
    purchase_cost: float = 0.0
    status: str = "Active"
    assigned_to_id: Optional[int] = None
    custom_field_values: List[DynamicFieldValueIn] = []
```

### B. Maintenance Creation Contract (`MaintenanceCreateIn`)
```python
class MaintenanceParticularIn(BaseModel):
    category: str # 'Spare Part', 'Labour', 'Consumable'
    particular_name: str
    spare_part_id: Optional[int] = None
    unit: Optional[str] = None
    quantity: float = 1.0
    unit_price: float = 0.0
    total_cost: float = 0.0

class MaintenanceCreateIn(BaseModel):
    asset_id: int
    maintenance_date: str
    maintenance_type: str # 'Service', 'Repair', 'Inspection', 'Tyre Replacement'
    total_amount: float
    paid_amount: float
    unpaid_amount: float
    payment_account: str
    vendor_name: Optional[str] = None
    bill_number: Optional[str] = None
    next_due_date: Optional[str] = None
    next_due_km: Optional[float] = None
    next_due_hours: Optional[float] = None
    description: Optional[str] = None
    particulars: List[MaintenanceParticularIn] = []
    document_urls: List[str] = []
```

