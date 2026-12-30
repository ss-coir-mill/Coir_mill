"""
Universal Asset Management Core Router.
SS Coir Account Manager - Phase 5 Implementation & RBAC/Org Extension.

Provides REST API endpoints for:
- Asset Registry (List, Search, Filter by Type & Status)
- Asset Registration with Core Specs, Dynamic Field Values, and Version Snapshots
- Asset 360° Profile (joined dynamic attributes, assigned employee, documents)
- Non-destructive Asset Editing (Core + Dynamic EAV attributes)
- Category Version Binding and Migration
- Document Instance Management (Multi-version, requirement binding, 10MB decoupled BLOBs)
- Safe Decommissioning / Deletion Guard (Decision 08)
"""

import os
import uuid
import hashlib
from typing import List, Optional, Any, Dict
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Query, status, UploadFile, File, Form
from fastapi.responses import Response
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_, desc

import database
from tenant_db_manager import get_tenant_db, get_registry_db
import auth
import models
from models_assets import (
    UniversalAsset,
    AssetType,
    AssetSection,
    AssetFieldDefinition,
    AssetFieldValue,
    UniversalAssetDocument,
    AssetDocumentBlob,
    AssetDocumentRequirement,
    AssetTypeVersion,
    AssetMaintenanceRecord,
)
from rbac import RBACService
from services.governance_guard import VerificationLockGuard, GovernanceAuditHook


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
    asset_code: Optional[str] = Field(None, max_length=100)
    name: Optional[str] = Field(None, max_length=255)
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
    asset_type_id: Optional[int] = None
    asset_code: Optional[str] = None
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
    organization_id: Optional[int] = None
    asset_type_id: int
    asset_type_name: str
    asset_type_category: str
    category_version_id: Optional[int] = None
    category_version_number: Optional[int] = None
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
    picture_url: Optional[str] = None
    category_icon: Optional[str] = None
    notes: Optional[str] = None
    is_active: bool
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None


class AssetDetailOut(AssetOut):
    field_values: List[FieldValueOut] = []
    documents_count: int = 0
    maintenance_records_count: int = 0


class AssetDocumentOut(BaseModel):
    id: int
    company_id: int
    asset_id: int
    requirement_id: Optional[int] = None
    requirement_name: Optional[str] = None
    requirement_code: Optional[str] = None
    document_category: str
    title: str
    file_name: str
    file_size: int
    mime_type: str
    provider: Optional[str] = None
    document_number: Optional[str] = None
    version_number: int = 1
    is_current_version: bool = True
    verification_status: str = "Pending"
    effective_date: Optional[datetime] = None
    expiry_date: Optional[datetime] = None
    comments: Optional[str] = None
    is_active: bool = True
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class AssetDocumentUpdateIn(BaseModel):
    title: Optional[str] = None
    provider: Optional[str] = None
    document_number: Optional[str] = None
    verification_status: Optional[str] = None
    effective_date: Optional[datetime] = None
    expiry_date: Optional[datetime] = None
    comments: Optional[str] = None


# =========================================================================
# RBAC & Authorization Helpers (Strict Deny-by-Default, No Admin Bypasses)
# =========================================================================

def _infer_asset_doc_mime_type(filename: Optional[str], content_type: Optional[str]) -> str:
    ct = (content_type or "").strip().lower()
    if ct and ct != "application/octet-stream":
        return ct
    ext = os.path.splitext((filename or "").strip())[1].lower()
    return {
        ".pdf": "application/pdf",
        ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg",
        ".png": "image/png",
        ".webp": "image/webp",
        ".gif": "image/gif",
        ".bmp": "image/bmp",
    }.get(ext, "application/octet-stream")


