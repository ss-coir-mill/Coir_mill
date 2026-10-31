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
from models_assets import AssetType, AssetSection, AssetFieldDefinition, UniversalAsset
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
    field_name: str = Field(..., max_length=100)
    field_code: str = Field(..., max_length=50)
    field_type: str = Field(..., max_length=50)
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
    field_name: Optional[str] = None
    field_type: Optional[str] = None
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
        field_name=payload.field_name.strip(),
        field_code=clean_code,
        field_type=payload.field_type.strip().lower(),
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
        "name": "Logistics Vehicle",
        "code": "VEHICLE",
        "category": "Vehicle",
        "icon": "local_shipping",
        "description": "Commercial trucks, tractors, lorries, and delivery pickups.",
        "sections": [
            {
                "name": "General & Registration",
                "code": "VEH_GEN",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Registration Number", "code": "reg_number", "type": "text", "required": True, "sort": 1},
                    {"name": "Vehicle Type", "code": "vehicle_type", "type": "dropdown", "required": False, "sort": 2, "options": ["Lorry", "Tractor", "Pickup", "Car", "Forklift", "Auto"]},
                    {"name": "Make / Model", "code": "make_model", "type": "text", "required": False, "sort": 3},
                    {"name": "Fuel Type", "code": "fuel_type", "type": "dropdown", "required": False, "sort": 4, "options": ["Diesel", "Petrol", "Electric", "CNG"]},
                ]
            },
            {
                "name": "Operational Specifications",
                "code": "VEH_OPS",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Current Odometer (KM)", "code": "odometer_km", "type": "number", "required": False, "sort": 1},
                    {"name": "Assigned Driver", "code": "assigned_driver", "type": "employee_lookup", "required": False, "sort": 2},
                ]
            },
            {
                "name": "Statutory Compliance",
                "code": "VEH_COMP",
                "sort_order": 30,
                "collapsible": True,
                "fields": [
                    {"name": "Fitness Certificate (FC) Expiry", "code": "fc_expiry", "type": "date", "required": True, "sort": 1},
                    {"name": "Insurance Expiry Date", "code": "insurance_expiry", "type": "date", "required": True, "sort": 2},
                    {"name": "Pollution Certificate (PUC) Expiry", "code": "puc_expiry", "type": "date", "required": False, "sort": 3},
                    {"name": "Road Tax Expiry", "code": "road_tax_expiry", "type": "date", "required": False, "sort": 4},
                ]
            }
        ]
    },
    {
        "name": "Coir Manufacturing Machinery",
        "code": "MACHINERY",
        "category": "Machinery",
        "icon": "precision_manufacturing",
        "description": "De-fibering units, bale presses, decorticators, and spinning machines.",
        "sections": [
            {
                "name": "Machine Identification",
                "code": "MC_ID",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Machine Category", "code": "machine_category", "type": "dropdown", "required": True, "sort": 1, "options": ["De-Fibering Unit", "Bale Press", "Decorticator", "Curler Machine", "Screener", "Conveyor"]},
                    {"name": "Serial / Engine Number", "code": "serial_no", "type": "text", "required": False, "sort": 2},
                    {"name": "Manufacturer / Brand", "code": "manufacturer", "type": "text", "required": False, "sort": 3},
                ]
            },
            {
                "name": "Power & Technical Specifications",
                "code": "MC_SPECS",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Motor Horsepower (HP)", "code": "motor_hp", "type": "decimal", "required": False, "sort": 1},
                    {"name": "Electrical Phase", "code": "electrical_phase", "type": "dropdown", "required": False, "sort": 2, "options": ["3-Phase 415V", "Single Phase 230V"]},
                    {"name": "Installation Date", "code": "installation_date", "type": "date", "required": False, "sort": 3},
                    {"name": "Factory Shed / Line", "code": "factory_shed", "type": "text", "required": False, "sort": 4},
                ]
            }
        ]
    },
    {
        "name": "Electrical & Power Equipment",
        "code": "ELECTRICAL",
        "category": "Electrical",
        "icon": "bolt",
        "description": "Transformers, diesel generators, capacitor banks, and high-voltage panels.",
        "sections": [
            {
                "name": "Equipment Details",
                "code": "ELEC_DETAILS",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Equipment Type", "code": "electrical_type", "type": "dropdown", "required": True, "sort": 1, "options": ["Transformer", "Diesel Generator", "Main Distribution Board", "Capacitor Panel", "Solar Inverter"]},
                    {"name": "Capacity / KVA Rating", "code": "capacity_kva", "type": "number", "required": False, "sort": 2},
                    {"name": "Voltage Rating", "code": "voltage_rating", "type": "text", "required": False, "sort": 3},
                ]
            },
            {
                "name": "Statutory & Safety Checks",
                "code": "ELEC_SAFETY",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Earth Pit Test Expiry", "code": "earth_pit_test_date", "type": "date", "required": False, "sort": 1},
                    {"name": "CEIG Electrical Inspection Expiry", "code": "ceig_inspection_expiry", "type": "date", "required": False, "sort": 2},
                ]
            }
        ]
    },
    {
        "name": "IT & Office Infrastructure",
        "code": "IT_ASSET",
        "category": "IT",
        "icon": "computer",
        "description": "Weighbridge computers, CCTV NVRs, billing printers, and biometric devices.",
        "sections": [
            {
                "name": "Device Specifications",
                "code": "IT_SPECS",
                "sort_order": 10,
                "collapsible": False,
                "fields": [
                    {"name": "Device Type", "code": "device_type", "type": "dropdown", "required": True, "sort": 1, "options": ["Weighbridge Computer", "Office Desktop", "Laptop", "CCTV NVR / Camera", "Billing Printer", "Biometric Terminal"]},
                    {"name": "Operating System", "code": "os_info", "type": "text", "required": False, "sort": 2},
                    {"name": "IP / MAC Address", "code": "network_address", "type": "text", "required": False, "sort": 3},
                ]
            },
            {
                "name": "Warranty & Support",
                "code": "IT_WARRANTY",
                "sort_order": 20,
                "collapsible": True,
                "fields": [
                    {"name": "Warranty Expiry Date", "code": "warranty_expiry", "type": "date", "required": False, "sort": 1},
                    {"name": "AMC / Support Vendor", "code": "amc_provider", "type": "text", "required": False, "sort": 2},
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

    seeded_types = []
    for tmpl in PREDEFINED_TEMPLATES:
        # Check if type exists
        existing_type = db.query(AssetType).filter(
            AssetType.company_id == company_id,
            AssetType.code == tmpl["code"]
        ).first()

        if existing_type and not force_reseed:
            continue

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

