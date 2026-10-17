from sqlalchemy import Column, Integer, String, Float, ForeignKey, DateTime, Boolean, Text
from sqlalchemy.orm import relationship
from database import Base
import datetime


class Company(Base):
    __tablename__ = "companies"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), unique=True, index=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)

class CompanyUser(Base):
    __tablename__ = "company_users"
    id = Column(Integer, primary_key=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id"))
    user_id = Column(Integer, ForeignKey("users.id"))
    role = Column(String(255), default="User") # Admin, Manager, User
class User(Base):
    __tablename__ = "users"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    username = Column(String(255), unique=True, index=True)
    hashed_password = Column(String(255))
    designation = Column(String(255), nullable=True)
    phone = Column(String(255), nullable=True)
    role = Column(String(255), default="User") # Admin, Manager, User

class CompanyProfile(Base):
    __tablename__ = "company_profile"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    company_name = Column(String(255))
    address = Column(String(255))
    phone = Column(String(255))
    gst = Column(String(255))
    email = Column(String(255))
    owner = Column(String(255))
    logo_filename = Column(String(255), nullable=True)

class Employee(Base):
    __tablename__ = "employees"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), index=True)
    designation = Column(String(255))
    phone = Column(String(255))
    wage_type = Column(String(255)) # Monthly, Daily, Per Unit, Hourly
    wage_rate = Column(Float, default=0.0) # Base amount
    permission_rate = Column(Float, default=0.0)
    address = Column(String(255), nullable=True)
    joining_date = Column(String(255), nullable=True)
    blood_group = Column(String(50), nullable=True)
    emergency_contact = Column(String(255), nullable=True)
    aadhaar_number = Column(String(255), nullable=True)

class UnitConfig(Base):
    __tablename__ = "unit_configs"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    entity_name = Column(String(255), unique=True) # e.g. "Coconut Husk", "Brown Fiber"
    primary_unit = Column(String(255))
    secondary_unit = Column(String(255), nullable=True)
    conversion_factor = Column(Float) # 1 primary = X secondary

class ProductType(Base):
    __tablename__ = "product_types"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), unique=True, index=True)

class RatioConfig(Base):
    __tablename__ = "ratio_configs"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"))
    raw_material_product_id = Column(Integer, ForeignKey("products.id"))
    
    fg_qty = Column(Float, default=1.0)
    fg_unit_type = Column(String(255), default="Primary")
    rm_qty = Column(Float, default=1.0)
    rm_unit_type = Column(String(255), default="Primary")
    
    # We still keep this for easy calculation in CRUD
    raw_material_qty_required = Column(Float, default=1.0) 

    product = relationship("Product", foreign_keys=[product_id])
    raw_material = relationship("Product", foreign_keys=[raw_material_product_id])

class Vendor(Base):
    __tablename__ = "vendors"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), index=True)
    contact_person = Column(String(255), nullable=True)
    phone = Column(String(255), nullable=True)
    address = Column(String(255), nullable=True)
    bank_accounts = Column(String(255), nullable=True) # JSON list
    upi_ids = Column(String(255), nullable=True) # JSON list
    gstin = Column(String(255), nullable=True)
    state = Column(String(255), nullable=True)
    vendor_group = Column(String(255), nullable=True)

class RawMaterialPurchase(Base):
    __tablename__ = "raw_material_purchases"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"), nullable=True) # Linked to product master
    quantity_primary = Column(Float) # numbers
    quantity_secondary = Column(Float, nullable=True) # load
    unit_type = Column(String(255), nullable=True) # Numbers, Load, KG, Bundle, etc.
    price_per_unit = Column(Float, default=0.0)
    handled_by_employee_id = Column(Integer, ForeignKey("employees.id"), nullable=True)
    vendor_id = Column(Integer, ForeignKey("vendors.id"), nullable=True)
    date = Column(DateTime, default=datetime.datetime.utcnow)
    supplier = Column(String(255), nullable=True) # legacy/text
    cost = Column(Float, default=0.0) # total amount
    paid_amount = Column(Float, default=0.0)
    discount = Column(Float, default=0.0)
    payment_status = Column(String(50), default="Unpaid")
    payment_date = Column(String(50), nullable=True)
    payment_account = Column(String(255), nullable=True)

    employee = relationship("Employee")
    vendor = relationship("Vendor")
    product = relationship("Product")

