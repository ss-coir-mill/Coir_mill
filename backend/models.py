from sqlalchemy import Column, Integer, String, Float, ForeignKey, DateTime, Boolean, Text, UniqueConstraint, Index, BigInteger, Numeric, Date, SmallInteger, JSON, Enum, LargeBinary
from sqlalchemy.dialects.mysql import LONGBLOB
from sqlalchemy.orm import relationship, synonym, validates
from sqlalchemy.ext.hybrid import hybrid_property
from database import Base
import datetime


class Organization(Base):
    __tablename__ = "organizations"
    organization_id = Column(Integer, primary_key=True, index=True)
    org_name = Column(String(255), unique=True, index=True)
    code = Column(String(50), unique=True, index=True, nullable=True)
    founder_name = Column(String(255), nullable=True)
    logo_filename = Column(String(255), nullable=True)
    description = Column(Text, nullable=True)
    phone = Column(String(50), nullable=True)
    email = Column(String(255), nullable=True)
    address = Column(Text, nullable=True)
    date_format = Column(String(32), default="dd/MM/yyyy", nullable=True)
    currency_symbol = Column(String(16), default="₹", nullable=True)
    currency_code = Column(String(16), default="INR", nullable=True)
    format_preferences_json = Column(Text, nullable=True)
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    companies = relationship("Company", back_populates="organization")

    id = synonym("organization_id")
    name = synonym("org_name")

    @hybrid_property
    def profile_pic(self):
        return self.logo_filename

    @profile_pic.setter
    def profile_pic(self, value):
        self.logo_filename = value

    @profile_pic.expression
    def profile_pic(cls):
        return cls.logo_filename

    @property
    def status(self):
        return "Active" if self.is_active else "Inactive"

    @status.setter
    def status(self, val):
        self.is_active = (val == "Active" or val == 1 or val is True)


# Backward compatibility alias
Organisation = Organization


class Company(Base):
    __tablename__ = "companies"
    id = Column(Integer, primary_key=True, index=True)
    organization_id = Column(Integer, ForeignKey("organizations.organization_id"), nullable=True)
    name = Column(String(255), unique=True, index=True)
    code = Column(String(50), unique=True, index=True, nullable=True)
    address = Column(String(255), nullable=True)
    phone = Column(String(255), nullable=True)
    gst = Column(String(255), nullable=True)
    email = Column(String(255), nullable=True)
    owner = Column(String(255), nullable=True)
    managing_director_name = Column(String(255), nullable=True)
    description = Column(Text, nullable=True)
    logo_filename = Column(String(255), nullable=True)
    db_name = Column(String(128), unique=True, nullable=True)
    db_host = Column(String(255), nullable=True)
    db_port = Column(Integer, default=3306)
    db_user = Column(String(128), nullable=True)
    db_password_encrypted = Column(Text, nullable=True)
    status = Column(String(50), default="Active")  # Active, Inactive, Suspended
    is_active = Column(Boolean, default=True)
    schema_version = Column(String(50), default="1.0.0")
    provisioning_error = Column(Text, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    organization = relationship("Organization", back_populates="companies")
    users = relationship("User", back_populates="company")

    @property
    def organisation(self):
        return self.organization

    @hybrid_property
    def organisation_id(self):
        return self.organization_id

    @organisation_id.setter
    def organisation_id(self, value):
        self.organization_id = value

    @organisation_id.expression
    def organisation_id(cls):
        return cls.organization_id

    @hybrid_property
    def company_name(self):
        return self.name

    @company_name.setter
    def company_name(self, value):
        self.name = value

    @company_name.expression
    def company_name(cls):
        return cls.name

    @validates("status")
    def _sync_comp_status(self, key, value):
        self.is_active = (value == "Active" or value == 1 or value is True)
        return value


class Role(Base):
    __tablename__ = "roles"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(100), nullable=False)
    code = Column(String(50), unique=True, index=True, nullable=False)
    scope = Column(String(50), default="company", index=True)  # system, organisation, company
    organization_id = Column(Integer, ForeignKey("organizations.organization_id", ondelete="CASCADE"), nullable=True)
    description = Column(String(255), nullable=True)
    status = Column(String(50), default="Active")  # Active, Inactive
    is_active = Column(Boolean, default=True)
    is_system_role = Column(Boolean, default=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    permissions = relationship("RolePermission", back_populates="role_rel", cascade="all, delete-orphan")

    @hybrid_property
    def role_name(self):
        return self.name

    @role_name.setter
    def role_name(self, value):
        self.name = value

    @role_name.expression
    def role_name(cls):
        return cls.name

    @hybrid_property
    def organisation_id(self):
        return self.organization_id

    @organisation_id.setter
    def organisation_id(self, value):
        self.organization_id = value

    @hybrid_property
    def company_id(self):
        return None

    @company_id.setter
    def company_id(self, value):
        pass

    @validates("status")
    def _sync_role_status(self, key, value):
        self.is_active = (value == "Active" or value == 1 or value is True)
        return value


class RoleCompany:
    """Deprecated legacy class - table dropped."""
    pass


class Permission(Base):
    __tablename__ = "permissions"
    id = Column(Integer, primary_key=True, index=True)
    permission_code = Column(String(100), unique=True, index=True, nullable=True)
    name = Column(String(150), nullable=True)
    module = Column(String(50), index=True)  # sales, purchases, hr, inventory, assets, ledger, config, users, company, organisation
    screen = Column(String(100), nullable=True)
    tab_name = Column(String(100), nullable=True)
    page_name = Column(String(100), nullable=True)
    action = Column(String(50), index=True)  # create, read, update, delete, approve, export, manage
    description = Column(String(255), nullable=True)
    scope = Column(String(50), default="company", nullable=True)
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    @property
    def permission_id(self):
        return self.id


class RolePermission(Base):
    __tablename__ = "role_permissions"
    __table_args__ = (
        UniqueConstraint("role_id", "permission_id", name="uq_role_perm_role_permission"),
        Index("ix_role_perm_role_id_perm_id", "role_id", "permission_id"),
        Index("ix_role_perm_perm_id", "permission_id"),
    )
    id = Column(Integer, primary_key=True, index=True)
    role_name = Column(String(50), index=True, nullable=True)
    role_id = Column(Integer, ForeignKey("roles.id", ondelete="CASCADE"), nullable=True)
    permission_id = Column(Integer, ForeignKey("permissions.id"))
    created_at = Column(DateTime, default=datetime.datetime.utcnow)

    role_rel = relationship("Role", back_populates="permissions")
    permission = relationship("Permission")


class UserCompanyPermission:
    """Deprecated legacy class - table dropped."""
    pass


class UserPermissionOverride(Base):
    """Per-user explicit permission grant/revoke overrides on top of their assigned Role."""
    __tablename__ = "user_permission_overrides"
    __table_args__ = (
        UniqueConstraint("user_id", "company_id", "permission_id", name="uq_user_perm_override"),
    )
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    company_id = Column(Integer, nullable=False, default=0, index=True)  # 0 = user-wide; >0 = company-specific
    permission_id = Column(Integer, ForeignKey("permissions.id", ondelete="CASCADE"), nullable=False, index=True)
    is_granted = Column(Boolean, nullable=False, default=True)  # True = extra grant, False = revoke from base role
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    permission = relationship("Permission")


class UserRole(Base):
    __tablename__ = "user_roles"
    __table_args__ = (
        UniqueConstraint("company_id", "user_id", "role_id", name="uq_user_company_role"),
        Index("ix_user_roles_user_active_comp", "user_id", "is_active", "company_id"),
        Index("ix_user_roles_comp_user_active", "company_id", "user_id", "is_active"),
    )
    user_role_id = Column(Integer, primary_key=True, index=True)
    organization_id = Column(Integer, ForeignKey("organizations.organization_id", ondelete="CASCADE"), nullable=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="RESTRICT"), nullable=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    role_id = Column(Integer, ForeignKey("roles.id", ondelete="CASCADE"), nullable=True)
    start_date = Column(DateTime, nullable=False, default=datetime.datetime.utcnow)
    end_date = Column(DateTime, nullable=True)
    status = Column(String(50), default="Active")
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    @hybrid_property
    def is_org_admin(self):
        if self.role and getattr(self.role, "scope", None) in ("organisation", "organization"):
            return True
        return bool(self.organization_id is not None and self.company_id is None)

    @is_org_admin.setter
    def is_org_admin(self, value):
        pass

    @is_org_admin.expression
    def is_org_admin(cls):
        from sqlalchemy import select
        return (
            ((cls.organization_id.isnot(None)) & (cls.company_id.is_(None))) |
            (cls.role_id.in_(
                select(Role.id).where(Role.scope.in_(("organisation", "organization")))
            ))
        )

    company = relationship("Company")
    user = relationship("User", back_populates="user_roles")
    role = relationship("Role")

    @property
    def id(self):
        return self.user_role_id

    @validates("status")
    def _sync_user_role_status(self, key, value):
        self.is_active = (value == "Active" or value == 1 or value is True)
        return value


class AuditLog(Base):
    __tablename__ = "audit_logs"
    __table_args__ = (
        Index("ix_audit_logs_company_created", "company_id", "created_at"),
        Index("ix_audit_logs_org_created", "organisation_id", "created_at"),
        Index("ix_audit_logs_action_entity", "action", "entity_type"),
        Index("ix_audit_logs_user_created", "user_id", "created_at"),
    )
    id = Column(Integer, primary_key=True, index=True)
    organisation_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, nullable=True, index=True)
    user_id = Column(Integer, nullable=True, index=True)
    username = Column(String(100), nullable=True)
    action = Column(String(100))
    entity_type = Column(String(100), nullable=True)
    entity_id = Column(String(100), nullable=True)
    module = Column(String(80), nullable=True, index=True)
    entity_label = Column(String(255), nullable=True)
    summary = Column(String(500), nullable=True)
    actor_profile_pic = Column(String(500), nullable=True)
    details = Column(Text, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, index=True)
    
    # Phase 2 Additive Cryptographic Chaining & Context Columns
    entry_hash = Column(String(64), nullable=True, index=True)
    previous_hash = Column(String(64), nullable=True)
    chain_index = Column(BigInteger, nullable=True, index=True)
    is_tombstone = Column(SmallInteger, default=0, nullable=False)
    correlation_id = Column(String(64), nullable=True, index=True)
    diff_hash = Column(String(64), nullable=True)
    payload_hash = Column(String(64), nullable=True)