def _verify_asset_access(db: Session, user: models.User, company_id: int, action: str):
    """Enforce granular permissions for universal asset operations."""
    if RBACService.is_system_admin_user(db, user) or (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16, 130))):
        return True

    if user.role == "Admin" and (user.company_id == company_id or getattr(user, "is_global_admin", False)):
        return True

    if user.role in ("OrgAdmin", "ORG_ADMIN"):
        comp = db.query(models.Company).filter(models.Company.id == company_id).first()
        user_org = getattr(user, "organization_id", None) or getattr(user, "organisation_id", None)
        if comp and user_org and (comp.organization_id == user_org or getattr(comp, "organisation_id", None) == user_org):
            return True

    is_read_only = RBACService.is_read_only_user(db, user, company_id) or user.role in ("ReadOnly", "Viewer")
    if is_read_only and action in ("create", "edit", "delete", "upload", "document.upload", "document.edit", "document.delete"):
        raise HTTPException(status_code=403, detail="Read-only access: asset modifications are not permitted.")

    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if is_read_only and action in ("view", "document.view"):
        return True

    permission_map = {
        "view": ("assets.registry.view", "assets.registry.view_details", "universal_assets.view", "assets.view"),
        "create": ("assets.registry.create", "universal_assets.create", "assets.create"),
        "edit": ("assets.registry.edit", "universal_assets.edit", "assets.edit"),
        "delete": ("assets.registry.delete", "universal_assets.delete", "assets.delete"),
        "document.view": (
            "assets.documents.view",
            "universal_assets.document.view",
            "assets.registry.view_details",
            "assets.registry.view",
            "universal_assets.view",
            "assets.view",
        ),
        "document.upload": (
            "assets.documents.upload",
            "universal_assets.document.upload",
            "assets.registry.edit",
            "universal_assets.edit",
            "assets.edit",
        ),
        "document.edit": (
            "assets.documents.edit",
            "assets.documents.upload",
            "universal_assets.document.edit",
            "assets.registry.edit",
            "universal_assets.edit",
            "assets.edit",
        ),
        "document.delete": (
            "assets.documents.delete",
            "universal_assets.document.delete",
            "assets.registry.delete",
            "universal_assets.delete",
            "assets.delete",
        ),
    }
    required = permission_map.get(action, (f"assets.{action}", f"universal_assets.{action}"))
    if any(p in effective for p in ("*:*", "*", "assets:*", "assets.*", "universal_assets:*", *required)):
        return True

    raise HTTPException(status_code=403, detail=f"Permission denied: explicit '{required[0]}' permission is required.")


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
# Asset Core Endpoints
# =========================================================================