class Product(Base):
    __tablename__ = "products"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), unique=True)
    type_id = Column(Integer, ForeignKey("product_types.id"), nullable=True)
    primary_unit = Column(String(255))
    secondary_unit = Column(String(255), nullable=True)
    conversion_factor = Column(Float, default=1.0) # 1 Secondary = X Primary
    stock_primary = Column(Float, default=0.0)
    hsn_code = Column(String(255), nullable=True)
    gst_rate = Column(Float, default=0.0)
    default_selling_price = Column(Float, default=0.0)
    default_purchase_price = Column(Float, default=0.0)
    auto_convert = Column(Boolean, default=False)

    product_type = relationship("ProductType")

class ProductEntry(Base):
    __tablename__ = "product_entries"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"))
    quantity_entered = Column(Float)
    unit_type = Column(String(255), default="Primary") # Primary or Secondary
    quantity_primary_produced = Column(Float) # Calculated value for stock
    date = Column(DateTime, default=datetime.datetime.utcnow)
    handled_by_employee_id = Column(Integer, ForeignKey("employees.id"))

    product = relationship("Product")
    employee = relationship("Employee")

class Client(Base):
    __tablename__ = "clients"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    company_name = Column(String(255), index=True)
    contact_person = Column(String(255))
    phone = Column(String(255))
    address = Column(String(255))
    bank_accounts = Column(String(255), nullable=True) # JSON list
    upi_ids = Column(String(255), nullable=True) # JSON list
    gstin = Column(String(255), nullable=True)
    state = Column(String(255), nullable=True)
    customer_group = Column(String(255), nullable=True)

class Invoice(Base):
    __tablename__ = "invoices"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    client_id = Column(Integer, ForeignKey("clients.id"))
    date = Column(DateTime, default=datetime.datetime.utcnow)
    total_amount = Column(Float, default=0.0)
    additional_notes = Column(String(255), nullable=True)
    paid_amount = Column(Float, default=0.0)
    discount = Column(Float, default=0.0)
    payment_status = Column(String(50), default="Unpaid")
    payment_date = Column(String(50), nullable=True)
    payment_account = Column(String(255), nullable=True)

    client = relationship("Client")
    items = relationship("InvoiceItem", back_populates="invoice")

class InvoiceItem(Base):
    __tablename__ = "invoice_items"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    invoice_id = Column(Integer, ForeignKey("invoices.id"))
    product_id = Column(Integer, ForeignKey("products.id"))
    quantity = Column(Float)
    unit_type = Column(String(255), default="Primary")
    price_per_unit = Column(Float)
    amount = Column(Float)
    secondary_unit = Column(String(255), nullable=True)
    secondary_quantity = Column(Float, nullable=True)
    secondary_price_per_unit = Column(Float, nullable=True)

    invoice = relationship("Invoice", back_populates="items")
    product = relationship("Product")

class WageRecord(Base):
    __tablename__ = "wage_records"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    date = Column(DateTime, default=datetime.datetime.utcnow)
    description = Column(String(255))
    amount = Column(Float)
    is_paid = Column(Boolean, default=False)
    payroll_id = Column(Integer, default=0, nullable=True)

    employee = relationship("Employee")

class Attendance(Base):
    __tablename__ = "attendances"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    date = Column(DateTime, default=datetime.datetime.utcnow)
    status = Column(String(255), default="Present") # Present, Absent, Half Day
    hours_worked = Column(Float, default=0.0) # For hourly workers
    notes = Column(String(255), nullable=True)
    permission_hours = Column(Float, default=0.0)
    permission_reason = Column(String(255), nullable=True)
    is_closed = Column(Integer, default=0, nullable=True)

    employee = relationship("Employee")