class User(Base):
    __tablename__ = "users"
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    organization_id = Column(Integer, ForeignKey("organizations.organization_id", ondelete="SET NULL"), nullable=True, index=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    username = Column(String(255), unique=True, index=True)
    hashed_password = Column(String(255))
    name = Column(String(255), nullable=True)
    email = Column(String(255), nullable=True)
    relevant_account_id = Column(Integer, nullable=True)
    designation = Column(String(255), nullable=True)
    phone = Column(String(255), nullable=True)
    profile_pic = Column(String(500), nullable=True)
    role = Column(String(255), nullable=True) # Admin, Manager, Accountant, Staff, User
    is_global_admin = Column(Boolean, default=False)
    status = Column(String(50), default="Active")
    last_login_at = Column(DateTime, nullable=True)
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    company = relationship("Company", back_populates="users")
    user_roles = relationship("UserRole", back_populates="user", cascade="all, delete-orphan")

    @hybrid_property
    def password_hash(self):
        return self.hashed_password

    @password_hash.setter
    def password_hash(self, value):
        self.hashed_password = value

    @password_hash.expression
    def password_hash(cls):
        return cls.hashed_password

    @validates("status")
    def _sync_user_status(self, key, value):
        self.is_active = (value == "Active" or value == 1 or value is True)
        return value


class Employee(Base):
    __tablename__ = "employees"
    __table_args__ = (
        Index("ix_employees_comp_active", "company_id", "is_active"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), index=True)
    designation = Column(String(255))
    phone = Column(String(255))
    wage_type = Column(String(255)) # Monthly, Weekly, Daily, Per Unit, Hourly
    wage_rate = Column(Float, default=0.0) # Base amount
    daily_working_hours = Column(Float, default=8.0, nullable=True) # Standard working hours/day
    permission_rate = Column(Float, default=0.0) # Effective hourly conversion/permission rate
    permission_rate_mode = Column(String(20), default="auto", nullable=True) # 'auto' or 'manual'
    calculated_permission_rate = Column(Float, default=0.0, nullable=True) # Reference auto-calculated rate
    address = Column(String(255), nullable=True)
    joining_date = Column(String(255), nullable=True)
    blood_group = Column(String(50), nullable=True)
    emergency_contact = Column(String(255), nullable=True)
    aadhaar_number = Column(String(255), nullable=True)
    employee_type = Column(String(100), default="Company Employee", nullable=True)
    is_active = Column(Boolean, default=True, nullable=True)
    profile_pic = Column(String(255), nullable=True)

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
    __table_args__ = (UniqueConstraint('company_id', 'name', name='uq_product_type_company_name'),)
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), index=True)

    sub_types = relationship("ProductSubType", back_populates="product_type")


class ProductSubType(Base):
    __tablename__ = "product_sub_types"
    __table_args__ = (
        UniqueConstraint('company_id', 'product_type_id', 'name', name='uq_product_subtype_company_type_name'),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    product_type_id = Column(Integer, ForeignKey("product_types.id"), nullable=False, index=True)
    name = Column(String(255), nullable=False, index=True)
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)

    product_type = relationship("ProductType", back_populates="sub_types")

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
    __table_args__ = (
        Index("ix_vendors_comp_id", "company_id"),
    )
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
    __table_args__ = (
        Index("ix_rmp_comp_date", "company_id", "date"),
        Index("ix_rmp_comp_product", "company_id", "product_id"),
        Index("ix_rmp_comp_vendor", "company_id", "vendor_id"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"), nullable=True) # Linked to product master
    sub_type_id = Column(Integer, ForeignKey("product_sub_types.id"), nullable=True)
    sub_type_name = Column(String(255), nullable=True)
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
    sub_type = relationship("ProductSubType")

class Product(Base):
    __tablename__ = "products"
    __table_args__ = (UniqueConstraint('company_id', 'name', name='uq_product_company_name'),)
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), index=True)
    type_id = Column(Integer, ForeignKey("product_types.id"), nullable=True)
    sub_type_id = Column(Integer, ForeignKey("product_sub_types.id"), nullable=True)
    primary_unit = Column(String(255))
    secondary_unit = Column(String(255), nullable=True)
    conversion_factor = Column(Float, default=1.0) # 1 Secondary = X Primary
    stock_primary = Column(Float, default=0.0)
    stock_secondary = Column(Float, nullable=True)
    opening_stock_primary = Column(Float, default=0.0)
    opening_stock_secondary = Column(Float, nullable=True)
    hsn_code = Column(String(255), nullable=True)
    gst_rate = Column(Float, default=0.0)
    default_selling_price = Column(Float, default=0.0)
    default_purchase_price = Column(Float, default=0.0)
    auto_convert = Column(Boolean, default=False)

    product_type = relationship("ProductType")
    sub_type = relationship("ProductSubType")

