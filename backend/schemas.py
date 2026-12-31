from pydantic import BaseModel
from typing import Optional, List, Union, Any
from datetime import datetime

class UserBase(BaseModel):
    username: str
    name: Optional[str] = None
    email: Optional[str] = None
    relevant_account_id: Optional[int] = None
    designation: Optional[str] = None
    phone: Optional[str] = None
    profile_pic: Optional[str] = None
    role: Optional[str] = None
    status: Optional[str] = "Active"
    company_id: Optional[int] = None
    organization_id: Optional[int] = None
    is_active: Optional[bool] = True
    is_global_admin: Optional[bool] = False

class UserCreate(UserBase):
    password: str

class User(UserBase):
    id: int

    class Config:
        from_attributes = True

class Token(BaseModel):
    access_token: str
    token_type: str

class TokenData(BaseModel):
    username: Optional[str] = None

class CompanyProfileBase(BaseModel):
    company_name: str
    address: Optional[str] = ""
    phone: Optional[str] = ""
    gst: Optional[str] = ""
    email: Optional[str] = ""
    owner: Optional[str] = ""
    managing_director_name: Optional[str] = ""
    description: Optional[str] = ""
    logo_filename: Optional[str] = None

class CompanyProfile(CompanyProfileBase):
    id: int

    class Config:
        from_attributes = True

class EmployeeBase(BaseModel):
    name: str
    designation: Optional[str] = ""
    phone: Optional[str] = ""
    wage_type: str = "Daily"
    wage_rate: float = 0.0
    daily_working_hours: Optional[float] = 8.0
    permission_rate: Optional[float] = 0.0
    permission_rate_mode: Optional[str] = None
    calculated_permission_rate: Optional[float] = 0.0
    address: Optional[str] = None
    joining_date: Optional[str] = None
    blood_group: Optional[str] = None
    emergency_contact: Optional[str] = None
    aadhaar_number: Optional[str] = None
    employee_type: Optional[str] = "Company Employee"
    is_active: Optional[bool] = True
    profile_pic: Optional[str] = None

class Employee(EmployeeBase):
    id: int

    class Config:
        from_attributes = True

class EmployeeCreate(EmployeeBase):
    pass

class EmployeeUpdate(BaseModel):
    name: Optional[str] = None
    designation: Optional[str] = None
    phone: Optional[str] = None
    wage_type: Optional[str] = None
    wage_rate: Optional[float] = None
    daily_working_hours: Optional[float] = None
    permission_rate: Optional[float] = None
    permission_rate_mode: Optional[str] = None
    calculated_permission_rate: Optional[float] = None
    address: Optional[str] = None
    joining_date: Optional[str] = None
    blood_group: Optional[str] = None
    emergency_contact: Optional[str] = None
    aadhaar_number: Optional[str] = None
    employee_type: Optional[str] = None
    is_active: Optional[bool] = None
    profile_pic: Optional[str] = None


class UnitConfigBase(BaseModel):
    entity_name: str
    primary_unit: str
    secondary_unit: Optional[str] = None
    conversion_factor: float

class UnitConfig(UnitConfigBase):
    id: int

    class Config:
        from_attributes = True

class ProductSubTypeBase(BaseModel):
    name: str
    product_type_id: int
    is_active: bool = True

class ProductSubTypeCreate(BaseModel):
    name: str
    product_type_id: Optional[int] = None

class ProductSubType(ProductSubTypeBase):
    id: int

    class Config:
        from_attributes = True

class ProductTypeBase(BaseModel):
    name: str

class ProductTypeCreate(ProductTypeBase):
    pass

class ProductType(ProductTypeBase):
    id: int
    products: List['Product'] = []
    sub_types: List[ProductSubType] = []

    class Config:
        from_attributes = True

class RatioConfigBase(BaseModel):
    product_id: int
    raw_material_product_id: int
    fg_qty: float = 1.0
    fg_unit_type: str = "Primary"
    rm_qty: float = 1.0
    rm_unit_type: str = "Primary"
    raw_material_qty_required: Optional[float] = 1.0

class RatioConfig(RatioConfigBase):
    id: int
    product: Optional['Product'] = None
    raw_material: Optional['Product'] = None

    class Config:
        from_attributes = True

