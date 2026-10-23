import shutil
import os
from typing import Optional
from datetime import datetime
from fastapi import APIRouter, Depends, UploadFile, File, HTTPException
from sqlalchemy.orm import Session
import models, schemas, database, auth
import registry_schemas as reg_schemas
from tenant_db_manager import get_tenant_db
from rbac import require_permission

router = APIRouter(prefix="/config", tags=["config"])

# --- Company Profile ---
@router.post("/company/logo")
def upload_logo(file: UploadFile = File(...), company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    # Save the file locally
    file_location = f"uploads/{file.filename}"
    with open(file_location, "wb+") as file_object:
        shutil.copyfileobj(file.file, file_object)
    
    # Update DB
    comp = db.query(models.Company).filter(models.Company.id == company_id).first()
    if comp:
        comp.logo_filename = file.filename
        db.commit()
    return {"info": f"file '{file.filename}' saved at '{file_location}'"}

@router.post("/company", response_model=schemas.CompanyProfile)
def create_or_update_company(profile: schemas.CompanyProfileBase, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    comp = db.query(models.Company).filter(models.Company.id == company_id).first()
    if comp:
        update_data = profile.dict(exclude_unset=True)
        for key, value in update_data.items():
            if key == "company_name":
                comp.name = value
            elif key == "logo_filename" and value is None:
                continue
            elif hasattr(comp, key):
                setattr(comp, key, value)
        db.commit()
        db.refresh(comp)
    return schemas.CompanyProfile(
        id=comp.id if comp else company_id,
        company_id=company_id,
        company_name=comp.name if comp else "",
        address=comp.address if comp else "",
        phone=comp.phone if comp else "",
        gst=comp.gst if comp else "",
        email=comp.email if comp else "",
        owner=comp.owner if comp else "",
        managing_director_name=getattr(comp, 'managing_director_name', None) or (comp.owner if comp else ""),
        description=getattr(comp, 'description', None) or "",
        logo_filename=comp.logo_filename if comp else None
    )

@router.get("/company", response_model=schemas.CompanyProfile | None)
def get_company(company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    comp = db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        return None
    return schemas.CompanyProfile(
        id=comp.id,
        company_id=comp.id,
        company_name=comp.name,
        address=comp.address,
        phone=comp.phone,
        gst=comp.gst,
        email=comp.email,
        owner=comp.owner,
        managing_director_name=getattr(comp, 'managing_director_name', None) or (comp.owner or ""),
        description=getattr(comp, 'description', None) or "",
        logo_filename=comp.logo_filename
    )

# --- Unit Settings ---
@router.post("/units", response_model=schemas.UnitConfig)
def create_unit(unit: schemas.UnitConfigBase, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_unit = models.UnitConfig(company_id=company_id, **unit.dict())
    db.add(db_unit)
    db.commit()
    db.refresh(db_unit)
    return db_unit

@router.get("/units", response_model=list[schemas.UnitConfig])
def get_units( company_id: int = Depends(auth.get_current_company_id),db: Session = Depends(get_tenant_db)):
    return db.query(models.UnitConfig).filter(models.UnitConfig.company_id == company_id).all()

# --- Ratio Settings ---
def _apply_ratio_calc(db: Session, ratio_obj):
    fg = db.query(models.Product).filter(models.Product.company_id == company_id, models.Product.id == ratio_obj.product_id).first()
    rm = db.query(models.Product).filter(models.Product.company_id == company_id, models.Product.id == ratio_obj.raw_material_product_id).first()
    
    fg_primary_qty = ratio_obj.fg_qty
    if fg and ratio_obj.fg_unit_type == fg.secondary_unit:
        fg_primary_qty = ratio_obj.fg_qty * fg.conversion_factor
        
    rm_primary_qty = ratio_obj.rm_qty
    if rm and ratio_obj.rm_unit_type == rm.secondary_unit:
        rm_primary_qty = ratio_obj.rm_qty * rm.conversion_factor
        
    if fg_primary_qty != 0:
        ratio_obj.raw_material_qty_required = rm_primary_qty / fg_primary_qty
    else:
        ratio_obj.raw_material_qty_required = 0

@router.post("/ratios", response_model=schemas.RatioConfig)
def create_ratio(ratio: schemas.RatioConfigBase, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_ratio = models.RatioConfig(company_id=company_id, **ratio.dict())
    _apply_ratio_calc(db, db_ratio)
    db.add(db_ratio)
    db.commit()
    db.refresh(db_ratio)
    return db_ratio

@router.get("/ratios", response_model=list[schemas.RatioConfig])
def get_ratios( company_id: int = Depends(auth.get_current_company_id),db: Session = Depends(get_tenant_db)):
    return db.query(models.RatioConfig).filter(models.RatioConfig.company_id == company_id).all()

@router.put("/ratios/{ratio_id}", response_model=schemas.RatioConfig)
def update_ratio(ratio_id: int, ratio_update: schemas.RatioConfigBase, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_ratio = db.query(models.RatioConfig).filter(models.RatioConfig.company_id == company_id, models.RatioConfig.id == ratio_id).first()
    if not db_ratio:
        return {"error": "Not found"}
    
    update_data = ratio_update.dict(exclude_unset=True)
    for key, value in update_data.items():
        setattr(db_ratio, key, value)
    
    _apply_ratio_calc(db, db_ratio)
    db.commit()
    db.refresh(db_ratio)
    return db_ratio

@router.delete("/ratios/{ratio_id}")
def delete_ratio(ratio_id: int, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_ratio = db.query(models.RatioConfig).filter(models.RatioConfig.company_id == company_id, models.RatioConfig.id == ratio_id).first()
    if not db_ratio:
        return {"error": "Not found"}
    db.delete(db_ratio)
    db.commit()
    return {"status": "deleted"}


# =========================================================================
# Scoped System & Business Configurations
# =========================================================================

@router.get("/items", response_model=list[reg_schemas.ConfigItemOut])
def get_config_items(
    category: Optional[str] = None,
    scope: Optional[str] = None,
    company_id: Optional[int] = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Retrieves configuration items with scope hierarchy:
    Global defaults, Organisation standards, and Company-specific overrides.
    """
    query = db.query(models.AppConfiguration)
    if category:
        query = query.filter(models.AppConfiguration.category == category)
    if scope:
        query = query.filter(models.AppConfiguration.scope == scope)
    else:
        # Default: return items for this company or global items
        query = query.filter(
            (models.AppConfiguration.scope == "global") |
            (models.AppConfiguration.company_id == company_id) |
            (models.AppConfiguration.company_id.is_(None))
        )
    return query.order_by(models.AppConfiguration.sort_order.asc(), models.AppConfiguration.name.asc()).all()


@router.post("/items", response_model=reg_schemas.ConfigItemOut)
def create_config_item(
    item_in: reg_schemas.ConfigItemCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    effective_company_id = item_in.company_id if item_in.scope == "company" else (company_id if item_in.scope == "company" else None)
    new_item = models.AppConfiguration(
        category=item_in.category.strip(),
        name=item_in.name.strip(),
        scope=item_in.scope,
        organisation_id=item_in.organisation_id,
        company_id=effective_company_id,
        status=item_in.status,
        sort_order=item_in.sort_order or 0,
        description=item_in.description,
        extra_data=item_in.extra_data,
        created_at=datetime.utcnow()
    )
    db.add(new_item)
    db.commit()
    db.refresh(new_item)
    return new_item


@router.put("/items/{item_id}", response_model=reg_schemas.ConfigItemOut)
def update_config_item(
    item_id: int,
    item_update: reg_schemas.ConfigItemUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    item = db.query(models.AppConfiguration).filter(models.AppConfiguration.id == item_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Configuration item not found.")
    
    update_data = item_update.dict(exclude_unset=True)
    for k, v in update_data.items():
        if v is not None:
            setattr(item, k, v)
    item.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(item)
    return item


@router.delete("/items/{item_id}")
def delete_config_item(
    item_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    item = db.query(models.AppConfiguration).filter(models.AppConfiguration.id == item_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Configuration item not found.")
    db.delete(item)
    db.commit()
    return {"status": "success", "message": "Configuration item deleted."}