class ProductEntry(Base):
    __tablename__ = "product_entries"
    __table_args__ = (
        Index("ix_prod_entries_comp_date", "company_id", "date"),
        Index("ix_prod_entries_comp_product", "company_id", "product_id"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"))
    quantity_entered = Column(Float)
    unit_type = Column(String(255), default="Primary") # Primary or Secondary
    quantity_primary_produced = Column(Float) # Calculated value for stock
    quantity_secondary_produced = Column(Float, nullable=True) # Stored independent secondary qty when Auto Convert OFF
    date = Column(DateTime, default=datetime.datetime.utcnow)
    handled_by_employee_id = Column(Integer, ForeignKey("employees.id"))
    remarks = Column(Text, nullable=True)

    product = relationship("Product")
    employee = relationship("Employee")

class Client(Base):
    __tablename__ = "clients"
    __table_args__ = (
        Index("ix_clients_comp_id", "company_id"),
    )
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
    __table_args__ = (
        Index("ix_invoices_comp_date", "company_id", "date"),
        Index("ix_invoices_comp_client", "company_id", "client_id"),
    )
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
    __table_args__ = (
        Index("ix_invoice_items_inv_prod", "invoice_id", "product_id"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    invoice_id = Column(Integer, ForeignKey("invoices.id"))
    product_id = Column(Integer, ForeignKey("products.id"))
    sub_type_id = Column(Integer, ForeignKey("product_sub_types.id"), nullable=True)
    sub_type_name = Column(String(255), nullable=True)
    quantity = Column(Float)
    unit_type = Column(String(255), default="Primary")
    price_per_unit = Column(Float)
    amount = Column(Float)
    secondary_unit = Column(String(255), nullable=True)
    secondary_quantity = Column(Float, nullable=True)
    secondary_price_per_unit = Column(Float, nullable=True)

    invoice = relationship("Invoice", back_populates="items")
    product = relationship("Product")
    sub_type = relationship("ProductSubType")

class WageRecord(Base):
    __tablename__ = "wage_records"
    __table_args__ = (
        Index("ix_wage_records_comp_emp_paid_date", "company_id", "employee_id", "is_paid", "date"),
        Index("ix_wage_records_payroll_id", "payroll_id"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    date = Column(DateTime, default=datetime.datetime.utcnow)
    description = Column(String(255))
    amount = Column(Float)
    is_paid = Column(Boolean, default=False)
    payroll_id = Column(Integer, default=0, nullable=True)
    remarks = Column(Text, nullable=True)

    employee = relationship("Employee")

class Attendance(Base):
    __tablename__ = "attendances"
    __table_args__ = (
        Index("ix_attendances_comp_date", "company_id", "date"),
        Index("ix_attendances_comp_emp_date", "company_id", "employee_id", "date"),
        Index("ix_attendances_comp_payroll", "company_id", "payroll_id"),
    )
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
    salary_adjustment = Column(Float, default=0.0, nullable=True)
    adjustment_reason = Column(String(255), nullable=True)
    adjusted_by = Column(Integer, nullable=True)
    adjusted_at = Column(DateTime, nullable=True)
    calculated_daily_salary = Column(Float, default=0.0, nullable=True)
    holiday_additional_pay = Column(Float, default=0.0, nullable=True)
    payroll_id = Column(Integer, nullable=True)
    is_closed = Column(Integer, default=0, nullable=True)

    employee = relationship("Employee")


class Holiday(Base):
    """Configured holidays scoped either org-wide (company_id=None) or to a specific company."""
    __tablename__ = "holidays"

    id = Column(Integer, primary_key=True, index=True)
    organization_id = Column(Integer, ForeignKey("organizations.organization_id"), nullable=False, index=True)
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True, index=True)
    scope = Column(String(50), default="company", nullable=False)  # "organisation" or "company"
    holiday_date = Column(String(20), nullable=False, index=True)  # Canonical YYYY-MM-DD
    name = Column(String(255), nullable=False)
    description = Column(String(500), nullable=True)
    is_active = Column(Boolean, default=True, nullable=False)
    created_by = Column(Integer, ForeignKey("users.id"), nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

class AppConfiguration(Base):
    __tablename__ = "app_configurations"
    __table_args__ = (
        Index("ix_app_config_comp_cat_status", "company_id", "category", "status"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    organisation_id = Column(Integer, ForeignKey("organizations.organization_id"), nullable=True)
    scope = Column(String(50), default="company", index=True) # global, organisation, company
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    category = Column(String(255), index=True) # e.g. "Wage Type", "Vehicle Type"
    name = Column(String(255))
    status = Column(String(255), default="Active") # Active, Inactive
    sort_order = Column(Integer, default=0)
    description = Column(String(255), nullable=True)
    extra_data = Column(Text, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow)

class Payroll(Base):
    __tablename__ = "payrolls"
    __table_args__ = (
        Index("ix_payrolls_comp_emp", "company_id", "employee_id"),
        Index("ix_payrolls_comp_from_to", "company_id", "from_date", "to_date"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    employee_id = Column(Integer, ForeignKey("employees.id"))
    from_date = Column(String(255))
    to_date = Column(String(255))
    create_date = Column(String(255))
    wage_type = Column(String(255)) # Hourly, Daily, Weekly, Monthly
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
    daily_working_hours = Column(Float, nullable=True)
    effective_conversion_rate = Column(Float, nullable=True)
    eligible_working_days = Column(Float, nullable=True)
    actual_working_hours = Column(Float, nullable=True)
    holiday_worked_days = Column(Float, nullable=True)
    holiday_worked_hours = Column(Float, nullable=True)
    holiday_additional_pay = Column(Float, nullable=True)
    daily_salary_adjustments = Column(Float, nullable=True)
    calculation_breakdown = Column(Text, nullable=True)
    payment_account_id = Column(Integer, nullable=True)
    payment_account = Column(String(255), nullable=True)
    payment_date = Column(String(255), nullable=True)
    remarks = Column(Text, nullable=True)

    employee = relationship("Employee")




class Account(Base):
    __tablename__ = "accounts"
    __table_args__ = (UniqueConstraint('company_id', 'name', name='uq_account_company_name'),)
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), nullable=False, index=True)
    type = Column(String(255), default='Cash')
    opening_balance = Column(Float(53), default=0.0)
    current_balance = Column(Float(53), default=0.0)
    active = Column(Integer, default=1)
    extra_data = Column(Text, nullable=True)
    created_at = Column(String(255), nullable=True)
    updated_at = Column(String(255), nullable=True)

class Transaction(Base):
    __tablename__ = "transactions"
    __table_args__ = (
        Index("ix_transactions_comp_date", "company_id", "txn_date"),
        Index("ix_transactions_comp_acc_date", "company_id", "payment_account", "txn_date"),
        Index("ix_transactions_comp_src", "company_id", "source_module", "source_record_id"),
    )
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True)
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    txn_date = Column(String(255), nullable=True)
    txn_type = Column(String(255), nullable=True)
    module = Column(String(255), nullable=True)
    category = Column(String(255), nullable=True)
    subcategory = Column(String(255), nullable=True)
    detail = Column(String(255), nullable=True)
    amount = Column(Float(53), default=0.0)
    payment_account = Column(String(255), nullable=True)
    related_record_id = Column(Integer, nullable=True)
    reference = Column(String(255), nullable=True)
    description = Column(String(255), nullable=True)
    remarks = Column(Text, nullable=True)
    attachment_path = Column(String(255), nullable=True)
    source_module = Column(String(255), nullable=True)
    source_section = Column(String(255), nullable=True)
    source_record_id = Column(Integer, nullable=True)
    source_transaction_type = Column(String(255), nullable=True)
    party_type = Column(String(40), nullable=True, index=True)  # none | employee | vendor | client | other_party
    party_id = Column(Integer, nullable=True, index=True)
    party_name = Column(String(255), nullable=True)
    created_at = Column(String(255), nullable=True)
    updated_at = Column(String(255), nullable=True)

class InventoryLedger(Base):
    __tablename__ = "inventory_ledger"
    __table_args__ = (
        Index("ix_inv_ledger_comp_item_date", "company_id", "item_id", "date"),
        Index("ix_inv_ledger_comp_src", "company_id", "source_module", "source_record_id"),
    )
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


class StockAdjustment(Base):
    __tablename__ = "stock_adjustments"
    id = Column(Integer, primary_key=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True, index=True)
    offline_id = Column(String(255), nullable=True, index=True)
    product_id = Column(Integer, ForeignKey("products.id"), nullable=False, index=True)
    adjustment_date = Column(String(50), nullable=False, index=True)
    adjustment_primary = Column(Float, default=0.0, nullable=False)
    adjustment_secondary = Column(Float, nullable=True)
    reason = Column(String(500), nullable=False)
    previous_stock_primary = Column(Float, default=0.0, nullable=False)
    previous_stock_secondary = Column(Float, nullable=True)
    new_stock_primary = Column(Float, default=0.0, nullable=False)
    new_stock_secondary = Column(Float, nullable=True)
    status = Column(String(50), default="Active", nullable=False)
    is_reversed = Column(Boolean, default=False, nullable=False)
    reversed_by = Column(Integer, nullable=True)
    reversed_at = Column(String(100), nullable=True)
    reversal_reason = Column(String(500), nullable=True)
    replaces_adjustment_id = Column(Integer, ForeignKey("stock_adjustments.id"), nullable=True)
    created_by = Column(Integer, nullable=True)
    created_by_name = Column(String(255), nullable=True)
    created_at = Column(String(100), nullable=True)
    updated_by = Column(Integer, nullable=True)
    updated_at = Column(String(100), nullable=True)

    product = relationship("Product")




# --- Additional Master Models ---

class JobType(Base):
    __tablename__ = 'job_types'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255))
    remarks = Column(Text, nullable=True)

class JobWorkEntrie(Base):
    __tablename__ = 'job_work_entries'
    __table_args__ = (
        Index("ix_job_work_comp_date", "company_id", "date"),
    )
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
    remarks = Column(Text, nullable=True)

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
    __table_args__ = (
        Index("ix_gst_inv_comp_date", "company_id", "date"),
        Index("ix_gst_inv_comp_cust", "company_id", "customer_id"),
        Index("ix_gst_inv_comp_sale", "company_id", "sale_id"),
    )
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
    remarks = Column(Text, nullable=True)
    bank_details = Column(String(255))
    payment_account = Column(String(255))
    payment_account_type = Column(String(100))
    payment_account_id = Column(Integer)
    payment_method = Column(String(100))
    paid_amount = Column(Float, default=0.0)
    discount = Column(Float, default=0.0)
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
    sale_order_date = Column(String(50), nullable=True)
    upi_id = Column(String(120), nullable=True)
    cheque_no = Column(String(80), nullable=True)
    cheque_date = Column(String(50), nullable=True)
    reference_no = Column(String(120), nullable=True)

class GstInvoiceItem(Base):
    __tablename__ = 'gst_invoice_items'
    __table_args__ = (
        Index("ix_gst_inv_items_invoice_id", "invoice_id"),
    )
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
    sub_type_id = Column(Integer, nullable=True)
    sub_type_name = Column(String(255), nullable=True)

class PurchaseInvoice(Base):
    __tablename__ = 'purchase_invoices'
    __table_args__ = (
        Index("ix_purch_inv_comp_date", "company_id", "invoice_date"),
        Index("ix_purch_inv_comp_vendor", "company_id", "vendor_id"),
        Index("ix_purch_inv_comp_purchase", "company_id", "purchase_id"),
    )
    company_id = Column(Integer, ForeignKey('companies.id'))
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    purchase_id = Column(Integer, ForeignKey('raw_material_purchases.id'), nullable=True)
    invoice_no = Column(String(255), index=True)
    invoice_date = Column(String(50))
    purchase_date = Column(String(50))
    vendor_id = Column(Integer, ForeignKey('vendors.id'), nullable=True)
    vendor_snapshot = Column(Text)
    same_as_vendor = Column(Integer, default=1)
    delivery_name = Column(String(255))
    delivery_address = Column(Text)
    delivery_state = Column(String(100))
    delivery_contact = Column(String(100))
    delivery_phone = Column(String(50))
    weight = Column(Float, default=0.0)
    weight_adj = Column(Float, default=0.0)
    total_weight = Column(Float, default=0.0)
    loading_charges = Column(Float, default=0.0)
    freight_charges = Column(Float, default=0.0)
    freight_paid_by = Column(String(50), default='Buyer')
    vehicle_no = Column(String(255))
    lr_no = Column(String(255))
    transporter = Column(String(255))
    gst_rate = Column(Float, default=0.0)
    is_inter_state = Column(Integer, default=0)
    subtotal = Column(Float, default=0.0)
    taxable_amount = Column(Float, default=0.0)
    cgst_amount = Column(Float, default=0.0)
    sgst_amount = Column(Float, default=0.0)
    igst_amount = Column(Float, default=0.0)
    round_off = Column(Float, default=0.0)
    grand_total = Column(Float, default=0.0)
    previous_paid = Column(Float, default=0.0)
    paid_amount = Column(Float, default=0.0)
    discount = Column(Float, default=0.0)
    balance_amount = Column(Float, default=0.0)
    status = Column(String(50), default='Unpaid')
    payment_account = Column(String(255))
    payment_account_type = Column(String(100))
    payment_account_id = Column(Integer)
    payment_method = Column(String(100))
    payment_date = Column(String(50))
    remarks = Column(Text)
    bank_details = Column(Text)
    vendor_bank_name = Column(String(255))
    vendor_account_no = Column(String(100))
    vendor_ifsc = Column(String(50))
    vendor_account_type = Column(String(50))
    vendor_bank_address = Column(String(255))
    vendor_upi_id = Column(String(120), nullable=True)
    cheque_no = Column(String(80), nullable=True)
    cheque_date = Column(String(50), nullable=True)
    reference_no = Column(String(120), nullable=True)
    created_at = Column(String(255))

class PurchaseInvoiceItem(Base):
    __tablename__ = 'purchase_invoice_items'
    __table_args__ = (
        Index("ix_purch_inv_items_inv_id", "purchase_invoice_id"),
        Index("ix_purch_inv_items_prod_id", "product_id"),
    )
    company_id = Column(Integer, ForeignKey('companies.id'))
    offline_id = Column(String(255), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    purchase_invoice_id = Column(Integer, ForeignKey('purchase_invoices.id'))
    s_no = Column(Integer)
    product_id = Column(Integer, nullable=True)
    sub_type_id = Column(Integer, nullable=True)
    sub_type_name = Column(String(255), nullable=True)
    description = Column(String(255))
    hsn = Column(String(100))
    primary_qty = Column(Float, default=0.0)
    secondary_qty = Column(Float, nullable=True)
    primary_unit = Column(String(50))
    secondary_unit = Column(String(50))
    conversion_factor = Column(Float, default=1.0)
    price_per_primary = Column(Float, default=0.0)
    price_per_secondary = Column(Float, nullable=True)
    gst_rate = Column(Float, default=0.0)
    taxable_amount = Column(Float, default=0.0)
    cgst_amount = Column(Float, default=0.0)
    sgst_amount = Column(Float, default=0.0)
    igst_amount = Column(Float, default=0.0)
    amount = Column(Float(53), default=0.0)

class InvoicePayment(Base):
    __tablename__ = 'invoice_payments'
    company_id = Column(Integer, ForeignKey('companies.id'), nullable=True, index=True)
    id = Column(Integer, primary_key=True, index=True)
    invoice_type = Column(String(30), nullable=False, index=True)  # purchase_invoice | gst_invoice | purchase_order | sales_order
    invoice_id = Column(Integer, nullable=False, index=True)
    source_order_id = Column(Integer, nullable=True, index=True)
    party_type = Column(String(20), nullable=False)  # vendor | client
    party_id = Column(Integer, nullable=True, index=True)
    party_name = Column(String(255), nullable=True)
    invoice_no = Column(String(120), nullable=True)
    bulk_payment_ref = Column(String(100), nullable=True, index=True)
    payment_date = Column(String(50), nullable=True)
    amount = Column(Float(53), default=0.0)
    discount_amount = Column(Float(53), default=0.0)
    payment_account_id = Column(Integer, nullable=True)
    payment_account = Column(String(255), nullable=True)
    payment_mode = Column(String(100), nullable=True)
    reference_no = Column(String(120), nullable=True)
    upi_id = Column(String(120), nullable=True)
    cheque_no = Column(String(80), nullable=True)
    cheque_date = Column(String(50), nullable=True)
    bank_details = Column(Text, nullable=True)
    remarks = Column(Text, nullable=True)
    ledger_transaction_id = Column(Integer, nullable=True, index=True)
    idempotency_key = Column(String(128), nullable=True, index=True)
    created_by = Column(Integer, nullable=True)
    created_at = Column(String(50), nullable=True)

class VehicleDocument(Base):
    __tablename__ = 'vehicle_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    vehicle_id = Column(Integer, ForeignKey('vehicles.id'))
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
    vehicle_id = Column(Integer, ForeignKey('vehicles.id'))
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
    maintenance_id = Column(Integer, ForeignKey('vehicle_maintenance_records.id'))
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
    assigned_driver_id = Column(Integer, nullable=True)
    fuel_type = Column(String(255), nullable=True)
    insurance_expiry = Column(String(255))
    fc_expiry = Column(String(255))
    pollution_expiry = Column(String(255))
    status = Column(String(255), default='Active')
    notes = Column(String(255))

class FactoryMaintenanceRecord(Base):
    __tablename__ = 'factory_maintenance_records'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    factory_asset_id = Column(Integer, ForeignKey('factory_assets.id'))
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
    record_id = Column(Integer, ForeignKey('factory_maintenance_records.id'))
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
    category = Column(String(255), nullable=True)
    name = Column(String(255), nullable=True)
    asset_type = Column(String(255))
    particulars = Column(String(255))
    serial_number = Column(String(255))
    installation_date = Column(String(255))
    current_hours = Column(Float)
    status = Column(String(255), default='Active')
    notes = Column(String(255))

class AssetExpense(Base):
    __tablename__ = 'asset_expenses'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer, ForeignKey('assets.id'))
    expense_date = Column(String(255))
    expense_type = Column(String(255))
    expense_category = Column(String(255), nullable=True)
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
    paid_amount = Column(Float, default=0.0)
    pending_amount = Column(Float, default=0.0)
    payment_status = Column(String(255), default='Paid')
    payment_account = Column(String(255), nullable=True)
    created_at = Column(String(255))
    updated_at = Column(String(255))

class AssetExpensePart(Base):
    __tablename__ = 'asset_expense_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    expense_id = Column(Integer, ForeignKey('asset_expenses.id'))
    category = Column(String(255))
    spare_part = Column(String(255))
    custom_part_name = Column(String(255))
    unit = Column(String(50))
    quantity = Column(Float)
    unit_price = Column(Float)
    total_cost = Column(Float)
    created_at = Column(String(255))

class AssetMaintenance(Base):
    __tablename__ = 'asset_maintenance'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer, ForeignKey('assets.id'))
    maintenance_date = Column(String(255))
    maintenance_type = Column(String(255))
    description = Column(String(255))
    parts_cost = Column(Float)
    labour_cost = Column(Float)
    other_charges = Column(Float, default=0.0)
    discount = Column(Float, default=0.0)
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

class AssetMaintenancePart(Base):
    __tablename__ = 'asset_maintenance_parts'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer, ForeignKey('asset_maintenance.id'))
    category = Column(String(255))
    spare_part = Column(String(255))
    custom_part_name = Column(String(255))
    unit = Column(String(50))
    quantity = Column(Float)
    unit_price = Column(Float)
    total_cost = Column(Float)
    created_at = Column(String(255))

class AssetDocument(Base):
    __tablename__ = 'asset_documents'
    company_id = Column(Integer, ForeignKey('companies.id'))
    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer, ForeignKey('assets.id'))
    document_type = Column(String(255))
    file_path = Column(String(255))
    file_name = Column(String(255))
    description = Column(String(255))
    upload_date = Column(String(255))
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
    expense_id = Column(Integer, ForeignKey('expenses.id'))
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


# =============================================================================
# NOTIFICATION SYSTEM MODELS (Decisions 78–115)
# Provider Management, Health Monitoring, Outage Logs, Delivery Attempts & Recovery
# =============================================================================

class NotificationProvider(Base):
    __tablename__ = 'notification_providers'

    id = Column(Integer, primary_key=True, index=True)
    provider_name = Column(String(100), nullable=False)
    channel = Column(String(20), nullable=False, index=True)  # Email, SMS, Push
    provider_type = Column(String(50), nullable=False)  # SMTP, SENDGRID, AWS_SES, TWILIO, MSG91, FCM, WEBHOOK
    endpoint_url = Column(String(500), nullable=True)
    api_key_encrypted = Column(Text, nullable=True)
    extra_config = Column(Text, nullable=True)  # JSON for port, sender_id, from_email, etc.
    is_active = Column(Boolean, default=False, nullable=False, index=True)
    status = Column(String(20), default='Draft', nullable=False)  # Draft, Active, Inactive, Archived
    created_by_user_id = Column(Integer, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    health = relationship('NotificationProviderHealth', back_populates='provider', uselist=False, cascade='all, delete-orphan')


class NotificationProviderHealth(Base):
    __tablename__ = 'notification_provider_health'

    id = Column(Integer, primary_key=True, index=True)
    provider_id = Column(Integer, ForeignKey('notification_providers.id', ondelete='CASCADE'), unique=True, nullable=False)
    status = Column(String(20), default='UNKNOWN', nullable=False)  # HEALTHY, DEGRADED, DOWN, UNKNOWN
    last_health_check_at = Column(DateTime, nullable=True)
    is_in_outage = Column(Boolean, default=False, nullable=False)
    current_outage_start_at = Column(DateTime, nullable=True)
    last_recovery_at = Column(DateTime, nullable=True)
    current_outage_duration_seconds = Column(Integer, default=0)
    total_outage_duration_seconds = Column(Integer, default=0)
    last_check_status_code = Column(Integer, nullable=True)
    last_check_response_time_ms = Column(Integer, nullable=True)
    error_message = Column(Text, nullable=True)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    provider = relationship('NotificationProvider', back_populates='health')


class NotificationProviderOutageLog(Base):
    __tablename__ = 'notification_provider_outage_logs'

    id = Column(Integer, primary_key=True, index=True)
    provider_id = Column(Integer, ForeignKey('notification_providers.id', ondelete='SET NULL'), nullable=True)
    provider_name = Column(String(100), nullable=False)
    channel = Column(String(20), nullable=False)
    outage_start_at = Column(DateTime, nullable=False)
    recovery_at = Column(DateTime, nullable=True)
    duration_seconds = Column(Integer, default=0)
    error_reason = Column(Text, nullable=True)
    alert_sent_to_superadmin = Column(Boolean, default=False)
    recovery_alert_sent = Column(Boolean, default=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)


class NotificationProviderAudit(Base):
    __tablename__ = 'notification_provider_audits'

    id = Column(Integer, primary_key=True, index=True)
    provider_id = Column(Integer, nullable=True)
    provider_name = Column(String(100), nullable=False)
    channel = Column(String(20), nullable=False)
    action = Column(String(50), nullable=False)  # CREATE, UPDATE, ACTIVATE, DEACTIVATE, REACTIVATE, DELETE_REQUEST, DELETE_APPROVAL, DELETE_EXECUTION
    user_id = Column(Integer, nullable=False)
    username = Column(String(100), nullable=False)
    is_success = Column(Boolean, default=True)
    details = Column(Text, nullable=True)  # Sanitized JSON, NEVER stores credentials
    created_at = Column(DateTime, default=datetime.datetime.utcnow)


class Notification(Base):
    __tablename__ = 'notifications'

    id = Column(Integer, primary_key=True, index=True)
    company_id = Column(Integer, nullable=True, index=True)
    organization_id = Column(Integer, nullable=True, index=True)
    category = Column(String(50), default='GENERAL', index=True)  # PAYROLL, INVOICE, EXPIRY_ALERT, MAINTENANCE, SYSTEM_ALERT
    channel = Column(String(20), nullable=False, index=True)  # Email, SMS, Push
    recipient = Column(String(255), nullable=False, index=True)
    recipient_name = Column(String(255), nullable=True)
    subject = Column(String(255), nullable=True)
    body = Column(Text, nullable=False)
    idempotency_key = Column(String(100), nullable=True, index=True)
    active_provider_id = Column(Integer, ForeignKey('notification_providers.id', ondelete='SET NULL'), nullable=True)
    status = Column(String(30), default='Pending', nullable=False, index=True)  # Pending, Sent, Delivered, Failed, Permanently Failed
    failure_reason = Column(Text, nullable=True)
    retry_count = Column(Integer, default=0)
    max_auto_retries = Column(Integer, default=3)
    manual_resend_count = Column(Integer, default=0)
    max_manual_resends = Column(Integer, default=3)
    next_retry_at = Column(DateTime, nullable=True)
    last_attempt_at = Column(DateTime, nullable=True)
    final_failed_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, index=True)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    attempts = relationship(
        'NotificationDeliveryAttempt',
        back_populates='notification',
        cascade='all, delete-orphan',
        order_by='NotificationDeliveryAttempt.id.asc()'
    )


class NotificationDeliveryAttempt(Base):
    __tablename__ = 'notification_delivery_attempts'

    id = Column(Integer, primary_key=True, index=True)
    notification_id = Column(Integer, ForeignKey('notifications.id', ondelete='CASCADE'), nullable=False, index=True)
    attempt_type = Column(String(20), nullable=False)  # AUTOMATIC, MANUAL
    attempt_number = Column(Integer, nullable=False)  # 1, 2, 3...
    provider_id = Column(Integer, ForeignKey('notification_providers.id', ondelete='SET NULL'), nullable=True)
    provider_name = Column(String(100), nullable=True)
    channel = Column(String(20), nullable=False)
    status = Column(String(20), nullable=False)  # Sent, Delivered, Failed
    error_message = Column(Text, nullable=True)
    provider_response = Column(Text, nullable=True)
    provider_message_id = Column(String(255), nullable=True)
    attempted_by_user_id = Column(Integer, nullable=True)
    attempted_at = Column(DateTime, default=datetime.datetime.utcnow)
    response_at = Column(DateTime, nullable=True)

    notification = relationship('Notification', back_populates='attempts')


class InAppNotification(Base):
    __tablename__ = 'in_app_notifications'
    __table_args__ = (
        Index('ix_inapp_notif_comp_created', 'company_id', 'created_at'),
        Index('ix_inapp_notif_org_created', 'organisation_id', 'created_at'),
        Index('ix_inapp_notif_type_created', 'notification_type', 'created_at'),
        Index('ix_inapp_notif_module_created', 'module', 'created_at'),
    )

    id = Column(Integer, primary_key=True, index=True)
    event_key = Column(String(180), unique=True, nullable=True)
    organisation_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, nullable=True, index=True)
    company_name = Column(String(200), nullable=True)
    actor_user_id = Column(Integer, nullable=True, index=True)
    actor_name = Column(String(150), nullable=True)
    actor_profile_pic = Column(String(500), nullable=True)
    notification_type = Column(String(40), nullable=False, default='activity', index=True)  # activity, asset_expiry, app_update, system
    module = Column(String(80), nullable=False, index=True)
    section = Column(String(100), nullable=True)
    action = Column(String(50), nullable=False, default='Updated')
    entity_type = Column(String(80), nullable=True, index=True)
    entity_id = Column(Integer, nullable=True)
    entity_name = Column(String(255), nullable=True)
    title = Column(String(255), nullable=False)
    message = Column(Text, nullable=False)
    changes_summary = Column(Text, nullable=True)  # Human-readable JSON array of {field, before, after}
    media_url = Column(String(500), nullable=True)
    fallback_icon = Column(String(60), nullable=True)
    target_route = Column(String(100), nullable=True)
    target_params_json = Column(Text, nullable=True)
    required_permission = Column(String(120), nullable=True)
    min_scope = Column(String(30), nullable=False, default='company')  # system, organisation, company
    created_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False, index=True)


