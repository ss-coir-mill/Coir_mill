"""
Universal Asset Management Configuration Router.
SS Coir Account Manager - Phase 4 Implementation & RBAC/Org Extension.

Provides REST API endpoints for:
- Asset Types (System, Organisation, and Company hierarchy)
- Asset Sections (UI Layout groupings - Decision 05 Option C)
- Dynamic Field Definitions (Typed attributes, validations, options - Decisions 02, 04)
- Central Asset Lookup Field Library integration
- Asset Document Requirements Configuration (Multi-stage expiry, rules)
- Category Versioning & Snapshot Publication (Immutable historical snapshots)
- Consolidated Form Schema Generator for Flutter DynamicFormRenderer
- Predefined Industry Templates Seeding
"""

import json
import logging
import re
from typing import List, Optional, Any, Dict
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Query, Header, status
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_, func

import database
import auth
import models
from models_assets import (
    AssetType, AssetSection, AssetFieldDefinition, UniversalAsset, AssetLookupField,
    AssetTypeVersion, AssetDocumentRequirement, AssetDocumentNotification, UniversalAssetDocument,
    AssetFieldValue
)
from asset_lookup_library import ASSET_LOOKUP_FIELDS
from rbac import RBACService

logger = logging.getLogger(__name__)


router = APIRouter(prefix="/api/v1/asset-config", tags=["universal asset configuration"])


# =========================================================================
# Pydantic Request / Response Schemas
# =========================================================================

DEFAULT_CORE_FIELDS = [
    {"field_name": "Asset Code / Registration No", "field_code": "asset_code", "field_type": "text", "is_required": True, "description": "Unique asset identifier or vehicle registration number"},
    {"field_name": "Asset Name / Title", "field_code": "name", "field_type": "text", "is_required": True, "description": "Primary display name or equipment title"},
    {"field_name": "Model / Make", "field_code": "model", "field_type": "text", "is_required": False, "description": "Manufacturer, model number, or brand make"},
    {"field_name": "Serial / Engine No", "field_code": "serial_number", "field_type": "text", "is_required": False, "description": "Manufacturer serial number, chassis or engine number"},
    {"field_name": "Physical Location / Shed", "field_code": "location", "field_type": "text", "is_required": False, "description": "Plant location, department, shed or yard location"},
    {"field_name": "Lifecycle Status", "field_code": "status", "field_type": "dropdown", "is_required": True, "description": "Current operating condition (Active, Maintenance, Breakdown, etc.)"},
    {"field_name": "Purchase / Acquisition Date", "field_code": "purchase_date", "field_type": "date", "is_required": False, "description": "Date when the asset was acquired or capitalized"},
    {"field_name": "Asset Purchase Cost", "field_code": "purchase_cost", "field_type": "currency", "unit": "₹", "is_required": False, "description": "Original acquisition price used for Asset Valuation & TCO (NOT maintenance expense)"},
    {"field_name": "Salvage / Residual Value", "field_code": "salvage_value", "field_type": "currency", "unit": "₹", "is_required": False, "description": "Estimated residual or scrap recovery value at end of asset life"},
    {"field_name": "Assigned Custodian", "field_code": "assigned_to_id", "field_type": "employee_lookup", "is_required": False, "description": "Employee or technician assigned as custodian"},
    {"field_name": "Notes / Remarks", "field_code": "notes", "field_type": "textarea", "is_required": False, "description": "General remarks, technical notes, or operational comments"},
]


def _validate_unified_category_items(payload: "UnifiedCategoryCreate") -> None:
    """Validate that a unified category payload has no duplicate field names/codes or document rules."""
    seen_all_codes: set[str] = set()
    if payload.core_fields:
        for cf in payload.core_fields:
            cf_name = (cf.get("field_name") or cf.get("field_code") or "").strip()
            cf_code = (cf.get("field_code") or re.sub(r"[^A-Za-z0-9]+", "_", cf_name)).strip("_").lower()
            if cf_code:
                seen_all_codes.add(cf_code)

    seen_asset_names: set[str] = set()
    for f in payload.fields:
        f_name = (f.field_name or "").strip()
        if not f_name:
            continue
        f_code = (f.field_code.strip().lower() if f.field_code and f.field_code.strip()
                  else re.sub(r"[^A-Za-z0-9]+", "_", f_name).strip("_").lower())
        if f_name.lower() in seen_asset_names:
            raise HTTPException(
                status_code=400,
                detail=f"Duplicate asset field '{f_name}'. Each field name in a category must be unique.",
            )
        if f_code in seen_all_codes:
            raise HTTPException(
                status_code=400,
                detail=f"Duplicate field '{f_name}' ({f_code}). This field already exists in the category.",
            )
        seen_asset_names.add(f_name.lower())
        seen_all_codes.add(f_code)

    if payload.is_maintenance_enabled:
        seen_maint_names: set[str] = set()
        for mf in payload.maintenance_fields:
            mf_name = (mf.field_name or "").strip()
            if not mf_name:
                continue
            mf_code = (mf.field_code.strip().lower() if mf.field_code and mf.field_code.strip()
                       else re.sub(r"[^A-Za-z0-9]+", "_", mf_name).strip("_").lower())
            if mf_name.lower() in seen_maint_names:
                raise HTTPException(
                    status_code=400,
                    detail=f"Duplicate maintenance field '{mf_name}'. Each maintenance field must be unique.",
                )
            if mf_code in seen_all_codes:
                raise HTTPException(
                    status_code=400,
                    detail=f"Duplicate field key '{mf_code}' for '{mf_name}'. Please rename or remove the duplicate.",
                )
            seen_maint_names.add(mf_name.lower())
            seen_all_codes.add(mf_code)

    seen_doc_codes: set[str] = set()
    seen_doc_names: set[str] = set()
    for dr in payload.document_requirements:
        d_name = (dr.document_name or "").strip()
        if not d_name:
            continue
        d_code = (dr.document_code.strip().lower() if dr.document_code and dr.document_code.strip()
                  else re.sub(r"[^A-Za-z0-9]+", "_", d_name).strip("_").lower())
        if d_name.lower() in seen_doc_names or d_code in seen_doc_codes:
            raise HTTPException(
                status_code=400,
                detail=f"Duplicate document requirement '{d_name}'. Each document requirement must be unique.",
            )
        seen_doc_names.add(d_name.lower())
        seen_doc_codes.add(d_code)


def _extract_is_expiry_date(validation_rules: Optional[str]) -> bool:
    """Return True if validation_rules JSON marks this field as an expiry date indicator."""
    if not validation_rules:
        return False
    try:
        vr = json.loads(validation_rules)
        if isinstance(vr, dict):
            return bool(vr.get("is_expiry_date", False))
    except Exception:
        pass
    return False


def _merge_expiry_validation_rules(
    existing_rules: Optional[str],
    is_expiry_date: Optional[bool],
) -> Optional[str]:
    """Merge is_expiry_date flag into validation_rules JSON string cleanly."""
    vr: Dict[str, Any] = {}
    if existing_rules:
        try:
            parsed = json.loads(existing_rules)
            if isinstance(parsed, dict):
                vr = parsed
        except Exception:
            vr = {}
    if is_expiry_date is not None:
        if is_expiry_date:
            vr["is_expiry_date"] = True
        else:
            vr.pop("is_expiry_date", None)
    return json.dumps(vr) if vr else None


class AssetTypeBase(BaseModel):
    name: str = Field(..., max_length=100)
    code: str = Field(..., max_length=50)
    category: str = Field("General", max_length=50)
    icon: Optional[str] = "category"
    description: Optional[str] = None
    scope: str = Field("organization", max_length=20)  # system, organization, company
    current_version: int = 1
    is_active: bool = True
    is_maintenance_enabled: bool = True
    show_core_specifications: bool = True
    core_fields: Optional[List[Dict[str, Any]]] = None


class AssetTypeCreate(AssetTypeBase):
    pass


class AssetTypeUpdate(BaseModel):
    name: Optional[str] = None
    category: Optional[str] = None
    icon: Optional[str] = None
    description: Optional[str] = None
    is_active: Optional[bool] = None
    show_core_specifications: Optional[bool] = None


class AssetTypeOut(AssetTypeBase):
    id: int
    company_id: Optional[int] = None
    organization_id: Optional[int] = None
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class AssetSectionBase(BaseModel):
    name: str = Field(..., max_length=100)
    section_code: str = Field(..., max_length=50)
    scope: str = Field("organization", max_length=20)
    company_id: Optional[int] = None
    sort_order: int = 0
    is_collapsible: bool = True
    is_collapsed_by_default: bool = False
    is_active: bool = True


class AssetSectionCreate(AssetSectionBase):
    pass


class AssetSectionUpdate(BaseModel):
    name: Optional[str] = None
    sort_order: Optional[int] = None
    is_collapsible: Optional[bool] = None
    is_collapsed_by_default: Optional[bool] = None
    is_active: Optional[bool] = None


class AssetSectionOut(AssetSectionBase):
    id: int
    asset_type_id: int
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class AssetFieldDefBase(BaseModel):
    section_id: Optional[int] = None
    lookup_field_id: Optional[int] = None
    field_name: str = Field(..., max_length=100)
    field_code: str = Field(..., max_length=50)
    field_type: str = Field(..., max_length=50)
    scope: str = Field("organization", max_length=20)
    company_id: Optional[int] = None
    unit: Optional[str] = None
    is_required: bool = False
    default_value: Optional[str] = None
    placeholder: Optional[str] = None
    help_text: Optional[str] = None
    validation_rules: Optional[str] = None
    is_expiry_date: bool = False
    lookup_category: Optional[str] = None
    options_json: Optional[str] = None
    sort_order: int = 0
    is_active: bool = True
    is_locked: Optional[bool] = False
    is_admin_protected: Optional[bool] = False
    source: Optional[str] = None
    target: Optional[str] = "asset"


class AssetFieldDefCreate(AssetFieldDefBase):
    pass


class AssetFieldDefUpdate(BaseModel):
    section_id: Optional[int] = None
    lookup_field_id: Optional[int] = None
    field_name: Optional[str] = None
    field_type: Optional[str] = None
    unit: Optional[str] = None
    is_required: Optional[bool] = None
    default_value: Optional[str] = None
    placeholder: Optional[str] = None
    help_text: Optional[str] = None
    validation_rules: Optional[str] = None
    is_expiry_date: Optional[bool] = None
    lookup_category: Optional[str] = None
    options_json: Optional[str] = None
    sort_order: Optional[int] = None
    is_active: Optional[bool] = None


class AssetFieldDefOut(AssetFieldDefBase):
    id: int
    asset_type_id: int
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


# Lookup Field Library Pydantic Schemas
class AssetLookupFieldBase(BaseModel):
    category: str = Field(..., max_length=100)
    subtype: Optional[str] = None
    section_name: str = Field("General Information", max_length=100)
    field_name: str = Field(..., max_length=100)
    field_code: str = Field(..., max_length=50)
    display_label: str = Field(..., max_length=150)
    description: Optional[str] = None
    data_type: str = Field("short_text", max_length=50)
    input_control: str = Field("text", max_length=50)
    unit: Optional[str] = None
    default_value: Optional[str] = None
    options_json: Optional[str] = None
    validation_rules: Optional[str] = None
    is_expiry_date: bool = False
    is_required_by_default: bool = False
    allow_required_toggle: bool = True
    allow_visibility_toggle: bool = True
    sort_order: int = 0
    is_system_default: bool = False
    is_custom: bool = False
    scope: str = "system"
    is_active: bool = True


class AssetLookupFieldCreate(AssetLookupFieldBase):
    source: Optional[str] = None
    is_admin_protected: Optional[bool] = None


class AssetLookupFieldOut(AssetLookupFieldBase):
    id: int
    company_id: Optional[int] = None
    source: Optional[str] = "suggestion"
    is_admin_protected: Optional[bool] = False
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class AssetLookupFieldUpdate(BaseModel):
    display_label: Optional[str] = None
    description: Optional[str] = None
    category: Optional[str] = None
    data_type: Optional[str] = None
    input_control: Optional[str] = None
    unit: Optional[str] = None
    options_json: Optional[str] = None
    is_required_by_default: Optional[bool] = None
    is_active: Optional[bool] = None
    sort_order: Optional[int] = None
    validation_rules: Optional[str] = None
    is_expiry_date: Optional[bool] = None
    is_admin_protected: Optional[bool] = None


class AddFromLookupPayload(BaseModel):
    lookup_field_id: int
    section_id: Optional[int] = None
    sort_order: Optional[int] = None
    is_required: Optional[bool] = None
    custom_label: Optional[str] = None


class ReorderFieldItem(BaseModel):
    field_id: int
    sort_order: int
    section_id: Optional[int] = None


class BulkReorderPayload(BaseModel):
    items: List[ReorderFieldItem]


# Document Requirement Pydantic Schemas
class AssetDocumentRequirementBase(BaseModel):
    document_name: str = Field(..., max_length=150)
    document_code: str = Field(..., max_length=50)
    description: Optional[str] = None
    scope: str = Field("organization", max_length=20)
    company_id: Optional[int] = None
    is_required: bool = False
    allow_multiple: bool = False
    track_expiry: bool = True
    lead_days_critical: int = 7
    lead_days_warning: int = 30
    lead_days_upcoming: int = 60
    sort_order: int = 0
    is_active: bool = True


class AssetDocumentRequirementCreate(AssetDocumentRequirementBase):
    pass


class AssetDocumentRequirementUpdate(BaseModel):
    document_name: Optional[str] = None
    description: Optional[str] = None
    is_required: Optional[bool] = None
    allow_multiple: Optional[bool] = None
    track_expiry: Optional[bool] = None
    lead_days_critical: Optional[int] = None
    lead_days_warning: Optional[int] = None
    lead_days_upcoming: Optional[int] = None
    sort_order: Optional[int] = None
    is_active: Optional[bool] = None


class AssetDocumentRequirementOut(AssetDocumentRequirementBase):
    id: int
    asset_type_id: int
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class PublishVersionIn(BaseModel):
    change_summary: Optional[str] = "Version update"


class AssetTypeVersionOut(BaseModel):
    id: int
    asset_type_id: int
    version_number: int
    change_summary: Optional[str] = None
    published_by_user_id: Optional[int] = None
    published_at: datetime

    class Config:
        from_attributes = True


class DynamicFormSectionSchema(BaseModel):
    section: AssetSectionOut
    fields: List[AssetFieldDefOut] = []


class DynamicFormSchemaOut(BaseModel):
    asset_type: AssetTypeOut
    sections: List[DynamicFormSectionSchema] = []
    unsectioned_fields: List[AssetFieldDefOut] = []
    document_requirements: List[AssetDocumentRequirementOut] = []
    version_number: int = 1
    has_asset_picture: bool = False


# =========================================================================
# RBAC & Tenant Verification Helpers (Strict Deny-By-Default, No Admin Bypass)
# =========================================================================

class UnifiedFieldInput(BaseModel):
    lookup_field_id: Optional[int] = None
    field_name: str = Field(..., max_length=100)
    field_code: Optional[str] = None
    field_type: str = Field("text", max_length=50)
    unit: Optional[str] = None
    is_required: bool = False
    default_value: Optional[str] = None
    placeholder: Optional[str] = None
    options_json: Optional[str] = None
    validation_rules: Optional[str] = None
    is_expiry_date: bool = False
    sort_order: int = 0


class UnifiedDocReqInput(BaseModel):
    document_name: str = Field(..., max_length=150)
    document_code: Optional[str] = None
    description: Optional[str] = None
    is_required: bool = False
    allow_multiple: bool = False
    track_expiry: bool = True
    lead_days_critical: int = 7
    lead_days_warning: int = 30
    lead_days_upcoming: int = 60
    sort_order: int = 0


class UnifiedCategoryCreate(BaseModel):
    name: str = Field(..., max_length=100)
    code: Optional[str] = None
    category: str = Field("General", max_length=50)
    icon: Optional[str] = "category"
    description: Optional[str] = None
    scope: str = Field("organization", max_length=20)
    fields: List[UnifiedFieldInput] = []
    document_requirements: List[UnifiedDocReqInput] = []
    is_maintenance_enabled: bool = True
    show_core_specifications: bool = True
    core_fields: Optional[List[Dict[str, Any]]] = None
    maintenance_fields: List[UnifiedFieldInput] = []
    maintenance_document_requirements: List[UnifiedDocReqInput] = []


class UnifiedCategoryCreateOut(BaseModel):
    id: int
    name: str
    code: str
    category: str
    icon: Optional[str] = None
    description: Optional[str] = None
    scope: str
    current_version: int
    fields_count: int
    doc_requirements_count: int
    is_maintenance_enabled: bool = True
    show_core_specifications: bool = True
    maintenance_fields_count: int = 0
    maintenance_doc_requirements_count: int = 0
    version_id: Optional[int] = None
    created_at: Optional[datetime] = None


class CoreFieldDefaultsUpdate(BaseModel):
    protected_field_codes: List[str] = Field(..., description="List of standard core field codes designated as Admin-Protected defaults")


def get_user_scope_and_admin_capability(
    db: Session,
    user: models.User,
    company_id: Optional[int] = None
) -> tuple[str, bool]:
    """
    Evaluates the authenticated user's actual RBAC scope and whether they are authorized
    as a System-Level Administrator to manage protected default core fields.

    Scopes:
    - 'system': System Level (Platform-wide)
    - 'organisation': Organization Level
    - 'company': Company Level
    - 'read_only': Read Only

    Returns:
        (user_scope: str, can_manage_protected_core_fields: bool)
    """
    if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
        return ("company", False)

    # 1. Read-Only check (strict prohibition on any mutation)
    if RBACService.is_read_only_user(db, user, company_id):
        return ("read_only", False)

    # 2. Check active role assignments from database (user_roles -> roles)
    active_urs = db.query(models.UserRole).filter(
        models.UserRole.user_id == user.id,
        (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
    ).all()

    assigned_scopes = set()
    has_active_system_role = False

    for ur in active_urs:
        if ur.role_id:
            r = db.query(models.Role).filter(models.Role.id == ur.role_id).first()
            if r and getattr(r, "is_active", True):
                r_scope = (getattr(r, "scope", "") or "").lower().strip()
                assigned_scopes.add(r_scope)
                if r_scope == "system":
                    has_active_system_role = True

    # 3. Determine if user has System-Level Scope BEFORE company selection masking.
    # A genuine System Admin / SuperAdmin retains system scope even when viewing a company context.
    has_system_role = bool(
        getattr(user, "is_global_admin", False) is True or
        getattr(user, "role", "") == "SuperAdmin" or
        has_active_system_role
    )

    if has_system_role:
        return ("system", True)

    # 4. Non-system users bounded to Company or Organisation scope
    if company_id is not None and company_id > 0:
        return ("company", False)

    is_org_user = bool(
        getattr(user, "organization_id", None) is not None or
        any(s in ("organisation", "organization") for s in assigned_scopes) or
        getattr(user, "role", "") in ("OrgAdmin", "OrganizationAdmin")
    )

    if is_org_user:
        return ("organisation", False)

    return ("company", False)


def _is_system_level_admin(db: Session, user: models.User, company_id: Optional[int] = None) -> bool:
    """Helper returning boolean indicating if user is an authorized System Level Admin."""
    user_scope, can_manage = get_user_scope_and_admin_capability(db, user, company_id)
    return bool(user_scope == "system" and can_manage)


def _is_admin_user(db: Session, user: models.User, company_id: Optional[int] = None) -> bool:
    """Compatibility alias for System-Level Admin verification."""
    return _is_system_level_admin(db, user, company_id)


def _propagate_admin_protected_defaults(db: Session, protected_codes: List[str]) -> List[str]:
    """
    Persist Admin-Protected Default Core Field codes to ALL matching AppConfiguration rows
    and propagate lock/unprotected updates across all companies, AssetFieldDefinitions,
    and active AssetTypeVersion snapshots.
    """
    clean_codes = []
    seen = set()
    for c in protected_codes:
        cc = str(c or "").strip().lower()
        if cc and cc not in seen:
            seen.add(cc)
            clean_codes.append(cc)
    protected_set = set(clean_codes)

    configs = db.query(models.AppConfiguration).filter(
        models.AppConfiguration.category == "Asset Core Field Defaults"
    ).all()
    if not configs:
        cfg = models.AppConfiguration(
            category="Asset Core Field Defaults",
            name="default_locked_fields",
            status="Active",
            scope="system",
            extra_data=json.dumps(clean_codes),
            description="Admin-Protected Default Core Configuration Field Codes",
            created_at=datetime.utcnow(),
            updated_at=datetime.utcnow(),
        )
        db.add(cfg)
    else:
        for cfg in configs:
            cfg.extra_data = json.dumps(clean_codes)
            cfg.status = "Active"
            cfg.scope = "system"
            cfg.updated_at = datetime.utcnow()

    # Sync existing core field definitions across ALL companies & categories
    std_core_codes = {f["field_code"].lower() for f in DEFAULT_CORE_FIELDS}
    field_defs = db.query(AssetFieldDefinition).filter(
        or_(
            AssetFieldDefinition.target == "core",
            AssetFieldDefinition.field_code.in_(list(std_core_codes | protected_set))
        )
    ).all()
    for fd in field_defs:
        code_l = (fd.field_code or "").strip().lower()
        is_prot = code_l in protected_set
        vr: Dict[str, Any] = {}
        if fd.validation_rules:
            try:
                parsed = json.loads(fd.validation_rules)
                if isinstance(parsed, dict):
                    vr = parsed
            except Exception:
                vr = {}
        if is_prot:
            vr["is_locked"] = True
            vr["is_admin_protected"] = True
            vr["locked_by"] = "admin"
            fd.is_required = True
        else:
            vr.pop("is_locked", None)
            vr.pop("is_admin_protected", None)
            vr.pop("locked_by", None)
        fd.validation_rules = json.dumps(vr) if vr else None
        fd.updated_at = datetime.utcnow()

    # Sync frozen AssetTypeVersion snapshots across all categories/companies so removal applies everywhere
    versions = db.query(AssetTypeVersion).all()
    for ver in versions:
        if not ver.schema_snapshot_json:
            continue
        try:
            snap = json.loads(ver.schema_snapshot_json)
            if not isinstance(snap, dict):
                continue
            changed = False
            for key_list in (
                snap.get("core_fields") if isinstance(snap.get("core_fields"), list) else None,
                snap.get("asset_type", {}).get("core_fields") if isinstance(snap.get("asset_type"), dict) and isinstance(snap["asset_type"].get("core_fields"), list) else None,
            ):
                if key_list is not None:
                    for cf in key_list:
                        if isinstance(cf, dict):
                            cc = (cf.get("field_code") or "").strip().lower()
                            new_prot = cc in protected_set
                            if cf.get("is_locked") != new_prot or cf.get("is_admin_protected") != new_prot:
                                cf["is_locked"] = new_prot
                                cf["is_admin_protected"] = new_prot
                                if new_prot:
                                    cf["is_required"] = True
                                changed = True
            if isinstance(snap.get("fields"), list):
                for sf in snap["fields"]:
                    if isinstance(sf, dict) and sf.get("target") == "core":
                        cc = (sf.get("field_code") or "").strip().lower()
                        new_prot = cc in protected_set
                        if sf.get("is_locked") != new_prot or sf.get("is_admin_protected") != new_prot:
                            sf["is_locked"] = new_prot
                            sf["is_admin_protected"] = new_prot
                            if new_prot:
                                sf["is_required"] = True
                            changed = True
            if changed:
                ver.schema_snapshot_json = json.dumps(snap)
        except Exception:
            pass

    return clean_codes


def get_admin_protected_default_core_field_codes(db: Session, company_id: Optional[int] = None) -> List[str]:
    """Retrieve the persisted list of Admin-Protected default core field codes from app_configurations."""
    try:
        config = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.category == "Asset Core Field Defaults",
            models.AppConfiguration.status == "Active"
        ).first()
        if config and config.extra_data:
            data = json.loads(config.extra_data)
            if isinstance(data, list):
                return [str(c).strip().lower() for c in data if c]
            elif isinstance(data, dict):
                codes = data.get("protected_field_codes") or data.get("locked_codes") or []
                return [str(c).strip().lower() for c in codes if c]
    except Exception as e:
        logger.warning(f"Error fetching protected default core fields: {e}")
    # Default initial fallback: core asset code and asset name
    return ["asset_code", "name"]