class RawMaterialPurchaseBase(BaseModel):
    product_id: Optional[int] = None
    sub_type_id: Optional[int] = None
    sub_type_name: Optional[str] = None
    quantity_primary: float
    quantity_secondary: Optional[float] = None
    unit_type: Optional[str] = "Numbers" # Numbers, Load, KG, Bundle, etc.
    price_per_unit: float = 0.0
    handled_by_employee_id: Optional[int] = None
    vendor_id: Optional[int] = None
    supplier: Optional[str] = None
    cost: float = 0.0
    paid_amount: Optional[float] = 0.0
    discount: Optional[float] = 0.0
    payment_status: Optional[str] = "Unpaid"
    payment_date: Optional[str] = None
    payment_account: Optional[str] = None

class RawMaterialPurchaseCreate(RawMaterialPurchaseBase):
    date: Optional[datetime] = None # Support custom date from frontend

class RawMaterialPurchaseUpdate(BaseModel):
    product_id: Optional[int] = None
    sub_type_id: Optional[int] = None
    sub_type_name: Optional[str] = None
    quantity_primary: Optional[float] = None
    quantity_secondary: Optional[float] = None
    unit_type: Optional[str] = None
    price_per_unit: Optional[float] = None
    handled_by_employee_id: Optional[int] = None
    vendor_id: Optional[int] = None
    cost: Optional[float] = None
    date: Optional[datetime] = None
    paid_amount: Optional[float] = None
    discount: Optional[float] = None
    payment_status: Optional[str] = None
    payment_date: Optional[str] = None
    payment_account: Optional[str] = None

class VendorBase(BaseModel):
    name: str
    contact_person: Optional[str] = None
    phone: Optional[str] = None
    address: Optional[str] = None
    bank_accounts: Optional[str] = None
    upi_ids: Optional[str] = None
    gstin: Optional[str] = None
    state: Optional[str] = None
    vendor_group: Optional[str] = None

class VendorCreate(VendorBase):
    pass

class Vendor(VendorBase):
    id: int

    class Config:
        from_attributes = True

class RawMaterialPurchase(RawMaterialPurchaseBase):
    id: int
    date: datetime
    product: Optional['Product'] = None
    employee: Optional[Employee] = None
    vendor: Optional[Vendor] = None

    class Config:
        from_attributes = True

class ProductBase(BaseModel):
    name: str
    type_id: Optional[int] = None
    sub_type_id: Optional[int] = None
    primary_unit: str
    secondary_unit: Optional[str] = None
    conversion_factor: float = 1.0
    stock_primary: float = 0.0
    stock_secondary: Optional[float] = None
    opening_stock_primary: Optional[float] = 0.0
    opening_stock_secondary: Optional[float] = None
    hsn_code: Optional[str] = None
    gst_rate: float = 0.0
    default_selling_price: float = 0.0
    default_purchase_price: float = 0.0
    auto_convert: bool = False

class Product(ProductBase):
    id: int
    product_type: Optional[ProductType] = None
    sub_type: Optional[ProductSubType] = None

    class Config:
        from_attributes = True

class ProductCreate(ProductBase):
    pass


class StockAdjustmentOut(BaseModel):
    id: int
    company_id: Optional[int] = None
    product_id: int
    adjustment_date: str
    adjustment_primary: float
    adjustment_secondary: Optional[float] = None
    reason: str
    previous_stock_primary: float
    previous_stock_secondary: Optional[float] = None
    new_stock_primary: float
    new_stock_secondary: Optional[float] = None
    status: str = "Active"
    is_reversed: bool = False
    reversed_by: Optional[int] = None
    reversed_at: Optional[str] = None
    reversal_reason: Optional[str] = None
    replaces_adjustment_id: Optional[int] = None
    created_by: Optional[int] = None
    created_by_name: Optional[str] = None
    created_at: Optional[str] = None
    updated_by: Optional[int] = None
    updated_at: Optional[str] = None

    class Config:
        from_attributes = True

class ProductEntryBase(BaseModel):
    product_id: int
    quantity_entered: float
    unit_type: str = "Primary" 
    quantity_primary_produced: float = 0.0 # Calculated by backend
    quantity_secondary_produced: Optional[float] = None
    handled_by_employee_id: int
    remarks: Optional[str] = None

class ProductEntryCreate(ProductEntryBase):
    pass

