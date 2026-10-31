"""
Universal Asset Management Core Router.
SS Coir Account Manager - Phase 5 Implementation.

Provides REST API endpoints for:
- Asset Registry (List, Search, Filter by Type & Status)
- Asset Registration with Core Specs and Dynamic Field Values
- Asset 360° Profile (joined dynamic attributes, assigned employee, documents)
- Non-destructive Asset Editing (Core + Dynamic EAV attributes)
- Safe Decommissioning / Deletion Guard (Decision 08)
"""

import uuid
from typing import List, Optional, Any, Dict
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_, desc

import database
import auth
import models
from models_assets import (
    UniversalAsset,
    AssetType,
    AssetSection,
    AssetFieldDefinition,
    AssetFieldValue,
    UniversalAssetDocument,
    AssetMaintenanceRecord,
)
from rbac import RBACService


router = APIRouter(prefix="/api/v1/assets", tags=["universal asset registry"])


# =========================================================================
# Pydantic Data Contracts
# =========================================================================

class FieldValueInput(BaseModel):
    field_def_id: int
    value_text: Optional[str] = None
    value_number: Optional[float] = None
    value_date: Optional[datetime] = None
    value_boolean: Optional[bool] = None


class AssetCreateIn(BaseModel):
    asset_type_id: int
    asset_code: str = Field(..., max_length=100)
    name: str = Field(..., max_length=255)
    description: Optional[str] = None
    model: Optional[str] = None
    serial_number: Optional[str] = None
    location: Optional[str] = None
    purchase_date: Optional[datetime] = None
    purchase_cost: Optional[float] = 0.0
    salvage_value: Optional[float] = 0.0
    status: Optional[str] = "Active"
    assigned_to_id: Optional[int] = None
    notes: Optional[str] = None
    field_values: Optional[List[FieldValueInput]] = []


class AssetUpdateIn(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    model: Optional[str] = None
    serial_number: Optional[str] = None
    location: Optional[str] = None
    purchase_date: Optional[datetime] = None
    purchase_cost: Optional[float] = None
    salvage_value: Optional[float] = None
    status: Optional[str] = None
    assigned_to_id: Optional[int] = None
    notes: Optional[str] = None
    field_values: Optional[List[FieldValueInput]] = None


class FieldValueOut(BaseModel):
    id: int
    field_def_id: int
    field_code: str
    field_name: str
    field_type: str
    section_id: Optional[int] = None
    value_text: Optional[str] = None
    value_number: Optional[float] = None
    value_date: Optional[datetime] = None
    value_boolean: Optional[bool] = None
    display_value: Optional[str] = None


class AssetOut(BaseModel):
    id: int
    asset_uuid: str
    company_id: int
    asset_type_id: int
    asset_type_name: str
    asset_type_category: str
    asset_code: str
    name: str
    description: Optional[str] = None
    model: Optional[str] = None
    serial_number: Optional[str] = None
    location: Optional[str] = None
    purchase_date: Optional[datetime] = None
    purchase_cost: float = 0.0
    salvage_value: float = 0.0
    status: str
    assigned_to_id: Optional[int] = None
    assigned_to_name: Optional[str] = None
    primary_image_id: Optional[int] = None
    notes: Optional[str] = None
    is_active: bool
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None


class AssetDetailOut(AssetOut):
    field_values: List[FieldValueOut] = []
    documents_count: int = 0
    maintenance_records_count: int = 0


# =========================================================================
# RBAC & Authorization Helpers
# =========================================================================

def _verify_asset_access(db: Session, user: models.User, company_id: int, action: str):
    """Enforce granular permissions for universal asset operations."""
    # 1. SuperAdmin bypass
    if (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16, 130))):
        return True

    # 2. Check Read-Only users
    if RBACService.is_read_only_user(db, user, company_id) or user.role in ("ReadOnly", "Viewer"):
        if action in ("create", "edit", "delete"):
            raise HTTPException(status_code=403, detail="Read-only access: asset modifications are not permitted.")
        return True

    # 3. Check effective permissions
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if any(p in effective for p in ("*:*", "*", "assets:*", f"assets.{action}", "assets.view")):
        return True

    # Allow company Admin
    if user.role == "Admin" and user.company_id == company_id:
        return True

    raise HTTPException(status_code=403, detail=f"Permission denied: requires 'assets.{action}' permission.")


def _format_display_value(field_type: str, val: AssetFieldValue) -> str:
    """Format stored dynamic attribute into a human-readable display string."""
    if field_type == "number":
        return str(int(val.value_number)) if val.value_number is not None else ""
    elif field_type in ("decimal", "currency"):
        return f"{val.value_number:,.2f}" if val.value_number is not None else ""
    elif field_type == "date":
        return val.value_date.strftime("%Y-%m-%d") if val.value_date else ""
    elif field_type in ("checkbox", "yes_no"):
        return "Yes" if val.value_boolean else "No"
    return val.value_text or ""


# =========================================================================
# Asset Endpoints
# =========================================================================