def _resolve_field_spec(db: Session, code: str) -> Optional[Dict[str, Any]]:
    """Lookup field specification by code from DEFAULT_CORE_FIELDS or AssetLookupField."""
    c_lower = code.strip().lower()
    std = next((dict(f) for f in DEFAULT_CORE_FIELDS if f["field_code"] == c_lower), None)
    if std:
        return std
    lf = db.query(AssetLookupField).filter(
        AssetLookupField.field_code == c_lower,
        AssetLookupField.is_active == True
    ).first()
    if lf:
        return {
            "field_name": lf.display_label or lf.field_name,
            "field_code": lf.field_code,
            "field_type": lf.data_type,
            "unit": lf.unit,
            "is_required": lf.is_required_by_default,
            "description": lf.description,
        }
    return None



def _is_organization_level_user(db: Session, user: models.User) -> bool:
    """Check if the user is authorized at the organization or system scope."""
    if getattr(user, "is_global_admin", False) or user.role == "SuperAdmin":
        return True
    if user.role in ("OrgAdmin", "SuperAdmin"):
        return True
    user_roles = db.query(models.UserRole).filter(
        models.UserRole.user_id == user.id,
        models.UserRole.is_active == True
    ).all()
    for ur in user_roles:
        if ur.role_id:
            r = db.query(models.Role).filter(models.Role.id == ur.role_id).first()
            if r and getattr(r, "scope", "") in ("organization", "organisation", "system"):
                return True
    return False


def _verify_can_create_category(db: Session, user: models.User, company_id: int):
    """Enforce explicit Category Create permission (deny-by-default)."""
    if RBACService.is_read_only_user(db, user, company_id):
        raise HTTPException(status_code=403, detail="Read-only access: category creation is not permitted.")
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if not any(p in effective for p in (
        "*:*", "*",
        "assets:*", "universal_assets:*",
        "universal_assets.category.create", "universal_assets.config.create",
        "universal_assets.create", "universal_assets.category.add",
        "assets.config.create", "assets.config.manage"
    )):
        raise HTTPException(status_code=403, detail="Permission denied: explicit Category Create permission is required.")


def _verify_can_add_extensions(db: Session, user: models.User, company_id: int):
    """Enforce explicit Category Add / Custom Extension permission (deny-by-default)."""
    if RBACService.is_read_only_user(db, user, company_id):
        raise HTTPException(status_code=403, detail="Read-only access: adding extensions is not permitted.")
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if not any(p in effective for p in (
        "*:*", "*",
        "assets:*", "universal_assets:*",
        "universal_assets.category.add", "universal_assets.category.create",
        "universal_assets.form_builder.manage", "universal_assets.config.edit",
        "assets.config.create", "assets.config.manage", "assets.lookup.create"
    )):
        raise HTTPException(status_code=403, detail="Permission denied: explicit Category Add permission is required.")


def _verify_can_edit_category(db: Session, user: models.User, company_id: int):
    """Enforce explicit Category Edit permission (deny-by-default)."""
    if RBACService.is_read_only_user(db, user, company_id):
        raise HTTPException(status_code=403, detail="Read-only access: editing configuration is not permitted.")
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if not any(p in effective for p in (
        "*:*", "*",
        "assets:*", "universal_assets:*",
        "universal_assets.category.edit", "universal_assets.config.edit",
        "universal_assets.form_builder.manage",
        "assets.config.manage", "assets.config.status",
        "assets.lookup.edit", "assets.lookup.status"
    )):
        raise HTTPException(status_code=403, detail="Permission denied: explicit Category Edit permission is required.")


def _verify_can_delete_category(db: Session, user: models.User, company_id: int):
    """Enforce explicit Category Delete permission (deny-by-default)."""
    if RBACService.is_read_only_user(db, user, company_id):
        raise HTTPException(status_code=403, detail="Read-only access: deleting configuration is not permitted.")
    if getattr(user, "is_global_admin", False) or user.role in ("SuperAdmin", "OrgAdmin"):
        return
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if not any(p in effective for p in (
        "*:*", "*",
        "assets:*", "universal_assets:*",
        "universal_assets.category.delete", "universal_assets.config.delete",
        "assets.config.delete"
    )):
        raise HTTPException(status_code=403, detail="Permission denied: explicit Category Delete permission is required.")


def _verify_can_view_config(db: Session, user: models.User, company_id: int):
    """Enforce Category View permission."""
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if not any(p in effective for p in (
        "*:*", "*",
        "assets:*", "universal_assets:*",
        "universal_assets.category.view", "universal_assets.config.view",
        "universal_assets.view", "assets.view",
        "universal_assets.category.create", "universal_assets.category.add",
        "assets.config.view", "assets.config.create", "assets.config.manage",
        "assets.lookup.view", "assets.lookup.create", "assets.lookup.edit",
        "assets.registry.view"
    )):
        raise HTTPException(status_code=403, detail="Permission denied: access to asset categories is not permitted.")


def _verify_can_manage_config(db: Session, user: models.User, company_id: int):
    """Backward compatibility alias for category edit / extension permission."""
    _verify_can_edit_category(db, user, company_id)


def _create_version_snapshot(asset_type: AssetType, user_id: Optional[int], change_summary: str, db: Session) -> AssetTypeVersion:
    """Takes a full schema snapshot of the asset type and saves as a version."""
    sections = db.query(AssetSection).filter(
        AssetSection.asset_type_id == asset_type.id,
        AssetSection.is_active == True
    ).order_by(AssetSection.sort_order.asc()).all()

    fields = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == asset_type.id,
        AssetFieldDefinition.is_active == True
    ).order_by(AssetFieldDefinition.sort_order.asc()).all()

    doc_reqs = db.query(AssetDocumentRequirement).filter(
        AssetDocumentRequirement.asset_type_id == asset_type.id,
        AssetDocumentRequirement.is_active == True
    ).order_by(AssetDocumentRequirement.sort_order.asc()).all()

    protected_codes = set(get_admin_protected_default_core_field_codes(db, asset_type.company_id))
    core_field_defs = [f for f in fields if getattr(f, "target", "asset") == "core"]
    if core_field_defs:
        core_fields_data = []
        for cf in core_field_defs:
            is_locked = (cf.field_code.lower() in protected_codes)
            if cf.validation_rules:
                try:
                    vr = json.loads(cf.validation_rules)
                    if isinstance(vr, dict) and (vr.get("is_locked") or vr.get("is_admin_protected")):
                        is_locked = True
                except Exception:
                    pass
            core_fields_data.append({
                "field_name": cf.field_name,
                "field_code": cf.field_code,
                "field_type": cf.field_type,
                "unit": cf.unit,
                "is_required": True if is_locked else cf.is_required,
                "is_locked": is_locked,
                "is_admin_protected": is_locked,
                "description": cf.help_text or cf.placeholder or "",
                "validation_rules": cf.validation_rules,
                "is_expiry_date": _extract_is_expiry_date(cf.validation_rules),
                "sort_order": cf.sort_order,
                "target": "core"
            })
    elif getattr(asset_type, "show_core_specifications", True) != False:
        core_fields_data = [
            dict(
                cf,
                is_locked=(cf["field_code"] in protected_codes),
                is_admin_protected=(cf["field_code"] in protected_codes),
                is_required=(True if cf["field_code"] in protected_codes else cf.get("is_required", False)),
                is_expiry_date=bool(cf.get("is_expiry_date", False))
            )
            for cf in DEFAULT_CORE_FIELDS
        ]
    else:
        core_fields_data = []

    snapshot_data = {
        "asset_type": {
            "id": asset_type.id,
            "name": asset_type.name,
            "code": asset_type.code,
            "category": asset_type.category,
            "scope": asset_type.scope,
            "version_number": asset_type.current_version or 1,
            "is_maintenance_enabled": getattr(asset_type, "is_maintenance_enabled", True),
            "show_core_specifications": getattr(asset_type, "show_core_specifications", True),
            "core_fields": core_fields_data,
        },
        "core_fields": core_fields_data,
        "sections": [
            {
                "id": s.id,
                "name": s.name,
                "section_code": s.section_code,
                "sort_order": s.sort_order,
                "is_collapsible": s.is_collapsible,
                "scope": s.scope,
                "company_id": s.company_id,
            }
            for s in sections
        ],
        "fields": [
            {
                "id": f.id,
                "section_id": f.section_id,
                "field_name": f.field_name,
                "field_code": f.field_code,
                "field_type": f.field_type,
                "unit": f.unit,
                "is_required": f.is_required,
                "options_json": f.options_json,
                "validation_rules": f.validation_rules,
                "is_expiry_date": _extract_is_expiry_date(f.validation_rules),
                "default_value": f.default_value,
                "sort_order": f.sort_order,
                "scope": f.scope,
                "company_id": f.company_id,
                "target": getattr(f, "target", "asset") or "asset",
            }
            for f in fields
        ],
        "document_requirements": [
            {
                "id": dr.id,
                "document_name": dr.document_name,
                "document_code": dr.document_code,
                "description": dr.description,
                "is_required": dr.is_required,
                "allow_multiple": dr.allow_multiple,
                "track_expiry": dr.track_expiry,
                "lead_days_critical": dr.lead_days_critical,
                "lead_days_warning": dr.lead_days_warning,
                "lead_days_upcoming": dr.lead_days_upcoming,
                "sort_order": dr.sort_order,
                "scope": dr.scope,
                "company_id": dr.company_id,
                "target": getattr(dr, "target", "asset") or "asset",
            }
            for dr in doc_reqs
        ],
        "maintenance_fields": [
            {
                "id": f.id,
                "field_name": f.field_name,
                "field_code": f.field_code,
                "field_type": f.field_type,
                "unit": f.unit,
                "is_required": f.is_required,
                "options_json": f.options_json,
                "validation_rules": f.validation_rules,
                "is_expiry_date": _extract_is_expiry_date(f.validation_rules),
                "default_value": f.default_value,
                "placeholder": getattr(f, "placeholder", None),
                "sort_order": f.sort_order,
                "target": "maintenance"
            }
            for f in fields if getattr(f, "target", "asset") == "maintenance"
        ],
        "maintenance_document_requirements": [
            {
                "id": dr.id,
                "document_name": dr.document_name,
                "document_code": dr.document_code,
                "description": dr.description,
                "is_required": dr.is_required,
                "allow_multiple": dr.allow_multiple,
                "track_expiry": dr.track_expiry,
                "lead_days_critical": dr.lead_days_critical,
                "lead_days_warning": dr.lead_days_warning,
                "lead_days_upcoming": dr.lead_days_upcoming,
                "sort_order": dr.sort_order,
                "target": "maintenance"
            }
            for dr in doc_reqs if getattr(dr, "target", "asset") == "maintenance"
        ],
    }

    version = AssetTypeVersion(
        asset_type_id=asset_type.id,
        version_number=asset_type.current_version or 1,
        schema_snapshot_json=json.dumps(snapshot_data),
        change_summary=change_summary,
        published_by_user_id=user_id,
        published_at=datetime.utcnow()
    )
    db.add(version)
    db.flush()
    return version


# =========================================================================
# 1. Asset Types Endpoints (Organization & Company Hierarchy)
# =========================================================================

@router.get("/types", response_model=List[AssetTypeOut])
def list_asset_types(
    scope: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    include_inactive: bool = Query(False)
):
    """
    List asset types accessible to the company:
    System templates (scope='system') + Organization categories (scope='organization') + Company-specific types.
    """
    _verify_can_view_config(db, current_user, company_id)

    org_id = getattr(current_user, "organization_id", None)
    if not org_id:
        comp = db.query(models.Company).filter(models.Company.id == company_id).first()
        if comp:
            org_id = comp.organization_id or getattr(comp, "organisation_id", None)

    conditions = [
        AssetType.scope == "system",
        and_(AssetType.scope == "company", AssetType.company_id == company_id)
    ]
    if org_id:
        conditions.append(and_(AssetType.scope == "organization", AssetType.organization_id == org_id))

    query = db.query(AssetType).filter(or_(*conditions))
    if scope:
        query = query.filter(AssetType.scope == scope.strip().lower())
    if not include_inactive:
        query = query.filter(AssetType.is_active == True)
    return query.order_by(AssetType.name.asc()).all()


