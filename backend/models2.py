from sqlalchemy import Column, Integer, String, Float, Boolean, ForeignKey
from database import Base

class AssetExpensePart(Base):
    __tablename__ = 'asset_expense_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_id = Column(Integer)
    category = Column(String)
    spare_part = Column(String)
    custom_part_name = Column(String)
    unit = Column(String)
    quantity = Column(Float)
    unit_price = Column(Float)
    total_cost = Column(Float)
    created_at = Column(String)

class AssetMaintenancePart(Base):
    __tablename__ = 'asset_maintenance_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer)
    category = Column(String)
    spare_part = Column(String)
    custom_part_name = Column(String)
    unit = Column(String)
    quantity = Column(Float)
    unit_price = Column(Float)
    total_cost = Column(Float)
    created_at = Column(String)

class AssetDocument(Base):
    __tablename__ = 'asset_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    document_type = Column(String)
    file_path = Column(String)
    file_name = Column(String)
    description = Column(String)
    upload_date = Column(String)
    created_at = Column(String)

class Transaction(Base):
    __tablename__ = 'transactions'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    txn_date = Column(String)
    txn_type = Column(String)
    module = Column(String)
    category = Column(String)
    subcategory = Column(String)
    detail = Column(String)
    amount = Column(Float)
    payment_account = Column(String)
    related_record_id = Column(Integer)
    reference = Column(String)
    description = Column(String)
    attachment_path = Column(String)
    source_module = Column(String)
    source_section = Column(String)
    source_record_id = Column(Integer)
    source_transaction_type = Column(String)
    created_at = Column(String)
    updated_at = Column(String)

class Account(Base):
    __tablename__ = 'accounts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String)
    type = Column(String)
    opening_balance = Column(Float)
    current_balance = Column(Float)
    active = Column(Integer)
    created_at = Column(String)
    updated_at = Column(String)

class InventoryLedger(Base):
    __tablename__ = 'inventory_ledger'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    date = Column(String)
    item_id = Column(Integer)
    item_type = Column(String)
    transaction_type = Column(String)
    quantity = Column(Float)
    source_module = Column(String)
    source_record_id = Column(Integer)
    notes = Column(String)
    created_at = Column(String)

class JobType(Base):
    __tablename__ = 'job_types'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String)

class JobWorkEntrie(Base):
    __tablename__ = 'job_work_entries'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    job_type = Column(String)
    price_per_unit = Column(Float)
    quantity = Column(Float)
    total_amount = Column(Float)
    date = Column(String)
    employee_ids = Column(String)
    employee_names = Column(String)
    share_per_employee = Column(Float)

class GstCustomer(Base):
    __tablename__ = 'gst_customers'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name_board = Column(String)
    gstin = Column(String)
    state = Column(String)
    address = Column(String)
    contact_person = Column(String)
    phone = Column(String)

class GstInvoice(Base):
    __tablename__ = 'gst_invoices'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    sale_id = Column(Integer)
    invoice_no = Column(String)
    date = Column(String)
    customer_id = Column(Integer)
    customer_snapshot = Column(String)
    weight = Column(Float)
    weight_adj = Column(Float)
    total_weight = Column(Float)
    loading_charges = Column(Float)
    freight_charges = Column(Float)
    freight_paid_by = Column(String)
    vehicle_no = Column(String)
    lr_no = Column(String)
    transporter = Column(String)
    gst_rate = Column(Float)
    is_inter_state = Column(Integer)
    subtotal = Column(Float)
    taxable_amount = Column(Float)
    cgst_amount = Column(Float)
    sgst_amount = Column(Float)
    igst_amount = Column(Float)
    round_off = Column(Float)
    grand_total = Column(Float)
    remarks = Column(String)
    bank_details = Column(String)
    created_at = Column(String)

class GstInvoiceItem(Base):
    __tablename__ = 'gst_invoice_items'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    invoice_id = Column(Integer)
    s_no = Column(Integer)
    description = Column(String)
    hsn = Column(String)
    qty = Column(Float)
    rate = Column(Float)
    amount = Column(Float)

class VehicleDocument(Base):
    __tablename__ = 'vehicle_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    vehicle_id = Column(Integer)
    document_type = Column(String)
    provider = Column(String)
    document_number = Column(String)
    effective_date = Column(String)
    expiry_date = Column(String)
    status = Column(String)
    comments = Column(String)
    file_path = Column(String)
    file_name = Column(String)
    created_at = Column(String)

class VehicleMaintenanceRecord(Base):
    __tablename__ = 'vehicle_maintenance_records'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    vehicle_id = Column(Integer)
    maintenance_date = Column(String)
    total_amount = Column(Float)
    paid_amount = Column(Float)
    unpaid_amount = Column(Float)
    payment_account = Column(String)
    payment_account_type = Column(String)
    status = Column(String)
    created_at = Column(String)

class VehicleMaintenanceParticular(Base):
    __tablename__ = 'vehicle_maintenance_particulars'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer)
    type = Column(String)
    particular = Column(String)
    description = Column(String)
    amount = Column(Float)

class VehicleMaintenanceDocument(Base):
    __tablename__ = 'vehicle_maintenance_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer)
    file_path = Column(String)
    file_name = Column(String)
    upload_date = Column(String)

class Asset(Base):
    __tablename__ = 'assets'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_type = Column(String)
    asset_code = Column(String)
    name = Column(String)
    description = Column(String)
    company = Column(String)
    model = Column(String)
    purchase_date = Column(String)
    purchase_cost = Column(Float)
    location = Column(String)
    status = Column(String)
    created_at = Column(String)
    updated_at = Column(String)