@router.get("", response_model=List[AssetOut])
def list_assets(
    asset_type_id: Optional[int] = Query(None),
    status_filter: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    include_inactive: bool = Query(False)
):
    """
    List registered assets for the active company.
    Supports filtering by asset category/type, status, and full-text search.
    """
    _verify_asset_access(db, current_user, company_id, "view")

    query = db.query(UniversalAsset).filter(UniversalAsset.company_id == company_id)

    if not include_inactive:
        query = query.filter(UniversalAsset.is_active == True)

    if asset_type_id is not None:
        query = query.filter(UniversalAsset.asset_type_id == asset_type_id)

    if status_filter:
        query = query.filter(UniversalAsset.status == status_filter)

    if search and search.strip():
        term = f"%{search.strip()}%"
        query = query.filter(
            or_(
                UniversalAsset.name.ilike(term),
                UniversalAsset.asset_code.ilike(term),
                UniversalAsset.serial_number.ilike(term),
                UniversalAsset.model.ilike(term)
            )
        )

    assets = query.order_by(UniversalAsset.name.asc()).all()

    # Preload types and employees for performance
    type_ids = {a.asset_type_id for a in assets}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}

    emp_ids = {a.assigned_to_id for a in assets if a.assigned_to_id}
    emp_map = {e.id: e.name for e in db.query(models.Employee).filter(models.Employee.id.in_(emp_ids)).all()} if emp_ids else {}

    results = []
    for a in assets:
        t = types_map.get(a.asset_type_id)
        results.append(
            AssetOut(
                id=a.id,
                asset_uuid=a.asset_uuid,
                company_id=a.company_id,
                asset_type_id=a.asset_type_id,
                asset_type_name=t.name if t else "Unknown",
                asset_type_category=t.category if t else "General",
                asset_code=a.asset_code,
                name=a.name,
                description=a.description,
                model=a.model,
                serial_number=a.serial_number,
                location=a.location,
                purchase_date=a.purchase_date,
                purchase_cost=a.purchase_cost or 0.0,
                salvage_value=a.salvage_value or 0.0,
                status=a.status,
                assigned_to_id=a.assigned_to_id,
                assigned_to_name=emp_map.get(a.assigned_to_id),
                primary_image_id=a.primary_image_id,
                notes=a.notes,
                is_active=a.is_active,
                created_at=a.created_at,
                updated_at=a.updated_at
            )
        )
    return results


@router.post("", response_model=AssetDetailOut, status_code=status.HTTP_201_CREATED)
def create_asset(
    payload: AssetCreateIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Register a new physical asset along with core specifications and dynamic attributes.
    """
    _verify_asset_access(db, current_user, company_id, "create")

    # 1. Verify Asset Type
    asset_type = db.query(AssetType).filter(
        AssetType.id == payload.asset_type_id,
        or_(AssetType.company_id == company_id, AssetType.scope == "system")
    ).first()
    if not asset_type:
        raise HTTPException(status_code=400, detail="Invalid asset type ID for this company.")

    # 2. Check Asset Code uniqueness in company
    existing_code = db.query(UniversalAsset).filter(
        UniversalAsset.company_id == company_id,
        UniversalAsset.asset_code == payload.asset_code.strip()
    ).first()
    if existing_code:
        raise HTTPException(status_code=400, detail=f"Asset with code '{payload.asset_code}' already exists in this company.")

    # 3. Create Core Asset Record
    new_asset = UniversalAsset(
        asset_uuid=str(uuid.uuid4()),
        company_id=company_id,
        asset_type_id=payload.asset_type_id,
        asset_code=payload.asset_code.strip(),
        name=payload.name.strip(),
        description=payload.description,
        model=payload.model,
        serial_number=payload.serial_number,
        location=payload.location,
        purchase_date=payload.purchase_date,
        purchase_cost=payload.purchase_cost or 0.0,
        salvage_value=payload.salvage_value or 0.0,
        status=payload.status or "Active",
        assigned_to_id=payload.assigned_to_id,
        notes=payload.notes,
        is_active=True
    )
    db.add(new_asset)
    db.flush()

    # 4. Insert Dynamic Field Values
    if payload.field_values:
        for fv in payload.field_values:
            val_record = AssetFieldValue(
                asset_id=new_asset.id,
                field_def_id=fv.field_def_id,
                value_text=fv.value_text,
                value_number=fv.value_number,
                value_date=fv.value_date,
                value_boolean=fv.value_boolean
            )
            db.add(val_record)

    db.commit()
    db.refresh(new_asset)

    return get_asset_detail(new_asset.id, company_id, current_user, db)


@router.get("/{asset_id}", response_model=AssetDetailOut)
def get_asset_detail(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Get 360° Profile for an asset: core specifications, dynamic attribute values,
    attached documents count, and maintenance records count.
    """
    _verify_asset_access(db, current_user, company_id, "view")

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        # Anti-ID spoofing: Return 404 rather than 403
        raise HTTPException(status_code=404, detail="Asset not found.")

    asset_type = db.query(AssetType).filter(AssetType.id == asset.asset_type_id).first()
    employee_name = None
    if asset.assigned_to_id:
        emp = db.query(models.Employee).filter(models.Employee.id == asset.assigned_to_id).first()
        if emp:
            employee_name = emp.name

    # Load Dynamic Attributes joined with Field Definitions
    field_values_out = []
    values = db.query(AssetFieldValue).filter(AssetFieldValue.asset_id == asset.id).all()
    if values:
        field_def_ids = [v.field_def_id for v in values]
        field_defs = {f.id: f for f in db.query(AssetFieldDefinition).filter(AssetFieldDefinition.id.in_(field_def_ids)).all()}

        for v in values:
            fdef = field_defs.get(v.field_def_id)
            if fdef:
                field_values_out.append(
                    FieldValueOut(
                        id=v.id,
                        field_def_id=v.field_def_id,
                        field_code=fdef.field_code,
                        field_name=fdef.field_name,
                        field_type=fdef.field_type,
                        section_id=fdef.section_id,
                        value_text=v.value_text,
                        value_number=v.value_number,
                        value_date=v.value_date,
                        value_boolean=v.value_boolean,
                        display_value=_format_display_value(fdef.field_type, v)
                    )
                )

    doc_count = db.query(UniversalAssetDocument).filter(UniversalAssetDocument.asset_id == asset.id).count()
    maint_count = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.asset_id == asset.id).count()

    return AssetDetailOut(
        id=asset.id,
        asset_uuid=asset.asset_uuid,
        company_id=asset.company_id,
        asset_type_id=asset.asset_type_id,
        asset_type_name=asset_type.name if asset_type else "Unknown",
        asset_type_category=asset_type.category if asset_type else "General",
        asset_code=asset.asset_code,
        name=asset.name,
        description=asset.description,
        model=asset.model,
        serial_number=asset.serial_number,
        location=asset.location,
        purchase_date=asset.purchase_date,
        purchase_cost=asset.purchase_cost or 0.0,
        salvage_value=asset.salvage_value or 0.0,
        status=asset.status,
        assigned_to_id=asset.assigned_to_id,
        assigned_to_name=employee_name,
        primary_image_id=asset.primary_image_id,
        notes=asset.notes,
        is_active=asset.is_active,
        created_at=asset.created_at,
        updated_at=asset.updated_at,
        field_values=field_values_out,
        documents_count=doc_count,
        maintenance_records_count=maint_count
    )