class AppConfiguration(Base):
    __tablename__ = "app_configurations"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    category = Column(String(255), index=True) # e.g. "Wage Type", "Vehicle Type"
    name = Column(String(255))
    status = Column(String(255), default="Active") # Active, Inactive
    sort_order = Column(Integer, default=0)
    description = Column(String(255), nullable=True)
    extra_data = Column(String(255), nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow)

class Payroll(Base):
    __tablename__ = "payrolls"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    from_date = Column(String(255))
    to_date = Column(String(255))
    create_date = Column(String(255))
    wage_type = Column(String(255)) # Hourly, Daily, Monthly
    wage_rate = Column(Float, default=0.0)
    payable_hours = Column(Float, default=0.0)
    payable_days = Column(Float, default=0.0)
    base_wage = Column(Float, default=0.0)
    attendance_salary = Column(Float, default=0.0)
    jobwork_salary = Column(Float, default=0.0)
    gross_salary = Column(Float, default=0.0)
    allowances = Column(Float, default=0.0)
    deductions = Column(Float, default=0.0)
    advance_received = Column(Float, default=0.0)
    advance_deduction = Column(Float, default=0.0)
    net_salary = Column(Float, default=0.0)
    paid_amount = Column(Float, default=0.0)
    balance = Column(Float, default=0.0)
    status = Column(String(255), default="Unpaid")
    permission_hours = Column(Float, default=0.0)
    hourly_based_salary = Column(Float, default=0.0)
    permission_deduction = Column(Float, default=0.0)

    employee = relationship("Employee")




class Account(Base):
    __tablename__ = "accounts"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), unique=True, nullable=False)
    type = Column(String(255), default='Cash')
    opening_balance = Column(Float, default=0.0)
    current_balance = Column(Float, default=0.0)
    active = Column(Integer, default=1)
    extra_data = Column(Text, nullable=True)
    created_at = Column(String(255), nullable=True)
    updated_at = Column(String(255), nullable=True)

class Transaction(Base):
    __tablename__ = "transactions"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    txn_date = Column(String(255), nullable=True)
    txn_type = Column(String(255), nullable=True)
    module = Column(String(255), nullable=True)
    category = Column(String(255), nullable=True)
    subcategory = Column(String(255), nullable=True)
    detail = Column(String(255), nullable=True)
    amount = Column(Float, default=0.0)
    payment_account = Column(String(255), nullable=True)
    related_record_id = Column(Integer, nullable=True)
    reference = Column(String(255), nullable=True)
    description = Column(String(255), nullable=True)
    attachment_path = Column(String(255), nullable=True)
    source_module = Column(String(255), nullable=True)
    source_section = Column(String(255), nullable=True)
    source_record_id = Column(Integer, nullable=True)
    source_transaction_type = Column(String(255), nullable=True)
    created_at = Column(String(255), nullable=True)
    updated_at = Column(String(255), nullable=True)

class InventoryLedger(Base):
    __tablename__ = "inventory_ledger"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    date = Column(String(255), nullable=True)
    item_id = Column(Integer, nullable=True)
    item_type = Column(String(255), nullable=True)
    transaction_type = Column(String(255), nullable=True)
    quantity = Column(Float, default=0.0)
    source_module = Column(String(255), nullable=True)
    source_record_id = Column(Integer, nullable=True)
    notes = Column(String(255), nullable=True)
    created_at = Column(String(255), nullable=True)




# --- Additional Master Models ---
class AssetExpensePart(Base):
    __tablename__ = 'asset_expense_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_id = Column(Integer)
    category = Column(String(255))
    spare_part = Column(String(255))
    custom_part_name = Column(String(255))
    unit = Column(String(255))
    quantity = Column(Float)
    unit_price = Column(Float)
    total_cost = Column(Float)
    created_at = Column(String(255))