class Vehicle(Base):
    __tablename__ = 'vehicles'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    vehicle_number = Column(String)
    vehicle_name = Column(String)
    vehicle_type = Column(String)
    current_km = Column(Float)
    driver = Column(String)
    insurance_expiry = Column(String)
    fc_expiry = Column(String)
    pollution_expiry = Column(String)
    notes = Column(String)

class FactoryMaintenanceRecord(Base):
    __tablename__ = 'factory_maintenance_records'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    factory_asset_id = Column(Integer)
    maintenance_date = Column(String)
    payment_account = Column(String)
    payment_account_type = Column(String)
    other_description = Column(String)
    other_amount = Column(Float)
    total_amount = Column(Float)
    status = Column(String)
    created_at = Column(String)

class FactoryMaintenanceParticular(Base):
    __tablename__ = 'factory_maintenance_particulars'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    record_id = Column(Integer)
    type = Column(String)
    particular = Column(String)
    unit = Column(String)
    count = Column(Float)
    amount = Column(Float)

class FactoryAsset(Base):
    __tablename__ = 'factory_assets'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    asset_number = Column(String)
    asset_type = Column(String)
    particulars = Column(String)
    serial_number = Column(String)
    installation_date = Column(String)
    current_hours = Column(Float)
    notes = Column(String)

class AssetExpense(Base):
    __tablename__ = 'asset_expenses'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    expense_date = Column(String)
    expense_type = Column(String)
    description = Column(String)
    parts_cost = Column(Float)
    labour_cost = Column(Float)
    other_cost = Column(Float)
    other_cost_desc = Column(String)
    amount = Column(Float)
    vendor = Column(String)
    bill_number = Column(String)
    payment_method = Column(String)
    bill_photo_path = Column(String)
    spare_part_category = Column(String)
    spare_part_name = Column(String)
    custom_spare_part_name = Column(String)
    quantity = Column(Float)
    unit_price = Column(Float)
    notes = Column(String)
    created_at = Column(String)
    updated_at = Column(String)

class AssetMaintenance(Base):
    __tablename__ = 'asset_maintenance'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    maintenance_date = Column(String)
    maintenance_type = Column(String)
    description = Column(String)
    parts_cost = Column(Float)
    labour_cost = Column(Float)
    cost = Column(Float)
    vendor = Column(String)
    bill_number = Column(String)
    spare_part_category = Column(String)
    spare_part_name = Column(String)
    custom_spare_part_name = Column(String)
    quantity = Column(Float)
    unit_price = Column(Float)
    invoice_photo_path = Column(String)
    next_due_date = Column(String)
    next_due_km = Column(Float)
    next_due_hours = Column(Float)
    status = Column(String)
    notes = Column(String)
    paid_amount = Column(Float, default=0.0)
    unpaid_amount = Column(Float, default=0.0)
    payment_account = Column(String)
    payment_account_type = Column(String)
    created_at = Column(String)
    updated_at = Column(String)

class ExpenseType(Base):
    __tablename__ = 'expense_types'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String)
    description = Column(String)
    active = Column(Integer)
    display_order = Column(Integer)
    created_at = Column(String)
    updated_at = Column(String)

class Expense(Base):
    __tablename__ = 'expenses'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_number = Column(String)
    asset_type = Column(String)
    asset_id = Column(Integer)
    expense_type_id = Column(Integer)
    expense_date = Column(String)
    expense_time = Column(String)
    status = Column(String)
    description = Column(String)
    vendor_id = Column(Integer)
    invoice_number = Column(String)
    invoice_date = Column(String)
    po_number = Column(String)
    work_order_number = Column(String)
    remarks = Column(String)
    base_cost = Column(Float)
    labour_cost = Column(Float)
    service_charges = Column(Float)
    transportation_cost = Column(Float)
    other_charges = Column(Float)
    other_details = Column(String)
    subtotal = Column(Float)
    discount = Column(Float)
    taxable_amount = Column(Float)
    tax_amount = Column(Float)
    total_amount = Column(Float)
    paid_amount = Column(Float)
    pending_amount = Column(Float)
    payment_status = Column(String)
    created_at = Column(String)
    updated_at = Column(String)

class ExpenseCostField(Base):
    __tablename__ = 'expense_cost_fields'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String)
    description = Column(String)
    field_type = Column(String)
    calculation_type = Column(String)
    active = Column(Integer)
    required = Column(Integer)
    display_order = Column(Integer)

class ExpenseCostItem(Base):
    __tablename__ = 'expense_cost_items'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_id = Column(Integer)
    cost_field_id = Column(Integer)
    value = Column(String)
    calculation_type = Column(String)

class ExpenseAttachment(Base):
    __tablename__ = 'expense_attachments'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_id = Column(Integer)
    file_name = Column(String)
    file_path = Column(String)
    file_type = Column(String)
    uploaded_at = Column(String)

class SparePartCategorie(Base):
    __tablename__ = 'spare_part_categories'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String)
    asset_type = Column(String)
    vehicle_type = Column(String)
    machine_type = Column(String)
    status = Column(String)
    created_at = Column(String)
    updated_at = Column(String)

class SparePart(Base):
    __tablename__ = 'spare_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    category_id = Column(Integer)
    name = Column(String)
    asset_type = Column(String)
    vehicle_type = Column(String)
    machine_type = Column(String)
    status = Column(String)
    created_at = Column(String)
    updated_at = Column(String)