class InAppNotificationUserState(Base):
    __tablename__ = 'in_app_notification_user_states'
    __table_args__ = (
        UniqueConstraint('notification_id', 'user_id', name='uq_inapp_notif_user_state'),
        Index('ix_inapp_notif_user_state_lookup', 'user_id', 'is_deleted', 'is_read', 'notification_id'),
    )

    id = Column(Integer, primary_key=True, index=True)
    notification_id = Column(Integer, ForeignKey('in_app_notifications.id', ondelete='CASCADE'), nullable=False, index=True)
    user_id = Column(Integer, nullable=False, index=True)
    is_read = Column(Boolean, default=False, nullable=False)
    read_at = Column(DateTime, nullable=True)
    is_deleted = Column(Boolean, default=False, nullable=False)
    deleted_at = Column(DateTime, nullable=True)


class InAppNotificationWatermark(Base):
    __tablename__ = 'in_app_notification_watermarks'

    user_id = Column(Integer, primary_key=True)
    mark_all_read_before = Column(DateTime, nullable=True)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)


class NotificationActionConfig(Base):
    __tablename__ = 'notification_action_configs'
    __table_args__ = (
        Index('ix_notif_act_cfg_lookup', 'scope', 'organisation_id', 'company_id', 'action_key'),
    )

    id = Column(Integer, primary_key=True, index=True)
    scope = Column(String(20), nullable=False, default='company', index=True)  # system, organisation, company
    organisation_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, nullable=True, index=True)
    action_key = Column(String(120), nullable=False, index=True)
    enabled = Column(Boolean, nullable=False, default=True)
    updated_by = Column(Integer, nullable=True)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)


