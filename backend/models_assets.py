"""
Universal Asset Management SQLAlchemy Models.
SS Coir Account Manager - Phase 2 Implementation.

Provides the complete database entities for:
- Asset Types (Categories & Scopes)
- Asset Sections (Layout groupings - Decision 05)
- Asset Field Definitions (Dynamic attributes & validations)
- Universal Assets (Physical asset core registry)
- Asset Field Values (Typed EAV store)
- Universal Asset Documents (Metadata)
- Asset Document Blobs (Decoupled LONGBLOB - Decision 34)
- Asset Maintenance Records (Universal servicing & logs)
- Asset Maintenance Particulars (Itemized line costs)
- Asset Maintenance Payments (Voucher entity for multi-payment - Decision 20)
- Asset Legacy Mappings (Migration cross-reference)

Follows strictly additive design: legacy tables (assets, vehicles, factory_assets)
remain completely untouched.
"""

from sqlalchemy import (
    Column, Integer, String, Float, ForeignKey, DateTime, Boolean, Text, LargeBinary, UniqueConstraint, Index
)
from sqlalchemy.dialects.mysql import LONGBLOB
from sqlalchemy.orm import relationship
from database import Base
import datetime
import uuid


class AssetType(Base):
    """
    Asset category master table supporting System, Organisation, and Company hierarchy.
    Examples: Logistics Vehicle, Factory Machinery, Electrical, IT Asset.
    """
    __tablename__ = "asset_types"

    id = Column(Integer, primary_key=True, index=True)
    organization_id = Column(Integer, ForeignKey("organizations.organization_id", ondelete="SET NULL"), nullable=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=True, index=True)
    name = Column(String(100), nullable=False)
    code = Column(String(50), nullable=False, index=True)  # VEHICLE, MACHINERY, ELECTRICAL
    category = Column(String(50), default="General", nullable=False)  # Vehicle, Machinery, Electrical, IT, General
    icon = Column(String(50), default="category")
    description = Column(Text, nullable=True)
    scope = Column(String(20), default="company", nullable=False)  # system, organization, company
    current_version = Column(Integer, default=1, nullable=False)
    is_maintenance_enabled = Column(Boolean, default=True, nullable=False)
    show_core_specifications = Column(Boolean, default=True, nullable=False)
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    __table_args__ = (
        UniqueConstraint("company_id", "code", name="uq_asset_type_company_code"),
    )

    # Relationships
    sections = relationship(
        "AssetSection",
        back_populates="asset_type",
        cascade="all, delete-orphan",
        order_by="AssetSection.sort_order.asc()"
    )
    field_definitions = relationship(
        "AssetFieldDefinition",
        back_populates="asset_type",
        cascade="all, delete-orphan",
        order_by="AssetFieldDefinition.sort_order.asc()"
    )
    assets = relationship("UniversalAsset", back_populates="asset_type")
    versions = relationship(
        "AssetTypeVersion",
        back_populates="asset_type",
        cascade="all, delete-orphan",
        order_by="AssetTypeVersion.version_number.desc()"
    )
    document_requirements = relationship(
        "AssetDocumentRequirement",
        back_populates="asset_type",
        cascade="all, delete-orphan",
        order_by="AssetDocumentRequirement.sort_order.asc()"
    )


class AssetSection(Base):
    """
    UI form layout grouping blocks (Decision 05: Option C Configurable Sections).
    Examples: General Information, Technical Specs, Statutory & Compliance.
    """
    __tablename__ = "asset_sections"

    id = Column(Integer, primary_key=True, index=True)
    asset_type_id = Column(Integer, ForeignKey("asset_types.id", ondelete="CASCADE"), nullable=False, index=True)
    name = Column(String(100), nullable=False)
    section_code = Column(String(50), nullable=False)
    scope = Column(String(20), default="organization", nullable=False)  # organization, company
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=True, index=True)
    sort_order = Column(Integer, default=0, nullable=False)
    is_collapsible = Column(Boolean, default=True, nullable=False)
    is_collapsed_by_default = Column(Boolean, default=False, nullable=False)
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    __table_args__ = (
        UniqueConstraint("asset_type_id", "section_code", name="uq_asset_section_type_code"),
    )

    # Relationships
    asset_type = relationship("AssetType", back_populates="sections")
    field_definitions = relationship(
        "AssetFieldDefinition",
        back_populates="section",
        order_by="AssetFieldDefinition.sort_order.asc()"
    )


