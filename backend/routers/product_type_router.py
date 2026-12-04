from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
from sqlalchemy import func
from datetime import datetime
import models, schemas, auth
from tenant_db_manager import get_tenant_db
from rbac import RBACService

router = APIRouter(
    prefix="/config/product_types",
    tags=["Product Types"]
)

def _check_product_type_perm(db: Session, user: models.User, company_id: int, action: str):
    # 1. SuperAdmin universal bypass
    if (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or \
       (user.role in ("SuperAdmin", "Admin") and (getattr(user, "is_global_admin", False) or user.id in (1, 16))):
        return True

    # 2. OrgAdmin / CompanyAdmin check
    if getattr(user, "role", None) in ("SuperAdmin", "OrgAdmin", "CompanyAdmin"):
        return True

    read_actions = {"read", "view", "list"}
    if RBACService.is_read_only_user(db, user, company_id) and action not in read_actions:
        raise HTTPException(status_code=403, detail="Read-only access: lookup modifications are not permitted.")

    # 3. Canonical taxonomy permissions check
    if action in read_actions:
        if RBACService.has_permission(db, user, company_id, "settings.lookups", "view") or \
           RBACService.has_permission(db, user, company_id, "settings.lookups", "manage") or \
           RBACService.has_permission(db, user, company_id, "inventory.items", "view") or \
           RBACService.has_permission(db, user, company_id, "inventory.items", "manage") or \
           RBACService.has_permission(db, user, company_id, "inventory.stock", "view") or \
           RBACService.has_permission(db, user, company_id, "inventory", "read"):
            return True
    else:
        if RBACService.has_permission(db, user, company_id, "settings.lookups", "manage") or \
           RBACService.has_permission(db, user, company_id, "inventory.items", "manage") or \
           RBACService.has_permission(db, user, company_id, "inventory", "manage"):
            return True

    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if "*:*" in effective or "*" in effective or "settings.lookups.manage" in effective or "inventory.categories.manage" in effective:
        return True
    if action in read_actions and ("settings.lookups.view" in effective or "inventory.categories.view" in effective):
        return True

    clean_action = "update" if action == "edit" else action
    if f"lookup.product_type.{clean_action}" in effective or f"lookup.product_type:{clean_action}" in effective:
        return True
    if f"lookup.product_type.create" in effective and action == "create":
        return True
    if f"lookup.product_type.edit" in effective and action in ("update", "edit"):
        return True
    if f"lookup.product_type.delete" in effective and action == "delete":
        return True
    if f"lookup.product_type.view" in effective and action in read_actions:
        return True
    if "lookup.general.create" in effective and action == "create":
        return True
    if RBACService.has_permission(db, user, company_id, "lookup.product_type", action, fallback="lookup.general"):
        return True
    if RBACService.has_permission(db, user, company_id, "lookup", f"product_type.{action}", fallback=f"lookup.{action}"):
        return True
    raise HTTPException(status_code=403, detail=f"Permission denied to {action} product types.")

@router.post("/", response_model=schemas.ProductType)
def create_product_type(
    product_type: schemas.ProductTypeCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    _check_product_type_perm(db, current_user, company_id, "create")
    clean_name = product_type.name.strip()
    db_type = db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
        func.lower(models.ProductType.name) == clean_name.lower()
    ).first()
    if db_type:
        raise HTTPException(status_code=400, detail="Product type already exists")
    db_type = models.ProductType(company_id=company_id, name=clean_name)
    db.add(db_type)

    # Sync to app_configurations for lookup system consistency
    existing_cfg = db.query(models.AppConfiguration).filter(
        models.AppConfiguration.category == "Product Type",
        func.lower(models.AppConfiguration.name) == clean_name.lower(),
        (models.AppConfiguration.company_id == company_id) | (models.AppConfiguration.scope == "global")
    ).first()
    if not existing_cfg:
        new_cfg = models.AppConfiguration(
            category="Product Type",
            name=clean_name,
            company_id=company_id,
            scope="company" if company_id else "global",
            status="Active",
            sort_order=0,
            created_at=datetime.utcnow()
        )
        db.add(new_cfg)

    db.commit()
    db.refresh(db_type)
    return db_type

@router.get("/", response_model=list[schemas.ProductType])
def get_product_types(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    _check_product_type_perm(db, current_user, company_id, "read")
    all_types = db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None))
    ).all()

    # Ensure default system product types always exist
    default_product_types = ["Raw Material", "Finished Good", "By-Product", "Waste"]
    existing_names = {pt.name.strip().lower() for pt in all_types}
    seeded_new = False
    for def_name in default_product_types:
        norm = def_name.lower()
        alt_norm = "byproduct" if norm == "by-product" else ("by-product" if norm == "byproduct" else None)
        if norm not in existing_names and (not alt_norm or alt_norm not in existing_names):
            new_pt = models.ProductType(company_id=company_id, name=def_name)
            db.add(new_pt)
            seeded_new = True

            # Also ensure app_configurations is in sync
            cfg_item = db.query(models.AppConfiguration).filter(
                models.AppConfiguration.category == "Product Type",
                func.lower(models.AppConfiguration.name).in_([norm, alt_norm] if alt_norm else [norm]),
                (models.AppConfiguration.company_id == company_id) | (models.AppConfiguration.scope == "global")
            ).first()
            if not cfg_item:
                db.add(models.AppConfiguration(
                    category="Product Type",
                    name=def_name,
                    company_id=company_id,
                    scope="company" if company_id else "global",
                    status="Active",
                    sort_order=0,
                    created_at=datetime.utcnow()
                ))

    if seeded_new:
        try:
            db.commit()
            all_types = db.query(models.ProductType).filter(
                (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None))
            ).all()
        except Exception:
            db.rollback()

    # Deduplicate by name, preferring company-specific record
    seen = {}
    for pt in all_types:
        name_key = pt.name.strip().lower()
        if name_key not in seen:
            seen[name_key] = pt
        elif pt.company_id is not None and seen[name_key].company_id is None:
            seen[name_key] = pt
    return list(seen.values())

