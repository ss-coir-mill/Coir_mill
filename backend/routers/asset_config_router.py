"""
Universal Asset Management Configuration Router.
SS Coir Account Manager - Phase 4 Implementation.

Provides REST API endpoints for:
- Asset Types (System, Organisation, and Company hierarchy)
- Asset Sections (UI Layout groupings - Decision 05 Option C)
- Dynamic Field Definitions (Typed attributes, validations, options - Decisions 02, 04)
- Predefined Industry Templates Seeding (Vehicles, Coir Machinery, Electrical, IT)
- Consolidated Form Schema Generator for Flutter DynamicFormRenderer
"""

import json
from typing import List, Optional, Any, Dict
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_

import database
import auth
import models
from models_assets import AssetType, AssetSection, AssetFieldDefinition, UniversalAsset, AssetLookupField
from asset_lookup_library import ASSET_LOOKUP_FIELDS
from rbac import RBACService


router = APIRouter(prefix="/api/v1/asset-config", tags=["universal asset configuration"])


# =========================================================================
# Pydantic Request / Response Schemas
# =========================================================================

class AssetTypeBase(BaseModel):
    name: str = Field(..., max_length=100)
    code: str = Field(..., max_length=50)
    category: str = Field("General", max_length=50)
    icon: Optional[str] = "category"
    description: Optional[str] = None
    scope: str = Field("company", max_length=20)
    is_active: bool = True


class AssetTypeCreate(AssetTypeBase):
    pass


class AssetTypeUpdate(BaseModel):
    name: Optional[str] = None
    category: Optional[str] = None
    icon: Optional[str] = None
    description: Optional[str] = None
    is_active: Optional[bool] = None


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
    unit: Optional[str] = None
    is_required: bool = False
    default_value: Optional[str] = None
    placeholder: Optional[str] = None
    help_text: Optional[str] = None
    validation_rules: Optional[str] = None
    lookup_category: Optional[str] = None
    options_json: Optional[str] = None
    sort_order: int = 0
    is_active: bool = True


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
    is_required_by_default: bool = False
    allow_required_toggle: bool = True
    allow_visibility_toggle: bool = True
    sort_order: int = 0
    is_system_default: bool = False
    is_custom: bool = False
    scope: str = "system"
    is_active: bool = True


class AssetLookupFieldCreate(AssetLookupFieldBase):
    pass


class AssetLookupFieldOut(AssetLookupFieldBase):
    id: int
    company_id: Optional[int] = None
    organization_id: Optional[int] = None
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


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


class DynamicFormSectionSchema(BaseModel):
    section: AssetSectionOut
    fields: List[AssetFieldDefOut] = []


class DynamicFormSchemaOut(BaseModel):
    asset_type: AssetTypeOut
    sections: List[DynamicFormSectionSchema] = []
    unsectioned_fields: List[AssetFieldDefOut] = []


# =========================================================================
# RBAC & Tenant Verification Helpers
# =========================================================================

def _verify_can_manage_config(db: Session, user: models.User, company_id: int):
    """Enforce authorization for mutating asset configurations."""
    # 1. SuperAdmin bypass
    if (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16, 130))):
        return True
    # 2. Company Admin
    if user.role == "Admin" and user.company_id == company_id:
        return True
    # 3. Read-Only lockout
    if RBACService.is_read_only_user(db, user, company_id):
        raise HTTPException(status_code=403, detail="Read-only access: configuration changes are not permitted.")
    # 4. Permissions check
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if any(p in effective for p in ("*:*", "*", "assets:*", "assets.types.manage", "config.items.manage", "config.settings.manage")):
        return True
    raise HTTPException(status_code=403, detail="Permission denied: requires asset configuration permissions.")


# =========================================================================
# 1. Asset Types Endpoints
# =========================================================================