class AssetMaintenancePart(Base):
    __tablename__ = 'asset_maintenance_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer)
    category = Column(String(255))
    spare_part = Column(String(255))
    custom_part_name = Column(String(255))
    unit = Column(String(255))
    quantity = Column(Float)
    unit_price = Column(Float)
    total_cost = Column(Float)
    created_at = Column(String(255))

class AssetDocument(Base):
    __tablename__ = 'asset_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    document_type = Column(String(255))
    file_path = Column(String(255))
    file_name = Column(String(255))
    description = Column(String(255))
    upload_date = Column(String(255))
    created_at = Column(String(255))

class JobType(Base):
    __tablename__ = 'job_types'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255))

class JobWorkEntrie(Base):
    __tablename__ = 'job_work_entries'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    job_type = Column(String(255))
    price_per_unit = Column(Float)
    quantity = Column(Float)
    total_amount = Column(Float)
    date = Column(String(255))
    employee_ids = Column(String(255))
    employee_names = Column(String(255))
    share_per_employee = Column(Float)

class GstCustomer(Base):
    __tablename__ = 'gst_customers'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name_board = Column(String(255))
    gstin = Column(String(255))
    state = Column(String(255))
    address = Column(String(255))
    contact_person = Column(String(255))
    phone = Column(String(255))

class GstInvoice(Base):
    __tablename__ = 'gst_invoices'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    sale_id = Column(Integer)
    invoice_no = Column(String(255))
    date = Column(String(255))
    customer_id = Column(Integer)
    customer_snapshot = Column(String(255))
    weight = Column(Float)
    weight_adj = Column(Float)
    total_weight = Column(Float)
    loading_charges = Column(Float)
    freight_charges = Column(Float)
    freight_paid_by = Column(String(255))
    vehicle_no = Column(String(255))
    lr_no = Column(String(255))
    transporter = Column(String(255))
    gst_rate = Column(Float)
    is_inter_state = Column(Integer)
    subtotal = Column(Float)
    taxable_amount = Column(Float)
    cgst_amount = Column(Float)
    sgst_amount = Column(Float)
    igst_amount = Column(Float)
    round_off = Column(Float)
    grand_total = Column(Float)
    remarks = Column(String(255))
    bank_details = Column(String(255))
    payment_account = Column(String(255))
    payment_account_type = Column(String(100))
    payment_account_id = Column(Integer)
    payment_method = Column(String(100))
    paid_amount = Column(Float, default=0.0)
    balance_amount = Column(Float, default=0.0)
    status = Column(String(50), default='Draft')
    due_date = Column(String(50))
    place_of_supply = Column(String(255))
    reverse_charge = Column(Integer, default=0)
    irn = Column(String(255))
    ack_no = Column(String(255))
    ack_date = Column(String(50))
    qr_code = Column(Text)
    e_way_bill_no = Column(String(255))
    ship_name = Column(String(255))
    ship_address = Column(Text)
    ship_gstin = Column(String(50))
    ship_state = Column(String(100))
    ship_state_code = Column(String(10))
    ship_contact = Column(String(100))
    ship_phone = Column(String(50))
    transport_mode = Column(String(50))
    delivery_date = Column(String(50))
    payment_terms = Column(String(255))
    payment_due_date = Column(String(50))
    declaration = Column(Text)
    created_at = Column(String(255))

class GstInvoiceItem(Base):
    __tablename__ = 'gst_invoice_items'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    invoice_id = Column(Integer)
    s_no = Column(Integer)
    description = Column(String(255))
    hsn = Column(String(255))
    qty = Column(Float)
    rate = Column(Float)
    amount = Column(Float)
    unit = Column(String(50))
    discount = Column(Float, default=0.0)
    taxable_amount = Column(Float, default=0.0)
    cgst_rate = Column(Float, default=0.0)
    cgst_amount = Column(Float, default=0.0)
    sgst_rate = Column(Float, default=0.0)
    sgst_amount = Column(Float, default=0.0)
    igst_rate = Column(Float, default=0.0)
    igst_amount = Column(Float, default=0.0)
    item_total = Column(Float, default=0.0)
    unit_type = Column(String(50))
    secondary_quantity = Column(String(50))
    secondary_unit = Column(String(50))