# =====================================================================
# Universal Asset Management Models (Phase 2 Additive Rollout)
# =====================================================================
from models_assets import (
    AssetType,
    AssetSection,
    AssetLookupField,
    AssetFieldDefinition,
    UniversalAsset,
    AssetFieldValue,
    UniversalAssetDocument,
    AssetDocumentBlob,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
    AssetLegacyMapping,
)


# =====================================================================
# Phase 2 Governance & Audit Architecture Models
# =====================================================================

# Phase 2 Governance & Verification Models Removed (Tables Dropped)
class RecordVerification: pass
class RecordUnlockGrant: pass
class FinancialAmendment: pass


class DailyLedgerBalance(Base):
    __tablename__ = "daily_ledger_balances"

    id = Column(BigInteger().with_variant(Integer, "sqlite"), primary_key=True, autoincrement=True)
    organisation_id = Column(Integer, nullable=False, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="RESTRICT"), nullable=False, index=True)
    account_id = Column(Integer, ForeignKey("accounts.id", ondelete="RESTRICT"), nullable=False, index=True)
    ledger_date = Column(Date, nullable=False, index=True)
    opening_balance = Column(Numeric(15, 2), default=0.00, nullable=False)
    total_credit = Column(Numeric(15, 2), default=0.00, nullable=False)
    total_debit = Column(Numeric(15, 2), default=0.00, nullable=False)
    closing_balance = Column(Numeric(15, 2), default=0.00, nullable=False)
    reconciled_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)
    reconciliation_hash = Column(String(64), nullable=True)
    is_closed = Column(SmallInteger, default=0, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow, nullable=False)

    __table_args__ = (
        UniqueConstraint("company_id", "account_id", "ledger_date", name="uq_ledger_account_date"),
    )


