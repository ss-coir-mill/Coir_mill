# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 06. Database Schema & ER Diagrams

---

### 1. Database Table Inventory (48 Models)

The backend ORM defines **48 active database models** in [`backend/models.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py). The client SQLite database mirrors these in 46 domain tables plus local operational tables (`deleted_records`).

#### Domain 1: Multi-Tenancy & User Management
| Table Name | Model Class | Primary Key | Foreign Keys | Columns & Types | Offline Sync |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `companies` | `Company` | `id` (Int) | None | `name` (Str unique), `created_at` (DateTime) | System |
| `company_users` | `CompanyUser` | `id` (Int) | `company_id -> companies.id`<br/>`user_id -> users.id` | `role` (Str: Admin, Manager, User) | System |
| `users` | `User` | `id` (Int) | `company_id -> companies.id` | `username` (Str unique), `hashed_password` (Str), `designation` (Str), `phone` (Str), `role` (Str), `offline_id` (Str) | Yes |
| `company_profile` | `CompanyProfile` | `id` (Int) | `company_id -> companies.id` | `company_name` (Str), `address` (Str), `phone` (Str), `gst` (Str), `email` (Str), `owner` (Str), `logo_filename` (Str), `offline_id` (Str) | Yes |

#### Domain 2: Product Taxonomy & Production
| Table Name | Model Class | Primary Key | Foreign Keys | Columns & Types | Offline Sync |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `product_types` | `ProductType` | `id` (Int) | `company_id -> companies.id` | `name` (Str unique), `offline_id` (Str) | Yes |
| `products` | `Product` | `id` (Int) | `company_id -> companies.id`<br/>`type_id -> product_types.id` | `name` (Str unique), `primary_unit` (Str), `secondary_unit` (Str), `conversion_factor` (Float), `stock_primary` (Float), `stock_secondary` (Float), `offline_id` (Str) | Yes |
| `ratio_configs` | `RatioConfig` | `id` (Int) | `company_id -> companies.id`<br/>`product_id -> products.id`<br/>`raw_material_product_id -> products.id` | `fg_qty` (Float), `fg_unit_type` (Str), `rm_qty` (Float), `rm_unit_type` (Str), `notes` (Str), `offline_id` (Str) | Yes |
| `unit_configs` | `UnitConfig` | `id` (Int) | `company_id -> companies.id` | `entity_name` (Str), `primary_unit` (Str), `secondary_unit` (Str), `conversion_factor` (Float), `offline_id` (Str) | Yes |
| `product_entries` | `ProductEntry` | `id` (Int) | `company_id -> companies.id`<br/>`product_id -> products.id`<br/>`handled_by_employee_id -> employees.id` | `quantity_entered` (Float), `unit_type` (Str), `quantity_primary_produced` (Float), `date` (DateTime), `offline_id` (Str) | Yes |
| `inventory_ledger` | `InventoryLedger` | `id` (Int) | `company_id -> companies.id` | `date` (Str), `item_id` (Int), `item_type` (Str), `transaction_type` (Str), `quantity_in` (Float), `quantity_out` (Float), `balance` (Float), `offline_id` (Str) | Yes |

#### Domain 3: Procurement & Sales
| Table Name | Model Class | Primary Key | Foreign Keys | Columns & Types | Offline Sync |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `vendors` | `Vendor` | `id` (Int) | `company_id -> companies.id` | `name` (Str), `contact_person` (Str), `phone` (Str), `address` (Str), `gstin` (Str), `state` (Str), `bank_accounts` (Str), `offline_id` (Str) | Yes |
| `raw_material_purchases` | `RawMaterialPurchase` | `id` (Int) | `company_id -> companies.id`<br/>`product_id -> products.id`<br/>`handled_by_employee_id -> employees.id`<br/>`vendor_id -> vendors.id` | `quantity_primary` (Float), `quantity_secondary` (Float), `unit_type` (Str), `price_per_unit` (Float), `cost` (Float), `paid_amount` (Float), `discount` (Float), `payment_status` (Str), `payment_date` (Str), `payment_account` (Str), `offline_id` (Str) | Yes |
| `clients` | `Client` | `id` (Int) | `company_id -> companies.id` | `name` (Str), `contact_person` (Str), `phone` (Str), `address` (Str), `gstin` (Str), `state` (Str), `bank_accounts` (Str), `offline_id` (Str) | Yes |
| `invoices` | `Invoice` | `id` (Int) | `company_id -> companies.id`<br/>`client_id -> clients.id` | `date` (DateTime), `total_amount` (Float), `paid_amount` (Float), `discount` (Float), `payment_status` (Str), `payment_date` (Str), `payment_account` (Str), `additional_notes` (Str), `offline_id` (Str) | Yes |
| `invoice_items` | `InvoiceItem` | `id` (Int) | `company_id -> companies.id`<br/>`invoice_id -> invoices.id`<br/>`product_id -> products.id` | `quantity` (Float), `unit_type` (Str), `price_per_unit` (Float), `cost` (Float), `offline_id` (Str) | Yes |
| `gst_customers` | `GstCustomer` | `id` (Int) | `company_id -> companies.id` | `name` (Str), `name_board` (Str), `gstin` (Str), `state` (Str), `state_code` (Str), `address` (Str), `offline_id` (Str) | Yes |
| `gst_invoices` | `GstInvoice` | `id` (Int) | `company_id -> companies.id` | `invoice_no` (Str), `date` (Str), `customer_id` (Int), `subtotal` (Float), `loading_charges` (Float), `freight_charges` (Float), `freight_paid_by` (Str), `taxable_amount` (Float), `gst_rate` (Float), `cgst` (Float), `sgst` (Float), `igst` (Float), `grand_total` (Float), `round_off` (Float), `paid_amount` (Float), `balance_amount` (Float), `payment_account` (Str), `offline_id` (Str) | Yes |
| `gst_invoice_items` | `GstInvoiceItem` | `id` (Int) | `company_id -> companies.id` | `invoice_id` (Int), `s_no` (Int), `description` (Str), `hsn` (Str), `quantity` (Float), `unit` (Str), `rate` (Float), `amount` (Float), `offline_id` (Str) | Yes |

#### Domain 4: Human Resources & Payroll
| Table Name | Model Class | Primary Key | Foreign Keys | Columns & Types | Offline Sync |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `employees` | `Employee` | `id` (Int) | `company_id -> companies.id` | `name` (Str), `designation` (Str), `phone` (Str), `address` (Str), `wage_type` (Str), `wage_rate` (Float), `permission_rate` (Float), `offline_id` (Str) | Yes |
| `job_types` | `JobType` | `id` (Int) | `company_id -> companies.id` | `name` (Str unique), `offline_id` (Str) | Yes |
| `job_work_entries` | `JobWorkEntrie` | `id` (Int) | `company_id -> companies.id` | `job_type` (Str), `price_per_unit` (Float), `quantity` (Float), `total_amount` (Float), `date` (Str), `employee_id` (Int), `offline_id` (Str) | Yes |
| `attendances` | `Attendance` | `id` (Int) | `company_id -> companies.id`<br/>`employee_id -> employees.id` | `date` (DateTime), `status` (Str), `hours_worked` (Float), `overtime_hours` (Float), `permission_hours` (Float), `permission_reason` (Str), `is_closed` (Int), `offline_id` (Str) | Yes |
| `wage_records` | `WageRecord` | `id` (Int) | `company_id -> companies.id`<br/>`employee_id -> employees.id` | `date` (DateTime), `description` (Str), `amount` (Float), `is_paid` (Boolean), `payroll_id` (Int), `offline_id` (Str) | Yes |
| `payrolls` | `Payroll` | `id` (Int) | `company_id -> companies.id`<br/>`employee_id -> employees.id` | `from_date` (Str), `to_date` (Str), `payable_hours` (Float), `payable_days` (Float), `base_wage` (Float), `gross_salary` (Float), `advance_deduction` (Float), `permission_deduction` (Float), `net_salary` (Float), `paid_amount` (Float), `balance` (Float), `status` (Str), `offline_id` (Str) | Yes |

#### Domain 5: Accounting & Ledger
| Table Name | Model Class | Primary Key | Foreign Keys | Columns & Types | Offline Sync |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `accounts` | `Account` | `id` (Int) | `company_id -> companies.id` | `name` (Str unique), `type` (Str: Bank/Cash), `opening_balance` (Float), `current_balance` (Float), `active` (Int), `extra_data` (Text), `offline_id` (Str) | Yes |
| `transactions` | `Transaction` | `id` (Int) | `company_id -> companies.id` | `txn_date` (Str), `txn_type` (Str: Credit/Debit), `module` (Str), `category` (Str), `subcategory` (Str), `detail` (Str), `amount` (Float), `payment_account` (Str), `account_id` (Int), `related_record_id` (Int), `source_module` (Str), `source_record_id` (Int), `offline_id` (Str) | Yes |
| `app_configurations` | `AppConfiguration` | `id` (Int) | `company_id -> companies.id` | `category` (Str), `name` (Str), `parent_id` (Int), `status` (Str), `extra_data` (Text), `sort_order` (Int), `offline_id` (Str) | Yes |

#### Domain 6: Asset, Vehicle & Maintenance Management
| Table Name | Model Class | Primary Key | Foreign Keys | Columns & Types | Offline Sync |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `assets` | `Asset` | `id` (Int) | `company_id -> companies.id` | `asset_type` (Str), `asset_code` (Str), `name` (Str), `description` (Str), `offline_id` (Str) | Yes |
| `vehicles` | `Vehicle` | `id` (Int) | `company_id -> companies.id` | `asset_id` (Int), `vehicle_number` (Str), `vehicle_name` (Str), `vehicle_type` (Str), `offline_id` (Str) | Yes |
| `vehicle_documents` | `VehicleDocument` | `id` (Int) | `company_id -> companies.id` | `vehicle_id` (Int), `document_type` (Str), `provider` (Str), `document_number` (Str), `valid_from` (Str), `valid_to` (Str), `file_path` (Str), `offline_id` (Str) | Yes |
| `vehicle_maintenance_records` | `VehicleMaintenanceRecord` | `id` (Int) | `company_id -> companies.id` | `vehicle_id` (Int), `maintenance_date` (Str), `total_amount` (Float), `paid_amount` (Float), `payment_account` (Str), `offline_id` (Str) | Yes |
| `vehicle_maintenance_particulars` | `VehicleMaintenanceParticular` | `id` (Int) | `company_id -> companies.id` | `maintenance_id` (Int), `type` (Str), `particular` (Str), `amount` (Float), `offline_id` (Str) | Yes |
| `vehicle_maintenance_documents` | `VehicleMaintenanceDocument` | `id` (Int) | `company_id -> companies.id` | `maintenance_id` (Int), `file_path` (Str), `file_name` (Str), `upload_date` (Str), `offline_id` (Str) | Yes |
| `factory_assets` | `FactoryAsset` | `id` (Int) | `company_id -> companies.id` | `asset_id` (Int), `asset_number` (Str), `asset_type` (Str), `particulars` (Str), `status` (Str), `offline_id` (Str) | Yes |
| `factory_maintenance_records` | `FactoryMaintenanceRecord` | `id` (Int) | `company_id -> companies.id` | `factory_asset_id` (Int), `maintenance_date` (Str), `total_cost` (Float), `payment_account` (Str), `offline_id` (Str) | Yes |
| `factory_maintenance_particulars` | `FactoryMaintenanceParticular` | `id` (Int) | `company_id -> companies.id` | `record_id` (Int), `type` (Str), `particular` (Str), `amount` (Float), `offline_id` (Str) | Yes |
| `asset_expenses` | `AssetExpense` | `id` (Int) | `company_id -> companies.id` | `asset_id` (Int), `expense_date` (Str), `expense_type` (Str), `total_amount` (Float), `payment_account` (Str), `offline_id` (Str) | Yes |
| `asset_expense_parts` | `AssetExpensePart` | `id` (Int) | `company_id -> companies.id` | `expense_id` (Int), `spare_part` (Str), `quantity` (Float), `unit_price` (Float), `total_cost` (Float), `offline_id` (Str) | Yes |
| `asset_maintenance` | `AssetMaintenance` | `id` (Int) | `company_id -> companies.id` | `asset_id` (Int), `maintenance_date` (Str), `maintenance_type` (Str), `total_cost` (Float), `payment_account` (Str), `offline_id` (Str) | Yes |
| `asset_maintenance_parts` | `AssetMaintenancePart` | `id` (Int) | `company_id -> companies.id` | `maintenance_id` (Int), `spare_part` (Str), `quantity` (Float), `total_cost` (Float), `offline_id` (Str) | Yes |
| `asset_documents` | `AssetDocument` | `id` (Int) | `company_id -> companies.id` | `asset_id` (Int), `document_type` (Str), `file_path` (Str), `file_name` (Str), `offline_id` (Str) | Yes |
| `expense_types` | `ExpenseType` | `id` (Int) | `company_id -> companies.id` | `name` (Str), `description` (Str), `active` (Int), `offline_id` (Str) | Yes |
| `expense_cost_fields` | `ExpenseCostField` | `id` (Int) | `company_id -> companies.id` | `name` (Str), `field_type` (Str), `calculation_type` (Str), `offline_id` (Str) | Yes |
| `expenses` | `Expense` | `id` (Int) | `company_id -> companies.id` | `expense_number` (Str), `asset_id` (Int), `amount` (Float), `payment_account` (Str), `offline_id` (Str) | Yes |
| `expense_cost_items` | `ExpenseCostItem` | `id` (Int) | `company_id -> companies.id` | `expense_id` (Int), `cost_field_id` (Int), `value` (Float), `offline_id` (Str) | Yes |
| `expense_attachments` | `ExpenseAttachment` | `id` (Int) | `company_id -> companies.id` | `expense_id` (Int), `file_name` (Str), `file_path` (Str), `file_type` (Str), `offline_id` (Str) | Yes |
| `spare_part_categories` | `SparePartCategorie` | `id` (Int) | `company_id -> companies.id` | `name` (Str), `asset_type` (Str), `vehicle_type` (Str), `machine_type` (Str), `offline_id` (Str) | Yes |
| `spare_parts` | `SparePart` | `id` (Int) | `company_id -> companies.id` | `category_id` (Int), `name` (Str), `cost_per_unit` (Float), `stock_quantity` (Float), `offline_id` (Str) | Yes |

---

### 2. Domain ER Diagrams

#### Diagram 1: Procurement, Production & Inventory ER

```mermaid
erDiagram
    COMPANIES ||--o{ VENDORS : owns
    COMPANIES ||--o{ PRODUCTS : owns
    COMPANIES ||--o{ PRODUCT_TYPES : owns
    COMPANIES ||--o{ RATIO_CONFIGS : owns
    
    PRODUCT_TYPES ||--o{ PRODUCTS : categorizes
    VENDORS ||--o{ RAW_MATERIAL_PURCHASES : supplies
    PRODUCTS ||--o{ RAW_MATERIAL_PURCHASES : purchased_as
    
    PRODUCTS ||--o{ RATIO_CONFIGS : finished_good
    PRODUCTS ||--o{ RATIO_CONFIGS : raw_material
    
    PRODUCTS ||--o{ PRODUCT_ENTRIES : produced
    PRODUCTS ||--o{ INVENTORY_LEDGER : audits
    
    RAW_MATERIAL_PURCHASES {
        int id PK
        int vendor_id FK
        int product_id FK
        float quantity_primary
        float cost
        float paid_amount
        string payment_status
        string payment_account
    }

    PRODUCT_ENTRIES {
        int id PK
        int product_id FK
        float quantity_entered
        float quantity_primary_produced
        datetime date
    }

    INVENTORY_LEDGER {
        int id PK
        int item_id FK
        string transaction_type
        float quantity_in
        float quantity_out
        float balance
    }
```

---

#### Diagram 2: Commercial Sales & GST Invoicing ER

```mermaid
erDiagram
    COMPANIES ||--o{ CLIENTS : owns
    COMPANIES ||--o{ INVOICES : owns
    COMPANIES ||--o{ GST_CUSTOMERS : owns
    COMPANIES ||--o{ GST_INVOICES : owns

    CLIENTS ||--o{ INVOICES : billed_to
    INVOICES ||--o{ INVOICE_ITEMS : contains
    GST_CUSTOMERS ||--o{ GST_INVOICES : customer
    GST_INVOICES ||--o{ GST_INVOICE_ITEMS : line_items

    GST_INVOICES {
        int id PK
        string invoice_no UK
        int customer_id FK
        float subtotal
        float loading_charges
        float freight_charges
        float taxable_amount
        float gst_amount
        float cgst
        float sgst
        float igst
        float grand_total
        float paid_amount
        string payment_account
    }

    GST_INVOICE_ITEMS {
        int id PK
        int invoice_id FK
        string description
        string hsn
        float quantity
        float rate
        float amount
    }
```

---

#### Diagram 3: Human Resources, Attendance & Payroll ER

```mermaid
erDiagram
    COMPANIES ||--o{ EMPLOYEES : employs
    EMPLOYEES ||--o{ ATTENDANCES : logs
    EMPLOYEES ||--o{ WAGE_RECORDS : advances_and_wages
    EMPLOYEES ||--o{ PAYROLLS : receives
    EMPLOYEES ||--o{ JOB_WORK_ENTRIES : performs

    EMPLOYEES {
        int id PK
        string name
        string designation
        string wage_type
        float wage_rate
        float permission_rate
    }

    ATTENDANCES {
        int id PK
        int employee_id FK
        datetime date
        string status
        float hours_worked
        float overtime_hours
        float permission_hours
    }

    PAYROLLS {
        int id PK
        int employee_id FK
        string from_date
        string to_date
        float payable_days
        float base_wage
        float gross_salary
        float advance_deduction
        float permission_deduction
        float net_salary
        float paid_amount
        float balance
        string status
    }
```

---

#### Diagram 4: Financial Ledger & Accounts ER

```mermaid
erDiagram
    COMPANIES ||--o{ ACCOUNTS : owns
    COMPANIES ||--o{ TRANSACTIONS : logs
    ACCOUNTS ||--o{ TRANSACTIONS : maintains

    ACCOUNTS {
        int id PK
        string name UK
        string type
        float opening_balance
        float current_balance
        text extra_data
        int active
    }

    TRANSACTIONS {
        int id PK
        string txn_date
        string txn_type
        string module
        string category
        float amount
        string payment_account
        int account_id FK
        int related_record_id
        string source_module
        int source_record_id
    }
```