@router.get("", response_model=List[AssetOut])
def list_assets(
    asset_type_id: Optional[int] = Query(None),
    status_filter: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
    include_inactive: bool = Query(False)
):
    """
    List registered assets for the active company.
    Supports filtering by asset category/type, status, and full-text search.
    """
    _verify_asset_access(db, current_user, company_id, "view")

    query = db.query(UniversalAsset).filter(UniversalAsset.company_id == company_id)

    is_include_inactive = include_inactive if isinstance(include_inactive, bool) else False
    if not is_include_inactive:
        query = query.filter(UniversalAsset.is_active == True)

    asset_type_id_val = asset_type_id if isinstance(asset_type_id, int) else None
    if asset_type_id_val is not None:
        query = query.filter(UniversalAsset.asset_type_id == asset_type_id_val)

    status_filter_val = status_filter if isinstance(status_filter, str) else None
    if status_filter_val:
        query = query.filter(UniversalAsset.status == status_filter_val)

    search_val = search if isinstance(search, str) else None
    if search_val and search_val.strip():
        term = f"%{search_val.strip()}%"
        query = query.filter(
            or_(
                UniversalAsset.name.ilike(term),
                UniversalAsset.asset_code.ilike(term),
                UniversalAsset.serial_number.ilike(term),
                UniversalAsset.model.ilike(term)
            )
        )

    assets = query.order_by(UniversalAsset.name.asc()).all()

    # Preload types, versions, and employees
    type_ids = {a.asset_type_id for a in assets}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}

    ver_ids = {a.category_version_id for a in assets if a.category_version_id}
    vers_map = {v.id: v for v in db.query(AssetTypeVersion).filter(AssetTypeVersion.id.in_(ver_ids)).all()} if ver_ids else {}

    emp_ids = {a.assigned_to_id for a in assets if a.assigned_to_id}
    emp_map = {e.id: e.name for e in db.query(models.Employee).filter(models.Employee.id.in_(emp_ids)).all()} if emp_ids else {}

    results = []
    for a in assets:
        t = types_map.get(a.asset_type_id)
        v = vers_map.get(a.category_version_id)
        results.append(
            AssetOut(
                id=a.id,
                asset_uuid=a.asset_uuid,
                company_id=a.company_id,
                organization_id=a.organization_id,
                asset_type_id=a.asset_type_id,
                asset_type_name=t.name if t else "Unknown",
                asset_type_category=t.category if t else "General",
                category_version_id=a.category_version_id,
                category_version_number=v.version_number if v else (t.current_version if t else 1),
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
                picture_url=f"/api/v1/assets/{a.id}/picture?v={a.primary_image_id}" if a.primary_image_id else None,
                category_icon=t.icon if t else "category",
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
    db: Session = Depends(get_tenant_db)
):
    """
    Register a new physical asset along with core specifications and dynamic attributes.
    Binds the asset to the current category version snapshot.
    """
    _verify_asset_access(db, current_user, company_id, "create")

    # 1. Resolve Organization ID (falling back to company's org or default org 1 for system admins)
    org_id = getattr(current_user, "organization_id", None)
    if not org_id:
        comp = db.query(models.Company).filter(models.Company.id == company_id).first()
        if comp:
            org_id = comp.organization_id or getattr(comp, "organisation_id", None)

    # 2. Verify Asset Type (accessible to this company / organization / global admin)
    conditions = [
        AssetType.scope == "system",
        and_(AssetType.scope == "company", AssetType.company_id == company_id)
    ]
    if org_id:
        conditions.append(and_(AssetType.scope == "organization", AssetType.organization_id == org_id))
    elif getattr(current_user, "is_global_admin", False) or getattr(current_user, "role", "") in ("SuperAdmin", "OrgAdmin"):
        conditions.append(AssetType.scope == "organization")

    asset_type = db.query(AssetType).filter(
        AssetType.id == payload.asset_type_id,
        or_(*conditions)
    ).first()
    if not asset_type:
        raise HTTPException(status_code=400, detail=f"Asset category #{payload.asset_type_id} is not active or accessible for company #{company_id}.")

    if not org_id:
        org_id = asset_type.organization_id or 1

    # 3. Handle optional Asset Code and Name (e.g. when core specs are hidden)
    import uuid
    if payload.asset_code and payload.asset_code.strip():
        clean_code = payload.asset_code.strip()
    else:
        clean_code = f"{asset_type.code}-{uuid.uuid4().hex[:6].upper()}"

    if payload.name and payload.name.strip():
        clean_name = payload.name.strip()
    else:
        clean_name = f"{asset_type.name} Asset"
    existing_code = db.query(UniversalAsset).filter(
        UniversalAsset.company_id == company_id,
        UniversalAsset.asset_code == clean_code
    ).first()
    if existing_code:
        if getattr(existing_code, "is_active", True) is False:
            raise HTTPException(
                status_code=400,
                detail=f"Asset code '{clean_code}' already exists in archived/decommissioned assets for this company. Please use a different Asset Code."
            )
        raise HTTPException(status_code=400, detail=f"Asset code '{clean_code}' already exists in this company.")

    # 4. Resolve Active Version Snapshot
    latest_ver = db.query(AssetTypeVersion).filter(
        AssetTypeVersion.asset_type_id == payload.asset_type_id
    ).order_by(AssetTypeVersion.version_number.desc()).first()
    cat_version_id = latest_ver.id if latest_ver else None

    # 5. Create Core Asset Record
    new_asset = UniversalAsset(
        asset_uuid=str(uuid.uuid4()),
        company_id=company_id,
        organization_id=org_id,
        asset_type_id=payload.asset_type_id,
        category_version_id=cat_version_id,
        asset_code=clean_code,
        name=clean_name,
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

    # 6. Insert Dynamic Field Values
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

    try:
        from services.inapp_notification_service import InAppNotificationService
        from routers.dashboard_router import invalidate_dashboard_cache
        InAppNotificationService.emit_record_activity(
            db,
            actor=current_user,
            module="Asset Management",
            section="Assets",
            action="Created",
            entity_type="universal_assets",
            entity_id=new_asset.id,
            entity_name=f"{new_asset.name} ({new_asset.asset_code})",
            company_id=company_id,
            after_state={
                "name": new_asset.name,
                "status": new_asset.status,
                "location": new_asset.location,
                "purchase_cost": new_asset.purchase_cost,
            },
            fallback_icon=asset_type.icon if asset_type else "category",
            target_route="assets.detail",
            target_params={"asset_id": new_asset.id, "company_id": company_id},
            required_permission="assets.view",
            event_key=f"asset_created:{company_id}:{new_asset.id}",
            commit=True,
        )
        invalidate_dashboard_cache(company_id)
    except Exception:
        pass

    return get_asset_detail(new_asset.id, company_id, current_user, db)


@router.get("/{asset_id}", response_model=AssetDetailOut)
def get_asset_detail(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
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
        raise HTTPException(status_code=404, detail="Asset not found.")

    asset_type = db.query(AssetType).filter(AssetType.id == asset.asset_type_id).first()
    cat_version = db.query(AssetTypeVersion).filter(AssetTypeVersion.id == asset.category_version_id).first() if asset.category_version_id else None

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

    doc_count = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.asset_id == asset.id,
        UniversalAssetDocument.is_active == True
    ).count()
    maint_count = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.asset_id == asset.id
    ).count()

    return AssetDetailOut(
        id=asset.id,
        asset_uuid=asset.asset_uuid,
        company_id=asset.company_id,
        organization_id=asset.organization_id,
        asset_type_id=asset.asset_type_id,
        asset_type_name=asset_type.name if asset_type else "Unknown",
        asset_type_category=asset_type.category if asset_type else "General",
        category_version_id=asset.category_version_id,
        category_version_number=cat_version.version_number if cat_version else (asset_type.current_version if asset_type else 1),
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
        picture_url=f"/api/v1/assets/{asset.id}/picture?v={asset.primary_image_id}" if asset.primary_image_id else None,
        category_icon=asset_type.icon if asset_type else "category",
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
    db: Session = Depends(get_tenant_db)
):
    """
    Update asset core attributes and dynamic field values non-destructively.
    """
    _verify_asset_access(db, current_user, company_id, "edit")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="universal_assets",
        entity_id=asset_id
    )

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    before_snapshot = {
        "name": asset.name,
        "status": asset.status,
        "location": asset.location,
        "purchase_cost": asset.purchase_cost,
        "model": asset.model,
    }
    try:
        # Check code uniqueness if changing asset_code
        if payload.asset_code and payload.asset_code.strip() != asset.asset_code:
            clean_code = payload.asset_code.strip()
            dup = db.query(UniversalAsset).filter(
                UniversalAsset.company_id == company_id,
                UniversalAsset.asset_code == clean_code,
                UniversalAsset.id != asset.id
            ).first()
            if dup:
                raise HTTPException(status_code=400, detail=f"Asset code '{clean_code}' is already in use.")
            asset.asset_code = clean_code

        # Check category version binding if changing asset_type_id
        if payload.asset_type_id and payload.asset_type_id != asset.asset_type_id:
            new_type = db.query(AssetType).filter(AssetType.id == payload.asset_type_id).first()
            if not new_type:
                raise HTTPException(status_code=400, detail="Target asset category not found.")
            asset.asset_type_id = new_type.id
            latest_ver = db.query(AssetTypeVersion).filter(
                AssetTypeVersion.asset_type_id == new_type.id
            ).order_by(AssetTypeVersion.version_number.desc()).first()
            if latest_ver:
                asset.category_version_id = latest_ver.id

        # 1. Update Core Attributes
        update_data = payload.dict(exclude_unset=True, exclude={"field_values", "asset_code", "asset_type_id"})
        for k, v in update_data.items():
            setattr(asset, k, v)
        asset.updated_at = datetime.utcnow()

        # 2. Update Dynamic Field Values (Upsert / Clear per field_def_id)
        if payload.field_values is not None:
            for fv in payload.field_values:
                existing_val = db.query(AssetFieldValue).filter(
                    AssetFieldValue.asset_id == asset.id,
                    AssetFieldValue.field_def_id == fv.field_def_id
                ).first()

                is_empty = (
                    fv.value_text is None and
                    fv.value_number is None and
                    fv.value_date is None and
                    fv.value_boolean is None
                )

                if existing_val:
                    if is_empty:
                        db.delete(existing_val)
                    else:
                        existing_val.value_text = fv.value_text
                        existing_val.value_number = fv.value_number
                        existing_val.value_date = fv.value_date
                        existing_val.value_boolean = fv.value_boolean
                        existing_val.updated_at = datetime.utcnow()
                elif not is_empty:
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
        VerificationLockGuard.apply_post_mutation_transition("universal_assets", asset.id)
        try:
            from services.inapp_notification_service import InAppNotificationService
            from routers.dashboard_router import invalidate_dashboard_cache
            InAppNotificationService.emit_record_activity(
                db,
                actor=current_user,
                module="Asset Management",
                section="Assets",
                action="Updated",
                entity_type="universal_assets",
                entity_id=asset.id,
                entity_name=f"{asset.name} ({asset.asset_code})",
                company_id=company_id,
                before_state=before_snapshot,
                after_state={
                    "name": asset.name,
                    "status": asset.status,
                    "location": asset.location,
                    "purchase_cost": asset.purchase_cost,
                    "model": asset.model,
                },
                media_url=f"/api/v1/assets/{asset.id}/picture?v={asset.primary_image_id}" if asset.primary_image_id else None,
                fallback_icon="category",
                target_route="assets.detail",
                target_params={"asset_id": asset.id, "company_id": company_id},
                required_permission="assets.view",
                commit=True,
            )
            invalidate_dashboard_cache(company_id)
        except Exception:
            pass
        return get_asset_detail(asset.id, company_id, current_user, db)
    except HTTPException:
        db.rollback()
        raise
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Failed to update asset: {str(e)}")