@router.get("/types", response_model=List[AssetTypeOut])
def list_asset_types(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    include_inactive: bool = Query(False)
):
    """
    List asset types accessible to the company:
    System-wide templates (scope='system') + Company-specific types.
    """
    query = db.query(AssetType).filter(
        or_(
            AssetType.scope == "system",
            AssetType.company_id == company_id
        )
    )
    if not include_inactive:
        query = query.filter(AssetType.is_active == True)
    return query.order_by(AssetType.name.asc()).all()


@router.post("/types", response_model=AssetTypeOut, status_code=status.HTTP_201_CREATED)
def create_asset_type(
    payload: AssetTypeCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Register a new asset category scoped to the active company."""
    _verify_can_manage_config(db, current_user, company_id)

    # Check duplicate code in company
    existing = db.query(AssetType).filter(
        AssetType.company_id == company_id,
        AssetType.code == payload.code.strip().upper()
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Asset type with code '{payload.code}' already exists.")

    new_type = AssetType(
        company_id=company_id,
        name=payload.name.strip(),
        code=payload.code.strip().upper(),
        category=payload.category.strip(),
        icon=payload.icon or "category",
        description=payload.description,
        scope="company",
        is_active=payload.is_active
    )
    db.add(new_type)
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
    _verify_can_manage_config(db, current_user, company_id)

    target = db.query(AssetType).filter(
        AssetType.id == type_id,
        or_(AssetType.company_id == company_id, AssetType.scope == "system")
    ).first()
    if not target:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    update_dict = payload.dict(exclude_unset=True)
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
    Deactivate an asset type.
    Blocks deletion if universal assets are currently assigned to this type.
    """
    _verify_can_manage_config(db, current_user, company_id)

    target = db.query(AssetType).filter(
        AssetType.id == type_id,
        AssetType.company_id == company_id
    ).first()
    if not target:
        raise HTTPException(status_code=404, detail="Asset type not found or is a system template.")

    linked_assets_count = db.query(UniversalAsset).filter(UniversalAsset.asset_type_id == type_id).count()
    if linked_assets_count > 0:
        # Enforce non-destructive deactivation (Decision 08)
        target.is_active = False
        db.commit()
        return {"status": "deactivated", "message": f"Asset type has {linked_assets_count} linked assets. Marked inactive."}

    db.delete(target)
    db.commit()
    return {"status": "deleted", "message": "Asset type deleted successfully."}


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
    """List layout sections configured for an asset type."""
    query = db.query(AssetSection).filter(AssetSection.asset_type_id == type_id)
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
    _verify_can_manage_config(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    clean_code = payload.section_code.strip().upper()
    existing = db.query(AssetSection).filter(
        AssetSection.asset_type_id == type_id,
        AssetSection.section_code == clean_code
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Section with code '{clean_code}' already exists for this asset type.")

    new_sec = AssetSection(
        asset_type_id=type_id,
        name=payload.name.strip(),
        section_code=clean_code,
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
    _verify_can_manage_config(db, current_user, company_id)

    sec = db.query(AssetSection).filter(AssetSection.id == section_id).first()
    if not sec:
        raise HTTPException(status_code=404, detail="Section not found.")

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
    _verify_can_manage_config(db, current_user, company_id)

    sec = db.query(AssetSection).filter(AssetSection.id == section_id).first()
    if not sec:
        raise HTTPException(status_code=404, detail="Section not found.")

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
    """List dynamic field definitions for an asset type."""
    query = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.asset_type_id == type_id)
    if not include_inactive:
        query = query.filter(AssetFieldDefinition.is_active == True)
    return query.order_by(AssetFieldDefinition.sort_order.asc()).all()


@router.post("/types/{type_id}/fields", response_model=AssetFieldDefOut, status_code=status.HTTP_201_CREATED)
def create_field(
    type_id: int,
    payload: AssetFieldDefCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Configure a new dynamic typed field for an asset type."""
    _verify_can_manage_config(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    clean_code = payload.field_code.strip().lower()
    existing = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.field_code == clean_code
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Field with code '{clean_code}' already exists for this asset type.")

    new_field = AssetFieldDefinition(
        asset_type_id=type_id,
        section_id=payload.section_id,
        lookup_field_id=payload.lookup_field_id,
        field_name=payload.field_name.strip(),
        field_code=clean_code,
        field_type=payload.field_type.strip().lower(),
        unit=payload.unit,
        is_required=payload.is_required,
        default_value=payload.default_value,
        placeholder=payload.placeholder,
        help_text=payload.help_text,
        validation_rules=payload.validation_rules,
        lookup_category=payload.lookup_category,
        options_json=payload.options_json,
        sort_order=payload.sort_order,
        is_active=payload.is_active
    )
    db.add(new_field)
    db.commit()
    db.refresh(new_field)
    return new_field


@router.put("/fields/reorder", status_code=status.HTTP_200_OK)
def bulk_reorder_fields(
    payload: BulkReorderPayload,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Bulk update sort orders and section allocations for dynamic fields."""
    _verify_can_manage_config(db, current_user, company_id)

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
    _verify_can_manage_config(db, current_user, company_id)

    field_def = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id == field_id).first()
    if not field_def:
        raise HTTPException(status_code=404, detail="Field definition not found.")

    update_dict = payload.dict(exclude_unset=True)
    for k, v in update_dict.items():
        setattr(field_def, k, v)
    field_def.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(field_def)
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
    _verify_can_manage_config(db, current_user, company_id)

    field_def = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id == field_id).first()
    if not field_def:
        raise HTTPException(status_code=404, detail="Field definition not found.")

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
    _verify_can_manage_config(db, current_user, company_id)

    field_def = db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id == field_id).first()
    if not field_def:
        raise HTTPException(status_code=404, detail="Field definition not found.")

    field_def.is_active = not field_def.is_active
    field_def.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(field_def)
    return field_def


# =========================================================================
# 3b. Central Asset Field Lookup Library Endpoints (Phases 3 & 4)
# =========================================================================

def _ensure_lookup_library_seeded(db: Session):
    """Seed the central asset lookup field library catalog if table is empty or missing entries."""
    existing_count = db.query(AssetLookupField).filter(AssetLookupField.scope == "system").count()
    if existing_count < len(ASSET_LOOKUP_FIELDS):
        for item in ASSET_LOOKUP_FIELDS:
            code = item["field_code"].strip().lower()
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
                    scope="system",
                    is_active=True
                )
                db.add(new_lookup)
        db.commit()