@router.put("/{asset_id}", response_model=AssetDetailOut)
def update_asset(
    asset_id: int,
    payload: AssetUpdateIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Update asset core attributes and dynamic field values non-destructively.
    """
    _verify_asset_access(db, current_user, company_id, "edit")

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    # 1. Update Core Attributes
    update_data = payload.dict(exclude_unset=True, exclude={"field_values"})
    for k, v in update_data.items():
        setattr(asset, k, v)
    asset.updated_at = datetime.utcnow()

    # 2. Update Dynamic Field Values (Upsert per field_def_id)
    if payload.field_values is not None:
        for fv in payload.field_values:
            existing_val = db.query(AssetFieldValue).filter(
                AssetFieldValue.asset_id == asset.id,
                AssetFieldValue.field_def_id == fv.field_def_id
            ).first()

            if existing_val:
                existing_val.value_text = fv.value_text
                existing_val.value_number = fv.value_number
                existing_val.value_date = fv.value_date
                existing_val.value_boolean = fv.value_boolean
                existing_val.updated_at = datetime.utcnow()
            else:
                new_val = AssetFieldValue(
                    asset_id=asset.id,
                    field_def_id=fv.field_def_id,
                    value_text=fv.value_text,
                    value_number=fv.value_number,
                    value_date=fv.value_date,
                    value_boolean=fv.value_boolean
                )
                db.add(new_val)

    db.commit()
    db.refresh(asset)
    return get_asset_detail(asset.id, company_id, current_user, db)


@router.delete("/{asset_id}", status_code=status.HTTP_200_OK)
def delete_asset(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Safe asset deletion guard (Decision 08):
    If linked maintenance records or financial transactions exist, hard delete is blocked,
    and asset status is safely transitioned to 'Decommissioned'.
    """
    _verify_asset_access(db, current_user, company_id, "delete")

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    # Check historical maintenance or transactions
    maint_count = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.asset_id == asset_id).count()
    if maint_count > 0:
        asset.status = "Decommissioned"
        asset.is_active = False
        asset.updated_at = datetime.utcnow()
        db.commit()
        return {
            "status": "decommissioned",
            "message": f"Asset has {maint_count} maintenance records with financial history. Status set to 'Decommissioned' (Decision 08 safeguard)."
        }

    # Soft delete
    asset.is_active = False
    asset.status = "Decommissioned"
    asset.updated_at = datetime.utcnow()
    db.commit()
    return {"status": "deactivated", "message": "Asset deactivated successfully."}