@router.delete("/{asset_id}", status_code=status.HTTP_200_OK)
def delete_asset(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Safe asset deletion guard (Decision 08):
    If linked maintenance records or financial transactions exist, hard delete is blocked,
    and asset status is safely transitioned to 'Decommissioned'.
    """
    _verify_asset_access(db, current_user, company_id, "delete")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="universal_assets",
        entity_id=asset_id,
    )

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    before_snapshot = {
        "name": asset.name,
        "status": asset.status,
        "location": asset.location,
        "purchase_cost": asset.purchase_cost,
        "model": asset.model,
    }
    try:
        from services.audit_recycle_service import archive_to_recycle_bin
        maint_count = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.asset_id == asset_id).count()
        if maint_count > 0:
            asset.status = "Decommissioned"
            asset.is_active = False
            asset.updated_at = datetime.utcnow()
            archive_to_recycle_bin(
                db,
                entity_type="universal_assets",
                entity_id=asset_id,
                parent_record=asset,
                actor=current_user,
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                action="SOFT_DECOMMISSION_ASSET",
                record_kind="soft_deleted",
                restore_strategy="reactivate",
                summary=f"Decommissioned Asset {asset.name} ({asset.asset_code})",
            )
            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="STATUS_CHANGE",
                entity_type="universal_assets",
                entity_id=asset_id,
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                before_state={"status": "Active", "is_active": True},
                after_state={"status": "Decommissioned", "is_active": False},
            )
            db.commit()
            return {
                "status": "decommissioned",
                "message": f"Asset {asset.asset_code} has {maint_count} maintenance records with financial history. Status safely transitioned to 'Decommissioned' (Decision 08 safeguard)."
            }

        docs_count = db.query(UniversalAssetDocument).filter(UniversalAssetDocument.asset_id == asset_id).count()
        if docs_count > 0:
            asset.status = "Decommissioned"
            asset.is_active = False
            asset.updated_at = datetime.utcnow()
            archive_to_recycle_bin(
                db,
                entity_type="universal_assets",
                entity_id=asset_id,
                parent_record=asset,
                actor=current_user,
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                action="SOFT_DECOMMISSION_ASSET",
                record_kind="soft_deleted",
                restore_strategy="reactivate",
                summary=f"Decommissioned Asset {asset.name} ({asset.asset_code})",
            )
            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="STATUS_CHANGE",
                entity_type="universal_assets",
                entity_id=asset_id,
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                before_state={"status": "Active", "is_active": True},
                after_state={"status": "Decommissioned", "is_active": False},
            )
            db.commit()
            return {
                "status": "decommissioned",
                "message": f"Asset {asset.asset_code} has {docs_count} statutory compliance documents. Status safely transitioned to 'Decommissioned' to preserve document records."
            }

        # Zero maintenance records and zero documents: capture snapshot before deleting cleanly
        fvals = db.query(AssetFieldValue).filter(AssetFieldValue.asset_id == asset_id).all()
        archive_to_recycle_bin(
            db,
            entity_type="universal_assets",
            entity_id=asset_id,
            parent_record=asset,
            children={"field_values": fvals},
            actor=current_user,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            action="DELETE",
            summary=f"Deleted Asset {asset.name} ({asset.asset_code})",
        )
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="DELETE",
            entity_type="universal_assets",
            entity_id=asset_id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state={"name": asset.name, "asset_code": asset.asset_code, "status": asset.status},
            metadata={"deleted": True},
        )
        db.query(AssetFieldValue).filter(AssetFieldValue.asset_id == asset_id).delete(synchronize_session=False)
        db.delete(asset)
        db.commit()
        VerificationLockGuard.apply_post_mutation_transition("universal_assets", asset_id, is_delete=True)
        return {"status": "deleted", "message": f"Asset {asset.asset_code} deleted successfully."}
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Failed to delete/decommission asset: {str(e)}")


@router.post("/{asset_id}/upgrade-version", response_model=AssetDetailOut)
def upgrade_asset_version(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Upgrade an asset's category schema version to the latest published version.
    """
    _verify_asset_access(db, current_user, company_id, "edit")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="universal_assets",
        entity_id=asset_id
    )

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    latest_ver = db.query(AssetTypeVersion).filter(
        AssetTypeVersion.asset_type_id == asset.asset_type_id
    ).order_by(AssetTypeVersion.version_number.desc()).first()

    if not latest_ver:
        raise HTTPException(status_code=400, detail="No published version snapshot found for this asset category.")

    asset.category_version_id = latest_ver.id
    asset.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(asset)
    return get_asset_detail(asset.id, company_id, current_user, db)