class ProductEntryUpdate(BaseModel):
    product_id: Optional[int] = None
    quantity_entered: Optional[float] = None
    unit_type: Optional[str] = None
    quantity_primary_produced: Optional[float] = None
    quantity_secondary_produced: Optional[float] = None
    handled_by_employee_id: Optional[int] = None
    date: Optional[datetime] = None
    remarks: Optional[str] = None

class ProductEntry(ProductEntryBase):
    id: int
    date: Optional[datetime] = None
    product: Optional['Product'] = None
    employee: Optional[Employee] = None

    class Config:
        from_attributes = True

class ClientBase(BaseModel):
    company_name: str
    contact_person: str
    phone: str
    address: str
    bank_accounts: Optional[str] = None
    upi_ids: Optional[str] = None
    gstin: Optional[str] = None
    state: Optional[str] = None
    customer_group: Optional[str] = None

class ClientCreate(ClientBase):
    pass

class Client(ClientBase):
    id: int

    class Config:
        from_attributes = True

class InvoiceItemBase(BaseModel):
    product_id: int
    sub_type_id: Optional[int] = None
    sub_type_name: Optional[str] = None
    quantity: float
    unit_type: Optional[str] = "Primary"
    price_per_unit: float
    amount: float
    secondary_unit: Optional[str] = None
    secondary_quantity: Optional[float] = None
    secondary_price_per_unit: Optional[float] = None

class InvoiceItemCreate(InvoiceItemBase):
    pass

class InvoiceItem(InvoiceItemBase):
    id: int
    invoice_id: int

    class Config:
        from_attributes = True

class InvoiceBase(BaseModel):
    client_id: int
    total_amount: float
    date: Optional[Any] = None
    additional_notes: Optional[str] = None
    paid_amount: Optional[float] = None
    discount: Optional[float] = None
    payment_status: Optional[str] = None
    payment_date: Optional[str] = None
    payment_account: Optional[str] = None

class InvoiceCreate(InvoiceBase):
    items: List[InvoiceItemCreate]

class Invoice(InvoiceBase):
    id: int
    date: datetime
    items: List[InvoiceItem]

    class Config:
        from_attributes = True

class WageRecordBase(BaseModel):
    employee_id: int
    description: str
    amount: float
    is_paid: bool = False
    remarks: Optional[str] = None

class WageRecordCreate(WageRecordBase):
    pass

class WageRecord(WageRecordBase):
    id: int
    date: datetime

    class Config:
        from_attributes = True

class AttendanceBase(BaseModel):
    employee_id: int
    date: Optional[datetime] = None
    status: str = "Present"
    hours_worked: float = 0.0
    notes: Optional[str] = None
    permission_hours: float = 0.0
    permission_reason: Optional[str] = None
    salary_adjustment: Optional[float] = 0.0
    adjustment_reason: Optional[str] = None
    adjusted_by: Optional[int] = None
    adjusted_at: Optional[datetime] = None
    calculated_daily_salary: Optional[float] = 0.0
    holiday_additional_pay: Optional[float] = 0.0
    payroll_id: Optional[int] = None
    allow_excess_permission: Optional[bool] = False

class AttendanceCreate(AttendanceBase):
    pass

class Attendance(AttendanceBase):
    id: int
    date: datetime
    employee: Optional[Employee] = None

    class Config:
        from_attributes = True


class HolidayBase(BaseModel):
    holiday_date: str
    name: str
    description: Optional[str] = None
    scope: Optional[str] = "company"  # "company" or "organisation"
    company_id: Optional[int] = None
    organization_id: Optional[int] = None


class HolidayCreate(HolidayBase):
    pass


class HolidayUpdate(BaseModel):
    holiday_date: Optional[str] = None
    name: Optional[str] = None
    description: Optional[str] = None
    scope: Optional[str] = None


class HolidayOut(HolidayBase):
    id: int
    is_active: bool = True
    created_by: Optional[int] = None
    created_by_name: Optional[str] = None
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None
    company_name: Optional[str] = None
    organization_name: Optional[str] = None

    class Config:
        from_attributes = True

class AppConfigurationBase(BaseModel):
    category: str
    name: str
    status: Optional[str] = "Active"
    sort_order: Optional[int] = 0
    description: Optional[str] = None
    extra_data: Optional[str] = None

