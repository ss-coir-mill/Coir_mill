# Dynamic Field Configuration Design – SS Coir Account Manager

> **Audit & Design Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect & Flutter UI Architect  
> **Location:** `Dashboard → Settings & Config → Asset Configuration`  
> **Core Principle:** Non-Destructive Metadata Inheritance (System $\rightarrow$ Organisation $\rightarrow$ Company)

---

## 1. Overview & UI Navigation Placement

To ensure administrative clarity and separation of concerns, all asset metadata definitions are isolated from day-to-day operations:
- **Daily Operations:** Accessed via `Dashboard → Assets` (Add Assets List, Assets Maintenance, Asset Reports).
- **Configuration & Setup:** Located exclusively under `Dashboard → Setting & Config → Asset Configuration`.

### The 5 Asset Configuration Tabs:
1. **Asset Types:** Master catalog of categories (Vehicles, Machinery, Electrical, Electronics, Pipelines, Buildings, Furniture).
2. **Asset Sections:** Grouping blocks for form layouts (e.g. *General Information*, *Technical Specifications*, *Statutory & Compliance*, *Financial & Acquisition*).
3. **Asset Field Configuration:** Granular definition of fields per asset type and section.
4. **Maintenance Field Configuration:** Dynamic fields specific to maintenance events (e.g., *Current Odometer Reading*, *Operating Hours*, *Technician Name*).
5. **Predefined Templates:** Ready-to-use industry templates that seed standard configurations in one click.

---

## 2. Multi-Tenant Configuration Scope & Inheritance Model

```mermaid
graph TD
    System["1. System Templates (scope='system', org_id=NULL, company_id=NULL)\nStandard Vehicles, Coir Machinery, Electrical Equipment"] --> Org["2. Organisation Customization (scope='organisation', org_id=X, company_id=NULL)\nInherits System Templates; defines org-wide standards"]
    Org --> Comp["3. Company Customization (scope='company', company_id=Y)\nInherits Org/System; adds factory-specific custom fields & toggles"]
    
    Comp --> Form["4. Dynamic Form Generation in Flutter Client\nMerged Field Specification: System + Org + Company"]
```

### Safe Inheritance Rules:
1. **Inheritance without Modification:** When a Company views asset types, the system presents all System templates, plus Organisation-defined types, plus Company-specific types.
2. **Overrides & Field Toggles:** A Company cannot delete a System or Org-defined field, but it can mark it `is_active = FALSE` for its own tenant.
3. **Non-Destructive Guarantee:**
   > [!IMPORTANT]
   > Changing a field definition (e.g., marking a field inactive, reordering fields, or modifying validation rules) **NEVER deletes or modifies previously entered `asset_field_values`**. Historical data remains safely preserved in the database and is rendered in read-only audit views even if a field is deprecated.

---

## 3. Supported Field Types & Validation Specifications

The dynamic form engine supports 13 typed input controls:

| Field Type Key | UI Form Component | Database Column in `asset_field_values` | Validation & Format | Lookup / Data Source |
| :--- | :--- | :--- | :--- | :--- |
| `text` | `TextFormField` (Single line) | `value_text` | String length, alphanumeric regex | Free text |
| `number` | `TextFormField` (Integer) | `value_number` | `int.tryParse()`, min/max bounds | Numeric keypad |
| `decimal` | `TextFormField` (Decimal) | `value_number` | `double.tryParse()`, decimal precision | Decimal keypad |
| `currency` | `TextFormField` (Currency INR) | `value_number` | Non-negative double, formatted `₹ #,##,##0.00` | Financial keypad |
| `date` | Date Picker (`CalendarDatePicker`)| `value_date` | Valid ISO date `YYYY-MM-DD` | Date picker dialog |
| `dropdown` | `ContextualLookupDropdown` | `value_text` | Selected value must match active options | Links to `app_configurations` or `options_json` |
| `multi_select`| Chip multi-select dialog | `value_text` (JSON list) | At least 1 selection if `is_required` | Custom JSON options array |
| `checkbox` | `CheckboxListTile` | `value_boolean` | `true` or `false` | Boolean toggle |
| `yes_no` | Segmented Button (Yes / No) | `value_boolean` | Binary choice | Boolean toggle |
| `multiline` | `TextFormField` (3-5 lines) | `value_text` | Text area, max 1000 chars | Free text |
| `employee_lookup`| Searchable Employee Dropdown| `value_number` (holds employee ID)| Valid employee in active company | REST `/hr/employees` |
| `account_lookup` | Searchable Account Dropdown | `value_text` (holds account name) | Active cash or bank account | `accounts` table |
| `file_upload` | File/Image Picker | `value_text` (holds file URL) | Allowed extensions: `.pdf`, `.jpg`, `.png`| REST `/documents/upload` |