class VehicleDocument(Base):
    __tablename__ = 'vehicle_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    vehicle_id = Column(Integer)
    document_type = Column(String(255))
    provider = Column(String(255))
    document_number = Column(String(255))
    effective_date = Column(String(255))
    expiry_date = Column(String(255))
    status = Column(String(255))
    comments = Column(String(255))
    file_path = Column(String(255))
    file_name = Column(String(255))
    created_at = Column(String(255))

class VehicleMaintenanceRecord(Base):
    __tablename__ = 'vehicle_maintenance_records'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    vehicle_id = Column(Integer)
    maintenance_date = Column(String(255))
    total_amount = Column(Float)
    paid_amount = Column(Float)
    unpaid_amount = Column(Float)
    payment_account = Column(String(255))
    payment_account_type = Column(String(255))
    status = Column(String(255))
    created_at = Column(String(255))

class VehicleMaintenanceParticular(Base):
    __tablename__ = 'vehicle_maintenance_particulars'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer)
    type = Column(String(255))
    particular = Column(String(255))
    description = Column(String(255))
    amount = Column(Float)

class VehicleMaintenanceDocument(Base):
    __tablename__ = 'vehicle_maintenance_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer)
    file_path = Column(String(255))
    file_name = Column(String(255))
    upload_date = Column(String(255))

class Asset(Base):
    __tablename__ = 'assets'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_type = Column(String(255))
    asset_code = Column(String(255))
    name = Column(String(255))
    description = Column(String(255))
    company = Column(String(255))
    model = Column(String(255))
    purchase_date = Column(String(255))
    purchase_cost = Column(Float)
    location = Column(String(255))
    status = Column(String(255))
    created_at = Column(String(255))
    updated_at = Column(String(255))

class Vehicle(Base):
    __tablename__ = 'vehicles'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    vehicle_number = Column(String(255))
    vehicle_name = Column(String(255))
    vehicle_type = Column(String(255))
    current_km = Column(Float)
    driver = Column(String(255))
    insurance_expiry = Column(String(255))
    fc_expiry = Column(String(255))
    pollution_expiry = Column(String(255))
    notes = Column(String(255))

class FactoryMaintenanceRecord(Base):
    __tablename__ = 'factory_maintenance_records'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    factory_asset_id = Column(Integer)
    maintenance_date = Column(String(255))
    payment_account = Column(String(255))
    payment_account_type = Column(String(255))
    other_description = Column(String(255))
    other_amount = Column(Float)
    total_amount = Column(Float)
    status = Column(String(255))
    created_at = Column(String(255))

class FactoryMaintenanceParticular(Base):
    __tablename__ = 'factory_maintenance_particulars'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    record_id = Column(Integer)
    type = Column(String(255))
    particular = Column(String(255))
    unit = Column(String(255))
    count = Column(Float)
    amount = Column(Float)

class FactoryAsset(Base):
    __tablename__ = 'factory_assets'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    asset_number = Column(String(255))
    asset_type = Column(String(255))
    particulars = Column(String(255))
    serial_number = Column(String(255))
    installation_date = Column(String(255))
    current_hours = Column(Float)
    notes = Column(String(255))

class AssetExpense(Base):
    __tablename__ = 'asset_expenses'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    expense_date = Column(String(255))
    expense_type = Column(String(255))
    description = Column(String(255))
    parts_cost = Column(Float)
    labour_cost = Column(Float)
    other_cost = Column(Float)
    other_cost_desc = Column(String(255))
    amount = Column(Float)
    vendor = Column(String(255))
    bill_number = Column(String(255))
    payment_method = Column(String(255))
    bill_photo_path = Column(String(255))
    spare_part_category = Column(String(255))
    spare_part_name = Column(String(255))
    custom_spare_part_name = Column(String(255))
    quantity = Column(Float)
    unit_price = Column(Float)
    notes = Column(String(255))
    created_at = Column(String(255))
    updated_at = Column(String(255))