@router.get("/lookup-library", response_model=List[AssetLookupFieldOut])
def get_lookup_library(
    category: Optional[str] = Query(None),
    subtype: Optional[str] = Query(None),
    data_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Search and query the Central Asset Field Lookup Library.
    Returns both system-wide predefined lookup fields and company custom fields.
    """
    _ensure_lookup_library_seeded(db)

    query = db.query(AssetLookupField).filter(
        or_(
            AssetLookupField.scope == "system",
            AssetLookupField.company_id == company_id
        ),
        AssetLookupField.is_active == True
    )

    if category and category.strip():
        # Match category or common fields
        c = category.strip()
        query = query.filter(
            or_(
                AssetLookupField.category == c,
                AssetLookupField.category == "Common Asset Fields"
            )
        )

    if subtype and subtype.strip():
        s = subtype.strip()
        query = query.filter(
            or_(
                AssetLookupField.subtype == s,
                AssetLookupField.subtype == "All",
                AssetLookupField.subtype.is_(None)
            )
        )

    if data_type and data_type.strip():
        query = query.filter(AssetLookupField.data_type == data_type.strip().lower())

    if search and search.strip():
        term = f"%{search.strip().lower()}%"
        query = query.filter(
            or_(
                AssetLookupField.field_name.ilike(term),
                AssetLookupField.display_label.ilike(term),
                AssetLookupField.field_code.ilike(term),
                AssetLookupField.description.ilike(term)
            )
        )

    return query.order_by(AssetLookupField.category.asc(), AssetLookupField.sort_order.asc(), AssetLookupField.display_label.asc()).all()


@router.post("/lookup-library/custom", response_model=AssetLookupFieldOut, status_code=status.HTTP_201_CREATED)
def create_custom_lookup_field(
    payload: AssetLookupFieldCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Create a company-scoped custom field in the central lookup library."""
    _verify_can_manage_config(db, current_user, company_id)

    code = payload.field_code.strip().lower()
    existing = db.query(AssetLookupField).filter(
        AssetLookupField.company_id == company_id,
        AssetLookupField.field_code == code
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Custom lookup field '{code}' already exists.")

    new_field = AssetLookupField(
        company_id=company_id,
        category=payload.category.strip(),
        subtype=payload.subtype.strip() if payload.subtype else None,
        section_name=payload.section_name.strip(),
        field_name=payload.field_name.strip(),
        field_code=code,
        display_label=payload.display_label.strip(),
        description=payload.description,
        data_type=payload.data_type.strip().lower(),
        input_control=payload.input_control.strip().lower(),
        unit=payload.unit,
        default_value=payload.default_value,
        options_json=payload.options_json,
        validation_rules=payload.validation_rules,
        is_required_by_default=payload.is_required_by_default,
        allow_required_toggle=payload.allow_required_toggle,
        allow_visibility_toggle=payload.allow_visibility_toggle,
        sort_order=payload.sort_order,
        is_system_default=False,
        is_custom=True,
        scope="company",
        is_active=payload.is_active
    )
    db.add(new_field)
    db.commit()
    db.refresh(new_field)
    return new_field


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
    _verify_can_manage_config(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    lookup = db.query(AssetLookupField).filter(AssetLookupField.id == payload.lookup_field_id).first()
    if not lookup:
        raise HTTPException(status_code=404, detail="Lookup field not found in library.")

    # Check if field already exists on this asset type
    existing = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.field_code == lookup.field_code
    ).first()

    if existing:
        # Re-activate and update section/order if needed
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
        return existing

    # Create new field definition from lookup metadata
    new_field = AssetFieldDefinition(
        asset_type_id=type_id,
        section_id=payload.section_id,
        lookup_field_id=lookup.id,
        field_name=payload.custom_label.strip() if payload.custom_label else lookup.display_label,
        field_code=lookup.field_code,
        field_type=lookup.data_type,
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
    return new_field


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
    _verify_can_manage_config(db, current_user, company_id)

    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    # Match template by code or name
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
# 4. Consolidated Form Schema Generator (For DynamicFormRenderer)
# =========================================================================

@router.get("/types/{type_id}/schema", response_model=DynamicFormSchemaOut)
def get_form_schema(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Returns the consolidated layout schema for an asset type:
    All active sections with their sorted active fields + unsectioned active fields.
    Enables Flutter DynamicFormRenderer to build the entire UI in a single HTTP request.
    """
    asset_type = db.query(AssetType).filter(
        AssetType.id == type_id,
        or_(AssetType.company_id == company_id, AssetType.scope == "system")
    ).first()
    if not asset_type:
        raise HTTPException(status_code=404, detail="Asset type not found.")

    sections = db.query(AssetSection).filter(
        AssetSection.asset_type_id == type_id,
        AssetSection.is_active == True
    ).order_by(AssetSection.sort_order.asc()).all()

    all_fields = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.is_active == True
    ).order_by(AssetFieldDefinition.sort_order.asc()).all()

    # Map fields to sections
    fields_by_section: Dict[int, List[AssetFieldDefOut]] = {}
    unsectioned: List[AssetFieldDefOut] = []

    for f in all_fields:
        f_out = AssetFieldDefOut.from_orm(f)
        if f.section_id is not None:
            fields_by_section.setdefault(f.section_id, []).append(f_out)
        else:
            unsectioned.append(f_out)

    section_schemas: List[DynamicFormSectionSchema] = []
    for s in sections:
        section_schemas.append(
            DynamicFormSectionSchema(
                section=AssetSectionOut.from_orm(s),
                fields=fields_by_section.get(s.id, [])
            )
        )

    return DynamicFormSchemaOut(
        asset_type=AssetTypeOut.from_orm(asset_type),
        sections=section_schemas,
        unsectioned_fields=unsectioned
    )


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