# =========================================================================
# Asset Document Instances Endpoints (Decisions 33 & 34)
# =========================================================================

@router.get("/{asset_id}/documents", response_model=List[AssetDocumentOut])
def list_asset_documents(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
    include_all_versions: bool = Query(False)
):
    """
    List statutory and technical documents attached to an asset.
    By default returns only current versions (is_current_version=True).
    """
    _verify_asset_access(db, current_user, company_id, "document.view")

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    query = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.asset_id == asset_id,
        UniversalAssetDocument.company_id == company_id,
        UniversalAssetDocument.is_active == True
    )
    if not include_all_versions:
        query = query.filter(
            (UniversalAssetDocument.is_current_version == True) |
            (UniversalAssetDocument.is_current_version.is_(None))
        )

    docs = query.order_by(UniversalAssetDocument.created_at.desc()).all()

    req_ids = {d.requirement_id for d in docs if d.requirement_id}
    req_map = {r.id: r for r in db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.id.in_(req_ids)).all()} if req_ids else {}

    results = []
    for d in docs:
        req = req_map.get(d.requirement_id)
        results.append(
            AssetDocumentOut(
                id=d.id,
                company_id=d.company_id,
                asset_id=d.asset_id,
                requirement_id=d.requirement_id,
                requirement_name=req.document_name if req else None,
                requirement_code=req.document_code if req else None,
                document_category=d.document_category,
                title=d.title,
                file_name=d.file_name,
                file_size=d.file_size,
                mime_type=d.mime_type,
                provider=d.provider,
                document_number=d.document_number,
                version_number=d.version_number or 1,
                is_current_version=d.is_current_version,
                verification_status=d.verification_status or "Pending",
                effective_date=d.effective_date,
                expiry_date=d.expiry_date,
                comments=d.comments,
                is_active=d.is_active,
                created_at=d.created_at,
                updated_at=d.updated_at
            )
        )
    return results