class AppConfigurationCreate(AppConfigurationBase):
    pass

class AppConfiguration(AppConfigurationBase):
    id: int
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True

class PayrollBase(BaseModel):
    employee_id: int
    from_date: str
    to_date: str
    wage_type: Optional[str] = None
    wage_rate: Optional[float] = 0.0
    payable_hours: Optional[float] = 0.0
    payable_days: Optional[float] = 0.0
    base_wage: Optional[float] = 0.0
    attendance_salary: Optional[float] = 0.0
    jobwork_salary: Optional[float] = 0.0
    gross_salary: Optional[float] = 0.0
    allowances: Optional[float] = 0.0
    deductions: Optional[float] = 0.0
    advance_received: Optional[float] = 0.0
    advance_deduction: Optional[float] = 0.0
    net_salary: Optional[float] = 0.0
    paid_amount: Optional[float] = 0.0
    balance: Optional[float] = 0.0
    status: Optional[str] = "Unpaid"
    permission_hours: Optional[float] = 0.0
    hourly_based_salary: Optional[float] = 0.0
    permission_deduction: Optional[float] = 0.0
    daily_working_hours: Optional[float] = None
    effective_conversion_rate: Optional[float] = None
    eligible_working_days: Optional[float] = None
    actual_working_hours: Optional[float] = None
    holiday_worked_days: Optional[float] = None
    holiday_worked_hours: Optional[float] = None
    holiday_additional_pay: Optional[float] = None
    daily_salary_adjustments: Optional[float] = None
    calculation_breakdown: Optional[str] = None
    payment_account_id: Optional[int] = None
    payment_account: Optional[str] = None
    payment_date: Optional[str] = None
    remarks: Optional[str] = None

class PayrollCreate(BaseModel):
    from_date: str
    to_date: str
    wage_types: Optional[List[str]] = None
    employee_ids: Optional[List[int]] = None
    allow_duplicate_period: Optional[bool] = False
    remarks: Optional[str] = None

class PayrollPaymentRequest(BaseModel):
    advance_deduction: float = 0.0
    paid_amount: float = 0.0
    net_salary: Optional[float] = None
    permission_deduction: Optional[float] = None
    payment_date: Optional[str] = None
    payment_account_id: Optional[int] = None
    payment_account: Optional[str] = None
    payment_mode: Optional[str] = None
    payment_splits: Optional[list[dict]] = None
    remarks: Optional[str] = None

class Payroll(PayrollBase):
    id: int
    create_date: Optional[str] = None
    employee: Optional[Employee] = None

    class Config:
        from_attributes = True



class AccountBase(BaseModel):
    name: str
    type: str
    opening_balance: float = 0.0
    current_balance: float = 0.0
    active: int = 1
    extra_data: Optional[str] = None

class Account(AccountBase):
    id: int
    company_id: Optional[int] = None
    created_at: Optional[Union[datetime, str]] = None
    updated_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True

class TransactionBase(BaseModel):
    offline_id: Optional[str] = None
    txn_date: Optional[str] = None
    txn_type: Optional[str] = None
    module: Optional[str] = None
    category: Optional[str] = None
    subcategory: Optional[str] = None
    detail: Optional[str] = None
    amount: Optional[float] = 0.0
    payment_account: Optional[str] = None
    related_record_id: Optional[int] = None
    reference: Optional[str] = None
    description: Optional[str] = None
    remarks: Optional[str] = None
    attachment_path: Optional[str] = None
    source_module: Optional[str] = None
    source_section: Optional[str] = None
    source_record_id: Optional[int] = None
    source_transaction_type: Optional[str] = None
    party_type: Optional[str] = None
    party_id: Optional[int] = None
    party_name: Optional[str] = None

class Transaction(TransactionBase):
    id: int
    company_id: int
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class OtherPartyBase(BaseModel):
    name: str
    phone: Optional[str] = None
    address: Optional[str] = None
    bank_accounts: Optional[str] = None
    upi_ids: Optional[str] = None
    remarks: Optional[str] = None
    is_active: Optional[bool] = True


class OtherPartyCreate(OtherPartyBase):
    pass


class OtherParty(OtherPartyBase):
    id: int
    company_id: Optional[int] = None

    class Config:
        from_attributes = True