class AssetLookupField(Base):
    """
    Master Asset Field Lookup Library (Phase 3 & 4).
    Central, reusable catalog of predefined and custom fields across all asset categories and subtypes.
    Supports system, organisation, and company scopes.
    """
    __tablename__ = "asset_lookup_fields"

    id = Column(Integer, primary_key=True, index=True)
    organization_id = Column(Integer, ForeignKey("organizations.organization_id", ondelete="SET NULL"), nullable=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=True, index=True)
    category = Column(String(100), nullable=False, index=True)  # Category name or "Common Asset Fields"
    subtype = Column(String(100), nullable=True, index=True)   # Specific subtype if applicable
    section_name = Column(String(100), default="General Information", nullable=False)
    field_name = Column(String(100), nullable=False)
    field_code = Column(String(50), nullable=False, index=True)
    display_label = Column(String(150), nullable=False)
    description = Column(Text, nullable=True)
    data_type = Column(String(50), nullable=False)  # short_text, long_text, integer, decimal, currency, percentage, date, datetime, time, dropdown, multi_select, radio, checkbox, yes_no, email, phone, url, document, image, gps, duration, measurement, formula
    input_control = Column(String(50), default="text")
    unit = Column(String(50), nullable=True)
    default_value = Column(Text, nullable=True)
    options_json = Column(Text, nullable=True)
    validation_rules = Column(Text, nullable=True)
    is_required_by_default = Column(Boolean, default=False, nullable=False)
    allow_required_toggle = Column(Boolean, default=True, nullable=False)
    allow_visibility_toggle = Column(Boolean, default=True, nullable=False)
    sort_order = Column(Integer, default=0, nullable=False)
    is_system_default = Column(Boolean, default=False, nullable=False)
    is_custom = Column(Boolean, default=False, nullable=False)
    scope = Column(String(20), default="system", nullable=False)  # system, organization, company
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    __table_args__ = (
        UniqueConstraint("scope", "company_id", "field_code", name="uq_lookup_field_scope_company_code"),
    )


class AssetFieldDefinition(Base):
    """
    Granular dynamic field specifications, validation rules, and input controls.
    Supports 23 typed inputs including employee_lookup, account_lookup, measurement, etc.
    """
    __tablename__ = "asset_field_definitions"

    id = Column(Integer, primary_key=True, index=True)
    asset_type_id = Column(Integer, ForeignKey("asset_types.id", ondelete="CASCADE"), nullable=False, index=True)
    section_id = Column(Integer, ForeignKey("asset_sections.id", ondelete="SET NULL"), nullable=True, index=True)
    lookup_field_id = Column(Integer, ForeignKey("asset_lookup_fields.id", ondelete="SET NULL"), nullable=True, index=True)
    field_name = Column(String(100), nullable=False)
    field_code = Column(String(50), nullable=False, index=True)
    field_type = Column(String(50), nullable=False)  # text, number, decimal, currency, date, dropdown, multi_select, checkbox, yes_no, multiline, employee_lookup, account_lookup, percentage, datetime, time, email, phone, url, document, image, gps, duration, measurement, formula
    scope = Column(String(20), default="organization", nullable=False)  # organization, company
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=True, index=True)
    unit = Column(String(50), nullable=True)
    is_required = Column(Boolean, default=False, nullable=False)
    default_value = Column(Text, nullable=True)
    placeholder = Column(String(255), nullable=True)
    help_text = Column(String(255), nullable=True)
    validation_rules = Column(Text, nullable=True)  # JSON: {"min": 0, "max": 100, "regex": "..."}
    lookup_category = Column(String(100), nullable=True)  # Links to app_configurations or contextual lookup
    options_json = Column(Text, nullable=True)  # JSON array for fixed dropdown options
    sort_order = Column(Integer, default=0, nullable=False)
    target = Column(String(50), default='asset', nullable=False)  # asset, maintenance
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    __table_args__ = (
        UniqueConstraint("asset_type_id", "field_code", name="uq_field_def_type_code"),
    )

    # Relationships
    asset_type = relationship("AssetType", back_populates="field_definitions")
    section = relationship("AssetSection", back_populates="field_definitions")
    lookup_field = relationship("AssetLookupField")
    field_values = relationship("AssetFieldValue", back_populates="field_definition", cascade="all, delete-orphan")


