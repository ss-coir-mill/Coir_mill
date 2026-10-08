from sqlalchemy import Column, Integer, String, Float, ForeignKey, DateTime, Boolean
from sqlalchemy.orm import relationship
from database import Base
import datetime

class User(Base):
    __tablename__ = "users"
    id = Column(Integer, primary_key=True, index=True)
    username = Column(String, unique=True, index=True)
    hashed_password = Column(String)
    designation = Column(String, nullable=True)
    phone = Column(String, nullable=True)
    role = Column(String, default="User") # Admin, Manager, User

class CompanyProfile(Base):
    __tablename__ = "company_profile"
    id = Column(Integer, primary_key=True, index=True)
    company_name = Column(String)
    address = Column(String)
    phone = Column(String)
    gst = Column(String)
    email = Column(String)
    owner = Column(String)
    logo_filename = Column(String, nullable=True)

class Employee(Base):
    __tablename__ = "employees"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String, index=True)
    designation = Column(String)
    phone = Column(String)
    wage_type = Column(String) # Monthly, Daily, Per Unit, Hourly
    wage_rate = Column(Float, default=0.0) # Base amount

class UnitConfig(Base):
    __tablename__ = "unit_configs"
    id = Column(Integer, primary_key=True, index=True)
    entity_name = Column(String, unique=True) # e.g. "Coconut Husk", "Brown Fiber"
    primary_unit = Column(String)
    secondary_unit = Column(String, nullable=True)
    conversion_factor = Column(Float) # 1 primary = X secondary

class ProductType(Base):
    __tablename__ = "product_types"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String, unique=True, index=True)

class RatioConfig(Base):
    __tablename__ = "ratio_configs"
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"))
    raw_material_product_id = Column(Integer, ForeignKey("products.id"))
    
    fg_qty = Column(Float, default=1.0)
    fg_unit_type = Column(String, default="Primary")
    rm_qty = Column(Float, default=1.0)
    rm_unit_type = Column(String, default="Primary")
    
    # We still keep this for easy calculation in CRUD
    raw_material_qty_required = Column(Float, default=1.0) 

    product = relationship("Product", foreign_keys=[product_id])
    raw_material = relationship("Product", foreign_keys=[raw_material_product_id])

class Vendor(Base):
    __tablename__ = "vendors"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String, index=True)
    contact_person = Column(String, nullable=True)
    phone = Column(String, nullable=True)
    address = Column(String, nullable=True)
    bank_accounts = Column(String, nullable=True) # JSON list
    upi_ids = Column(String, nullable=True) # JSON list
    gstin = Column(String, nullable=True)
    state = Column(String, nullable=True)
    vendor_group = Column(String, nullable=True)

class RawMaterialPurchase(Base):
    __tablename__ = "raw_material_purchases"
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"), nullable=True) # Linked to product master
    quantity_primary = Column(Float) # numbers
    quantity_secondary = Column(Float, nullable=True) # load
    unit_type = Column(String, nullable=True) # Numbers, Load, KG, Bundle, etc.
    price_per_unit = Column(Float, default=0.0)
    handled_by_employee_id = Column(Integer, ForeignKey("employees.id"), nullable=True)
    vendor_id = Column(Integer, ForeignKey("vendors.id"), nullable=True)
    date = Column(DateTime, default=datetime.datetime.utcnow)
    supplier = Column(String, nullable=True) # legacy/text
    cost = Column(Float, default=0.0) # total amount

    employee = relationship("Employee")
    vendor = relationship("Vendor")
    product = relationship("Product")

class Product(Base):
    __tablename__ = "products"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String, unique=True)
    type_id = Column(Integer, ForeignKey("product_types.id"), nullable=True)
    primary_unit = Column(String)
    secondary_unit = Column(String, nullable=True)
    conversion_factor = Column(Float, default=1.0) # 1 Secondary = X Primary
    stock_primary = Column(Float, default=0.0)
    hsn_code = Column(String, nullable=True)
    gst_rate = Column(Float, default=0.0)
    default_selling_price = Column(Float, default=0.0)
    default_purchase_price = Column(Float, default=0.0)
    auto_convert = Column(Boolean, default=False)

    product_type = relationship("ProductType")