class AssetMaintenance(Base):
    __tablename__ = 'asset_maintenance'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer)
    maintenance_date = Column(String(255))
    maintenance_type = Column(String(255))
    description = Column(String(255))
    parts_cost = Column(Float)
    labour_cost = Column(Float)
    cost = Column(Float)
    vendor = Column(String(255))
    bill_number = Column(String(255))
    spare_part_category = Column(String(255))
    spare_part_name = Column(String(255))
    custom_spare_part_name = Column(String(255))
    quantity = Column(Float)
    unit_price = Column(Float)
    invoice_photo_path = Column(String(255))
    next_due_date = Column(String(255))
    next_due_km = Column(Float)
    next_due_hours = Column(Float)
    status = Column(String(255))
    notes = Column(String(255))
    paid_amount = Column(Float, default=0.0)
    unpaid_amount = Column(Float, default=0.0)
    payment_account = Column(String(255))
    payment_account_type = Column(String(255))
    created_at = Column(String(255))
    updated_at = Column(String(255))

class ExpenseType(Base):
    __tablename__ = 'expense_types'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255))
    description = Column(String(255))
    active = Column(Integer)
    display_order = Column(Integer)
    created_at = Column(String(255))
    updated_at = Column(String(255))

class Expense(Base):
    __tablename__ = 'expenses'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_number = Column(String(255))
    asset_type = Column(String(255))
    asset_id = Column(Integer)
    expense_type_id = Column(Integer)
    expense_date = Column(String(255))
    expense_time = Column(String(255))
    status = Column(String(255))
    description = Column(String(255))
    vendor_id = Column(Integer)
    invoice_number = Column(String(255))
    invoice_date = Column(String(255))
    po_number = Column(String(255))
    work_order_number = Column(String(255))
    remarks = Column(String(255))
    base_cost = Column(Float)
    labour_cost = Column(Float)
    service_charges = Column(Float)
    transportation_cost = Column(Float)
    other_charges = Column(Float)
    other_details = Column(String(255))
    subtotal = Column(Float)
    discount = Column(Float)
    taxable_amount = Column(Float)
    tax_amount = Column(Float)
    total_amount = Column(Float)
    paid_amount = Column(Float)
    pending_amount = Column(Float)
    payment_status = Column(String(255))
    created_at = Column(String(255))
    updated_at = Column(String(255))

class ExpenseCostField(Base):
    __tablename__ = 'expense_cost_fields'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255))
    description = Column(String(255))
    field_type = Column(String(255))
    calculation_type = Column(String(255))
    active = Column(Integer)
    required = Column(Integer)
    display_order = Column(Integer)

class ExpenseCostItem(Base):
    __tablename__ = 'expense_cost_items'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_id = Column(Integer)
    cost_field_id = Column(Integer)
    value = Column(String(255))
    calculation_type = Column(String(255))

class ExpenseAttachment(Base):
    __tablename__ = 'expense_attachments'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_id = Column(Integer)
    file_name = Column(String(255))
    file_path = Column(String(255))
    file_type = Column(String(255))
    uploaded_at = Column(String(255))

class SparePartCategorie(Base):
    __tablename__ = 'spare_part_categories'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255))
    asset_type = Column(String(255))
    vehicle_type = Column(String(255))
    machine_type = Column(String(255))
    status = Column(String(255))
    created_at = Column(String(255))
    updated_at = Column(String(255))

class SparePart(Base):
    __tablename__ = 'spare_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    category_id = Column(Integer)
    name = Column(String(255))
    asset_type = Column(String(255))
    vehicle_type = Column(String(255))
    machine_type = Column(String(255))
    status = Column(String(255))
    created_at = Column(String(255))
    updated_at = Column(String(255))