class UniversalAsset(Base):
    """
    Authoritative physical asset core registry.
    Retains universal core columns with dynamic attributes linked in asset_field_values.
    """
    __tablename__ = "universal_assets"

    id = Column(Integer, primary_key=True, index=True)
    asset_uuid = Column(String(36), default=lambda: str(uuid.uuid4()), unique=True, index=True, nullable=False)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=False, index=True)
    organization_id = Column(Integer, ForeignKey("organizations.organization_id", ondelete="SET NULL"), nullable=True, index=True)
    asset_type_id = Column(Integer, ForeignKey("asset_types.id", ondelete="RESTRICT"), nullable=False, index=True)
    category_version_id = Column(Integer, ForeignKey("asset_type_versions.id", ondelete="RESTRICT"), nullable=True, index=True)
    asset_code = Column(String(100), nullable=False, index=True)
    name = Column(String(255), nullable=False)
    description = Column(Text, nullable=True)
    model = Column(String(255), nullable=True)
    serial_number = Column(String(255), nullable=True)
    location = Column(String(255), nullable=True)
    purchase_date = Column(DateTime, nullable=True)
    purchase_cost = Column(Float, default=0.0)
    salvage_value = Column(Float, default=0.0)
    status = Column(String(50), default="Active", nullable=False)  # Active, Under Maintenance, Breakdown, Decommissioned, Disposed
    assigned_to_id = Column(Integer, ForeignKey("employees.id", ondelete="SET NULL"), nullable=True, index=True)
    primary_image_id = Column(Integer, nullable=True)
    notes = Column(Text, nullable=True)
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        UniqueConstraint("company_id", "asset_code", name="uq_universal_asset_company_code"),
        Index("ix_universal_assets_comp_active_status", "company_id", "is_active", "status"),
        Index("ix_universal_assets_comp_type", "company_id", "asset_type_id"),
    )

    # Relationships
    asset_type = relationship("AssetType", back_populates="assets")
    category_version = relationship("AssetTypeVersion")
    field_values = relationship("AssetFieldValue", back_populates="asset", cascade="all, delete-orphan")
    documents = relationship("UniversalAssetDocument", back_populates="asset", cascade="all, delete-orphan")
    maintenance_records = relationship("AssetMaintenanceRecord", back_populates="asset", cascade="all, delete-orphan")
    legacy_mappings = relationship("AssetLegacyMapping", back_populates="asset", cascade="all, delete-orphan")