@router.put("/{type_id}", response_model=schemas.ProductType)
def update_product_type(
    type_id: int,
    product_type: schemas.ProductTypeCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    _check_product_type_perm(db, current_user, company_id, "update")
    db_type = db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
        models.ProductType.id == type_id
    ).first()
    if not db_type:
        raise HTTPException(status_code=404, detail="Product type not found")
    
    clean_name = product_type.name.strip()
    if clean_name.lower() != db_type.name.lower():
        existing = db.query(models.ProductType).filter(
            (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
            func.lower(models.ProductType.name) == clean_name.lower(),
            models.ProductType.id != type_id
        ).first()
        if existing:
            raise HTTPException(status_code=400, detail="Product type already exists")

    old_name = db_type.name
    db_type.name = clean_name

    # Sync update to app_configurations
    cfg_item = db.query(models.AppConfiguration).filter(
        models.AppConfiguration.category == "Product Type",
        func.lower(models.AppConfiguration.name) == old_name.lower(),
        (models.AppConfiguration.company_id == company_id) | (models.AppConfiguration.scope == "global")
    ).first()
    if cfg_item:
        cfg_item.name = clean_name

    db.commit()
    db.refresh(db_type)
    return db_type

@router.delete("/{type_id}")
def delete_product_type(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    _check_product_type_perm(db, current_user, company_id, "delete")
    db_type = db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
        models.ProductType.id == type_id
    ).first()
    if not db_type:
        raise HTTPException(status_code=404, detail="Product type not found")
    
    if db_type.name.strip().lower() in ("raw material", "finished good", "finished goods", "by-product", "byproduct", "waste"):
        raise HTTPException(status_code=400, detail="Cannot delete default system product type")
    
    # Check if any products are using this type
    linked_product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.type_id == type_id
    ).first()
    if linked_product:
        raise HTTPException(status_code=400, detail="Cannot delete type that is linked to products")
        
    # Also delete from app_configurations if exists
    cfg_item = db.query(models.AppConfiguration).filter(
        models.AppConfiguration.category == "Product Type",
        func.lower(models.AppConfiguration.name) == db_type.name.strip().lower(),
        (models.AppConfiguration.company_id == company_id) | (models.AppConfiguration.scope == "global")
    ).first()
    if cfg_item:
        db.delete(cfg_item)

    db.delete(db_type)
    db.commit()
    return {"status": "deleted"}
