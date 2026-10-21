from pydantic import BaseModel
from typing import Optional, List

class AssetExpensePartBase(BaseModel):
    expense_id: Optional[int] = None
    category: Optional[str] = None
    spare_part: Optional[str] = None
    custom_part_name: Optional[str] = None
    unit: Optional[str] = None
    quantity: Optional[float] = None
    unit_price: Optional[float] = None
    total_cost: Optional[float] = None
    created_at: Optional[str] = None

class AssetExpensePart(AssetExpensePartBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class AssetMaintenancePartBase(BaseModel):
    maintenance_id: Optional[int] = None
    category: Optional[str] = None
    spare_part: Optional[str] = None
    custom_part_name: Optional[str] = None
    unit: Optional[str] = None
    quantity: Optional[float] = None
    unit_price: Optional[float] = None
    total_cost: Optional[float] = None
    created_at: Optional[str] = None

class AssetMaintenancePart(AssetMaintenancePartBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class AssetDocumentBase(BaseModel):
    asset_id: Optional[int] = None
    document_type: Optional[str] = None
    file_path: Optional[str] = None
    file_name: Optional[str] = None
    description: Optional[str] = None
    upload_date: Optional[str] = None
    created_at: Optional[str] = None

class AssetDocument(AssetDocumentBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class TransactionBase(BaseModel):
    txn_date: Optional[str] = None
    txn_type: Optional[str] = None
    module: Optional[str] = None
    category: Optional[str] = None
    subcategory: Optional[str] = None
    detail: Optional[str] = None
    amount: Optional[float] = None
    payment_account: Optional[str] = None
    related_record_id: Optional[int] = None
    reference: Optional[str] = None
    description: Optional[str] = None
    attachment_path: Optional[str] = None
    source_module: Optional[str] = None
    source_section: Optional[str] = None
    source_record_id: Optional[int] = None
    source_transaction_type: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class Transaction(TransactionBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class AccountBase(BaseModel):
    name: Optional[str] = None
    type: Optional[str] = None
    opening_balance: Optional[float] = None
    current_balance: Optional[float] = None
    active: Optional[int] = None
    extra_data: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class Account(AccountBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class InventoryLedgerBase(BaseModel):
    date: Optional[str] = None
    item_id: Optional[int] = None
    item_type: Optional[str] = None
    transaction_type: Optional[str] = None
    quantity: Optional[float] = None
    source_module: Optional[str] = None
    source_record_id: Optional[int] = None
    notes: Optional[str] = None
    created_at: Optional[str] = None

class InventoryLedger(InventoryLedgerBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class JobTypeBase(BaseModel):
    name: Optional[str] = None

class JobType(JobTypeBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class JobWorkEntrieBase(BaseModel):
    job_type: Optional[str] = None
    price_per_unit: Optional[float] = None
    quantity: Optional[float] = None
    total_amount: Optional[float] = None
    date: Optional[str] = None
    employee_ids: Optional[str] = None
    employee_names: Optional[str] = None
    share_per_employee: Optional[float] = None

class JobWorkEntrie(JobWorkEntrieBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class GstCustomerBase(BaseModel):
    name_board: Optional[str] = None
    gstin: Optional[str] = None
    state: Optional[str] = None
    address: Optional[str] = None
    contact_person: Optional[str] = None
    phone: Optional[str] = None

class GstCustomer(GstCustomerBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class GstInvoiceBase(BaseModel):
    sale_id: Optional[int] = None
    invoice_no: Optional[str] = None
    date: Optional[str] = None
    customer_id: Optional[int] = None
    customer_snapshot: Optional[str] = None
    weight: Optional[float] = None
    weight_adj: Optional[float] = None
    total_weight: Optional[float] = None
    loading_charges: Optional[float] = None
    freight_charges: Optional[float] = None
    freight_paid_by: Optional[str] = None
    vehicle_no: Optional[str] = None
    lr_no: Optional[str] = None
    transporter: Optional[str] = None
    gst_rate: Optional[float] = None
    is_inter_state: Optional[int] = None
    subtotal: Optional[float] = None
    taxable_amount: Optional[float] = None
    cgst_amount: Optional[float] = None
    sgst_amount: Optional[float] = None
    igst_amount: Optional[float] = None
    round_off: Optional[float] = None
    grand_total: Optional[float] = None
    remarks: Optional[str] = None
    bank_details: Optional[str] = None
    created_at: Optional[str] = None

class GstInvoice(GstInvoiceBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class GstInvoiceItemBase(BaseModel):
    invoice_id: Optional[int] = None
    s_no: Optional[int] = None
    description: Optional[str] = None
    hsn: Optional[str] = None
    qty: Optional[float] = None
    rate: Optional[float] = None
    amount: Optional[float] = None

class GstInvoiceItem(GstInvoiceItemBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class VehicleDocumentBase(BaseModel):
    vehicle_id: Optional[int] = None
    document_type: Optional[str] = None
    provider: Optional[str] = None
    document_number: Optional[str] = None
    effective_date: Optional[str] = None
    expiry_date: Optional[str] = None
    status: Optional[str] = None
    comments: Optional[str] = None
    file_path: Optional[str] = None
    file_name: Optional[str] = None
    created_at: Optional[str] = None

class VehicleDocument(VehicleDocumentBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class VehicleMaintenanceRecordBase(BaseModel):
    vehicle_id: Optional[int] = None
    maintenance_date: Optional[str] = None
    total_amount: Optional[float] = None
    paid_amount: Optional[float] = None
    unpaid_amount: Optional[float] = None
    payment_account: Optional[str] = None
    payment_account_type: Optional[str] = None
    status: Optional[str] = None
    created_at: Optional[str] = None

class VehicleMaintenanceRecord(VehicleMaintenanceRecordBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class VehicleMaintenanceParticularBase(BaseModel):
    maintenance_id: Optional[int] = None
    type: Optional[str] = None
    particular: Optional[str] = None
    description: Optional[str] = None
    amount: Optional[float] = None

class VehicleMaintenanceParticular(VehicleMaintenanceParticularBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class VehicleMaintenanceDocumentBase(BaseModel):
    maintenance_id: Optional[int] = None
    file_path: Optional[str] = None
    file_name: Optional[str] = None
    upload_date: Optional[str] = None

class VehicleMaintenanceDocument(VehicleMaintenanceDocumentBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class AssetBase(BaseModel):
    asset_type: Optional[str] = None
    asset_code: Optional[str] = None
    name: Optional[str] = None
    description: Optional[str] = None
    company: Optional[str] = None
    model: Optional[str] = None
    purchase_date: Optional[str] = None
    purchase_cost: Optional[float] = None
    location: Optional[str] = None
    status: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class Asset(AssetBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class VehicleBase(BaseModel):
    asset_id: Optional[int] = None
    vehicle_number: Optional[str] = None
    vehicle_name: Optional[str] = None
    vehicle_type: Optional[str] = None
    current_km: Optional[float] = None
    driver: Optional[str] = None
    fuel_type: Optional[str] = None
    insurance_expiry: Optional[str] = None
    fc_expiry: Optional[str] = None
    pollution_expiry: Optional[str] = None
    notes: Optional[str] = None

class Vehicle(VehicleBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class FactoryMaintenanceRecordBase(BaseModel):
    factory_asset_id: Optional[int] = None
    maintenance_date: Optional[str] = None
    payment_account: Optional[str] = None
    payment_account_type: Optional[str] = None
    other_description: Optional[str] = None
    other_amount: Optional[float] = None
    total_amount: Optional[float] = None
    status: Optional[str] = None
    created_at: Optional[str] = None

class FactoryMaintenanceRecord(FactoryMaintenanceRecordBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class FactoryMaintenanceParticularBase(BaseModel):
    record_id: Optional[int] = None
    type: Optional[str] = None
    particular: Optional[str] = None
    unit: Optional[str] = None
    count: Optional[float] = None
    amount: Optional[float] = None

class FactoryMaintenanceParticular(FactoryMaintenanceParticularBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class FactoryAssetBase(BaseModel):
    asset_id: Optional[int] = None
    asset_number: Optional[str] = None
    asset_type: Optional[str] = None
    particulars: Optional[str] = None
    serial_number: Optional[str] = None
    installation_date: Optional[str] = None
    current_hours: Optional[float] = None
    notes: Optional[str] = None

class FactoryAsset(FactoryAssetBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class AssetExpenseBase(BaseModel):
    asset_id: Optional[int] = None
    expense_date: Optional[str] = None
    expense_type: Optional[str] = None
    description: Optional[str] = None
    parts_cost: Optional[float] = None
    labour_cost: Optional[float] = None
    other_cost: Optional[float] = None
    other_cost_desc: Optional[str] = None
    amount: Optional[float] = None
    vendor: Optional[str] = None
    bill_number: Optional[str] = None
    payment_method: Optional[str] = None
    bill_photo_path: Optional[str] = None
    spare_part_category: Optional[str] = None
    spare_part_name: Optional[str] = None
    custom_spare_part_name: Optional[str] = None
    quantity: Optional[float] = None
    unit_price: Optional[float] = None
    notes: Optional[str] = None
    paid_amount: Optional[float] = None
    pending_amount: Optional[float] = None
    payment_status: Optional[str] = None
    payment_account: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class AssetExpense(AssetExpenseBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class AssetMaintenanceBase(BaseModel):
    asset_id: Optional[int] = None
    maintenance_date: Optional[str] = None
    maintenance_type: Optional[str] = None
    description: Optional[str] = None
    parts_cost: Optional[float] = None
    labour_cost: Optional[float] = None
    cost: Optional[float] = None
    vendor: Optional[str] = None
    bill_number: Optional[str] = None
    spare_part_category: Optional[str] = None
    spare_part_name: Optional[str] = None
    custom_spare_part_name: Optional[str] = None
    quantity: Optional[float] = None
    unit_price: Optional[float] = None
    invoice_photo_path: Optional[str] = None
    next_due_date: Optional[str] = None
    next_due_km: Optional[float] = None
    next_due_hours: Optional[float] = None
    status: Optional[str] = None
    notes: Optional[str] = None
    paid_amount: Optional[float] = 0.0
    unpaid_amount: Optional[float] = 0.0
    payment_account: Optional[str] = None
    payment_account_type: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class AssetMaintenance(AssetMaintenanceBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class ExpenseTypeBase(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    active: Optional[int] = None
    display_order: Optional[int] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class ExpenseType(ExpenseTypeBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class ExpenseBase(BaseModel):
    expense_number: Optional[str] = None
    asset_type: Optional[str] = None
    asset_id: Optional[int] = None
    expense_type_id: Optional[int] = None
    expense_date: Optional[str] = None
    expense_time: Optional[str] = None
    status: Optional[str] = None
    description: Optional[str] = None
    vendor_id: Optional[int] = None
    invoice_number: Optional[str] = None
    invoice_date: Optional[str] = None
    po_number: Optional[str] = None
    work_order_number: Optional[str] = None
    remarks: Optional[str] = None
    base_cost: Optional[float] = None
    labour_cost: Optional[float] = None
    service_charges: Optional[float] = None
    transportation_cost: Optional[float] = None
    other_charges: Optional[float] = None
    other_details: Optional[str] = None
    subtotal: Optional[float] = None
    discount: Optional[float] = None
    taxable_amount: Optional[float] = None
    tax_amount: Optional[float] = None
    total_amount: Optional[float] = None
    paid_amount: Optional[float] = None
    pending_amount: Optional[float] = None
    payment_status: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class Expense(ExpenseBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class ExpenseCostFieldBase(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    field_type: Optional[str] = None
    calculation_type: Optional[str] = None
    active: Optional[int] = None
    required: Optional[int] = None
    display_order: Optional[int] = None

class ExpenseCostField(ExpenseCostFieldBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class ExpenseCostItemBase(BaseModel):
    expense_id: Optional[int] = None
    cost_field_id: Optional[int] = None
    value: Optional[str] = None
    calculation_type: Optional[str] = None

class ExpenseCostItem(ExpenseCostItemBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class ExpenseAttachmentBase(BaseModel):
    expense_id: Optional[int] = None
    file_name: Optional[str] = None
    file_path: Optional[str] = None
    file_type: Optional[str] = None
    uploaded_at: Optional[str] = None

class ExpenseAttachment(ExpenseAttachmentBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class SparePartCategorieBase(BaseModel):
    name: Optional[str] = None
    asset_type: Optional[str] = None
    vehicle_type: Optional[str] = None
    machine_type: Optional[str] = None
    status: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class SparePartCategorie(SparePartCategorieBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

class SparePartBase(BaseModel):
    category_id: Optional[int] = None
    name: Optional[str] = None
    asset_type: Optional[str] = None
    vehicle_type: Optional[str] = None
    machine_type: Optional[str] = None
    status: Optional[str] = None
    created_at: Optional[str] = None
    updated_at: Optional[str] = None

class SparePart(SparePartBase):
    id: int
    company_id: int
    class Config:
        from_attributes = True