class ProductEntry(Base):
    __tablename__ = "product_entries"
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"))
    quantity_entered = Column(Float)
    unit_type = Column(String, default="Primary") # Primary or Secondary
    quantity_primary_produced = Column(Float) # Calculated value for stock
    date = Column(DateTime, default=datetime.datetime.utcnow)
    handled_by_employee_id = Column(Integer, ForeignKey("employees.id"))

    product = relationship("Product")
    employee = relationship("Employee")

class Client(Base):
    __tablename__ = "clients"
    id = Column(Integer, primary_key=True, index=True)
    company_name = Column(String, index=True)
    contact_person = Column(String)
    phone = Column(String)
    address = Column(String)
    bank_accounts = Column(String, nullable=True) # JSON list
    upi_ids = Column(String, nullable=True) # JSON list
    gstin = Column(String, nullable=True)
    state = Column(String, nullable=True)
    customer_group = Column(String, nullable=True)

class Invoice(Base):
    __tablename__ = "invoices"
    id = Column(Integer, primary_key=True, index=True)
    client_id = Column(Integer, ForeignKey("clients.id"))
    date = Column(DateTime, default=datetime.datetime.utcnow)
    total_amount = Column(Float, default=0.0)
    additional_notes = Column(String, nullable=True)

    client = relationship("Client")
    items = relationship("InvoiceItem", back_populates="invoice")

class InvoiceItem(Base):
    __tablename__ = "invoice_items"
    id = Column(Integer, primary_key=True, index=True)
    invoice_id = Column(Integer, ForeignKey("invoices.id"))
    product_id = Column(Integer, ForeignKey("products.id"))
    quantity = Column(Float)
    unit_type = Column(String, default="Primary")
    price_per_unit = Column(Float)
    amount = Column(Float)
    secondary_unit = Column(String, nullable=True)
    secondary_quantity = Column(Float, nullable=True)
    secondary_price_per_unit = Column(Float, nullable=True)

    invoice = relationship("Invoice", back_populates="items")
    product = relationship("Product")

class WageRecord(Base):
    __tablename__ = "wage_records"
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    date = Column(DateTime, default=datetime.datetime.utcnow)
    description = Column(String)
    amount = Column(Float)
    is_paid = Column(Boolean, default=False)
    payroll_id = Column(Integer, default=0, nullable=True)

    employee = relationship("Employee")

class Attendance(Base):
    __tablename__ = "attendances"
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    date = Column(DateTime, default=datetime.datetime.utcnow)
    status = Column(String, default="Present") # Present, Absent, Half Day
    hours_worked = Column(Float, default=0.0) # For hourly workers
    notes = Column(String, nullable=True)
    permission_hours = Column(Float, default=0.0)
    permission_reason = Column(String, nullable=True)

    employee = relationship("Employee")

class AppConfiguration(Base):
    __tablename__ = "app_configurations"
    id = Column(Integer, primary_key=True, index=True)
    category = Column(String, index=True) # e.g. "Wage Type", "Vehicle Type"
    name = Column(String)
    status = Column(String, default="Active") # Active, Inactive
    sort_order = Column(Integer, default=0)
    description = Column(String, nullable=True)
    extra_data = Column(String, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow)

class Payroll(Base):
    __tablename__ = "payrolls"
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    from_date = Column(String)
    to_date = Column(String)
    create_date = Column(String)
    wage_type = Column(String) # Hourly, Daily, Monthly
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
    status = Column(String, default="Unpaid")
    permission_hours = Column(Float, default=0.0)
    hourly_based_salary = Column(Float, default=0.0)
    permission_deduction = Column(Float, default=0.0)

    employee = relationship("Employee")