class IdempotencyKey(Base):
    __tablename__ = "idempotency_keys"

    id = Column(BigInteger().with_variant(Integer, "sqlite"), primary_key=True, autoincrement=True)
    organisation_id = Column(Integer, nullable=False, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="RESTRICT"), nullable=False, index=True)
    idempotency_key = Column(String(64), nullable=False)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False)
    request_hash = Column(String(64), nullable=False)
    status = Column(String(20), default="IN_PROGRESS", nullable=False)  # IN_PROGRESS, COMPLETED, FAILED
    response_code = Column(Integer, nullable=True)
    response_body = Column(Text, nullable=True)
    expires_at = Column(DateTime, nullable=False, index=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)

    __table_args__ = (
        UniqueConstraint("company_id", "idempotency_key", name="uq_idempotency_key"),
    )


class AuditChainHead(Base):
    __tablename__ = "audit_chain_heads"

    id = Column(Integer, primary_key=True, autoincrement=True)
    organisation_id = Column(Integer, nullable=False, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="RESTRICT"), nullable=False, unique=True)
    head_index = Column(BigInteger, default=0, nullable=False)
    last_log_hash = Column(String(64), nullable=False)
    last_log_id = Column(BigInteger, nullable=False)
    algorithm = Column(String(32), default="SHA-256", nullable=False)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow, nullable=False)