class AssetFieldValue(Base):
    """
    Normalized strongly-typed store for dynamic and custom field values.
    Preserves historical values non-destructively (Decision 04).
    """
    __tablename__ = "asset_field_values"

    id = Column(Integer, primary_key=True, index=True)
    asset_id = Column(Integer, ForeignKey("universal_assets.id", ondelete="CASCADE"), nullable=False, index=True)
    field_def_id = Column(Integer, ForeignKey("asset_field_definitions.id", ondelete="CASCADE"), nullable=False, index=True)
    value_text = Column(Text, nullable=True)
    value_number = Column(Float, nullable=True)
    value_date = Column(DateTime, nullable=True)
    value_boolean = Column(Boolean, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    __table_args__ = (
        UniqueConstraint("asset_id", "field_def_id", name="uq_asset_field_val"),
    )

    # Relationships
    asset = relationship("UniversalAsset", back_populates="field_values")
    field_definition = relationship("AssetFieldDefinition", back_populates="field_values")


class UniversalAssetDocument(Base):
    """
    Metadata for statutory documents, warranty cards, RC, insurance, and photos.
    Binary data is decoupled into AssetDocumentBlob (Decisions 33 & 34).
    """
    __tablename__ = "universal_asset_documents"

    id = Column(Integer, primary_key=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=False, index=True)
    asset_id = Column(Integer, ForeignKey("universal_assets.id", ondelete="CASCADE"), nullable=True, index=True)
    requirement_id = Column(Integer, ForeignKey("asset_document_requirements.id", ondelete="SET NULL"), nullable=True, index=True)
    maintenance_id = Column(Integer, nullable=True, index=True)
    document_category = Column(String(50), default="General", nullable=False)  # RC, Insurance, FC, Pollution, Invoice, Warranty, Contract, Photo
    title = Column(String(255), nullable=False)
    file_name = Column(String(255), nullable=False)
    file_size = Column(Integer, nullable=False)  # Bytes
    mime_type = Column(String(100), nullable=False)
    sha256_hash = Column(String(64), nullable=True)
    provider = Column(String(255), nullable=True)
    document_number = Column(String(100), nullable=True)
    version_number = Column(Integer, default=1, nullable=False)
    is_current_version = Column(Boolean, default=True, nullable=False)
    verification_status = Column(String(50), default="Pending", nullable=False)
    effective_date = Column(DateTime, nullable=True)
    expiry_date = Column(DateTime, nullable=True)
    comments = Column(Text, nullable=True)
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    # Relationships
    asset = relationship("UniversalAsset", back_populates="documents")
    requirement = relationship("AssetDocumentRequirement", back_populates="documents")
    notifications = relationship("AssetDocumentNotification", back_populates="document", cascade="all, delete-orphan")
    blob_data = relationship("AssetDocumentBlob", back_populates="document", uselist=False, cascade="all, delete-orphan")


class AssetTypeVersion(Base):
    """
    Immutable version snapshot for an asset category schema.
    Guarantees historical assets render faithfully to the version active at their registration time.
    """
    __tablename__ = "asset_type_versions"

    id = Column(Integer, primary_key=True, index=True)
    asset_type_id = Column(Integer, ForeignKey("asset_types.id", ondelete="CASCADE"), nullable=False, index=True)
    version_number = Column(Integer, nullable=False)
    schema_snapshot_json = Column(Text, nullable=False)
    change_summary = Column(String(255), nullable=True)
    published_by_user_id = Column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    published_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)

    __table_args__ = (
        UniqueConstraint("asset_type_id", "version_number", name="uq_asset_type_version"),
    )

    asset_type = relationship("AssetType", back_populates="versions")


class AssetDocumentRequirement(Base):
    """
    Category-level document requirement configuration (e.g. RC, Insurance, FC, Pollution).
    Supports organization-wide requirements and company-specific extensions.
    """
    __tablename__ = "asset_document_requirements"

    id = Column(Integer, primary_key=True, index=True)
    asset_type_id = Column(Integer, ForeignKey("asset_types.id", ondelete="CASCADE"), nullable=False, index=True)
    document_name = Column(String(150), nullable=False)
    document_code = Column(String(50), nullable=False)
    description = Column(Text, nullable=True)
    scope = Column(String(20), default="organization", nullable=False)  # organization, company
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=True, index=True)
    is_required = Column(Boolean, default=False, nullable=False)
    allow_multiple = Column(Boolean, default=False, nullable=False)
    track_expiry = Column(Boolean, default=True, nullable=False)
    lead_days_critical = Column(Integer, default=7, nullable=False)
    lead_days_warning = Column(Integer, default=30, nullable=False)
    lead_days_upcoming = Column(Integer, default=60, nullable=False)
    sort_order = Column(Integer, default=0, nullable=False)
    target = Column(String(50), default='asset', nullable=False)  # asset, maintenance
    is_active = Column(Boolean, default=True, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    __table_args__ = (
        UniqueConstraint("asset_type_id", "scope", "company_id", "document_code", name="uq_doc_req_type_code"),
    )

    asset_type = relationship("AssetType", back_populates="document_requirements")
    documents = relationship("UniversalAssetDocument", back_populates="requirement")


class AssetDocumentNotification(Base):
    """
    Deduplication log for document expiry alerts.
    Prevents duplicate notifications across multi-stage expiry evaluations (Upcoming, Warning, Critical, Expired).
    """
    __tablename__ = "asset_document_notifications"

    id = Column(Integer, primary_key=True, index=True)
    document_id = Column(Integer, ForeignKey("universal_asset_documents.id", ondelete="CASCADE"), nullable=False, index=True)
    asset_id = Column(Integer, ForeignKey("universal_assets.id", ondelete="CASCADE"), nullable=False, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=False, index=True)
    notification_stage = Column(String(30), nullable=False)  # Upcoming, Warning, Critical, Expired
    days_remaining = Column(Integer, nullable=False)
    notified_at = Column(DateTime, default=datetime.datetime.utcnow, nullable=False)

    __table_args__ = (
        UniqueConstraint("document_id", "notification_stage", name="uq_doc_notif_stage"),
    )

    document = relationship("UniversalAssetDocument", back_populates="notifications")


class AssetDocumentBlob(Base):
    """
    Decoupled LONGBLOB binary store for uploaded files (Decision 34 Option A).
    Isolated from metadata queries to avoid memory bloat and connection starvation.
    """
    __tablename__ = "asset_document_blobs"

    id = Column(Integer, primary_key=True, index=True)
    document_id = Column(Integer, ForeignKey("universal_asset_documents.id", ondelete="CASCADE"), unique=True, nullable=False, index=True)
    blob_data = Column(LargeBinary().with_variant(LONGBLOB, "mysql"), nullable=False)
    chunk_count = Column(Integer, default=1, nullable=False)
    is_compressed = Column(Boolean, default=False, nullable=False)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)

    # Relationships
    document = relationship("UniversalAssetDocument", back_populates="blob_data")