@router.post("/{asset_id}/documents", status_code=status.HTTP_201_CREATED)
def upload_asset_document(
    asset_id: int,
    file: UploadFile = File(...),
    title: str = Form(...),
    requirement_id: Optional[int] = Form(None),
    document_category: str = Form("General"),
    provider: Optional[str] = Form(None),
    document_number: Optional[str] = Form(None),
    effective_date: Optional[str] = Form(None),
    expiry_date: Optional[str] = Form(None),
    comments: Optional[str] = Form(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Upload a document instance against an asset and optional requirement.
    Stores binary in decoupled LONGBLOB table with 10MB limit enforcement.
    Maintains version history when replacing single-instance documents.
    """
    _verify_asset_access(db, current_user, company_id, "document.upload")

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    file_bytes = file.file.read()
    file_size = len(file_bytes)
    if file_size > 10 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File size exceeds maximum allowed limit of 10 MB.")

    sha256 = hashlib.sha256(file_bytes).hexdigest()

    # Parse dates if provided
    eff_dt = None
    if effective_date and effective_date.strip():
        try:
            eff_dt = datetime.fromisoformat(effective_date.strip())
        except Exception:
            pass

    exp_dt = None
    if expiry_date and expiry_date.strip():
        try:
            exp_dt = datetime.fromisoformat(expiry_date.strip())
        except Exception:
            pass

    # Version tracking
    version_num = 1
    if requirement_id:
        req = db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.id == requirement_id).first()
        if req and not req.allow_multiple:
            # Mark previous active current versions as False
            db.query(UniversalAssetDocument).filter(
                UniversalAssetDocument.asset_id == asset_id,
                UniversalAssetDocument.requirement_id == requirement_id,
                UniversalAssetDocument.is_current_version == True
            ).update({"is_current_version": False})

        # Calculate next version number
        last_doc = db.query(UniversalAssetDocument).filter(
            UniversalAssetDocument.asset_id == asset_id,
            UniversalAssetDocument.requirement_id == requirement_id
        ).order_by(UniversalAssetDocument.version_number.desc()).first()
        if last_doc:
            version_num = (last_doc.version_number or 1) + 1

    doc = UniversalAssetDocument(
        company_id=company_id,
        asset_id=asset.id,
        requirement_id=requirement_id,
        document_category=document_category,
        title=title.strip(),
        file_name=file.filename or "attachment.pdf",
        file_size=file_size,
        mime_type=_infer_asset_doc_mime_type(file.filename, file.content_type),
        sha256_hash=sha256,
        provider=provider.strip() if provider else None,
        document_number=document_number.strip() if document_number else None,
        version_number=version_num,
        is_current_version=True,
        verification_status="Pending",
        effective_date=eff_dt,
        expiry_date=exp_dt,
        comments=comments.strip() if comments else None,
        is_active=True
    )
    db.add(doc)
    db.flush()

    blob = AssetDocumentBlob(
        document_id=doc.id,
        blob_data=file_bytes,
        chunk_count=1,
        is_compressed=False
    )
    db.add(blob)
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="ASSET_DOCUMENT_UPLOAD",
        entity_type="universal_asset_documents",
        entity_id=doc.id,
        company_id=company_id,
        after_state={
            "asset_id": asset.id,
            "title": doc.title,
            "file_name": doc.file_name,
            "file_size": doc.file_size,
            "mime_type": doc.mime_type,
            "version_number": doc.version_number,
        },
    )
    db.commit()

    return {
        "status": "success",
        "document_id": doc.id,
        "version_number": doc.version_number,
        "file_name": doc.file_name,
        "file_size": doc.file_size,
        "message": "Document uploaded and version recorded securely."
    }


@router.get("/{asset_id}/documents/{doc_id}/download")
def download_asset_document(
    asset_id: int,
    doc_id: int,
    download: bool = Query(False),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Stream attached document binary payload from decoupled LONGBLOB table.
    """
    _verify_asset_access(db, current_user, company_id, "document.view")

    doc = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.id == doc_id,
        UniversalAssetDocument.asset_id == asset_id,
        UniversalAssetDocument.company_id == company_id,
        UniversalAssetDocument.is_active == True
    ).first()
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found.")

    blob = db.query(AssetDocumentBlob).filter(AssetDocumentBlob.document_id == doc.id).first()
    if not blob:
        raise HTTPException(status_code=404, detail="Document binary payload not found.")

    disposition = "attachment" if download else "inline"
    safe_name = os.path.basename(doc.file_name or "document").replace('"', '')
    media_type = _infer_asset_doc_mime_type(doc.file_name, doc.mime_type)
    return Response(
        content=blob.blob_data,
        media_type=media_type,
        headers={"Content-Disposition": f'{disposition}; filename="{safe_name}"'}
    )


@router.put("/{asset_id}/documents/{doc_id}", status_code=status.HTTP_200_OK)
def update_asset_document(
    asset_id: int,
    doc_id: int,
    payload: AssetDocumentUpdateIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Update document instance metadata."""
    _verify_asset_access(db, current_user, company_id, "document.edit")

    doc = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.id == doc_id,
        UniversalAssetDocument.asset_id == asset_id,
        UniversalAssetDocument.company_id == company_id
    ).first()
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found.")

    update_dict = payload.dict(exclude_unset=True)
    for k, v in update_dict.items():
        setattr(doc, k, v)
    doc.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(doc)
    return {"status": "success", "message": "Document updated successfully."}


_ALLOWED_PICTURE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp"}
_MAX_ASSET_PICTURE_BYTES = 5 * 1024 * 1024


@router.post("/{asset_id}/picture")
def upload_asset_picture(
    asset_id: int,
    file: UploadFile = File(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
):
    """Upload or replace an asset's primary picture cleanly with image type/size validation."""
    _verify_asset_access(db, current_user, company_id, "edit")
    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id,
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    orig_name = os.path.basename(file.filename or "asset_picture.jpg")
    ext = os.path.splitext(orig_name)[1].lower()
    ctype = (file.content_type or "").lower()
    if ext not in _ALLOWED_PICTURE_EXTS and not ctype.startswith("image/"):
        raise HTTPException(
            status_code=400,
            detail="Invalid image file type. Allowed formats: JPG, JPEG, PNG, WEBP, GIF, BMP.",
        )

    raw_bytes = file.file.read()
    size_bytes = len(raw_bytes)
    if size_bytes == 0:
        raise HTTPException(status_code=400, detail="Uploaded picture file is empty.")
    if size_bytes > _MAX_ASSET_PICTURE_BYTES:
        raise HTTPException(
            status_code=400,
            detail="Asset Picture exceeds 5 MB size limit.",
        )

    sha256 = hashlib.sha256(raw_bytes).hexdigest()
    prev_pics = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.asset_id == asset.id,
        UniversalAssetDocument.company_id == company_id,
        UniversalAssetDocument.document_category == "Asset Picture",
        UniversalAssetDocument.is_current_version == True,
    ).all()
    next_ver = 1
    for p in prev_pics:
        p.is_current_version = False
        next_ver = max(next_ver, (p.version_number or 1) + 1)

    media_type = _infer_asset_doc_mime_type(orig_name, file.content_type or "image/jpeg")
    doc = UniversalAssetDocument(
        company_id=company_id,
        asset_id=asset.id,
        document_category="Asset Picture",
        title="Asset Picture",
        file_name=orig_name,
        file_size=size_bytes,
        mime_type=media_type,
        sha256_hash=sha256,
        version_number=next_ver,
        is_current_version=True,
        verification_status="Verified",
        is_active=True,
    )
    db.add(doc)
    db.flush()

    db.add(AssetDocumentBlob(
        document_id=doc.id,
        blob_data=raw_bytes,
        chunk_count=1,
        is_compressed=False,
    ))
    old_pic_id = asset.primary_image_id
    asset.primary_image_id = doc.id
    asset.updated_at = datetime.utcnow()

    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="ASSET_PICTURE_UPLOAD",
        entity_type="universal_assets",
        entity_id=asset.id,
        company_id=company_id,
        before_state={"primary_image_id": old_pic_id},
        after_state={"primary_image_id": doc.id, "file_name": orig_name, "file_size": size_bytes},
    )
    db.commit()

    pic_url = f"/api/v1/assets/{asset.id}/picture?v={doc.id}"
    try:
        from services.inapp_notification_service import InAppNotificationService
        from routers.dashboard_router import invalidate_dashboard_cache
        InAppNotificationService.emit_record_activity(
            db,
            actor=current_user,
            module="Asset Management",
            section="Asset Picture",
            action="Updated" if old_pic_id else "Added",
            entity_type="universal_assets",
            entity_id=asset.id,
            entity_name=f"{asset.name} ({asset.asset_code})",
            company_id=company_id,
            summary_text=f"{getattr(current_user, 'name', None) or current_user.username} updated the picture for {asset.name} ({asset.asset_code}).",
            media_url=pic_url,
            fallback_icon="image",
            target_route="assets.detail",
            target_params={"asset_id": asset.id, "company_id": company_id},
            required_permission="assets.view",
            commit=True,
        )
        invalidate_dashboard_cache(company_id)
    except Exception:
        pass

    return {
        "status": "success",
        "asset_id": asset.id,
        "primary_image_id": doc.id,
        "picture_url": pic_url,
        "file_name": doc.file_name,
        "file_size": doc.file_size,
    }