class UserMFACredential(Base):
    __tablename__ = "user_mfa_credentials"

    id = Column(Integer, primary_key=True, autoincrement=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, unique=True)
    secret_seed = Column(String(255), nullable=False)
    is_enabled = Column(Boolean, default=False, nullable=False)
    recovery_codes = Column(Text, nullable=True)  # JSON-encoded bcrypt-hashed recovery codes
    last_verified_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow, nullable=False)


# Verification Policy & Approval Models Removed (Tables Dropped)
class VerificationPolicy: pass
class VerificationPolicyVerifier: pass
class VerificationPolicyHistory: pass
class RecordVerificationApproval: pass
class RecordEditDeleteRequest: pass


class StoredMediaBlob(Base):
    """Persistent DB binary store for user avatars, org/company logos, and uploaded documents."""
    __tablename__ = "stored_media_blobs"

    id = Column(Integer, primary_key=True, index=True)
    company_id = Column(Integer, nullable=True, index=True)
    organisation_id = Column(Integer, nullable=True, index=True)
    user_id = Column(Integer, nullable=True, index=True)
    media_category = Column(String(50), nullable=False, index=True)  # avatar, company_logo, org_logo, document
    storage_key = Column(String(255), unique=True, nullable=False, index=True)
    original_filename = Column(String(255), nullable=False)
    content_type = Column(String(120), nullable=True)
    file_size = Column(Integer, default=0, nullable=False)
    blob_data = Column(LargeBinary().with_variant(LONGBLOB, "mysql"), nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)