class AssetMaintenanceRecord(Base):
    """
    Universal service logs, repair batches, scheduled maintenance, and breakdown logs.
    Linked to itemized particulars and payment vouchers.
    """
    __tablename__ = "asset_maintenance_records"

    id = Column(Integer, primary_key=True, index=True)
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=False, index=True)
    asset_id = Column(Integer, ForeignKey("universal_assets.id", ondelete="RESTRICT"), nullable=False, index=True)
    maintenance_code = Column(String(50), nullable=False, index=True)  # MNT-202610-001
    maintenance_type = Column(String(50), default="Periodic Service", nullable=False)  # Preventive, Breakdown, Periodic Service, Inspection, Overhaul
    maintenance_date = Column(DateTime, nullable=False)
    completion_date = Column(DateTime, nullable=True)
    status = Column(String(50), default="Scheduled", nullable=False)  # Scheduled, In Progress, Completed, Cancelled
    priority = Column(String(20), default="Medium", nullable=False)  # Low, Medium, High, Critical
    service_center = Column(String(255), nullable=True)
    technician_name = Column(String(255), nullable=True)
    work_order_number = Column(String(100), nullable=True)
    invoice_number = Column(String(100), nullable=True)
    invoice_date = Column(DateTime, nullable=True)
    total_cost = Column(Float, default=0.0)
    total_paid = Column(Float, default=0.0)
    total_outstanding = Column(Float, default=0.0)
    payment_status = Column(String(50), default="UNPAID", nullable=False)  # UNPAID, PARTIALLY PAID, FULLY PAID, OVERPAID, ADVANCE PAID, REFUNDED
    next_service_date = Column(DateTime, nullable=True)
    notes = Column(Text, nullable=True)
    custom_fields_json = Column(Text, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_univ_asset_docs_comp_active_exp", "company_id", "is_active", "is_current_version", "expiry_date"),
        Index("ix_univ_asset_docs_asset_active_cur", "asset_id", "is_active", "is_current_version"),
    )

    __table_args__ = (
        UniqueConstraint("company_id", "maintenance_code", name="uq_maint_company_code"),
        Index("ix_asset_maint_comp_asset", "company_id", "asset_id"),
        Index("ix_asset_maint_comp_date", "company_id", "maintenance_date"),
        Index("ix_asset_maint_comp_status_pay", "company_id", "status", "payment_status"),
    )

    # Relationships
    asset = relationship("UniversalAsset", back_populates="maintenance_records")
    particulars = relationship(
        "AssetMaintenanceParticular",
        back_populates="maintenance",
        cascade="all, delete-orphan",
        order_by="AssetMaintenanceParticular.id.asc()"
    )
    payments = relationship(
        "AssetMaintenancePayment",
        back_populates="maintenance",
        cascade="all, delete-orphan",
        order_by="AssetMaintenancePayment.payment_date.asc()"
    )