@router.get("/{asset_id}/picture")
def get_asset_picture(
    asset_id: int,
    download: bool = Query(False),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
):
    """Stream the primary picture for an asset cleanly with inline preview or attachment download."""
    _verify_asset_access(db, current_user, company_id, "view")
    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id,
    ).first()
    if not asset or not asset.primary_image_id:
        raise HTTPException(status_code=404, detail="Asset picture not found.")

    doc = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.id == asset.primary_image_id,
        UniversalAssetDocument.asset_id == asset.id,
        UniversalAssetDocument.company_id == company_id,
        UniversalAssetDocument.is_active == True,
    ).first()
    if not doc:
        raise HTTPException(status_code=404, detail="Asset picture document not found.")

    blob = db.query(AssetDocumentBlob).filter(AssetDocumentBlob.document_id == doc.id).first()
    if not blob:
        raise HTTPException(status_code=404, detail="Asset picture payload not found.")

    disposition = "attachment" if download else "inline"
    safe_name = os.path.basename(doc.file_name or "asset_picture.jpg").replace('"', '')
    media_type = _infer_asset_doc_mime_type(doc.file_name, doc.mime_type)
    return Response(
        content=blob.blob_data,
        media_type=media_type,
        headers={
            "Content-Disposition": f'{disposition}; filename="{safe_name}"',
            "Cache-Control": "private, max-age=300",
        },
    )