---

## 4. Predefined Industry Templates (Out-of-the-Box)

The system is pre-seeded with standardized templates tailored for manufacturing and logistics:

### A. Template: Logistics Vehicle (`VEHICLE`)
- **Section 1: General & Identification**
  - Registration Number (`text`, Required, Unique)
  - Vehicle Type (`dropdown`, Lookup: `Vehicle Type`, e.g. Lorry, Tractor, Pickup)
  - Vehicle Name / Make (`text`, e.g. Ashok Leyland, Tata)
  - Fuel Type (`dropdown`, Options: Diesel, Petrol, CNG, Electric)
- **Section 2: Operational Specs**
  - Current Odometer Reading (`number`, KM)
  - Assigned Driver (`employee_lookup`)
- **Section 3: Statutory & Compliance (Automated Reminders)**
  - Fitness Certificate (FC) Expiry (`date`, Required)
  - Insurance Expiry (`date`, Required)
  - Pollution Certificate Expiry (`date`)
  - Road Tax Expiry (`date`)

### B. Template: Coir Manufacturing Machinery (`MACHINERY`)
- **Section 1: Machine Identification**
  - Asset Number (`text`, Required, Unique, e.g. `MC-001`)
  - Machine Category (`dropdown`, Lookup: `Machine Category`, e.g. De-fibering, Bale Press, Decorticator, Curler)
  - Machine Name (`text`)
  - Serial Number (`text`)
- **Section 2: Engineering & Power Specs**
  - Motor Horsepower (`decimal`, HP)
  - Phase & Voltage (`text`, e.g. 3-Phase 415V)
  - Installation Date (`date`)
  - Physical Location / Shed (`text`, e.g. Shed A, Line 2)

### C. Template: Electrical Equipment (`ELECTRICAL`)
- **Section 1: Identification**
  - Asset Code (`text`, Required, e.g. `EL-01`)
  - Category (`dropdown`, Transformer, Generator, Control Panel, Capacitor Bank)
- **Section 2: Capacity & Ratings**
  - Rated Capacity (kVA / kW) (`decimal`)
  - Last Inspection Date (`date`)
  - Next Inspection Due Date (`date`)

---

## 5. Dynamic Form Generation Flow in Flutter

```mermaid
sequenceDiagram
    autonumber
    participant UI as AddAssetScreen
    participant API as FastAPI Backend (/asset-types/{id}/form-schema)
    participant Cache as Metadata Memory Cache
    participant Renderer as DynamicFormRenderer

    UI->>API: GET /asset-types/1/form-schema (Company context)
    API-->>UI: FormSchema: [Sections, FieldDefinitions, LookupOptions]
    UI->>Cache: Cache schema for active session
    loop For each Section in FormSchema
        UI->>Renderer: Render ExpansionTile(Section.name)
        loop For each Field in Section.fields
            Renderer->>Renderer: Build typed Widget (TextFormField, DatePicker, Dropdown...)
            Renderer->>Renderer: Attach FormFieldValidator(field.validation_regex, field.is_required)
        end
    end
    UI->>UI: User Fills Form & Clicks Save
    UI->>API: POST /assets (core_fields, custom_field_values: [{field_def_id, value}])
    API-->>UI: Asset Created Successfully
```