class AssetMaintenanceParticular(Base):
    """
    Line-item particulars for a maintenance event (parts, labour, lubricants, lathe work).
    """
    __tablename__ = "asset_maintenance_particulars"

    id = Column(Integer, primary_key=True, index=True)
    maintenance_id = Column(Integer, ForeignKey("asset_maintenance_records.id", ondelete="CASCADE"), nullable=False, index=True)
    particular_type = Column(String(50), default="Spare Part", nullable=False)  # Spare Part, Labour, Lubricant/Oil, Machining/Lathe, Other
    item_description = Column(String(255), nullable=False)
    spare_part_id = Column(Integer, ForeignKey("spare_parts.id", ondelete="SET NULL"), nullable=True, index=True)
    quantity = Column(Float, default=1.0, nullable=False)
    unit = Column(String(50), default="Nos", nullable=True)
    unit_price = Column(Float, default=0.0, nullable=False)
    amount = Column(Float, default=0.0, nullable=False)
    notes = Column(Text, nullable=True)
    custom_fields_json = Column(Text, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)

    # Relationships
    maintenance = relationship("AssetMaintenanceRecord", back_populates="particulars")


class AssetMaintenancePayment(Base):
    """
    Maintenance payment voucher entity (Decision 20).
    Enables $1 -> N$ payment vouchers against one maintenance event.
    Supports Advance payments, Part payments, Final settlements, and Refunds.
    Directly interfaces with TransactionService.saveTransaction(sourceRecordId = voucher_id).
    """
    __tablename__ = "asset_maintenance_payments"

    id = Column(Integer, primary_key=True, index=True)
    voucher_number = Column(String(50), unique=True, index=True, nullable=False)  # AMP-202610-001
    company_id = Column(Integer, ForeignKey("companies.id", ondelete="CASCADE"), nullable=False, index=True)
    maintenance_id = Column(Integer, ForeignKey("asset_maintenance_records.id", ondelete="CASCADE"), nullable=False, index=True)
    payment_date = Column(DateTime, nullable=False)
    payment_type = Column(String(50), default="Part Payment", nullable=False)  # Advance, Part Payment, Final Settlement, Refund, Adjustment
    payment_mode = Column(String(50), default="Bank Transfer", nullable=False)  # Cash, Bank Transfer, Cheque, UPI
    payment_account = Column(String(100), nullable=False)  # Name of account in accounts table
    amount = Column(Float, default=0.0, nullable=False)
    reference_number = Column(String(100), nullable=True)  # Cheque no, UTR, Txn ID
    notes = Column(Text, nullable=True)
    financial_transaction_id = Column(Integer, nullable=True, index=True)  # Foreign key to transactions.id
    is_settled = Column(Boolean, default=True, nullable=False)
    created_by_user_id = Column(Integer, nullable=True)
    created_at = Column(DateTime, default=datetime.datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.datetime.utcnow, onupdate=datetime.datetime.utcnow)

    __table_args__ = (
        Index("ix_asset_maint_pay_comp_maint", "company_id", "maintenance_id"),
    )

    # Relationships
    maintenance = relationship("AssetMaintenanceRecord", back_populates="payments")


class AssetLegacyMapping(Base):
    """
    Legacy ID cross-reference table to maintain 100% relational integrity with historical data.
    """
    __tablename__ = "asset_legacy_mappings"

    id = Column(Integer, primary_key=True, index=True)
    universal_asset_id = Column(Integer, ForeignKey("universal_assets.id", ondelete="CASCADE"), nullable=False, index=True)
    legacy_module = Column(String(50), nullable=False)  # vehicles, factory_assets, assets
    legacy_table = Column(String(50), nullable=False)  # vehicles, factory_assets, assets
    legacy_id = Column(Integer, nullable=False, index=True)
    migrated_at = Column(DateTime, default=datetime.datetime.utcnow)

    __table_args__ = (
        UniqueConstraint("legacy_table", "legacy_id", name="uq_legacy_map"),
    )

    # Relationships
    asset = relationship("UniversalAsset", back_populates="legacy_mappings")