@router.post("/categories/unified-create", response_model=UnifiedCategoryCreateOut, status_code=status.HTTP_201_CREATED)
@router.post("/types/unified", response_model=UnifiedCategoryCreateOut, status_code=status.HTTP_201_CREATED)
def create_unified_asset_category(
    payload: UnifiedCategoryCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Unified Full-Page Asset Category Creation Workflow.
    Atomically creates:
    1. AssetType at Organization scope
    2. Default AssetSection ("General Specifications")
    3. All selected and custom AssetFieldDefinitions
    4. All statutory AssetDocumentRequirements
    5. Immutable initial Version 1 snapshot (AssetTypeVersion)
    Safe atomic transaction: rolls back completely if any part fails.
    """
    _verify_can_create_category(db, current_user, company_id)

    org_id = getattr(current_user, "organization_id", None) or getattr(current_user, "organisation_id", None)
    if not org_id:
        comp = db.query(models.Company).filter(models.Company.id == company_id).first()
        if comp:
            org_id = comp.organization_id or getattr(comp, "organisation_id", None)
    if not org_id:
        org_id = 1

    target_scope = (payload.scope or "organization").lower().strip()
    is_org_user = _is_organization_level_user(db, current_user)
    if target_scope == "organization" and not is_org_user:
        raise HTTPException(
            status_code=403,
            detail="Company-scoped users cannot create Organization-level categories. Organization scope required."
        )

    clean_name = payload.name.strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Category name cannot be empty.")

    if payload.code and payload.code.strip():
        clean_code = payload.code.strip().upper()
    else:
        clean_code = re.sub(r'[^A-Za-z0-9]+', '_', clean_name).strip('_').upper()

    _validate_unified_category_items(payload)

    existing = db.query(AssetType).filter(
        AssetType.scope == "organization",
        AssetType.organization_id == org_id,
        AssetType.is_active == True,
        or_(
            func.lower(AssetType.code) == clean_code.lower(),
            func.lower(AssetType.name) == clean_name.lower()
        )
    ).first()
    if existing:
        raise HTTPException(
            status_code=400,
            detail=f"An asset category named '{existing.name}' ({existing.code}) already exists."
        )

    try:
        # 1. Create AssetType
        new_type = AssetType(
            name=clean_name,
            code=clean_code,
            category=payload.category or "General",
            icon=payload.icon or "category",
            description=payload.description,
            scope="organization",
            organization_id=org_id,
            company_id=None,
            current_version=1,
            is_maintenance_enabled=payload.is_maintenance_enabled,
            show_core_specifications=payload.show_core_specifications,
            is_active=True,
            created_at=datetime.utcnow(),
            updated_at=datetime.utcnow()
        )
        db.add(new_type)
        db.flush()

        # 2a. Create Core Specifications Section & Fields (if specified)
        if payload.core_fields is not None:
            protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
            is_admin = _is_admin_user(db, current_user)

            # Enforce that all Admin-Protected default core fields are included
            existing_codes = {
                (cf.get("field_code") or re.sub(r'[^A-Za-z0-9]+', '_', cf.get("field_name") or "")).strip('_').lower()
                for cf in payload.core_fields
            }
            for p_code in protected_codes:
                if p_code not in existing_codes:
                    std = _resolve_field_spec(db, p_code)
                    if std:
                        std_copy = dict(std)
                        std_copy["is_locked"] = True
                        std_copy["is_admin_protected"] = True
                        std_copy["is_required"] = True
                        payload.core_fields.append(std_copy)

            new_type.show_core_specifications = (len(payload.core_fields) > 0)
            core_section = AssetSection(
                asset_type_id=new_type.id,
                name="Core Specifications",
                section_code="core_specs",
                scope="organization",
                company_id=None,
                sort_order=-1,
                is_collapsible=False,
                is_collapsed_by_default=False,
                is_active=True,
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(core_section)
            db.flush()

            for idx, cf in enumerate(payload.core_fields):
                cf_name = (cf.get("field_name") or cf.get("field_code") or "").strip()
                cf_code = (cf.get("field_code") or re.sub(r'[^A-Za-z0-9]+', '_', cf_name)).strip('_').lower()
                is_locked = (cf_code in protected_codes) or bool(cf.get("is_locked") or cf.get("is_admin_protected"))
                if is_locked and not is_admin and not (cf_code in protected_codes):
                    is_locked = False
                
                # Rule 3: For protected default fields, maintain standard definitions
                if is_locked:
                    std = _resolve_field_spec(db, cf_code)
                    if std:
                        cf_name = std["field_name"]
                        cf["field_type"] = std["field_type"]
                        cf["unit"] = std.get("unit")
                
                vr = {"is_locked": True, "is_admin_protected": True, "locked_by": "admin"} if is_locked else {}
                if cf.get("is_expiry_date") or _extract_is_expiry_date(cf.get("validation_rules")):
                    vr["is_expiry_date"] = True
                c_field = AssetFieldDefinition(
                    asset_type_id=new_type.id,
                    section_id=core_section.id,
                    field_name=cf_name,
                    field_code=cf_code,
                    field_type=cf.get("field_type", "text"),
                    scope="organization",
                    unit=cf.get("unit"),
                    is_required=True if is_locked else cf.get("is_required", False),
                    placeholder=cf.get("description"),
                    help_text=cf.get("description"),
                    validation_rules=json.dumps(vr) if vr else None,
                    sort_order=cf.get("sort_order", idx),
                    target="core",
                    is_active=True,
                    created_at=datetime.utcnow(),
                    updated_at=datetime.utcnow()
                )
                db.add(c_field)

        # 2b. Create General Section
        default_section = AssetSection(
            asset_type_id=new_type.id,
            name="General Specifications",
            section_code="general_specs",
            scope="organization",
            company_id=None,
            sort_order=0,
            is_collapsible=True,
            is_collapsed_by_default=False,
            is_active=True,
            created_at=datetime.utcnow(),
            updated_at=datetime.utcnow()
        )
        db.add(default_section)
        db.flush()

        # 3. Create Fields
        fields_created = 0
        for idx, f in enumerate(payload.fields):
            f_name = f.field_name.strip()
            if not f_name:
                continue
            if f.field_code and f.field_code.strip():
                f_code = f.field_code.strip().lower()
            else:
                f_code = re.sub(r'[^A-Za-z0-9]+', '_', f_name).strip('_').lower()

            f_rules = _merge_expiry_validation_rules(f.validation_rules, f.is_expiry_date)
            f_def = AssetFieldDefinition(
                asset_type_id=new_type.id,
                section_id=default_section.id,
                lookup_field_id=f.lookup_field_id,
                field_name=f_name,
                field_code=f_code,
                field_type=(f.field_type or "text").strip().lower(),
                scope="organization",
                company_id=None,
                unit=f.unit,
                is_required=f.is_required,
                default_value=f.default_value,
                placeholder=f.placeholder,
                validation_rules=f_rules,
                options_json=f.options_json,
                sort_order=f.sort_order if f.sort_order is not None else idx,
                target="asset",
                is_active=True,
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(f_def)
            fields_created += 1

        db.flush()

        # 4. Create Document Requirements
        docs_created = 0
        for idx, dr in enumerate(payload.document_requirements):
            d_name = dr.document_name.strip()
            if not d_name:
                continue
            if dr.document_code and dr.document_code.strip():
                d_code = dr.document_code.strip().lower()
            else:
                d_code = re.sub(r'[^A-Za-z0-9]+', '_', d_name).strip('_').lower()

            doc_req = AssetDocumentRequirement(
                asset_type_id=new_type.id,
                document_name=d_name,
                document_code=d_code,
                description=dr.description or f"Statutory requirement for {clean_name}",
                scope="organization",
                company_id=None,
                is_required=dr.is_required,
                allow_multiple=dr.allow_multiple,
                track_expiry=dr.track_expiry,
                lead_days_critical=dr.lead_days_critical,
                lead_days_warning=dr.lead_days_warning,
                lead_days_upcoming=dr.lead_days_upcoming,
                sort_order=dr.sort_order if dr.sort_order is not None else idx,
                target="asset",
                is_active=True,
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(doc_req)
            docs_created += 1

        db.flush()

        # 4b. Create Maintenance Section, Fields & Doc Requirements (if enabled)
        maint_fields_created = 0
        maint_docs_created = 0
        if payload.is_maintenance_enabled:
            maint_section = AssetSection(
                asset_type_id=new_type.id,
                name="Maintenance Specifications",
                section_code="maintenance_specs",
                scope="organization",
                company_id=None,
                sort_order=10,
                is_collapsible=True,
                is_collapsed_by_default=False,
                is_active=True,
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(maint_section)
            db.flush()

            for idx, mf in enumerate(payload.maintenance_fields):
                mf_name = mf.field_name.strip()
                if not mf_name:
                    continue
                if mf.field_code and mf.field_code.strip():
                    mf_code = mf.field_code.strip().lower()
                else:
                    mf_code = re.sub(r'[^A-Za-z0-9]+', '_', mf_name).strip('_').lower()

                mf_rules = _merge_expiry_validation_rules(mf.validation_rules, mf.is_expiry_date)
                m_field = AssetFieldDefinition(
                    asset_type_id=new_type.id,
                    section_id=maint_section.id,
                    lookup_field_id=mf.lookup_field_id,
                    field_name=mf_name,
                    field_code=mf_code,
                    field_type=(mf.field_type or "text").strip().lower(),
                    scope="organization",
                    company_id=None,
                    unit=mf.unit,
                    is_required=mf.is_required,
                    default_value=mf.default_value,
                    placeholder=mf.placeholder,
                    validation_rules=mf_rules,
                    options_json=mf.options_json,
                    sort_order=mf.sort_order if mf.sort_order is not None else idx,
                    target="maintenance",
                    is_active=True,
                    created_at=datetime.utcnow(),
                    updated_at=datetime.utcnow()
                )
                db.add(m_field)
                maint_fields_created += 1

            for idx, mdr in enumerate(payload.maintenance_document_requirements):
                md_name = mdr.document_name.strip()
                if not md_name:
                    continue
                if mdr.document_code and mdr.document_code.strip():
                    md_code = mdr.document_code.strip().lower()
                else:
                    md_code = re.sub(r'[^A-Za-z0-9]+', '_', md_name).strip('_').lower()

                m_doc = AssetDocumentRequirement(
                    asset_type_id=new_type.id,
                    document_name=md_name,
                    document_code=md_code,
                    description=mdr.description or f"Maintenance document requirement for {clean_name}",
                    scope="organization",
                    company_id=None,
                    is_required=mdr.is_required,
                    allow_multiple=mdr.allow_multiple,
                    track_expiry=mdr.track_expiry,
                    lead_days_critical=mdr.lead_days_critical,
                    lead_days_warning=mdr.lead_days_warning,
                    lead_days_upcoming=mdr.lead_days_upcoming,
                    sort_order=mdr.sort_order if mdr.sort_order is not None else idx,
                    target="maintenance",
                    is_active=True,
                    created_at=datetime.utcnow(),
                    updated_at=datetime.utcnow()
                )
                db.add(m_doc)
                maint_docs_created += 1

            db.flush()

        # 5. Create Version 1 Snapshot
        version_snapshot = _create_version_snapshot(
            new_type,
            current_user.id,
            f"Initial Category Creation (V1) with {fields_created} asset fields, {docs_created} asset docs, {maint_fields_created} maintenance fields, {maint_docs_created} maintenance docs",
            db
        )
        db.flush()

        db.commit()
        db.refresh(new_type)

        return UnifiedCategoryCreateOut(
            id=new_type.id,
            name=new_type.name,
            code=new_type.code,
            category=new_type.category,
            icon=new_type.icon,
            description=new_type.description,
            scope=new_type.scope,
            current_version=new_type.current_version or 1,
            fields_count=fields_created,
            doc_requirements_count=docs_created,
            is_maintenance_enabled=new_type.is_maintenance_enabled,
            show_core_specifications=getattr(new_type, "show_core_specifications", True),
            maintenance_fields_count=maint_fields_created,
            maintenance_doc_requirements_count=maint_docs_created,
            version_id=version_snapshot.id if version_snapshot else None,
            created_at=new_type.created_at
        )
    except HTTPException:
        db.rollback()
        raise
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Failed to create asset category: {str(e)}")


@router.post("/types", response_model=AssetTypeOut, status_code=status.HTTP_201_CREATED)
def create_asset_type(
    payload: AssetTypeCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Register a new asset category scoped to organization or company."""
    _verify_can_create_category(db, current_user, company_id)

    org_id = getattr(current_user, "organization_id", None)
    if not org_id:
        comp = db.query(models.Company).filter(models.Company.id == company_id).first()
        if comp:
            org_id = comp.organization_id or getattr(comp, "organisation_id", None)

    target_scope = (payload.scope or "organization").lower().strip()
    is_org_user = _is_organization_level_user(db, current_user)

    if target_scope == "organization":
        if not is_org_user:
            raise HTTPException(
                status_code=403,
                detail="Company-scoped users cannot create Organization-level categories. Organization scope required."
            )
        target_company_id = None
        target_org_id = org_id
    else:
        target_scope = "company"
        target_company_id = company_id
        target_org_id = org_id

    # Check duplicate name among active categories, or duplicate code across all records in scope (to satisfy unique constraint)
    clean_name = payload.name.strip()
    clean_code = payload.code.strip().upper()
    existing_q = db.query(AssetType).filter(
        or_(
            func.lower(AssetType.code) == clean_code.lower(),
            and_(
                AssetType.is_active == True,
                func.lower(AssetType.name) == clean_name.lower(),
            ),
        )
    )
    if target_scope == "organization":
        existing = existing_q.filter(
            AssetType.scope == "organization",
            AssetType.organization_id == target_org_id
        ).first()
    else:
        existing = existing_q.filter(
            AssetType.scope == "company",
            AssetType.company_id == target_company_id
        ).first()

    if existing:
        raise HTTPException(
            status_code=400,
            detail=f"Asset category '{existing.name}' ({existing.code}) already exists in this {target_scope}."
        )

    new_type = AssetType(
        organization_id=target_org_id,
        company_id=target_company_id,
        name=payload.name.strip(),
        code=clean_code,
        category=payload.category.strip(),
        icon=payload.icon or "category",
        description=payload.description,
        scope=target_scope,
        current_version=1,
        show_core_specifications=getattr(payload, "show_core_specifications", True),
        is_active=payload.is_active
    )
    db.add(new_type)
    db.flush()

    # Create initial Version 1 snapshot
    _create_version_snapshot(new_type, current_user.id, "Initial Version 1 Publication", db)

    db.commit()
    db.refresh(new_type)
    return new_type


@router.put("/types/{type_id}", response_model=AssetTypeOut)
def update_asset_type(
    type_id: int,
    payload: AssetTypeUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Update asset type metadata."""
    _verify_can_edit_category(db, current_user, company_id)

    target = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if target.scope == "organization" and not is_org_user:
        raise HTTPException(
            status_code=403,
            detail="Company users cannot modify Organization-level categories."
        )
    if target.scope == "company" and target.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot modify category belonging to another company.")

    update_dict = payload.dict(exclude_unset=True)
    if "name" in update_dict and update_dict["name"]:
        cand_name = update_dict["name"].strip()
        dup_name = db.query(AssetType).filter(
            AssetType.id != type_id,
            AssetType.is_active == True,
            AssetType.scope == target.scope,
            func.lower(AssetType.name) == cand_name.lower(),
        )
        if target.scope == "organization":
            dup_name = dup_name.filter(AssetType.organization_id == target.organization_id)
        else:
            dup_name = dup_name.filter(AssetType.company_id == target.company_id)
        if dup_name.first():
            raise HTTPException(status_code=400, detail=f"An active asset category named '{cand_name}' already exists.")
        update_dict["name"] = cand_name
    for k, v in update_dict.items():
        setattr(target, k, v)
    target.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(target)
    return target


@router.delete("/types/{type_id}", status_code=status.HTTP_200_OK)
def delete_asset_type(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Deactivate or delete an asset category with dependency checking.
    - If category has linked assets, versions with assets, field values, or documents:
      Safely archive (is_active = False) to protect historical and statutory integrity.
    - If category has zero dependencies:
      Safely delete child configurations and the category row.
    Company users cannot delete Organization categories.
    """
    _verify_can_delete_category(db, current_user, company_id)

    target = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Asset category not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if target.scope == "organization" and not is_org_user:
        raise HTTPException(
            status_code=403,
            detail="Company users cannot delete Organization-level categories."
        )
    if target.scope == "company" and target.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot delete category belonging to another company.")

    # 1. Dependency checks
    assets_count = db.query(UniversalAsset).filter(UniversalAsset.asset_type_id == type_id).count()
    ver_assets_count = db.query(UniversalAsset).join(
        AssetTypeVersion, UniversalAsset.category_version_id == AssetTypeVersion.id
    ).filter(AssetTypeVersion.asset_type_id == type_id).count()
    field_values_count = db.query(AssetFieldValue).join(
        AssetFieldDefinition, AssetFieldValue.field_def_id == AssetFieldDefinition.id
    ).filter(AssetFieldDefinition.asset_type_id == type_id).count()
    docs_count = db.query(UniversalAssetDocument).join(
        AssetDocumentRequirement, UniversalAssetDocument.requirement_id == AssetDocumentRequirement.id
    ).filter(AssetDocumentRequirement.asset_type_id == type_id).count()

    has_dependencies = (assets_count > 0 or ver_assets_count > 0 or field_values_count > 0 or docs_count > 0)

    if has_dependencies:
        # Safe archival: deactivate category so it no longer appears in active list,
        # but preserve all historical assets, documents, field values, and versions.
        target.is_active = False
        target.updated_at = datetime.utcnow()
        try:
            db.commit()
            db.refresh(target)
            return {
                "status": "archived",
                "action": "archived",
                "message": f"Category '{target.name}' has been safely archived because it contains {assets_count} linked asset(s) and operational history. Historical data and version snapshots are fully preserved.",
                "category_id": type_id,
                "dependencies": {
                    "linked_assets": assets_count,
                    "version_assets": ver_assets_count,
                    "field_values": field_values_count,
                    "documents": docs_count,
                }
            }
        except Exception as e:
            db.rollback()
            logger.exception(f"Error archiving category {type_id}: {e}")
            raise HTTPException(status_code=500, detail=f"Database error while archiving category: {str(e)}")

    # 2. Hard deletion when zero dependent records exist
    try:
        # Respect FK order: documents -> field defs -> sections -> versions -> type
        db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.asset_type_id == type_id).delete(synchronize_session=False)
        db.query(AssetFieldDefinition).filter(AssetFieldDefinition.asset_type_id == type_id).delete(synchronize_session=False)
        db.query(AssetSection).filter(AssetSection.asset_type_id == type_id).delete(synchronize_session=False)
        db.query(AssetTypeVersion).filter(AssetTypeVersion.asset_type_id == type_id).delete(synchronize_session=False)

        cat_name = target.name
        db.delete(target)
        db.commit()
        return {
            "status": "deleted",
            "action": "deleted",
            "message": f"Category '{cat_name}' and its configurations were permanently deleted.",
            "category_id": type_id
        }
    except Exception as e:
        db.rollback()
        logger.exception(f"Error deleting category {type_id}: {e}")
        raise HTTPException(status_code=500, detail=f"Database error while deleting category: {str(e)}")


@router.post("/types/{type_id}/reactivate", status_code=status.HTTP_200_OK)
def reactivate_asset_type(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Reactivate an archived asset category."""
    _verify_can_edit_category(db, current_user, company_id)

    target = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Asset category not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if target.scope == "organization" and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot reactivate Organization-level categories.")
    if target.scope == "company" and target.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot reactivate category belonging to another company.")

    target.is_active = True
    target.updated_at = datetime.utcnow()
    try:
        db.commit()
        db.refresh(target)
        return {
            "status": "success",
            "action": "reactivated",
            "message": f"Category '{target.name}' has been reactivated successfully.",
            "category_id": type_id
        }
    except Exception as e:
        db.rollback()
        logger.exception(f"Error reactivating category {type_id}: {e}")
        raise HTTPException(status_code=500, detail=f"Database error reactivating category: {str(e)}")


# =========================================================================
# 2. Asset Sections Endpoints (Decision 05: Option C)
# =========================================================================

@router.get("/types/{type_id}/sections", response_model=List[AssetSectionOut])
def list_sections(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    include_inactive: bool = Query(False)
):
    """List layout sections configured for an asset type (system, org standard + company extensions)."""
    _verify_can_view_config(db, current_user, company_id)

    query = db.query(AssetSection).filter(
        AssetSection.asset_type_id == type_id,
        or_(
            AssetSection.scope.in_(["system", "organization"]),
            and_(AssetSection.scope == "company", AssetSection.company_id == company_id)
        )
    )
    if not include_inactive:
        query = query.filter(AssetSection.is_active == True)
    return query.order_by(AssetSection.sort_order.asc()).all()


@router.post("/types/{type_id}/sections", response_model=AssetSectionOut, status_code=status.HTTP_201_CREATED)
def create_section(
    type_id: int,
    payload: AssetSectionCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Add a layout section block to an asset type."""
    _verify_can_add_extensions(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    target_scope = (payload.scope or "company").lower().strip()
    if target_scope == "organization":
        if not is_org_user:
            raise HTTPException(status_code=403, detail="Company users cannot create organization-level sections.")
        target_company_id = None
    else:
        target_scope = "company"
        target_company_id = company_id

    clean_code = payload.section_code.strip().upper()
    existing = db.query(AssetSection).filter(
        AssetSection.asset_type_id == type_id,
        AssetSection.section_code == clean_code,
        or_(
            AssetSection.scope == target_scope,
            AssetSection.company_id == target_company_id
        )
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Section with code '{clean_code}' already exists for this asset type.")

    new_sec = AssetSection(
        asset_type_id=type_id,
        name=payload.name.strip(),
        section_code=clean_code,
        scope=target_scope,
        company_id=target_company_id,
        sort_order=payload.sort_order,
        is_collapsible=payload.is_collapsible,
        is_collapsed_by_default=payload.is_collapsed_by_default,
        is_active=payload.is_active
    )
    db.add(new_sec)
    db.commit()
    db.refresh(new_sec)
    return new_sec


@router.put("/sections/{section_id}", response_model=AssetSectionOut)
def update_section(
    section_id: int,
    payload: AssetSectionUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Update section properties (name, sort order, collapsible)."""
    _verify_can_edit_category(db, current_user, company_id)

    sec = db.query(AssetSection).filter(AssetSection.id == section_id).first()
    if not sec:
        raise HTTPException(status_code=404, detail="Section not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if sec.scope in ("system", "organization") and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot modify organization-level standard sections.")
    if sec.scope == "company" and sec.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot modify section belonging to another company.")

    update_dict = payload.dict(exclude_unset=True)
    for k, v in update_dict.items():
        setattr(sec, k, v)
    sec.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(sec)
    return sec


@router.delete("/sections/{section_id}", status_code=status.HTTP_200_OK)
def delete_section(
    section_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Delete a layout section. Safely reassigns child fields to unsectioned (NULL)."""
    _verify_can_delete_category(db, current_user, company_id)

    sec = db.query(AssetSection).filter(AssetSection.id == section_id).first()
    if not sec:
        raise HTTPException(status_code=404, detail="Section not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if sec.scope in ("system", "organization") and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot delete organization-level standard sections.")
    if sec.scope == "company" and sec.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot delete section belonging to another company.")

    # Reassign child fields to unsectioned before removing section
    db.query(AssetFieldDefinition).filter(AssetFieldDefinition.section_id == section_id).update(
        {"section_id": None}
    )
    db.delete(sec)
    db.commit()
    return {"status": "deleted", "message": "Section deleted; fields moved to unsectioned pool."}


# =========================================================================
# 3. Dynamic Field Definitions Endpoints (Decisions 02, 04)
# =========================================================================

@router.get("/types/{type_id}/fields", response_model=List[AssetFieldDefOut])
def list_fields(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    include_inactive: bool = Query(False)
):
    """List dynamic field definitions for an asset type (system, org + company extensions)."""
    _verify_can_view_config(db, current_user, company_id)

    query = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        or_(
            AssetFieldDefinition.scope.in_(["system", "organization"]),
            and_(AssetFieldDefinition.scope == "company", AssetFieldDefinition.company_id == company_id)
        )
    )
    if not include_inactive:
        query = query.filter(AssetFieldDefinition.is_active == True)
    rows = query.order_by(AssetFieldDefinition.sort_order.asc()).all()
    for row in rows:
        setattr(row, "is_expiry_date", _extract_is_expiry_date(row.validation_rules))
    return rows


@router.post("/types/{type_id}/fields", response_model=AssetFieldDefOut, status_code=status.HTTP_201_CREATED)
def create_field(
    type_id: int,
    payload: AssetFieldDefCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Configure a new dynamic typed field for an asset type."""
    _verify_can_add_extensions(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    target_scope = (payload.scope or "company").lower().strip()
    if target_scope == "organization":
        if not is_org_user:
            raise HTTPException(status_code=403, detail="Company users cannot create organization-level fields.")
        target_company_id = None
    else:
        target_scope = "company"
        target_company_id = company_id

    clean_name = payload.field_name.strip()
    clean_code = payload.field_code.strip().lower()
    existing = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        or_(
            func.lower(AssetFieldDefinition.field_code) == clean_code,
            and_(
                AssetFieldDefinition.is_active == True,
                func.lower(AssetFieldDefinition.field_name) == clean_name.lower(),
            ),
        ),
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Field '{existing.field_name}' ({existing.field_code}) already exists in this category.")

    new_field = AssetFieldDefinition(
        asset_type_id=type_id,
        section_id=payload.section_id,
        lookup_field_id=payload.lookup_field_id,
        field_name=payload.field_name.strip(),
        field_code=clean_code,
        field_type=payload.field_type.strip().lower(),
        scope=target_scope,
        company_id=target_company_id,
        unit=payload.unit,
        is_required=payload.is_required,
        default_value=payload.default_value,
        placeholder=payload.placeholder,
        help_text=payload.help_text,
        validation_rules=_merge_expiry_validation_rules(payload.validation_rules, payload.is_expiry_date),
        lookup_category=payload.lookup_category,
        options_json=payload.options_json,
        sort_order=payload.sort_order,
        is_active=payload.is_active
    )
    db.add(new_field)
    db.commit()
    db.refresh(new_field)
    setattr(new_field, "is_expiry_date", _extract_is_expiry_date(new_field.validation_rules))
    return new_field


@router.put("/fields/reorder", status_code=status.HTTP_200_OK)
def bulk_reorder_fields(
    payload: BulkReorderPayload,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Bulk update sort orders and section allocations for dynamic fields."""
    _verify_can_edit_category(db, current_user, company_id)

    updated_count = 0
    for item in payload.items:
        f = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id == item.field_id).first()
        if f:
            f.sort_order = item.sort_order
            if item.section_id is not None:
                f.section_id = item.section_id
            f.updated_at = datetime.utcnow()
            updated_count += 1
    db.commit()
    return {"status": "success", "updated_count": updated_count}


@router.put("/fields/{field_id}", response_model=AssetFieldDefOut)
def update_field(
    field_id: int,
    payload: AssetFieldDefUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Update dynamic field definition properties."""
    _verify_can_edit_category(db, current_user, company_id)

    field_def = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id == field_id).first()
    if not field_def:
        raise HTTPException(status_code=404, detail="Field definition not found.")

    # Admin Protection Guard: Protected fields cannot be modified by non-system admins
    protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
    if field_def.field_code.lower() in protected_codes:
        user_scope, can_manage = get_user_scope_and_admin_capability(db, current_user, company_id)
        if not (user_scope == "system" and can_manage):
            raise HTTPException(
                status_code=403,
                detail=f"Permission denied: Field '{field_def.field_name}' ({field_def.field_code}) is Admin Protected and cannot be modified by non-system administrators."
            )

    is_org_user = _is_organization_level_user(db, current_user)
    if field_def.scope in ("system", "organization") and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot modify organization-level standard fields.")
    if field_def.scope == "company" and field_def.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot modify field belonging to another company.")

    update_dict = payload.dict(exclude_unset=True)
    is_expiry_val = update_dict.pop("is_expiry_date", None)
    base_rules = update_dict.pop("validation_rules", field_def.validation_rules)
    if "validation_rules" in payload.__fields_set__ or is_expiry_val is not None:
        field_def.validation_rules = _merge_expiry_validation_rules(base_rules, is_expiry_val)
    for k, v in update_dict.items():
        setattr(field_def, k, v)
    field_def.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(field_def)
    setattr(field_def, "is_expiry_date", _extract_is_expiry_date(field_def.validation_rules))
    return field_def


@router.delete("/fields/{field_id}", status_code=status.HTTP_200_OK)
def deactivate_field(
    field_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Deactivate a field definition.
    Decision 04: Never deletes historical asset_field_values! Historical data is strictly preserved.
    """
    _verify_can_delete_category(db, current_user, company_id)

    field_def = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id == field_id).first()
    if not field_def:
        raise HTTPException(status_code=404, detail="Field definition not found.")

    # Admin Protection Guard: Protected fields cannot be removed by non-system admins
    protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
    if field_def.field_code.lower() in protected_codes:
        user_scope, can_manage = get_user_scope_and_admin_capability(db, current_user, company_id)
        if not (user_scope == "system" and can_manage):
            raise HTTPException(
                status_code=403,
                detail=f"Permission denied: Field '{field_def.field_name}' ({field_def.field_code}) is Admin Protected and cannot be deactivated or deleted by non-system administrators."
            )

    is_org_user = _is_organization_level_user(db, current_user)
    if field_def.scope in ("system", "organization") and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot delete organization-level standard fields.")
    if field_def.scope == "company" and field_def.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot delete field belonging to another company.")

    field_def.is_active = False
    field_def.updated_at = datetime.utcnow()
    db.commit()
    return {"status": "deactivated", "message": "Field marked inactive. Historical data remains intact."}


@router.put("/fields/{field_id}/toggle-visibility", response_model=AssetFieldDefOut)
def toggle_field_visibility(
    field_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Toggle field visibility on the entry form.
    When is_active=False, the field is hidden from register asset page, but historical data is preserved.
    """
    _verify_can_edit_category(db, current_user, company_id)

    field_def = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id == field_id).first()
    if not field_def:
        raise HTTPException(status_code=404, detail="Field definition not found.")

    # Admin Protection Guard: Protected fields cannot be toggled off by non-system admins
    protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
    if field_def.field_code.lower() in protected_codes:
        user_scope, can_manage = get_user_scope_and_admin_capability(db, current_user, company_id)
        if not (user_scope == "system" and can_manage):
            raise HTTPException(
                status_code=403,
                detail=f"Permission denied: Field '{field_def.field_name}' ({field_def.field_code}) is Admin Protected and mandatory; its visibility cannot be disabled."
            )

    is_org_user = _is_organization_level_user(db, current_user)
    if field_def.scope in ("system", "organization") and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot toggle organization-level standard fields.")
    if field_def.scope == "company" and field_def.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot modify field belonging to another company.")

    field_def.is_active = not field_def.is_active
    field_def.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(field_def)
    return field_def


# =========================================================================
# 3b. Central Asset Field Lookup Library Endpoints (Phases 3 & 4)
# =========================================================================

def _ensure_lookup_library_seeded(db: Session):
    """Seed the central asset lookup field library catalog with Core Configuration Fields and Industry Suggestion Fields."""
    # 1. Seed Core Configuration Fields
    for idx, item in enumerate(DEFAULT_CORE_FIELDS):
        code = item["field_code"].strip().lower()
        existing = db.query(AssetLookupField).filter(
            AssetLookupField.scope == "system",
            AssetLookupField.field_code == code
        ).first()
        if not existing:
            opt_json = json.dumps(item["options"]) if "options" in item else None
            new_lookup = AssetLookupField(
                category="Core Configuration Fields",
                subtype="Core",
                section_name="General Information",
                field_name=item["field_name"],
                field_code=code,
                display_label=item["field_name"],
                description=item.get("description"),
                data_type=item["field_type"],
                input_control="dropdown" if item["field_type"] == "dropdown" else ("textarea" if item["field_type"] == "textarea" else "text"),
                unit=item.get("unit"),
                options_json=opt_json,
                is_required_by_default=item.get("is_required", False),
                is_system_default=True,
                is_custom=False,
                scope="system",
                is_active=True,
                sort_order=(idx + 1) * 10
            )
            db.add(new_lookup)
        else:
            if existing.category != "Core Configuration Fields":
                existing.category = "Core Configuration Fields"
                existing.is_system_default = True

    # 2. Seed Reusable Suggestion Library fields
    existing_count = db.query(AssetLookupField).filter(
        AssetLookupField.scope == "system",
        AssetLookupField.category != "Core Configuration Fields"
    ).count()
    if existing_count < len(ASSET_LOOKUP_FIELDS):
        for idx, item in enumerate(ASSET_LOOKUP_FIELDS):
            code = item["field_code"].strip().lower()
            if any(c["field_code"].lower() == code for c in DEFAULT_CORE_FIELDS):
                continue
            existing = db.query(AssetLookupField).filter(
                AssetLookupField.scope == "system",
                AssetLookupField.field_code == code
            ).first()
            if not existing:
                opt_json = json.dumps(item["options"]) if item.get("options") else None
                new_lookup = AssetLookupField(
                    category=item["category"],
                    subtype=item.get("subtype"),
                    section_name=item.get("section_name", "General Information"),
                    field_name=item["field_name"],
                    field_code=code,
                    display_label=item["display_label"],
                    description=item.get("description"),
                    data_type=item["data_type"],
                    input_control=item.get("input_control", "text"),
                    unit=item.get("unit"),
                    options_json=opt_json,
                    is_required_by_default=item.get("is_required_by_default", False),
                    is_system_default=item.get("is_system_default", False),
                    is_custom=False,
                    scope="system",
                    is_active=True,
                    sort_order=item.get("sort_order", (idx + 1) * 10)
                )
                db.add(new_lookup)
    db.commit()


@router.get("/lookup-library", response_model=List[AssetLookupFieldOut])
def get_lookup_library(
    category: Optional[str] = Query(None),
    subtype: Optional[str] = Query(None),
    data_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    source: Optional[str] = Query(None),
    include_core: bool = Query(True),
    include_inactive: bool = Query(False),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Search and query the Central Asset Field Lookup Library.
    Returns both core fields and suggestion fields across system and company scopes.
    """
    _ensure_lookup_library_seeded(db)

    category_str = category if isinstance(category, str) else None
    subtype_str = subtype if isinstance(subtype, str) else None
    data_type_str = data_type if isinstance(data_type, str) else None
    search_str = search if isinstance(search, str) else None
    source_str = source if isinstance(source, str) else None
    include_core_bool = bool(include_core) if isinstance(include_core, bool) else True
    include_inactive_bool = bool(include_inactive) if isinstance(include_inactive, bool) else False

    query = db.query(AssetLookupField).filter(
        or_(
            AssetLookupField.scope == "system",
            AssetLookupField.company_id == company_id,
            AssetLookupField.organization_id == getattr(current_user, "organization_id", None)
        )
    )

    if not include_inactive_bool:
        query = query.filter(AssetLookupField.is_active == True)

    if not include_core_bool:
        query = query.filter(AssetLookupField.category != "Core Configuration Fields")
    elif source_str == "core":
        query = query.filter(AssetLookupField.category == "Core Configuration Fields")
    elif source_str == "suggestion":
        query = query.filter(AssetLookupField.category != "Core Configuration Fields")

    INDUSTRY_GROUP_MAP = {
        "agriculture": "Agriculture & Coconut Plantation",
        "agriculture & coconut plantation": "Agriculture & Coconut Plantation",
        "coconut plantation": "Agriculture & Coconut Plantation",
        "heavy machinery": "Factory & Manufacturing Machinery",
        "factory & manufacturing machinery": "Factory & Manufacturing Machinery",
        "machinery": "Factory & Manufacturing Machinery",
        "factory": "Factory & Manufacturing Machinery",
        "vehicle": "Logistics & Transport Vehicles",
        "vehicle & transportation": "Logistics & Transport Vehicles",
        "logistics & transport vehicles": "Logistics & Transport Vehicles",
        "logistics": "Logistics & Transport Vehicles",
        "transport": "Logistics & Transport Vehicles",
        "electrical": "Electrical & Power Equipment",
        "electrical & power equipment": "Electrical & Power Equipment",
        "power": "Electrical & Power Equipment",
        "it": "Electronics, IT & Surveillance",
        "electronics": "Electronics, IT & Surveillance",
        "electronics, it & surveillance": "Electronics, IT & Surveillance",
        "it & surveillance": "Electronics, IT & Surveillance",
        "surveillance": "Electronics, IT & Surveillance",
        "material handling": "Material Handling & Storage Equipment",
        "material handling & storage equipment": "Material Handling & Storage Equipment",
        "storage": "Material Handling & Storage Equipment",
        "pipelines": "Pipelines, Pumps & Utility Networks",
        "pipelines, pumps & utility networks": "Pipelines, Pumps & Utility Networks",
        "pumps": "Pipelines, Pumps & Utility Networks",
        "utilities": "Pipelines, Pumps & Utility Networks",
        "real estate": "Real Estate, Land & Facilities",
        "real estate, land & facilities": "Real Estate, Land & Facilities",
        "land": "Real Estate, Land & Facilities",
        "facilities": "Real Estate, Land & Facilities",
        "safety": "Safety, Fire & Security Equipment",
        "safety, fire & security equipment": "Safety, Fire & Security Equipment",
        "fire & security": "Safety, Fire & Security Equipment",
        "water": "Water, Waste & Environmental Equipment",
        "water, waste & environmental equipment": "Water, Waste & Environmental Equipment",
        "environmental": "Water, Waste & Environmental Equipment",
        "furniture": "Furniture, Tools & Yard Equipment",
        "furniture, tools & yard equipment": "Furniture, Tools & Yard Equipment",
        "tools": "Furniture, Tools & Yard Equipment",
        "yard equipment": "Furniture, Tools & Yard Equipment",
        "laboratory": "Laboratory & Quality Control Equipment",
        "laboratory & quality control equipment": "Laboratory & Quality Control Equipment",
        "quality control": "Laboratory & Quality Control Equipment",
        "general": "Common Asset Fields",
        "common": "Common Asset Fields",
        "common asset fields": "Common Asset Fields"
    }

    if category_str and category_str.strip():
        c_val = category_str.strip()
        if c_val.lower() in ("core configuration fields", "core"):
            query = query.filter(AssetLookupField.category == "Core Configuration Fields")
        else:
            matched = INDUSTRY_GROUP_MAP.get(c_val.lower(), c_val)
            cat_filters = [
                AssetLookupField.category == matched,
                AssetLookupField.category.ilike(f"%{matched}%"),
                AssetLookupField.category.ilike(f"%{c_val}%"),
                AssetLookupField.category == "Common Asset Fields"
            ]
            if include_core_bool and source_str != "suggestion":
                cat_filters.append(AssetLookupField.category == "Core Configuration Fields")
            query = query.filter(or_(*cat_filters))

    if subtype_str and subtype_str.strip():
        s = subtype_str.strip()
        query = query.filter(
            or_(
                AssetLookupField.subtype == s,
                AssetLookupField.subtype == "All",
                AssetLookupField.subtype.is_(None)
            )
        )

    if data_type_str and data_type_str.strip():
        query = query.filter(AssetLookupField.data_type == data_type_str.strip().lower())

    if search_str and search_str.strip():
        term = f"%{search_str.strip().lower()}%"
        query = query.filter(
            or_(
                AssetLookupField.field_name.ilike(term),
                AssetLookupField.display_label.ilike(term),
                AssetLookupField.field_code.ilike(term),
                AssetLookupField.description.ilike(term)
            )
        )

    fields = query.order_by(
        AssetLookupField.sort_order.asc(),
        AssetLookupField.display_label.asc()
    ).all()

    protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))

    result = []
    for f in fields:
        is_core = (f.category == "Core Configuration Fields")
        code = f.field_code.lower()
        is_prot = (code in protected_codes)
        source_name = "core" if is_core else ("custom" if f.is_custom else "suggestion")
        
        setattr(f, "source", source_name)
        setattr(f, "is_admin_protected", is_prot)
        setattr(f, "is_expiry_date", _extract_is_expiry_date(f.validation_rules))
        if is_prot:
            f.is_required_by_default = True
        result.append(f)

    return result


@router.post("/lookup-library", response_model=AssetLookupFieldOut, status_code=status.HTTP_201_CREATED)
def create_lookup_field(
    payload: AssetLookupFieldCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Create a new field in the Central Asset Field Lookup Library (Core or Suggestion).
    System administrators can create system-wide core and suggestion fields; others create organization/company suggestion fields.
    """
    _verify_can_add_extensions(db, current_user, company_id)

    code = payload.field_code.strip().lower()
    is_sys_admin = _is_system_level_admin(db, current_user, None)
    is_org_user = _is_organization_level_user(db, current_user)

    is_core_create = (payload.category == "Core Configuration Fields") or (hasattr(payload, "source") and str(payload.source or "").lower() == "core")

    if is_core_create:
        if not is_sys_admin:
            raise HTTPException(
                status_code=403,
                detail="Permission denied: Only authorized System Level Administrators can create Core Configuration Fields."
            )
        f_scope = "system"
        f_company_id = None
        f_org_id = None
        category_val = "Core Configuration Fields"
        is_sys_default = True
    else:
        if any(c["field_code"].lower() == code for c in DEFAULT_CORE_FIELDS):
            raise HTTPException(status_code=400, detail=f"Field code '{code}' is reserved for Core Configuration Fields.")
        category_val = payload.category.strip() if payload.category else "Common Asset Fields"
        is_sys_default = False
        if is_sys_admin:
            f_scope = "system"
            f_company_id = None
            f_org_id = None
        elif is_org_user:
            f_scope = "organization"
            f_company_id = None
            f_org_id = getattr(current_user, "organization_id", None)
        else:
            f_scope = "company"
            f_company_id = company_id
            f_org_id = getattr(current_user, "organization_id", None)

    clean_field_name = payload.field_name.strip()
    clean_display_label = payload.display_label.strip()
    existing = db.query(AssetLookupField).filter(
        or_(
            func.lower(AssetLookupField.field_code) == code,
            and_(
                AssetLookupField.is_active == True,
                or_(
                    func.lower(AssetLookupField.field_name) == clean_field_name.lower(),
                    func.lower(AssetLookupField.display_label) == clean_display_label.lower(),
                ),
            ),
        ),
        or_(
            AssetLookupField.scope == "system",
            AssetLookupField.company_id == f_company_id,
            AssetLookupField.organization_id == f_org_id
        )
    ).first()
    if existing:
        raise HTTPException(
            status_code=400,
            detail=f"A field named '{existing.display_label or existing.field_name}' ({existing.field_code}) already exists in Field Lookup."
        )

    is_prot = bool(payload.is_admin_protected)
    if is_prot:
        if not is_sys_admin:
            raise HTTPException(
                status_code=403,
                detail="Permission denied: Only authorized System Level Administrators can designate Admin Protection."
            )
        protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
        protected_codes.add(code)
        _propagate_admin_protected_defaults(db, list(protected_codes))

    new_field = AssetLookupField(
        organization_id=f_org_id,
        company_id=f_company_id,
        category=category_val,
        subtype=payload.subtype.strip() if payload.subtype else None,
        section_name=payload.section_name.strip() if payload.section_name else "General Information",
        field_name=payload.field_name.strip(),
        field_code=code,
        display_label=payload.display_label.strip(),
        description=payload.description,
        data_type=payload.data_type.strip().lower(),
        input_control=payload.input_control.strip().lower() if payload.input_control else "text",
        unit=payload.unit.strip() if payload.unit else None,
        default_value=payload.default_value,
        options_json=payload.options_json,
        validation_rules=_merge_expiry_validation_rules(payload.validation_rules, payload.is_expiry_date),
        is_required_by_default=payload.is_required_by_default or is_prot,
        allow_required_toggle=payload.allow_required_toggle and not is_prot,
        allow_visibility_toggle=payload.allow_visibility_toggle and not is_prot,
        sort_order=payload.sort_order,
        is_system_default=is_sys_default,
        is_custom=True if f_scope == "company" else False,
        scope=f_scope,
        is_active=payload.is_active
    )
    db.add(new_field)
    db.commit()
    db.refresh(new_field)
    
    setattr(new_field, "source", "core" if is_core_create else ("custom" if new_field.is_custom else "suggestion"))
    setattr(new_field, "is_admin_protected", is_prot)
    setattr(new_field, "is_expiry_date", _extract_is_expiry_date(new_field.validation_rules))
    return new_field


@router.put("/lookup-library/{field_id}", response_model=AssetLookupFieldOut)
def update_lookup_field(
    field_id: int,
    payload: AssetLookupFieldUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Update field properties in the Central Asset Field Lookup Library.
    Admin Protection can only be modified by authorized System Level Administrators.
    Core fields cannot be deactivated or have their core identities removed.
    """
    _verify_can_manage_config(db, current_user, company_id)

    field = db.query(AssetLookupField).filter(AssetLookupField.id == field_id).first()
    if not field:
        raise HTTPException(status_code=404, detail="Lookup field not found.")

    is_core = (field.category == "Core Configuration Fields") or any(
        c["field_code"].lower() == field.field_code.lower() for c in DEFAULT_CORE_FIELDS
    )
    
    protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
    code_lower = field.field_code.lower()
    currently_protected = (code_lower in protected_codes)

    # Admin Protection management: strictly System Level Admin
    if payload.is_admin_protected is not None and payload.is_admin_protected != currently_protected:
        if not _is_system_level_admin(db, current_user, None):
            raise HTTPException(
                status_code=403,
                detail="Permission denied: Only authorized System Level Administrators can designate or modify Admin-Protected fields."
            )
        if payload.is_admin_protected:
            protected_codes.add(code_lower)
            field.is_required_by_default = True
        else:
            protected_codes.discard(code_lower)

        # Persist updated protected field codes & propagate across all companies/categories
        _propagate_admin_protected_defaults(db, list(protected_codes))

    # Core field safety rules:
    if is_core:
        if payload.is_active is False:
            raise HTTPException(status_code=400, detail="Core configuration fields cannot be deactivated.")
        if payload.display_label is not None:
            field.display_label = payload.display_label.strip()
            field.field_name = payload.display_label.strip()
        if payload.description is not None:
            field.description = payload.description.strip()
        if payload.unit is not None:
            field.unit = payload.unit.strip() if payload.unit.strip() else None
        if payload.is_required_by_default is not None:
            field.is_required_by_default = payload.is_required_by_default or (code_lower in protected_codes)
        if payload.sort_order is not None:
            field.sort_order = payload.sort_order
        if payload.validation_rules is not None or payload.is_expiry_date is not None:
            base_rules = payload.validation_rules if payload.validation_rules is not None else field.validation_rules
            field.validation_rules = _merge_expiry_validation_rules(base_rules, payload.is_expiry_date)
    else:
        # Suggestion / custom fields
        if payload.display_label is not None:
            cand_label = payload.display_label.strip()
            dup_label = db.query(AssetLookupField).filter(
                AssetLookupField.id != field_id,
                AssetLookupField.is_active == True,
                or_(
                    func.lower(AssetLookupField.display_label) == cand_label.lower(),
                    func.lower(AssetLookupField.field_name) == cand_label.lower(),
                ),
                or_(
                    AssetLookupField.scope == "system",
                    AssetLookupField.company_id == field.company_id,
                    AssetLookupField.organization_id == field.organization_id,
                ),
            ).first()
            if dup_label:
                raise HTTPException(
                    status_code=400,
                    detail=f"Another active lookup field named '{dup_label.display_label or dup_label.field_name}' already exists."
                )
            field.display_label = cand_label
            field.field_name = cand_label
        if payload.description is not None:
            field.description = payload.description.strip()
        if payload.category is not None:
            field.category = payload.category.strip()
        if payload.data_type is not None:
            field.data_type = payload.data_type.strip().lower()
        if payload.input_control is not None:
            field.input_control = payload.input_control.strip().lower()
        if payload.unit is not None:
            field.unit = payload.unit.strip() if payload.unit.strip() else None
        if payload.options_json is not None:
            field.options_json = payload.options_json
        if payload.is_required_by_default is not None:
            field.is_required_by_default = payload.is_required_by_default
        if payload.is_active is not None:
            field.is_active = payload.is_active
        if payload.sort_order is not None:
            field.sort_order = payload.sort_order
        if payload.validation_rules is not None or payload.is_expiry_date is not None:
            base_rules = payload.validation_rules if payload.validation_rules is not None else field.validation_rules
            field.validation_rules = _merge_expiry_validation_rules(base_rules, payload.is_expiry_date)

    field.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(field)

    is_prot = (field.field_code.lower() in protected_codes)
    source_val = "core" if (field.category == "Core Configuration Fields" or is_core) else ("custom" if field.is_custom else "suggestion")
    setattr(field, "source", source_val)
    setattr(field, "is_admin_protected", is_prot)
    setattr(field, "is_expiry_date", _extract_is_expiry_date(field.validation_rules))
    return field


@router.delete("/lookup-library/{field_id}", status_code=status.HTTP_200_OK)
def delete_lookup_field(
    field_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Deactivate or remove a suggestion field from the central lookup library.
    Core fields and Admin-Protected fields cannot be deleted.
    """
    _verify_can_manage_config(db, current_user, company_id)

    field = db.query(AssetLookupField).filter(AssetLookupField.id == field_id).first()
    if not field:
        raise HTTPException(status_code=404, detail="Lookup field not found.")

    is_core = (field.category == "Core Configuration Fields") or any(
        c["field_code"].lower() == field.field_code.lower() for c in DEFAULT_CORE_FIELDS
    )
    if is_core:
        raise HTTPException(status_code=400, detail="Core configuration fields cannot be deleted.")

    protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
    if field.field_code.lower() in protected_codes:
        raise HTTPException(status_code=400, detail="Admin-Protected fields cannot be deleted.")

    field.is_active = False
    field.updated_at = datetime.utcnow()
    db.commit()
    return {"status": "success", "message": f"Lookup field '{field.field_code}' deactivated."}


@router.post("/lookup-library/custom", response_model=AssetLookupFieldOut, status_code=status.HTTP_201_CREATED)
def create_custom_lookup_field(
    payload: AssetLookupFieldCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Create a company-scoped custom field in the central lookup library."""
    return create_lookup_field(payload, company_id, current_user, db)


@router.post("/types/{type_id}/add-from-lookup", response_model=AssetFieldDefOut)
def add_field_from_lookup_library(
    type_id: int,
    payload: AddFromLookupPayload,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Attach a predefined field from the Central Lookup Library to an asset type.
    Creates or re-activates the field definition under the specified section.
    """
    _verify_can_add_extensions(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    lookup = db.query(AssetLookupField).filter(AssetLookupField.id == payload.lookup_field_id).first()
    if not lookup:
        raise HTTPException(status_code=404, detail="Lookup field not found in library.")

    # Determine scope
    is_org_user = _is_organization_level_user(db, current_user)
    if asset_type.scope == "organization" and is_org_user:
        f_scope = "organization"
        f_company_id = None
    else:
        f_scope = "company"
        f_company_id = company_id

    # Check if field already exists on this asset type
    existing = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.field_code == lookup.field_code,
        or_(
            AssetFieldDefinition.scope == f_scope,
            AssetFieldDefinition.company_id == f_company_id
        )
    ).first()

    if existing:
        existing.is_active = True
        if payload.section_id is not None:
            existing.section_id = payload.section_id
        if payload.sort_order is not None:
            existing.sort_order = payload.sort_order
        if payload.is_required is not None:
            existing.is_required = payload.is_required
        if payload.custom_label is not None:
            existing.field_name = payload.custom_label.strip()
        existing.updated_at = datetime.utcnow()
        db.commit()
        db.refresh(existing)
        setattr(existing, "is_expiry_date", _extract_is_expiry_date(existing.validation_rules))
        return existing

    new_field = AssetFieldDefinition(
        asset_type_id=type_id,
        section_id=payload.section_id,
        lookup_field_id=lookup.id,
        field_name=payload.custom_label.strip() if payload.custom_label else lookup.display_label,
        field_code=lookup.field_code,
        field_type=lookup.data_type,
        scope=f_scope,
        company_id=f_company_id,
        unit=lookup.unit,
        is_required=payload.is_required if payload.is_required is not None else lookup.is_required_by_default,
        default_value=lookup.default_value,
        placeholder=lookup.display_label,
        help_text=lookup.description,
        validation_rules=lookup.validation_rules,
        options_json=lookup.options_json,
        sort_order=payload.sort_order if payload.sort_order is not None else lookup.sort_order,
        is_active=True
    )
    db.add(new_field)
    db.commit()
    db.refresh(new_field)
    setattr(new_field, "is_expiry_date", _extract_is_expiry_date(new_field.validation_rules))
    return new_field


# =========================================================================
# 3c. Asset Document Requirements Endpoints
# =========================================================================

@router.get("/types/{type_id}/document-requirements", response_model=List[AssetDocumentRequirementOut])
def list_document_requirements(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    include_inactive: bool = Query(False)
):
    """List document requirements configured for an asset type (system/org standard + company extensions)."""
    _verify_can_view_config(db, current_user, company_id)

    query = db.query(AssetDocumentRequirement).filter(
        AssetDocumentRequirement.asset_type_id == type_id,
        or_(
            AssetDocumentRequirement.scope.in_(["system", "organization"]),
            and_(AssetDocumentRequirement.scope == "company", AssetDocumentRequirement.company_id == company_id)
        )
    )
    if not include_inactive:
        query = query.filter(AssetDocumentRequirement.is_active == True)
    return query.order_by(AssetDocumentRequirement.sort_order.asc(), AssetDocumentRequirement.document_name.asc()).all()


@router.post("/types/{type_id}/document-requirements", response_model=AssetDocumentRequirementOut, status_code=status.HTTP_201_CREATED)
def create_document_requirement(
    type_id: int,
    payload: AssetDocumentRequirementCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Add a document requirement specification to an asset category."""
    _verify_can_add_extensions(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    target_scope = (payload.scope or "organization").lower().strip()
    if target_scope == "organization":
        if not is_org_user:
            raise HTTPException(status_code=403, detail="Company users cannot create organization-level document requirements.")
        target_company_id = None
    else:
        target_scope = "company"
        target_company_id = company_id

    clean_code = payload.document_code.strip().upper()
    existing = db.query(AssetDocumentRequirement).filter(
        AssetDocumentRequirement.asset_type_id == type_id,
        AssetDocumentRequirement.document_code == clean_code,
        or_(
            AssetDocumentRequirement.scope == target_scope,
            AssetDocumentRequirement.company_id == target_company_id
        )
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Document requirement with code '{clean_code}' already exists for this category.")

    new_req = AssetDocumentRequirement(
        asset_type_id=type_id,
        document_name=payload.document_name.strip(),
        document_code=clean_code,
        description=payload.description,
        scope=target_scope,
        company_id=target_company_id,
        is_required=payload.is_required,
        allow_multiple=payload.allow_multiple,
        track_expiry=payload.track_expiry,
        lead_days_critical=payload.lead_days_critical,
        lead_days_warning=payload.lead_days_warning,
        lead_days_upcoming=payload.lead_days_upcoming,
        sort_order=payload.sort_order,
        is_active=payload.is_active
    )
    db.add(new_req)
    db.commit()
    db.refresh(new_req)
    return new_req


@router.put("/document-requirements/{req_id}", response_model=AssetDocumentRequirementOut)
def update_document_requirement(
    req_id: int,
    payload: AssetDocumentRequirementUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Update document requirement rules."""
    _verify_can_edit_category(db, current_user, company_id)

    req = db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.id == req_id).first()
    if not req:
        raise HTTPException(status_code=404, detail="Document requirement not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if req.scope in ("system", "organization") and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot modify organization-level document requirements.")
    if req.scope == "company" and req.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot modify document requirement belonging to another company.")

    update_dict = payload.dict(exclude_unset=True)
    for k, v in update_dict.items():
        setattr(req, k, v)
    req.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(req)
    return req


@router.delete("/document-requirements/{req_id}", status_code=status.HTTP_200_OK)
def delete_document_requirement(
    req_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Delete or deactivate a document requirement."""
    _verify_can_delete_category(db, current_user, company_id)

    req = db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.id == req_id).first()
    if not req:
        raise HTTPException(status_code=404, detail="Document requirement not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if req.scope in ("system", "organization") and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot delete organization-level document requirements.")
    if req.scope == "company" and req.company_id != company_id and not is_org_user:
        raise HTTPException(status_code=403, detail="Cannot delete document requirement belonging to another company.")

    linked_docs = db.query(UniversalAssetDocument).filter(UniversalAssetDocument.requirement_id == req_id).count()
    if linked_docs > 0:
        req.is_active = False
        db.commit()
        return {"status": "deactivated", "message": f"Document requirement has {linked_docs} linked documents. Marked inactive."}

    db.delete(req)
    db.commit()
    return {"status": "deleted", "message": "Document requirement deleted successfully."}


# =========================================================================
# 3d. Category Versioning & Snapshots Endpoints
# =========================================================================

@router.post("/types/{type_id}/publish-version", response_model=AssetTypeVersionOut, status_code=status.HTTP_201_CREATED)
def publish_category_version(
    type_id: int,
    payload: PublishVersionIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Publish an immutable version snapshot of the current category schema.
    Increments the version counter and stores JSON snapshot.
    """
    _verify_can_edit_category(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    is_org_user = _is_organization_level_user(db, current_user)
    if asset_type.scope == "organization" and not is_org_user:
        raise HTTPException(status_code=403, detail="Company users cannot publish versions for organization-level categories.")

    asset_type.current_version = (asset_type.current_version or 1) + 1
    asset_type.updated_at = datetime.utcnow()
    version = _create_version_snapshot(asset_type, current_user.id, payload.change_summary or f"Version {asset_type.current_version} Publication", db)
    db.commit()
    db.refresh(version)
    return version


@router.get("/types/{type_id}/versions", response_model=List[AssetTypeVersionOut])
def list_category_versions(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """List historical schema version snapshots for a category."""
    _verify_can_view_config(db, current_user, company_id)
    return db.query(AssetTypeVersion).filter(
        AssetTypeVersion.asset_type_id == type_id
    ).order_by(AssetTypeVersion.version_number.desc()).all()


# =========================================================================
# 4. Consolidated Form Schema Generator (For DynamicFormRenderer)
# =========================================================================

@router.get("/types/{type_id}/schema", response_model=DynamicFormSchemaOut)
def get_form_schema(
    type_id: int,
    version_id: Optional[int] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Returns the consolidated layout schema for an asset type:
    All active sections with their sorted active fields + unsectioned active fields + document requirements.
    Supports version_id to return immutable historical snapshots for existing assets.
    """
    _verify_can_view_config(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(
        AssetType.id == type_id,
        or_(
            AssetType.company_id == company_id,
            AssetType.scope.in_(["system", "organization"])
        )
    ).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    if version_id:
        v_snap = db.query(AssetTypeVersion).filter(
            AssetTypeVersion.id == version_id,
            AssetTypeVersion.asset_type_id == type_id
        ).first()
        if v_snap:
            try:
                snap_data = json.loads(v_snap.schema_snapshot_json)
                sec_schemas = [
                    DynamicFormSectionSchema(
                        section=AssetSectionOut(
                            id=s["id"],
                            asset_type_id=type_id,
                            name=s["name"],
                            section_code=s["section_code"],
                            scope=s.get("scope", "organization"),
                            company_id=s.get("company_id"),
                            sort_order=s.get("sort_order", 0),
                            is_collapsible=s.get("is_collapsible", True),
                            is_collapsed_by_default=s.get("is_collapsed_by_default", False),
                            is_active=True
                        ),
                        fields=[
                            AssetFieldDefOut(
                                id=f["id"],
                                asset_type_id=type_id,
                                section_id=f.get("section_id"),
                                field_name=f["field_name"],
                                field_code=f["field_code"],
                                field_type=f["field_type"],
                                scope=f.get("scope", "organization"),
                                company_id=f.get("company_id"),
                                unit=f.get("unit"),
                                is_required=f.get("is_required", False),
                                default_value=f.get("default_value"),
                                validation_rules=f.get("validation_rules"),
                                is_expiry_date=bool(f.get("is_expiry_date") or _extract_is_expiry_date(f.get("validation_rules"))),
                                options_json=f.get("options_json"),
                                sort_order=f.get("sort_order", 0),
                                is_active=True,
                                target=(f.get("target") or "asset"),
                            )
                            for f in snap_data.get("fields", [])
                            if f.get("section_id") == s["id"] and (f.get("target") or "asset") == "asset"
                        ]
                    )
                    for s in snap_data.get("sections", [])
                    if (s.get("section_code") or "").strip().lower() not in ("maintenance_specs", "maintenance", "core_specs")
                ]
                unsectioned = [
                    AssetFieldDefOut(
                        id=f["id"],
                        asset_type_id=type_id,
                        section_id=None,
                        field_name=f["field_name"],
                        field_code=f["field_code"],
                        field_type=f["field_type"],
                        scope=f.get("scope", "organization"),
                        company_id=f.get("company_id"),
                        unit=f.get("unit"),
                        is_required=f.get("is_required", False),
                        default_value=f.get("default_value"),
                        validation_rules=f.get("validation_rules"),
                        is_expiry_date=bool(f.get("is_expiry_date") or _extract_is_expiry_date(f.get("validation_rules"))),
                        options_json=f.get("options_json"),
                        sort_order=f.get("sort_order", 0),
                        is_active=True
                    )
                    for f in snap_data.get("fields", []) if f.get("section_id") is None and f.get("target", "asset") == "asset"
                ]
                doc_reqs = [
                    AssetDocumentRequirementOut(
                        id=dr["id"],
                        asset_type_id=type_id,
                        document_name=dr["document_name"],
                        document_code=dr["document_code"],
                        description=dr.get("description"),
                        scope=dr.get("scope", "organization"),
                        company_id=dr.get("company_id"),
                        is_required=dr.get("is_required", False),
                        allow_multiple=dr.get("allow_multiple", False),
                        track_expiry=dr.get("track_expiry", True),
                        lead_days_critical=dr.get("lead_days_critical", 7),
                        lead_days_warning=dr.get("lead_days_warning", 30),
                        lead_days_upcoming=dr.get("lead_days_upcoming", 60),
                        sort_order=dr.get("sort_order", 0),
                        is_active=True
                    )
                    for dr in snap_data.get("document_requirements", []) if dr.get("target", "asset") == "asset"
                ]
                at_out = AssetTypeOut.from_orm(asset_type)
                if "show_core_specifications" in snap_data.get("asset_type", {}):
                    at_out.show_core_specifications = snap_data["asset_type"]["show_core_specifications"]
                at_out.core_fields = snap_data.get("asset_type", {}).get("core_fields") or snap_data.get("core_fields")
                has_pic_snap = any(
                    (f.get("field_type") or "").strip().lower() == "asset_picture"
                    and (f.get("target") or "asset") == "asset"
                    for f in snap_data.get("fields", [])
                )
                live_pic_field = db.query(AssetFieldDefinition).filter(
                    AssetFieldDefinition.asset_type_id == type_id,
                    or_(
                        AssetFieldDefinition.scope.in_(["system", "organization"]),
                        and_(AssetFieldDefinition.scope == "company", AssetFieldDefinition.company_id == company_id),
                    ),
                    AssetFieldDefinition.is_active == True,
                    or_(AssetFieldDefinition.target == "asset", AssetFieldDefinition.target.is_(None)),
                    func.lower(AssetFieldDefinition.field_type) == "asset_picture",
                ).first()
                return DynamicFormSchemaOut(
                    asset_type=at_out,
                    sections=sec_schemas,
                    unsectioned_fields=unsectioned,
                    document_requirements=doc_reqs,
                    version_number=v_snap.version_number,
                    has_asset_picture=has_pic_snap or (live_pic_field is not None),
                )
            except Exception:
                pass  # Fall back to live schema if parsing fails

    # Live merged schema
    sections = db.query(AssetSection).filter(
        AssetSection.asset_type_id == type_id,
        or_(
            AssetSection.scope.in_(["system", "organization"]),
            and_(AssetSection.scope == "company", AssetSection.company_id == company_id)
        ),
        AssetSection.is_active == True
    ).order_by(AssetSection.sort_order.asc()).all()

    all_fields = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        or_(
            AssetFieldDefinition.scope.in_(["system", "organization"]),
            and_(AssetFieldDefinition.scope == "company", AssetFieldDefinition.company_id == company_id)
        ),
        AssetFieldDefinition.is_active == True,
        or_(AssetFieldDefinition.target == "asset", AssetFieldDefinition.target.is_(None))
    ).order_by(AssetFieldDefinition.sort_order.asc()).all()

    doc_requirements = db.query(AssetDocumentRequirement).filter(
        AssetDocumentRequirement.asset_type_id == type_id,
        or_(
            AssetDocumentRequirement.scope.in_(["system", "organization"]),
            and_(AssetDocumentRequirement.scope == "company", AssetDocumentRequirement.company_id == company_id)
        ),
        AssetDocumentRequirement.is_active == True,
        or_(
            AssetDocumentRequirement.target == "asset",
            AssetDocumentRequirement.target.is_(None)
        )
    ).order_by(AssetDocumentRequirement.sort_order.asc()).all()

    fields_by_section: Dict[int, List[AssetFieldDefOut]] = {}
    unsectioned: List[AssetFieldDefOut] = []
    protected_codes = set(get_admin_protected_default_core_field_codes(db, asset_type.company_id))

    for f in all_fields:
        f_out = AssetFieldDefOut.from_orm(f)
        f_code = (f.field_code or "").lower()
        is_l = (f_code in protected_codes) or getattr(f, "is_locked", False) or getattr(f, "is_admin_protected", False)
        f_out.is_locked = is_l
        f_out.is_admin_protected = is_l
        if is_l:
            f_out.is_required = True
        f_out.source = "core" if getattr(f, "target", "asset") == "core" else ("library" if getattr(f, "lookup_field_id", None) else "custom")
        f_out.is_expiry_date = _extract_is_expiry_date(f.validation_rules)
        if f.section_id is not None:
            fields_by_section.setdefault(f.section_id, []).append(f_out)
        else:
            unsectioned.append(f_out)

    section_schemas: List[DynamicFormSectionSchema] = []
    for s in sections:
        if (s.section_code or "").strip().lower() in ("maintenance_specs", "maintenance", "core_specs"):
            continue
        section_schemas.append(
            DynamicFormSectionSchema(
                section=AssetSectionOut.from_orm(s),
                fields=fields_by_section.get(s.id, [])
            )
        )

    live_core_defs = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.is_active == True,
        AssetFieldDefinition.target == "core"
    ).order_by(AssetFieldDefinition.sort_order.asc()).all()

    at_out = AssetTypeOut.from_orm(asset_type)
    protected_codes = set(get_admin_protected_default_core_field_codes(db, asset_type.company_id))
    if live_core_defs:
        core_fields_out = []
        for cf in live_core_defs:
            is_locked = (cf.field_code.lower() in protected_codes)
            if cf.validation_rules:
                try:
                    vr = json.loads(cf.validation_rules)
                    if isinstance(vr, dict) and (vr.get("is_locked") or vr.get("is_admin_protected")):
                        is_locked = True
                except Exception:
                    pass
            core_fields_out.append({
                "field_name": cf.field_name,
                "field_code": cf.field_code,
                "field_type": cf.field_type,
                "unit": cf.unit,
                "is_required": True if is_locked else cf.is_required,
                "is_locked": is_locked,
                "is_admin_protected": is_locked,
                "description": cf.help_text or cf.placeholder or "",
                "validation_rules": cf.validation_rules,
                "is_expiry_date": _extract_is_expiry_date(cf.validation_rules),
                "sort_order": cf.sort_order,
                "target": "core"
            })
        at_out.core_fields = core_fields_out
    elif getattr(asset_type, "show_core_specifications", True) != False:
        at_out.core_fields = [
            dict(
                cf,
                is_locked=(cf["field_code"] in protected_codes),
                is_admin_protected=(cf["field_code"] in protected_codes),
                is_required=(True if cf["field_code"] in protected_codes else cf.get("is_required", False)),
                is_expiry_date=bool(cf.get("is_expiry_date", False))
            )
            for cf in DEFAULT_CORE_FIELDS
        ]
    else:
        at_out.core_fields = []

    has_pic_live = any(
        (f.field_type or "").strip().lower() == "asset_picture"
        for f in all_fields
    )
    return DynamicFormSchemaOut(
        asset_type=at_out,
        sections=section_schemas,
        unsectioned_fields=unsectioned,
        document_requirements=[AssetDocumentRequirementOut.from_orm(dr) for dr in doc_requirements],
        version_number=asset_type.current_version or 1,
        has_asset_picture=has_pic_live,
    )


@router.get("/core-fields/defaults")
def get_default_core_fields(
    db: Session = Depends(database.get_db),
    current_user: models.User = Depends(auth.get_current_user),
    x_company_id: Optional[int] = Header(None)
):
    """Retrieve standard core configuration fields with their Admin-Protected status."""
    protected_codes = set(get_admin_protected_default_core_field_codes(db, x_company_id))
    user_scope, can_manage = get_user_scope_and_admin_capability(db, current_user, x_company_id)
    _ensure_lookup_library_seeded(db)
    core_lookups = db.query(AssetLookupField).filter(
        AssetLookupField.category == "Core Configuration Fields",
        AssetLookupField.is_active == True,
    ).order_by(AssetLookupField.sort_order.asc()).all()
    core_lookup_by_code = {lf.field_code.lower(): lf for lf in core_lookups}

    result = []
    seen_codes = set()
    for cf in DEFAULT_CORE_FIELDS:
        c_copy = dict(cf)
        code_l = c_copy["field_code"].lower()
        seen_codes.add(code_l)
        lf = core_lookup_by_code.get(code_l)
        if lf:
            c_copy["field_name"] = lf.display_label or lf.field_name or c_copy["field_name"]
            c_copy["description"] = lf.description if lf.description is not None else c_copy.get("description")
            c_copy["unit"] = lf.unit
            c_copy["is_expiry_date"] = _extract_is_expiry_date(lf.validation_rules)
            c_copy["validation_rules"] = lf.validation_rules
        else:
            c_copy["is_expiry_date"] = bool(c_copy.get("is_expiry_date", False))
        is_locked = c_copy["field_code"] in protected_codes
        c_copy["is_locked"] = is_locked
        c_copy["is_admin_protected"] = is_locked
        if is_locked:
            c_copy["is_required"] = True
        elif lf:
            c_copy["is_required"] = bool(lf.is_required_by_default)
        result.append(c_copy)

    for lf in core_lookups:
        code_l = lf.field_code.lower()
        if code_l in seen_codes:
            continue
        is_locked = code_l in protected_codes
        result.append({
            "field_name": lf.display_label or lf.field_name,
            "field_code": lf.field_code,
            "field_type": lf.data_type or "text",
            "unit": lf.unit,
            "description": lf.description or "",
            "is_required": True if is_locked else bool(lf.is_required_by_default),
            "is_locked": is_locked,
            "is_admin_protected": is_locked,
            "is_expiry_date": _extract_is_expiry_date(lf.validation_rules),
            "validation_rules": lf.validation_rules,
        })
    return {
        "status": "success",
        "core_fields": result,
        "protected_field_codes": list(protected_codes),
        "user_scope": user_scope,
        "is_system_admin": can_manage,
        "can_manage_protected_fields": can_manage,
        "is_admin": can_manage
    }


@router.put("/core-fields/defaults")
def update_default_core_fields(
    payload: CoreFieldDefaultsUpdate,
    db: Session = Depends(database.get_db),
    current_user: models.User = Depends(auth.get_current_user),
    x_company_id: Optional[int] = Header(None)
):
    """
    Update Admin-Protected Default Core Configuration Fields.
    RESTRICTED: Only authorized System Level Administrators can change protected defaults.
    """
    user_scope, can_manage = get_user_scope_and_admin_capability(db, current_user, x_company_id)
    if not (user_scope == "system" and can_manage):
        raise HTTPException(
            status_code=403,
            detail="Permission denied: Only authorized System Level Administrators can designate or modify Admin-Protected default core fields."
        )

    clean_codes = _propagate_admin_protected_defaults(db, payload.protected_field_codes)
    db.commit()
    return {
        "status": "success",
        "message": "Admin-Protected Default Core Configuration Fields updated and applied across all companies.",
        "protected_field_codes": clean_codes,
        "user_scope": user_scope,
        "can_manage_protected_fields": True
    }


@router.post("/types/{type_id}/restore-defaults", status_code=status.HTTP_200_OK)
def restore_type_defaults(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Restore system default sections and fields for this asset type from its template.
    Preserves all existing custom fields and historical field values.
    """
    _verify_can_edit_category(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    tmpl = next((t for t in PREDEFINED_TEMPLATES if t["code"] == asset_type.code), None)
    if not tmpl:
        raise HTTPException(status_code=400, detail="No system template matches this asset type code.")

    restored_sections = 0
    restored_fields = 0

    for sec_data in tmpl["sections"]:
        sec = db.query(AssetSection).filter(
            AssetSection.asset_type_id == asset_type.id,
            AssetSection.section_code == sec_data["code"]
        ).first()

        if not sec:
            sec = AssetSection(
                asset_type_id=asset_type.id,
                name=sec_data["name"],
                section_code=sec_data["code"],
                scope="organization",
                sort_order=sec_data["sort_order"],
                is_collapsible=sec_data["collapsible"],
                is_active=True
            )
            db.add(sec)
            db.flush()
            restored_sections += 1
        else:
            sec.is_active = True

        for f_data in sec_data["fields"]:
            field = db.query(AssetFieldDefinition).filter(
                AssetFieldDefinition.asset_type_id == asset_type.id,
                AssetFieldDefinition.field_code == f_data["code"]
            ).first()

            if not field:
                opt_json = json.dumps(f_data["options"]) if "options" in f_data else None
                field = AssetFieldDefinition(
                    asset_type_id=asset_type.id,
                    section_id=sec.id,
                    field_name=f_data["name"],
                    field_code=f_data["code"],
                    field_type=f_data["type"],
                    scope="organization",
                    unit=f_data.get("unit"),
                    is_required=f_data.get("required", False),
                    options_json=opt_json,
                    sort_order=f_data.get("sort", 0),
                    is_active=True
                )
                db.add(field)
                restored_fields += 1
            else:
                field.is_active = True

    db.commit()
    return {
        "status": "success",
        "message": f"Restored default configuration for {asset_type.name}. Restored {restored_sections} sections and {restored_fields} fields."
    }


# =========================================================================
# 5. Predefined Industry Templates Seeding
# =========================================================================

PREDEFINED_TEMPLATES = [
    {
        "name": "Logistics & Transport Vehicles",
        "code": "VEHICLE",
        "category": "Vehicle",
        "icon": "local_shipping",
        "description": "Commercial lorries, multi-axle trucks, tractors, trailers, pickups, forklifts, and delivery vehicles.",
        "sections": [
            {
                "name": "General & Registration",
                "code": "VEH_GEN",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Registration Number", "code": "reg_number", "type": "text", "required": True, "sort": 1},
                    {"name": "Vehicle Class / Type", "code": "vehicle_type", "type": "dropdown", "required": True, "sort": 2, "options": ["Heavy Commercial Lorry (6-Wheeler)", "Multi-Axle Truck (10+ Wheeler)", "Tractor with Trailer", "Mini Commercial Pickup (e.g. Tata Ace)", "Forklift / Material Handler", "Tipper Truck", "Delivery Auto / 3-Wheeler", "Staff Transport Car / Van", "Two-Wheeler", "Other"]},
                    {"name": "Make / Manufacturer", "code": "make_model", "type": "dropdown", "required": False, "sort": 3, "options": ["Tata Motors", "Ashok Leyland", "Mahindra & Mahindra", "Eicher", "BharatBenz", "Force Motors", "Swaraj", "John Deere", "Toyota", "Other"]},
                    {"name": "Model & Variant", "code": "model_variant", "type": "text", "required": False, "sort": 4},
                    {"name": "Fuel / Energy Type", "code": "fuel_type", "type": "dropdown", "required": False, "sort": 5, "options": ["Diesel", "Petrol", "Electric (EV)", "CNG / Bi-Fuel", "LPG", "Hybrid"]},
                    {"name": "Chassis Number", "code": "chassis_number", "type": "text", "required": False, "sort": 6},
                    {"name": "Engine Number", "code": "engine_number", "type": "text", "required": False, "sort": 7},
                    {"name": "Year of Manufacture", "code": "manufacturing_year", "type": "number", "required": False, "sort": 8},
                ]
            },
            {
                "name": "Operational & Assignment",
                "code": "VEH_OPS",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Current Odometer Reading (KM)", "code": "odometer_km", "type": "number", "required": False, "sort": 1},
                    {"name": "Assigned Primary Driver", "code": "assigned_driver", "type": "employee_lookup", "required": False, "sort": 2},
                    {"name": "Home Yard / Depot Location", "code": "depot_location", "type": "text", "required": False, "sort": 3},
                    {"name": "Average Mileage (KM/Litre)", "code": "mileage_kml", "type": "decimal", "required": False, "sort": 4},
                    {"name": "Fuel Tank Capacity (Litres)", "code": "tank_capacity_l", "type": "number", "required": False, "sort": 5},
                    {"name": "GPS Tracker ID / FASTag ID", "code": "gps_tag_id", "type": "text", "required": False, "sort": 6},
                ]
            },
            {
                "name": "Statutory & RTO Compliance",
                "code": "VEH_COMP",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "Fitness Certificate (FC) Expiry", "code": "fc_expiry", "type": "date", "required": True, "sort": 1},
                    {"name": "Insurance Policy Expiry", "code": "insurance_expiry", "type": "date", "required": True, "sort": 2},
                    {"name": "Insurance Policy Number & Insurer", "code": "insurance_details", "type": "text", "required": False, "sort": 3},
                    {"name": "Pollution Control (PUC) Expiry", "code": "puc_expiry", "type": "date", "required": False, "sort": 4},
                    {"name": "Road Tax / Permit Expiry", "code": "road_tax_expiry", "type": "date", "required": False, "sort": 5},
                    {"name": "Permit Coverage Type", "code": "permit_type", "type": "dropdown", "required": False, "sort": 6, "options": ["National Goods Permit (All India)", "State Goods Carriage Permit", "Local / Intra-District Permit", "Private Service Vehicle Permit"]},
                ]
            }
        ]
    },
    {
        "name": "Factory & Manufacturing Machinery",
        "code": "MACHINERY",
        "category": "Machinery",
        "icon": "precision_manufacturing",
        "description": "De-fibering units, hydraulic bale presses, decorticators, screening tumblers, and coir pith block machines.",
        "sections": [
            {
                "name": "Machine Identity & Profile",
                "code": "MC_ID",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Machine Category", "code": "machine_category", "type": "dropdown", "required": True, "sort": 1, "options": ["De-Fibering Unit (Beater)", "Decorticator", "Hydraulic Bale Press (50-100T)", "Coir Pith 5kg Block Making Machine", "Coir Pith 650g Briquetting Machine", "Rotary Sieve Tumbler / Screener", "Fibre Curling Machine", "Rope / Yarn Spinning Machine", "Overhead Belt Conveyor", "Raw Husk Feeder & Cutter", "Shredder / Hammer Mill", "Baling Machine (Horizontal/Vertical)"]},
                    {"name": "Serial / Plate Number", "code": "serial_no", "type": "text", "required": True, "sort": 2},
                    {"name": "Manufacturer / Fabricator", "code": "manufacturer", "type": "text", "required": False, "sort": 3},
                    {"name": "Manufacturing / Commissioning Year", "code": "commissioning_year", "type": "number", "required": False, "sort": 4},
                    {"name": "Rated Production Output Capacity", "code": "rated_capacity", "type": "text", "required": False, "sort": 5},
                ]
            },
            {
                "name": "Drive & Electrical Specifications",
                "code": "MC_SPECS",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Motor Horsepower (HP)", "code": "motor_hp", "type": "decimal", "required": False, "sort": 1},
                    {"name": "Operating Voltage & Phase", "code": "electrical_phase", "type": "dropdown", "required": False, "sort": 2, "options": ["3-Phase 415V 50Hz", "3-Phase 440V Heavy Duty", "Single Phase 230V"]},
                    {"name": "Drive Transmission Type", "code": "drive_type", "type": "dropdown", "required": False, "sort": 3, "options": ["V-Belt Drive", "Direct Gearbox Coupled", "Chain & Sprocket", "Hydraulic Power Pack", "Variable Frequency Drive (VFD)"]},
                    {"name": "Motor Starter Panel Type", "code": "starter_type", "type": "dropdown", "required": False, "sort": 4, "options": ["Star-Delta Starter", "Direct-On-Line (DOL)", "Soft Starter", "VFD Control Panel"]},
                ]
            },
            {
                "name": "Location & Maintenance Limits",
                "code": "MC_MAINT",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "Factory Shed / Bay Location", "code": "factory_shed", "type": "text", "required": False, "sort": 1},
                    {"name": "Current Running Hours (Hours Meter)", "code": "running_hours", "type": "number", "required": False, "sort": 2},
                    {"name": "Recommended Greasing Interval (Hours)", "code": "grease_interval_hrs", "type": "number", "required": False, "sort": 3},
                    {"name": "Hydraulic Oil Grade & Capacity (L)", "code": "hydraulic_oil_spec", "type": "text", "required": False, "sort": 4},
                    {"name": "Safety Guard & Emergency Stop Status", "code": "safety_status", "type": "dropdown", "required": False, "sort": 5, "options": ["Operational & Compliant", "Requires Inspection", "Guards Missing / Damaged"]},
                ]
            }
        ]
    },
    {
        "name": "Electronics, IT & Surveillance",
        "code": "ELECTRONIC",
        "category": "Electronic",
        "icon": "computer",
        "description": "Weighbridge computer indicators, CCTV surveillance NVR/cameras, biometric terminals, inverters/UPS, and office workstations.",
        "sections": [
            {
                "name": "Device Identity & Hardware",
                "code": "ELEC_ID",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Electronic Device Type", "code": "electronic_type", "type": "dropdown", "required": True, "sort": 1, "options": ["Weighbridge Digital Indicator / Terminal", "CCTV NVR / DVR System", "Surveillance Camera (IP / PTZ)", "Main Office Server / Workstation", "Billing / Barcode / Thermal Printer", "Biometric Fingerprint / Face Terminal", "Online UPS / Heavy Duty Inverter", "Air Conditioner (Split / Cassette)", "Smart Energy Meter / Data Logger", "Network Router / Firewall / Switch", "Industrial Moisture Meter / Sensor", "Public Address / Intercom System"]},
                    {"name": "Brand & Model", "code": "brand_model", "type": "text", "required": False, "sort": 2},
                    {"name": "Serial Number / IMEI", "code": "serial_imei", "type": "text", "required": True, "sort": 3},
                    {"name": "Asset Tag / Barcode Number", "code": "barcode_tag", "type": "text", "required": False, "sort": 4},
                ]
            },
            {
                "name": "Network & Power Parameters",
                "code": "ELEC_NET",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Static IP / Hostname", "code": "ip_hostname", "type": "text", "required": False, "sort": 1},
                    {"name": "MAC Address", "code": "mac_address", "type": "text", "required": False, "sort": 2},
                    {"name": "Operating System / Firmware Version", "code": "os_firmware", "type": "text", "required": False, "sort": 3},
                    {"name": "Installed Room / Department", "code": "room_department", "type": "text", "required": False, "sort": 4},
                    {"name": "Power Backup Battery Rating (Ah/KVA)", "code": "battery_rating", "type": "text", "required": False, "sort": 5},
                ]
            },
            {
                "name": "Warranty, License & AMC",
                "code": "ELEC_WARRANTY",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "Warranty Expiry Date", "code": "warranty_expiry", "type": "date", "required": False, "sort": 1},
                    {"name": "AMC Service Provider Name", "code": "amc_vendor", "type": "text", "required": False, "sort": 2},
                    {"name": "AMC Expiry Date", "code": "amc_expiry", "type": "date", "required": False, "sort": 3},
                    {"name": "Software License Expiry Date", "code": "license_expiry", "type": "date", "required": False, "sort": 4},
                ]
            }
        ]
    },
    {
        "name": "Pipelines, Pumps & Utility Networks",
        "code": "PIPELINE",
        "category": "Pipeline",
        "icon": "plumbing",
        "description": "Deep borewell pipelines, factory raw water distribution, coir washing slurry lines, effluent treatment (ETP) piping, and compressed air networks.",
        "sections": [
            {
                "name": "Pipeline Profile & Sizing",
                "code": "PIPE_PROFILE",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Utility Network Type", "code": "pipe_network_type", "type": "dropdown", "required": True, "sort": 1, "options": ["Deep Borewell Water Line", "Raw Water Storage Supply Line", "Husk Washing / Soaking Pipeline", "Coir Pith Slurry & Washing Pipe", "Effluent Treatment Plant (ETP) Discharge", "Compressed Air Piping Network", "Fire Hydrant & Fire Fighting System", "Rainwater Harvesting / Sump Line", "Overhead Tank Distribution Line"]},
                    {"name": "Pipe Material Grade", "code": "pipe_material", "type": "dropdown", "required": True, "sort": 2, "options": ["HDPE (High-Density Polyethylene)", "GI (Galvanized Iron) Class B/C", "UPVC / CPVC Heavy Duty", "MS (Mild Steel) ERW Pipe", "Flexible Spiral Armoured Hose", "Cast Iron / Ductile Iron"]},
                    {"name": "Nominal Pipe Diameter", "code": "pipe_diameter", "type": "dropdown", "required": True, "sort": 3, "options": ['1/2" (15mm)', '1" (25mm)', '1.5" (40mm)', '2" (50mm)', '2.5" (65mm)', '3" (80mm)', '4" (100mm)', '6" (150mm)', '8" (200mm)']},
                    {"name": "Total Pipeline Length (Meters)", "code": "pipeline_length_m", "type": "decimal", "required": False, "sort": 4},
                    {"name": "Operating Pressure Rating (Bar/PSI)", "code": "pressure_rating", "type": "text", "required": False, "sort": 5},
                ]
            },
            {
                "name": "Pumping Equipment & Source Specs",
                "code": "PIPE_PUMP",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Connected Pump Type", "code": "pump_type", "type": "dropdown", "required": False, "sort": 1, "options": ["Submersible Borewell Pump", "Open Well Monoblock Pump", "Centrifugal Slurry Pump", "Positive Displacement Dosing Pump", "High-Pressure Booster Pump", "Air Compressor Unit", "None / Gravity Flow"]},
                    {"name": "Pump Motor Power (HP / KW)", "code": "pump_hp", "type": "decimal", "required": False, "sort": 2},
                    {"name": "Delivery Head / Flow Rate (LPM / M3/Hr)", "code": "flow_rate", "type": "text", "required": False, "sort": 3},
                    {"name": "Total Depth of Borewell (Feet)", "code": "borewell_depth_ft", "type": "number", "required": False, "sort": 4},
                ]
            },
            {
                "name": "Route Layout & Inspection Schedule",
                "code": "PIPE_MAINT",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "Installation / Laying Method", "code": "laying_method", "type": "dropdown", "required": False, "sort": 1, "options": ["Underground Trenched", "Overhead Rack Mounted", "Wall / Column Clamped", "Submerged / Sump"]},
                    {"name": "Route Description / Destination Points", "code": "route_description", "type": "text", "required": False, "sort": 2},
                    {"name": "Non-Return Valves (NRV) & Strainer Status", "code": "valve_status", "type": "dropdown", "required": False, "sort": 3, "options": ["All Operational & Inspected", "Requires Cleaning / Strainer Flush", "Missing / Needs Replacement"]},
                    {"name": "Last Pressure / Leakage Test Date", "code": "last_pressure_test_date", "type": "date", "required": False, "sort": 4},
                    {"name": "Next Scheduled Flushing / Descaling Date", "code": "next_flushing_date", "type": "date", "required": False, "sort": 5},
                ]
            }
        ]
    },
    {
        "name": "Real Estate, Land & Facilities",
        "code": "REAL_ESTATE",
        "category": "Real Estate",
        "icon": "apartment",
        "description": "Industrial land parcels, drying yards, production sheds, raw material godowns, finished goods warehouses, and compound infrastructure.",
        "sections": [
            {
                "name": "Property Classification & Title",
                "code": "RE_TITLE",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Facility / Property Type", "code": "facility_type", "type": "dropdown", "required": True, "sort": 1, "options": ["Industrial Land (Freehold)", "Factory Processing Shed", "Open Concrete Drying Yard", "Natural Ground Drying Field", "Raw Material Husk Godown", "Finished Coir Bale Warehouse", "Pith Storage Yard (Covered)", "Administrative Office Building", "Worker Quarters / Rest Area", "Security Gatehouse & Weighbridge Shed", "Boundary Wall & Gate Infrastructure"]},
                    {"name": "Survey Number / Sub-Division Number", "code": "survey_number", "type": "text", "required": True, "sort": 2},
                    {"name": "Patta / Title Deed Document Number", "code": "patta_document_no", "type": "text", "required": False, "sort": 3},
                    {"name": "Total Land Extent (Acres / Cents / Sq.Ft)", "code": "land_extent", "type": "text", "required": True, "sort": 4},
                    {"name": "Revenue Village / Taluk Jurisdiction", "code": "revenue_jurisdiction", "type": "text", "required": False, "sort": 5},
                ]
            },
            {
                "name": "Structural & Civil Engineering",
                "code": "RE_CIVIL",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Built-Up / Carpet Area (Sq.Ft)", "code": "carpet_area_sqft", "type": "number", "required": False, "sort": 1},
                    {"name": "Civil Construction Type", "code": "construction_type", "type": "dropdown", "required": False, "sort": 2, "options": ["PEB Pre-Engineered Steel Shed", "RCC Framed Structure", "Truss & Galvalume Sheet Roofing", "Concrete Floor / VDF Flooring", "Interlocking Paver Yard", "Compacted Soil / Gravel Yard"]},
                    {"name": "Year of Construction / Possession", "code": "construction_year", "type": "number", "required": False, "sort": 3},
                    {"name": "Clear Ceiling / Eaves Height (Feet)", "code": "clear_height_ft", "type": "decimal", "required": False, "sort": 4},
                    {"name": "Floor Load Capacity (Tons/Sq.M)", "code": "floor_load_tons", "type": "decimal", "required": False, "sort": 5},
                ]
            },
            {
                "name": "Statutory & Municipal Compliance",
                "code": "RE_COMPLIANCE",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "DTCP / Industrial Conversion Order No", "code": "dtcp_approval_no", "type": "text", "required": False, "sort": 1},
                    {"name": "Local Body Property Tax Assessment No", "code": "property_tax_id", "type": "text", "required": False, "sort": 2},
                    {"name": "Fire Department NOC Expiry Date", "code": "fire_noc_expiry", "type": "date", "required": False, "sort": 3},
                    {"name": "PCB (Pollution Board) Consent Expiry", "code": "pcb_consent_expiry", "type": "date", "required": False, "sort": 4},
                    {"name": "Building Fire & Flood Insurance Expiry", "code": "building_insurance_expiry", "type": "date", "required": False, "sort": 5},
                    {"name": "TANGEDCO / EB Service Connection Number", "code": "eb_service_number", "type": "text", "required": False, "sort": 6},
                ]
            }
        ]
    },
    {
        "name": "Agriculture & Coconut Plantation",
        "code": "AGRICULTURE",
        "category": "Agriculture",
        "icon": "agriculture",
        "description": "Coconut palm groves, agricultural farmland, compost yards, seedling nurseries, drip irrigation systems, and farm machinery.",
        "sections": [
            {
                "name": "Plantation & Farm Profile",
                "code": "AGRI_PROFILE",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Agricultural Asset Type", "code": "agri_asset_type", "type": "dropdown", "required": True, "sort": 1, "options": ["Bearing Coconut Palm Grove", "Young Coconut Plantation (Non-bearing)", "Agricultural Farm Land", "Organic Manure / Compost Yard", "Husk De-husking Yard", "Coconut Seedling Nursery", "Farm Irrigation Pond / Open Well", "Drip Irrigation Automation System", "Tractor Rotary Tiller / Harvester Implement"]},
                    {"name": "Farm / Field Block Name", "code": "farm_block_name", "type": "text", "required": False, "sort": 2},
                    {"name": "Total Cultivated Extent (Acres)", "code": "cultivated_acres", "type": "decimal", "required": True, "sort": 3},
                    {"name": "Total Number of Coconut Trees", "code": "total_trees_count", "type": "number", "required": False, "sort": 4},
                    {"name": "Coconut Cultivar / Variety", "code": "coconut_variety", "type": "dropdown", "required": False, "sort": 5, "options": ["East Coast Tall (ECT)", "West Coast Tall (WCT)", "Malayan Dwarf", "Chowghat Green Dwarf", "Hybrid (Tall x Dwarf / TxD)", "Hybrid (Dwarf x Tall / DxT)", "Local Traditional Variety"]},
                ]
            },
            {
                "name": "Plantation Health, Water & Yield",
                "code": "AGRI_YIELD",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Average Age of Trees (Years)", "code": "average_tree_age", "type": "number", "required": False, "sort": 1},
                    {"name": "Irrigation Source & Method", "code": "irrigation_method", "type": "dropdown", "required": False, "sort": 2, "options": ["Borewell with Drip Irrigation", "Canal Water Basin Irrigation", "Open Well Flood Irrigation", "Rain-fed / Sprinkler"]},
                    {"name": "Average Nut Yield Per Harvest (Count)", "code": "avg_yield_per_harvest", "type": "number", "required": False, "sort": 3},
                    {"name": "Harvest Cycle Frequency", "code": "harvest_frequency", "type": "dropdown", "required": False, "sort": 4, "options": ["45 Days (Standard)", "60 Days", "30 Days (Peak Season)"]},
                    {"name": "Soil Quality & Texture", "code": "soil_type", "type": "dropdown", "required": False, "sort": 5, "options": ["Red Sandy Loam", "Coastal Sandy Soil", "Alluvial Clay Loam", "Black Cotton Soil", "Laterite Soil"]},
                ]
            },
            {
                "name": "Agronomic Practices & Compliance",
                "code": "AGRI_COMP",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "Last Soil Test Report Date", "code": "soil_test_date", "type": "date", "required": False, "sort": 1},
                    {"name": "Organic Certification / NPOP Number", "code": "organic_cert_no", "type": "text", "required": False, "sort": 2},
                    {"name": "Agricultural Free Power Service No", "code": "agri_eb_number", "type": "text", "required": False, "sort": 3},
                    {"name": "Next Scheduled Manuring / Fertilizer Date", "code": "next_fertilizer_date", "type": "date", "required": False, "sort": 4},
                    {"name": "Tree / Crop Insurance Expiry Date", "code": "crop_insurance_expiry", "type": "date", "required": False, "sort": 5},
                ]
            }
        ]
    },
    {
        "name": "Electrical & Power Equipment",
        "code": "ELECTRICAL",
        "category": "Electrical",
        "icon": "bolt",
        "description": "Transformers, diesel generators (DG sets), power factor capacitor panels, and high-voltage switchgear.",
        "sections": [
            {
                "name": "Power Equipment Details",
                "code": "ELEC_DETAILS",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Power Equipment Type", "code": "electrical_type", "type": "dropdown", "required": True, "sort": 1, "options": ["Distribution Transformer", "Diesel Generator (DG Set)", "Main Power Control Centre (PCC/MCC)", "Automatic Power Factor Correction (APFC) Panel", "Solar On-Grid Inverter System", "HT Vacuum Circuit Breaker (VCB)", "LT Air Circuit Breaker (ACB)", "Lightning Arrestor & Earth Pit Grid"]},
                    {"name": "Capacity / Rating (KVA / KW)", "code": "capacity_kva", "type": "number", "required": True, "sort": 2},
                    {"name": "Primary & Secondary Voltage", "code": "voltage_rating", "type": "dropdown", "required": False, "sort": 3, "options": ["11KV / 415V", "22KV / 415V", "33KV / 415V", "415V / 230V"]},
                    {"name": "Make & Serial Number", "code": "power_make_serial", "type": "text", "required": False, "sort": 4},
                ]
            },
            {
                "name": "Operational & Efficiency Metrics",
                "code": "ELEC_OPS",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Power Factor Target Rating (0.95 - 0.99)", "code": "power_factor", "type": "decimal", "required": False, "sort": 1},
                    {"name": "DG Fuel Consumption Rate (L/Hour)", "code": "dg_fuel_rate", "type": "decimal", "required": False, "sort": 2},
                    {"name": "Connected EB Service Connection No", "code": "power_eb_no", "type": "text", "required": False, "sort": 3},
                    {"name": "Transformer Oil BDV Test Value (KV)", "code": "bdv_test_kv", "type": "number", "required": False, "sort": 4},
                ]
            },
            {
                "name": "Statutory & Safety Checks",
                "code": "ELEC_SAFETY",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "CEIG Electrical Inspection Approval Expiry", "code": "ceig_inspection_expiry", "type": "date", "required": True, "sort": 1},
                    {"name": "Earth Pit Resistance Test Expiry Date", "code": "earth_pit_test_date", "type": "date", "required": True, "sort": 2},
                    {"name": "DG Emission (CPCB) Certificate Expiry", "code": "cpcb_cert_expiry", "type": "date", "required": False, "sort": 3},
                    {"name": "Next Transformer Oil Filtration Date", "code": "transformer_filtration_date", "type": "date", "required": False, "sort": 4},
                ]
            }
        ]
    },
    {
        "name": "Furniture, Tools & Yard Equipment",
        "code": "FURNITURE_FIXTURES",
        "category": "Furniture & Tools",
        "icon": "handyman",
        "description": "50-100 Ton electronic weighbridge platform, workshop lathe machines, welding stations, heavy tools, storage racks, and office fixtures.",
        "sections": [
            {
                "name": "Equipment / Fixture Details",
                "code": "FIXTURE_DETAILS",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Equipment / Fixture Category", "code": "fixture_category", "type": "dropdown", "required": True, "sort": 1, "options": ["Office Table", "Office Chair", "Conference Table", "Storage Cabinet", "Steel Rack", "Industrial Rack", "Workbench", "Tool Cabinet", "Hydraulic Jack", "Welding Set", "Cutting Tools", "Hand Tools", "Power Tools", "Workshop Equipment", "Fire Extinguisher", "Weighbridge Platform", "Industrial Weighing Scale", "Pallet", "Material Handling Equipment", "Other Furniture & Equipment"]},
                    {"name": "Serial / Identification Tag", "code": "fixture_tag", "type": "text", "required": False, "sort": 2},
                    {"name": "Capacity / Size Dimensions", "code": "capacity_dimensions", "type": "text", "required": False, "sort": 3},
                    {"name": "Material of Construction", "code": "construction_material", "type": "dropdown", "required": False, "sort": 4, "options": ["Structural Steel / MS", "Stainless Steel SS-304", "Solid Teak / Hardwood", "Engineered Wood / Glass", "Heavy Duty Polymer / Poly"]},
                ]
            },
            {
                "name": "Location & Calibration Compliance",
                "code": "FIXTURE_COMPLIANCE",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Department / Workshop Room Location", "code": "installed_location", "type": "text", "required": False, "sort": 1},
                    {"name": "Legal Metrology Stamping Expiry Date", "code": "metrology_stamping_expiry", "type": "date", "required": False, "sort": 2},
                    {"name": "Fire Extinguisher Refilling Expiry Date", "code": "fire_extinguisher_expiry", "type": "date", "required": False, "sort": 3},
                    {"name": "Physical Inventory Verification Date", "code": "last_stocktake_date", "type": "date", "required": False, "sort": 4},
                ]
            }
        ]
    },
    {
        "name": "Safety, Fire & Security Equipment",
        "code": "SAFETY",
        "category": "Safety & Security",
        "icon": "security",
        "description": "Fire extinguishers, fire hydrant network, smoke detectors, alarms, security barrier gates, and emergency safety equipment.",
        "sections": [
            {
                "name": "Safety Device Identification",
                "code": "SAFE_ID",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Safety Equipment Subtype", "code": "safe_subtype", "type": "dropdown", "required": True, "sort": 1, "options": ["Fire Extinguisher", "Fire Hydrant", "Fire Alarm System", "Smoke Detector", "Heat Detector", "Sprinkler System", "Fire Pump", "Emergency Lighting", "Safety Shower", "Eye Wash Station", "First Aid Kit", "Safety Barrier", "Security Alarm", "Access Control Gate", "Metal Detector", "Other Safety Equipment"]},
                    {"name": "Extinguisher Agent & Size", "code": "safe_extinguisher_spec", "type": "dropdown", "required": False, "sort": 2, "options": ["ABC Dry Powder (4 Kg)", "ABC Dry Powder (6 Kg)", "ABC Dry Powder (9 Kg)", "CO2 Gas (4.5 Kg)", "AFFF Mechanical Foam (9 Litres)", "Clean Agent (2 Kg)", "Water Type (9 Litres)"]},
                    {"name": "Serial / Identification Tag", "code": "safe_tag_no", "type": "text", "required": False, "sort": 3},
                    {"name": "Installation / Room Location", "code": "safe_installed_location", "type": "text", "required": True, "sort": 4},
                ]
            },
            {
                "name": "Compliance & Maintenance Schedule",
                "code": "SAFE_MAINT",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Next Refill / Inspection Due Date", "code": "safe_refill_due_date", "type": "date", "required": True, "sort": 1},
                    {"name": "Hydrant Ring Main Pressure (Bar)", "code": "safe_hydrant_pressure_bar", "type": "decimal", "required": False, "sort": 2, "unit": "Bar"},
                    {"name": "Competent Inspector / Vendor Name", "code": "safe_vendor_name", "type": "text", "required": False, "sort": 3},
                    {"name": "Operating Condition Status", "code": "safe_condition_status", "type": "dropdown", "required": False, "sort": 4, "options": ["Fully Charged & Certified", "Due for Inspection", "Pressure Gauge Low", "Needs Immediate Replacement"]},
                ]
            }
        ]
    },
    {
        "name": "Material Handling & Storage Equipment",
        "code": "MATERIAL_HANDLING",
        "category": "Material Handling",
        "icon": "conveyor_belt",
        "description": "Forklifts, pallet trucks, stackers, overhead hoists, conveyors, storage bins, silos, and industrial hoppers.",
        "sections": [
            {
                "name": "Handling Equipment Profile",
                "code": "MH_PROFILE",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Material Handling Subtype", "code": "mh_subtype", "type": "dropdown", "required": True, "sort": 1, "options": ["Forklift", "Hand Pallet Truck", "Electric Pallet Truck", "Stacker", "Industrial Crane", "Hoist", "Chain Pulley Block", "Conveyor", "Storage Tank", "Material Bin", "Industrial Hopper", "Silo", "Storage Container", "Weighing Scale", "Other Material Handling Equipment"]},
                    {"name": "Safe Working Load (SWL in Tons)", "code": "mh_safe_working_load_tons", "type": "decimal", "required": True, "sort": 2, "unit": "Tons"},
                    {"name": "Max Mast Lift Height (Meters)", "code": "mh_lift_height_m", "type": "decimal", "required": False, "sort": 3, "unit": "Meters"},
                    {"name": "Power / Drive Source", "code": "mh_power_source", "type": "dropdown", "required": False, "sort": 4, "options": ["Electric Battery", "Manual Hydraulic", "Diesel", "Electric 3-Phase", "Pneumatic"]},
                ]
            },
            {
                "name": "Safety & Load Testing",
                "code": "MH_SAFETY",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Competent Person Load Test Expiry", "code": "mh_load_test_expiry", "type": "date", "required": True, "sort": 1},
                    {"name": "Competent Authority Certificate No", "code": "mh_cert_number", "type": "text", "required": False, "sort": 2},
                    {"name": "Battery Voltage & Rating", "code": "mh_battery_spec", "type": "text", "required": False, "sort": 3},
                    {"name": "Last Lubrication & Wire Inspection Date", "code": "mh_last_service_date", "type": "date", "required": False, "sort": 4},
                ]
            }
        ]
    },
    {
        "name": "Laboratory & Quality Control Equipment",
        "code": "LAB_QC",
        "category": "Laboratory & QC",
        "icon": "science",
        "description": "Moisture meters, precision digital balances, pH & conductivity meters, laboratory ovens, and fiber testing instruments.",
        "sections": [
            {
                "name": "Instrument Identity & Specs",
                "code": "LAB_SPECS",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Testing Instrument Subtype", "code": "lab_subtype", "type": "dropdown", "required": True, "sort": 1, "options": ["Moisture Meter", "Digital Weighing Balance", "Precision Balance", "PH Meter", "TDS Meter", "Conductivity Meter", "Temperature Sensor", "Humidity Meter", "Testing Machine", "Fibre Testing Equipment", "Laboratory Oven", "Microscope", "Sample Grinder", "Other Laboratory Equipment"]},
                    {"name": "Make & Model Number", "code": "lab_make_model", "type": "text", "required": False, "sort": 2},
                    {"name": "Moisture Range (%)", "code": "lab_moisture_range", "type": "text", "required": False, "sort": 3, "unit": "%"},
                    {"name": "Instrument Accuracy / Least Count", "code": "lab_accuracy", "type": "text", "required": False, "sort": 4},
                ]
            },
            {
                "name": "Calibration & Traceability",
                "code": "LAB_CALIB",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "NABL Calibration Due Date", "code": "lab_calibration_due", "type": "date", "required": True, "sort": 1},
                    {"name": "Calibration Certificate Number", "code": "lab_calib_cert_no", "type": "text", "required": False, "sort": 2},
                    {"name": "Calibration Agency / Lab Name", "code": "lab_agency", "type": "text", "required": False, "sort": 3},
                    {"name": "Calibration Frequency (Months)", "code": "lab_frequency_months", "type": "number", "required": False, "sort": 4, "unit": "Months"},
                ]
            }
        ]
    },
    {
        "name": "Water, Waste & Environmental Equipment",
        "code": "ENVIRONMENTAL",
        "category": "Environmental & Waste",
        "icon": "water_drop",
        "description": "Effluent treatment plants (ETP), sewage treatment (STP), reverse osmosis (RO), bag filters, and dust collection systems.",
        "sections": [
            {
                "name": "Plant & Effluent Parameters",
                "code": "ENV_PARAMS",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Environmental Asset Subtype", "code": "env_subtype", "type": "dropdown", "required": True, "sort": 1, "options": ["Effluent Treatment Plant", "Sewage Treatment Plant", "Water Treatment Plant", "Reverse Osmosis Plant", "Water Filter System", "Rainwater Harvesting System", "Wastewater Pump", "Waste Collection Equipment", "Air Pollution Control Equipment", "Dust Collector", "Other Environmental Equipment"]},
                    {"name": "Design Hydraulic Capacity (KLD)", "code": "env_kld_capacity", "type": "decimal", "required": False, "sort": 2, "unit": "KLD"},
                    {"name": "Filter Bag Count / Spec", "code": "env_bag_filter_count", "type": "text", "required": False, "sort": 3},
                    {"name": "Discharge / Operating Mode", "code": "env_op_mode", "type": "dropdown", "required": False, "sort": 4, "options": ["Zero Liquid Discharge (ZLD)", "Gardening / Recycled Reuse", "ETP Recirculation to Washing", "Batch Settling Tank"]},
                ]
            },
            {
                "name": "PCB Compliance & Discharge Limits",
                "code": "ENV_COMPLIANCE",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "TNPCB Consent to Operate (CTO) Expiry", "code": "env_pcb_consent_expiry", "type": "date", "required": True, "sort": 1},
                    {"name": "Pollution Consent Order Number", "code": "env_consent_order_no", "type": "text", "required": False, "sort": 2},
                    {"name": "Treated Water Target pH Range", "code": "env_ph_target", "type": "text", "required": False, "sort": 3},
                    {"name": "Last Water / Emission Testing Report Date", "code": "env_last_test_date", "type": "date", "required": False, "sort": 4},
                ]
            }
        ]
    }
]


@router.post("/seed-templates", status_code=status.HTTP_200_OK)
def seed_templates(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    force_reseed: bool = Query(False)
):
    """
    Seed out-of-the-box industry templates for the active company.
    Safely creates Logistics Vehicle, Coir Machinery, Electrical Equipment, and IT Infrastructure.
    """
    _verify_can_manage_config(db, current_user, company_id)

    # 1. Also ensure master lookup field library is seeded
    _ensure_lookup_library_seeded(db)

    seeded_types = []
    for tmpl in PREDEFINED_TEMPLATES:
        # Check if type exists
        existing_type = db.query(AssetType).filter(
            AssetType.company_id == company_id,
            AssetType.code == tmpl["code"]
        ).first()

        if not existing_type:
            new_type = AssetType(
                company_id=company_id,
                name=tmpl["name"],
                code=tmpl["code"],
                category=tmpl["category"],
                icon=tmpl["icon"],
                description=tmpl["description"],
                scope="company",
                is_active=True
            )
            db.add(new_type)
            db.flush()
        else:
            new_type = existing_type
            if force_reseed:
                new_type.name = tmpl["name"]
                new_type.category = tmpl["category"]
                new_type.icon = tmpl["icon"]
                new_type.description = tmpl["description"]
                db.flush()

        # Seed sections and fields
        for sec_data in tmpl["sections"]:
            sec = db.query(AssetSection).filter(
                AssetSection.asset_type_id == new_type.id,
                AssetSection.section_code == sec_data["code"]
            ).first()

            if not sec:
                sec = AssetSection(
                    asset_type_id=new_type.id,
                    name=sec_data["name"],
                    section_code=sec_data["code"],
                    sort_order=sec_data["sort_order"],
                    is_collapsible=sec_data["collapsible"],
                    is_active=True
                )
                db.add(sec)
                db.flush()

            for f_data in sec_data["fields"]:
                field = db.query(AssetFieldDefinition).filter(
                    AssetFieldDefinition.asset_type_id == new_type.id,
                    AssetFieldDefinition.field_code == f_data["code"]
                ).first()

                if not field:
                    opt_json = json.dumps(f_data["options"]) if "options" in f_data else None
                    field = AssetFieldDefinition(
                        asset_type_id=new_type.id,
                        section_id=sec.id,
                        field_name=f_data["name"],
                        field_code=f_data["code"],
                        field_type=f_data["type"],
                        unit=f_data.get("unit"),
                        is_required=f_data.get("required", False),
                        options_json=opt_json,
                        sort_order=f_data.get("sort", 0),
                        is_active=True
                    )
                    db.add(field)

        seeded_types.append(new_type.name)

    db.commit()
    return {
        "status": "success",
        "seeded_categories": seeded_types,
        "message": f"Successfully seeded {len(seeded_types)} asset templates for company ID {company_id}."
    }



# =========================================================================
# Unified Category Update, Full Config & Maintenance Config Endpoints
# =========================================================================

@router.get("/types/{type_id}/full-config")
def get_category_full_config(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Retrieve complete category configuration including asset fields, asset documents,
    maintenance fields, maintenance document requirements, and version snapshots.
    """
    _verify_can_view_config(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset Category not found.")

    # All fields
    fields = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.is_active == True
    ).order_by(AssetFieldDefinition.sort_order.asc()).all()

    protected_codes = set(get_admin_protected_default_core_field_codes(db, asset_type.company_id))

    asset_fields = [
        {
            "id": f.id,
            "field_name": f.field_name,
            "field_code": f.field_code,
            "field_type": f.field_type,
            "unit": f.unit,
            "is_required": True if (f.field_code.lower() in protected_codes) else f.is_required,
            "default_value": f.default_value,
            "placeholder": f.placeholder,
            "options_json": f.options_json,
            "validation_rules": f.validation_rules,
            "is_expiry_date": _extract_is_expiry_date(f.validation_rules),
            "sort_order": f.sort_order,
            "lookup_field_id": f.lookup_field_id,
            "source": "library" if f.lookup_field_id else "custom",
            "is_locked": (f.field_code.lower() in protected_codes),
            "is_admin_protected": (f.field_code.lower() in protected_codes),
            "target": getattr(f, "target", "asset")
        }
        for f in fields if getattr(f, "target", "asset") == "asset"
    ]

    maintenance_fields = [
        {
            "id": f.id,
            "field_name": f.field_name,
            "field_code": f.field_code,
            "field_type": f.field_type,
            "unit": f.unit,
            "is_required": f.is_required,
            "default_value": f.default_value,
            "placeholder": f.placeholder,
            "options_json": f.options_json,
            "validation_rules": f.validation_rules,
            "is_expiry_date": _extract_is_expiry_date(f.validation_rules),
            "sort_order": f.sort_order,
            "lookup_field_id": f.lookup_field_id,
            "target": "maintenance"
        }
        for f in fields if getattr(f, "target", "asset") == "maintenance"
    ]

    # All document requirements
    doc_reqs = db.query(AssetDocumentRequirement).filter(
        AssetDocumentRequirement.asset_type_id == type_id,
        AssetDocumentRequirement.is_active == True
    ).order_by(AssetDocumentRequirement.sort_order.asc()).all()

    asset_docs = [
        {
            "id": d.id,
            "document_name": d.document_name,
            "document_code": d.document_code,
            "description": d.description,
            "is_required": d.is_required,
            "allow_multiple": d.allow_multiple,
            "track_expiry": d.track_expiry,
            "lead_days_critical": d.lead_days_critical,
            "lead_days_warning": d.lead_days_warning,
            "lead_days_upcoming": d.lead_days_upcoming,
            "sort_order": d.sort_order,
            "target": getattr(d, "target", "asset")
        }
        for d in doc_reqs if getattr(d, "target", "asset") == "asset"
    ]

    maintenance_docs = [
        {
            "id": d.id,
            "document_name": d.document_name,
            "document_code": d.document_code,
            "description": d.description,
            "is_required": d.is_required,
            "allow_multiple": d.allow_multiple,
            "track_expiry": d.track_expiry,
            "lead_days_critical": d.lead_days_critical,
            "lead_days_warning": d.lead_days_warning,
            "lead_days_upcoming": d.lead_days_upcoming,
            "sort_order": d.sort_order,
            "target": "maintenance"
        }
        for d in doc_reqs if getattr(d, "target", "asset") == "maintenance"
    ]

    # Version history
    versions = db.query(AssetTypeVersion).filter(
        AssetTypeVersion.asset_type_id == type_id
    ).order_by(AssetTypeVersion.version_number.desc()).all()

    versions_list = [
        {
            "id": v.id,
            "version_number": v.version_number,
            "change_summary": v.change_summary,
            "published_at": v.published_at.isoformat() if v.published_at else None,
            "schema_snapshot_json": v.schema_snapshot_json
        }
        for v in versions
    ]

    core_field_defs = [f for f in fields if getattr(f, "target", "asset") == "core"]
    protected_codes = set(get_admin_protected_default_core_field_codes(db, asset_type.company_id))
    if core_field_defs:
        core_fields = []
        for f in core_field_defs:
            is_locked = (f.field_code.lower() in protected_codes)
            if f.validation_rules:
                try:
                    vr = json.loads(f.validation_rules)
                    if isinstance(vr, dict) and (vr.get("is_locked") or vr.get("is_admin_protected")):
                        is_locked = True
                except Exception:
                    pass
            core_fields.append({
                "field_name": f.field_name,
                "field_code": f.field_code,
                "field_type": f.field_type,
                "unit": f.unit,
                "is_required": True if is_locked else f.is_required,
                "is_locked": is_locked,
                "is_admin_protected": is_locked,
                "description": f.help_text or f.placeholder or "",
                "validation_rules": f.validation_rules,
                "is_expiry_date": _extract_is_expiry_date(f.validation_rules),
                "sort_order": f.sort_order,
                "target": "core"
            })
    else:
        snap_core = None
        if versions:
            try:
                snap = json.loads(versions[0].schema_snapshot_json)
                snap_core = snap.get("asset_type", {}).get("core_fields") or snap.get("core_fields")
            except Exception:
                pass
        if snap_core is not None:
            core_fields = []
            for item in snap_core:
                c_item = dict(item)
                code = (c_item.get("field_code") or "").lower()
                is_locked = c_item.get("is_locked") or c_item.get("is_admin_protected") or (code in protected_codes)
                c_item["is_locked"] = is_locked
                c_item["is_admin_protected"] = is_locked
                c_item["is_expiry_date"] = bool(c_item.get("is_expiry_date") or _extract_is_expiry_date(c_item.get("validation_rules")))
                if is_locked:
                    c_item["is_required"] = True
                core_fields.append(c_item)
        elif getattr(asset_type, "show_core_specifications", True) != False:
            core_fields = [
                dict(
                    cf,
                    is_locked=(cf["field_code"] in protected_codes),
                    is_admin_protected=(cf["field_code"] in protected_codes),
                    is_required=(True if cf["field_code"] in protected_codes else cf.get("is_required", False)),
                    is_expiry_date=bool(cf.get("is_expiry_date", False))
                )
                for cf in DEFAULT_CORE_FIELDS
            ]
        else:
            core_fields = []

    return {
        "category": {
            "id": asset_type.id,
            "name": asset_type.name,
            "code": asset_type.code,
            "category": asset_type.category,
            "icon": asset_type.icon,
            "description": asset_type.description,
            "scope": asset_type.scope,
            "current_version": asset_type.current_version or 1,
            "is_maintenance_enabled": getattr(asset_type, "is_maintenance_enabled", True),
            "show_core_specifications": getattr(asset_type, "show_core_specifications", True),
            "core_fields": core_fields
        },
        "core_fields": core_fields,
        "asset_fields": asset_fields,
        "asset_document_requirements": asset_docs,
        "maintenance_fields": maintenance_fields,
        "maintenance_document_requirements": maintenance_docs,
        "versions": versions_list
    }


@router.get("/types/{type_id}/maintenance-config")
def get_category_maintenance_config(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Return dynamic maintenance fields and document requirements configured for an asset type.
    """
    _verify_can_view_config(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset category not found.")

    is_enabled = getattr(asset_type, "is_maintenance_enabled", True)
    if not is_enabled:
        return {
            "is_maintenance_enabled": False,
            "fields": [],
            "document_requirements": []
        }

    fields = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.is_active == True,
        AssetFieldDefinition.target == "maintenance"
    ).order_by(AssetFieldDefinition.sort_order.asc()).all()

    doc_reqs = db.query(AssetDocumentRequirement).filter(
        AssetDocumentRequirement.asset_type_id == type_id,
        AssetDocumentRequirement.is_active == True,
        AssetDocumentRequirement.target == "maintenance"
    ).order_by(AssetDocumentRequirement.sort_order.asc()).all()

    return {
        "is_maintenance_enabled": True,
        "category_id": asset_type.id,
        "category_name": asset_type.name,
        "fields": [
            {
                "id": f.id,
                "field_name": f.field_name,
                "field_code": f.field_code,
                "field_type": f.field_type,
                "unit": f.unit,
                "is_required": f.is_required,
                "default_value": f.default_value,
                "placeholder": f.placeholder,
                "options_json": f.options_json,
                "sort_order": f.sort_order
            }
            for f in fields
        ],
        "document_requirements": [
            {
                "id": d.id,
                "document_name": d.document_name,
                "document_code": d.document_code,
                "description": d.description,
                "is_required": d.is_required,
                "allow_multiple": d.allow_multiple,
                "track_expiry": d.track_expiry,
                "lead_days_critical": d.lead_days_critical,
                "lead_days_warning": d.lead_days_warning,
                "lead_days_upcoming": d.lead_days_upcoming,
                "sort_order": d.sort_order
            }
            for d in doc_reqs
        ]
    }


@router.put("/categories/{type_id}/unified-update", response_model=UnifiedCategoryCreateOut)
def update_unified_asset_category(
    type_id: int,
    payload: UnifiedCategoryCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Unified Category Edit & Version Publication Workflow.
    Atomically updates category details, asset fields, asset docs, maintenance fields & docs,
    increments current_version, and records an immutable category version snapshot.
    """
    _verify_can_create_category(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset Category not found.")

    clean_name = payload.name.strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Category name cannot be empty.")

    _validate_unified_category_items(payload)

    dup_q = db.query(AssetType).filter(
        AssetType.id != type_id,
        AssetType.is_active == True,
        AssetType.scope == asset_type.scope,
        func.lower(AssetType.name) == clean_name.lower(),
    )
    if asset_type.scope == "organization":
        dup_q = dup_q.filter(AssetType.organization_id == asset_type.organization_id)
    else:
        dup_q = dup_q.filter(AssetType.company_id == asset_type.company_id)
    if dup_q.first():
        raise HTTPException(
            status_code=400,
            detail=f"An active asset category named '{clean_name}' already exists."
        )

    # 1. Update Category metadata
    asset_type.name = clean_name
    if payload.category:
        asset_type.category = payload.category
    if payload.icon:
        asset_type.icon = payload.icon
    asset_type.description = payload.description
    asset_type.is_maintenance_enabled = payload.is_maintenance_enabled
    if payload.core_fields is not None:
        asset_type.show_core_specifications = (len(payload.core_fields) > 0)
    else:
        asset_type.show_core_specifications = payload.show_core_specifications
    asset_type.current_version = (asset_type.current_version or 1) + 1
    asset_type.updated_at = datetime.utcnow()

    # 2. Get or create default sections
    core_section = db.query(AssetSection).filter(
        AssetSection.asset_type_id == type_id,
        AssetSection.section_code == "core_specs"
    ).first()
    if not core_section:
        core_section = AssetSection(
            asset_type_id=type_id,
            name="Core Specifications",
            section_code="core_specs",
            scope="organization",
            sort_order=-1,
            is_active=True
        )
        db.add(core_section)
        db.flush()

    general_section = db.query(AssetSection).filter(
        AssetSection.asset_type_id == type_id,
        AssetSection.section_code == "general_specs"
    ).first()
    if not general_section:
        general_section = AssetSection(
            asset_type_id=type_id,
            name="General Specifications",
            section_code="general_specs",
            scope="organization",
            sort_order=0,
            is_active=True
        )
        db.add(general_section)
        db.flush()

    maint_section = None
    if payload.is_maintenance_enabled:
        maint_section = db.query(AssetSection).filter(
            AssetSection.asset_type_id == type_id,
            AssetSection.section_code == "maintenance_specs"
        ).first()
        if not maint_section:
            maint_section = AssetSection(
                asset_type_id=type_id,
                name="Maintenance Specifications",
                section_code="maintenance_specs",
                scope="organization",
                sort_order=10,
                is_active=True
            )
            db.add(maint_section)
            db.flush()

    # 2b. Identify currently protected core fields
    protected_codes = set(get_admin_protected_default_core_field_codes(db, company_id))
    existing_core_defs = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.target == "core"
    ).all()
    for ed in existing_core_defs:
        if ed.validation_rules:
            try:
                vr = json.loads(ed.validation_rules)
                if isinstance(vr, dict) and (vr.get("is_locked") or vr.get("is_admin_protected")):
                    protected_codes.add(ed.field_code.lower())
            except Exception:
                pass

    is_admin = _is_admin_user(db, current_user)

    # Validate payload.core_fields against protected fields
    if payload.core_fields is not None:
        provided_codes = {
            (cf.get("field_code") or re.sub(r'[^A-Za-z0-9]+', '_', cf.get("field_name") or "")).strip('_').lower()
            for cf in payload.core_fields
        }
        # Rule 2 & 6: No user, including other admins, can remove it from the selected fields
        for p_code in protected_codes:
            if p_code not in provided_codes:
                std = _resolve_field_spec(db, p_code)
                p_name = std["field_name"] if std else p_code
                raise HTTPException(
                    status_code=400,
                    detail=f"Cannot remove Admin-Protected field '{p_name}' ({p_code}). This field is permanently mandatory."
                )

        # Rule 3 & 6: No user can modify its name, key, data type or default configuration
        for cf in payload.core_fields:
            cf_name = (cf.get("field_name") or "").strip()
            cf_code = (cf.get("field_code") or re.sub(r'[^A-Za-z0-9]+', '_', cf_name)).strip('_').lower()
            if cf_code in protected_codes:
                std_field = _resolve_field_spec(db, cf_code)
                if std_field:
                    if cf.get("field_type") and cf["field_type"].lower() != std_field["field_type"].lower():
                        raise HTTPException(
                            status_code=400,
                            detail=f"Cannot modify data type of Admin-Protected field '{cf_name}'. Expected '{std_field['field_type']}'."
                        )
                    # Protect name, type, and required status
                    cf["field_name"] = std_field["field_name"]
                    cf["field_type"] = std_field["field_type"]
                    cf["unit"] = std_field.get("unit")
                    cf["is_required"] = True
                    cf["is_locked"] = True
                    cf["is_admin_protected"] = True
            else:
                if (cf.get("is_locked") or cf.get("is_admin_protected")) and not is_admin:
                    raise HTTPException(
                        status_code=403,
                        detail="Permission denied: Only authorized Admins can designate fields as Admin-Protected defaults."
                    )

    # 3. Soft-delete or remove existing field definitions
    db.query(AssetFieldDefinition).filter(AssetFieldDefinition.asset_type_id == type_id).delete(synchronize_session=False)

    # 4a. Insert updated core fields (if provided)
    if payload.core_fields is not None:
        for idx, cf in enumerate(payload.core_fields):
            cf_name = (cf.get("field_name") or cf.get("field_code") or "").strip()
            cf_code = (cf.get("field_code") or re.sub(r'[^A-Za-z0-9]+', '_', cf_name)).strip('_').lower()
            is_locked = (cf_code in protected_codes) or bool(cf.get("is_locked") or cf.get("is_admin_protected"))
            vr = {"is_locked": True, "is_admin_protected": True, "locked_by": "admin"} if is_locked else {}
            if cf.get("is_expiry_date") or _extract_is_expiry_date(cf.get("validation_rules")):
                vr["is_expiry_date"] = True
            c_field = AssetFieldDefinition(
                asset_type_id=type_id,
                section_id=core_section.id,
                field_name=cf_name,
                field_code=cf_code,
                field_type=cf.get("field_type", "text"),
                scope="organization",
                unit=cf.get("unit"),
                is_required=True if is_locked else cf.get("is_required", False),
                placeholder=cf.get("description"),
                help_text=cf.get("description"),
                validation_rules=json.dumps(vr) if vr else None,
                sort_order=cf.get("sort_order", idx),
                target="core",
                is_active=True,
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(c_field)

    # 4b. Insert updated asset fields
    fields_created = 0
    for idx, f in enumerate(payload.fields):
        f_name = f.field_name.strip()
        if not f_name:
            continue
        f_code = f.field_code.strip().lower() if f.field_code and f.field_code.strip() else re.sub(r'[^A-Za-z0-9]+', '_', f_name).strip('_').lower()
        f_def = AssetFieldDefinition(
            asset_type_id=type_id,
            section_id=general_section.id,
            lookup_field_id=f.lookup_field_id,
            field_name=f_name,
            field_code=f_code,
            field_type=(f.field_type or "text").strip().lower(),
            scope="organization",
            unit=f.unit,
            is_required=f.is_required,
            default_value=f.default_value,
            placeholder=f.placeholder,
            validation_rules=_merge_expiry_validation_rules(f.validation_rules, f.is_expiry_date),
            options_json=f.options_json,
            sort_order=f.sort_order if f.sort_order is not None else idx,
            target="asset",
            is_active=True,
            created_at=datetime.utcnow(),
            updated_at=datetime.utcnow()
        )
        db.add(f_def)
        fields_created += 1

    # 5. Insert updated maintenance fields (if enabled)
    maint_fields_created = 0
    if payload.is_maintenance_enabled and maint_section:
        for idx, mf in enumerate(payload.maintenance_fields):
            mf_name = mf.field_name.strip()
            if not mf_name:
                continue
            mf_code = mf.field_code.strip().lower() if mf.field_code and mf.field_code.strip() else re.sub(r'[^A-Za-z0-9]+', '_', mf_name).strip('_').lower()
            m_field = AssetFieldDefinition(
                asset_type_id=type_id,
                section_id=maint_section.id,
                lookup_field_id=mf.lookup_field_id,
                field_name=mf_name,
                field_code=mf_code,
                field_type=(mf.field_type or "text").strip().lower(),
                scope="organization",
                unit=mf.unit,
                is_required=mf.is_required,
                default_value=mf.default_value,
                placeholder=mf.placeholder,
                validation_rules=_merge_expiry_validation_rules(mf.validation_rules, mf.is_expiry_date),
                options_json=mf.options_json,
                sort_order=mf.sort_order if mf.sort_order is not None else idx,
                target="maintenance",
                is_active=True,
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(m_field)
            maint_fields_created += 1

    # 6. Delete old document requirements and recreate updated ones
    db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.asset_type_id == type_id).delete(synchronize_session=False)

    docs_created = 0
    for idx, dr in enumerate(payload.document_requirements):
        d_name = dr.document_name.strip()
        if not d_name:
            continue
        d_code = dr.document_code.strip().lower() if dr.document_code and dr.document_code.strip() else re.sub(r'[^A-Za-z0-9]+', '_', d_name).strip('_').lower()
        doc_req = AssetDocumentRequirement(
            asset_type_id=type_id,
            document_name=d_name,
            document_code=d_code,
            description=dr.description or f"Statutory requirement for {clean_name}",
            scope="organization",
            is_required=dr.is_required,
            allow_multiple=dr.allow_multiple,
            track_expiry=dr.track_expiry,
            lead_days_critical=dr.lead_days_critical,
            lead_days_warning=dr.lead_days_warning,
            lead_days_upcoming=dr.lead_days_upcoming,
            sort_order=dr.sort_order if dr.sort_order is not None else idx,
            target="asset",
            is_active=True,
            created_at=datetime.utcnow(),
            updated_at=datetime.utcnow()
        )
        db.add(doc_req)
        docs_created += 1

    maint_docs_created = 0
    if payload.is_maintenance_enabled:
        for idx, mdr in enumerate(payload.maintenance_document_requirements):
            md_name = mdr.document_name.strip()
            if not md_name:
                continue
            md_code = mdr.document_code.strip().lower() if mdr.document_code and mdr.document_code.strip() else re.sub(r'[^A-Za-z0-9]+', '_', md_name).strip('_').lower()
            m_doc = AssetDocumentRequirement(
                asset_type_id=type_id,
                document_name=md_name,
                document_code=md_code,
                description=mdr.description or f"Maintenance document requirement for {clean_name}",
                scope="organization",
                is_required=mdr.is_required,
                allow_multiple=mdr.allow_multiple,
                track_expiry=mdr.track_expiry,
                lead_days_critical=mdr.lead_days_critical,
                lead_days_warning=mdr.lead_days_warning,
                lead_days_upcoming=mdr.lead_days_upcoming,
                sort_order=mdr.sort_order if mdr.sort_order is not None else idx,
                target="maintenance",
                is_active=True,
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(m_doc)
            maint_docs_created += 1

    db.flush()

    # 7. Create immutable Version snapshot
    version_snapshot = _create_version_snapshot(
        asset_type,
        current_user.id,
        f"Published Version V{asset_type.current_version} with {fields_created} asset fields, {docs_created} asset docs, {maint_fields_created} maintenance fields, {maint_docs_created} maintenance docs",
        db
    )
    db.flush()

    db.commit()
    db.refresh(asset_type)

    return UnifiedCategoryCreateOut(
        id=asset_type.id,
        name=asset_type.name,
        code=asset_type.code,
        category=asset_type.category,
        icon=asset_type.icon,
        description=asset_type.description,
        scope=asset_type.scope,
        current_version=asset_type.current_version,
        fields_count=fields_created,
        doc_requirements_count=docs_created,
        is_maintenance_enabled=asset_type.is_maintenance_enabled,
        show_core_specifications=getattr(asset_type, "show_core_specifications", True),
        maintenance_fields_count=maint_fields_created,
        maintenance_doc_requirements_count=maint_docs_created,
        version_id=version_snapshot.id if version_snapshot else None,
        created_at=asset_type.created_at
    )