class FinancialPeriod(Base):
    """Company-scoped Financial / Accounting Period (e.g. FY 2026-27)."""
    __tablename__ = "financial_periods"

    id = Column(Integer, primary_key=True, index=True)
    organisation_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="RESTRICT"), nullable=False, index=True)
    name = Column(String(100), nullable=False)
    start_date = Column(String(20), nullable=False, index=True)  # YYYY-MM-DD
    end_date = Column(String(20), nullable=False, index=True)    # YYYY-MM-DD
    status = Column(String(20), default="Open", nullable=False, index=True)  # Open | Closed
    is_initial = Column(Boolean, default=False, nullable=False)
    previous_period_id = Column(Integer, ForeignKey("financial_periods.id", ondelete="SET NULL"), nullable=True, index=True)
    fy_start_month = Column(Integer, default=4, nullable=False)
    notes = Column(Text, nullable=True)
    closed_at = Column(DateTime, nullable=True)
    closed_by = Column(Integer, nullable=True)
    reopened_at = Column(DateTime, nullable=True)
    reopened_by = Column(Integer, nullable=True)
    created_by = Column(Integer, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow, nullable=False)

    __table_args__ = (
        UniqueConstraint("company_id", "name", name="uq_fin_period_company_name"),
        UniqueConstraint("company_id", "start_date", "end_date", name="uq_fin_period_company_dates"),
    )


class PeriodOpeningBalance(Base):
    """Unified Period Opening Balance across Employee Advance, Client, Vendor & Payment Account."""
    __tablename__ = "period_opening_balances"

    id = Column(Integer, primary_key=True, index=True)
    organisation_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="RESTRICT"), nullable=False, index=True)
    period_id = Column(Integer, ForeignKey("financial_periods.id", ondelete="CASCADE"), nullable=False, index=True)
    entity_type = Column(String(40), nullable=False, index=True)  # employee_advance | client | vendor | payment_account
    entity_id = Column(Integer, nullable=False, index=True)
    entity_name = Column(String(255), nullable=True)
    opening_balance = Column(Numeric(15, 2), default=0.00, nullable=False)
    balance_direction = Column(String(16), default="debit", nullable=False)  # debit | credit
    opening_date = Column(String(20), nullable=False)
    source_type = Column(String(30), default="manual", nullable=False)  # manual | carry_forward | adjustment
    source_period_id = Column(Integer, nullable=True)
    reference = Column(String(120), nullable=True)
    remarks = Column(Text, nullable=True)
    is_locked = Column(Boolean, default=False, nullable=False)
    created_by = Column(Integer, nullable=True)
    updated_by = Column(Integer, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow, nullable=False)

    __table_args__ = (
        UniqueConstraint("company_id", "period_id", "entity_type", "entity_id", name="uq_period_opening_entity"),
    )


class PeriodClosingSnapshot(Base):
    """Derived rebuildable closing summary persisted on period close/recalculation."""
    __tablename__ = "period_closing_snapshots"

    id = Column(Integer, primary_key=True, index=True)
    organisation_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="RESTRICT"), nullable=False, index=True)
    period_id = Column(Integer, ForeignKey("financial_periods.id", ondelete="CASCADE"), nullable=False, index=True)
    entity_type = Column(String(40), nullable=False, index=True)
    entity_id = Column(Integer, nullable=False, index=True)
    entity_name = Column(String(255), nullable=True)
    opening_signed = Column(Numeric(15, 2), default=0.00, nullable=False)
    total_increases = Column(Numeric(15, 2), default=0.00, nullable=False)
    total_decreases = Column(Numeric(15, 2), default=0.00, nullable=False)
    closing_signed = Column(Numeric(15, 2), default=0.00, nullable=False)
    closing_balance = Column(Numeric(15, 2), default=0.00, nullable=False)
    closing_direction = Column(String(16), default="debit", nullable=False)
    computed_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)
    computed_by = Column(Integer, nullable=True)

    __table_args__ = (
        UniqueConstraint("company_id", "period_id", "entity_type", "entity_id", name="uq_period_closing_entity"),
    )


class PeriodOpeningBalanceAudit(Base):
    """Immutable audit log of opening balance changes, adjustments, and carry-forwards."""
    __tablename__ = "period_opening_balance_audits"

    id = Column(Integer, primary_key=True, index=True)
    opening_balance_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, nullable=False, index=True)
    period_id = Column(Integer, nullable=False, index=True)
    entity_type = Column(String(40), nullable=False, index=True)
    entity_id = Column(Integer, nullable=False, index=True)
    action = Column(String(40), nullable=False)  # CREATE | ADJUST | CARRY_FORWARD | RECALCULATE
    old_amount = Column(Numeric(15, 2), nullable=True)
    old_direction = Column(String(16), nullable=True)
    new_amount = Column(Numeric(15, 2), nullable=False)
    new_direction = Column(String(16), nullable=False)
    reason = Column(Text, nullable=True)
    changed_by = Column(Integer, nullable=True)
    changed_by_username = Column(String(120), nullable=True)
    changed_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)


class OtherParty(Base):
    """Non-employee, non-vendor, non-client counterparty for General Transactions & Balances."""
    __tablename__ = "other_parties"

    id = Column(Integer, primary_key=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id"), nullable=True, index=True)
    offline_id = Column(String(255), nullable=True, index=True)
    name = Column(String(255), nullable=False, index=True)
    phone = Column(String(100), nullable=True)
    address = Column(String(500), nullable=True)
    bank_accounts = Column(Text, nullable=True)  # JSON list or bank details text
    upi_ids = Column(Text, nullable=True)  # JSON list or UPI IDs text
    remarks = Column(Text, nullable=True)
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow, nullable=False)


class RecycleBinItem(Base):
    """Stores full parent+child snapshots of deleted/reversed records for safe audit inspection and recovery."""
    __tablename__ = "recycle_bin_items"
    __table_args__ = (
        Index("ix_recycle_bin_comp_status_del", "company_id", "status", "deleted_at"),
        Index("ix_recycle_bin_org_status_del", "organisation_id", "status", "deleted_at"),
        Index("ix_recycle_bin_entity", "entity_type", "entity_id"),
    )

    id = Column(Integer, primary_key=True, index=True)
    organisation_id = Column(Integer, nullable=True, index=True)
    company_id = Column(Integer, nullable=True, index=True)
    module = Column(String(80), nullable=False, index=True)
    entity_type = Column(String(100), nullable=False, index=True)
    entity_id = Column(String(100), nullable=False)
    entity_label = Column(String(255), nullable=False)
    action = Column(String(100), nullable=False, default="DELETE")
    record_kind = Column(String(50), nullable=False, default="hard_deleted_archived")  # soft_deleted | hard_deleted_archived | financial_reversal | stock_reversal
    restore_strategy = Column(String(50), nullable=False, default="restore_record")  # restore_record | compensating_reversal | reactivate
    status = Column(String(32), nullable=False, default="BINNED", index=True)  # BINNED | RESTORED | REVERSED | PURGED
    summary = Column(String(500), nullable=True)
    snapshot_json = Column(Text, nullable=False)
    deleted_by_user_id = Column(Integer, nullable=True, index=True)
    deleted_by_username = Column(String(120), nullable=True)
    deleted_by_profile_pic = Column(String(500), nullable=True)
    deleted_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False, index=True)
    restored_by_user_id = Column(Integer, nullable=True)
    restored_by_username = Column(String(120), nullable=True)
    restored_at = Column(DateTime, nullable=True)
    reversal_ref = Column(String(255), nullable=True)
    audit_log_id = Column(Integer, nullable=True, index=True)