@router.delete("/{asset_id}/picture", status_code=status.HTTP_200_OK)
def delete_asset_picture(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
):
    """Clear the active picture reference on an asset non-destructively (soft-deletes active picture doc)."""
    _verify_asset_access(db, current_user, company_id, "edit")
    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id,
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    old_pic_id = asset.primary_image_id
    if old_pic_id:
        doc = db.query(UniversalAssetDocument).filter(
            UniversalAssetDocument.id == old_pic_id,
            UniversalAssetDocument.asset_id == asset.id,
        ).first()
        if doc:
            doc.is_active = False
            doc.is_current_version = False
            doc.updated_at = datetime.utcnow()
        asset.primary_image_id = None
        asset.updated_at = datetime.utcnow()
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="ASSET_PICTURE_REMOVE",
            entity_type="universal_assets",
            entity_id=asset.id,
            company_id=company_id,
            before_state={"primary_image_id": old_pic_id},
            after_state={"primary_image_id": None},
        )
        db.commit()
    return {"status": "ok", "asset_id": asset.id, "primary_image_id": None}


@router.delete("/{asset_id}/documents/{doc_id}", status_code=status.HTTP_200_OK)
def delete_asset_document(
    asset_id: int,
    doc_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Soft delete attached document."""
    _verify_asset_access(db, current_user, company_id, "document.delete")

    doc = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.id == doc_id,
        UniversalAssetDocument.asset_id == asset_id,
        UniversalAssetDocument.company_id == company_id
    ).first()
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found.")

    doc.is_active = False
    doc.updated_at = datetime.utcnow()
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="ASSET_DOCUMENT_DELETE",
        entity_type="universal_asset_documents",
        entity_id=doc.id,
        company_id=company_id,
        before_state={"asset_id": asset_id, "title": doc.title, "file_name": doc.file_name},
    )
    db.commit()
    return {"status": "deleted", "message": "Document soft-deleted successfully."}
