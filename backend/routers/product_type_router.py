from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
import models, schemas, auth
from tenant_db_manager import get_tenant_db
from rbac import RBACService

router = APIRouter(
    prefix="/config/product_types",
    tags=["Product Types"]
)

def _check_product_type_perm(db: Session, user: models.User, company_id: int, action: str):
    if (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16))):
        return True
    read_actions = {"read", "view", "list"}
    if RBACService.is_read_only_user(db, user, company_id) and action not in read_actions:
        raise HTTPException(status_code=403, detail="Read-only access: lookup modifications are not permitted.")
    if RBACService.has_permission(db, user, company_id, "inventory", action):
        return True
    clean_action = "update" if action == "edit" else action
    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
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
        models.ProductType.name == clean_name
    ).first()
    if db_type:
        raise HTTPException(status_code=400, detail="Product type already exists")
    db_type = models.ProductType(company_id=company_id, name=clean_name)
    db.add(db_type)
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
    if clean_name != db_type.name:
        existing = db.query(models.ProductType).filter(
            (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
            models.ProductType.name == clean_name,
            models.ProductType.id != type_id
        ).first()
        if existing:
            raise HTTPException(status_code=400, detail="Product type already exists")

    db_type.name = clean_name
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
    
    if db_type.name.strip().lower() in ("raw material", "finished good", "byproduct", "waste"):
        raise HTTPException(status_code=400, detail="Cannot delete default system product type")
    
    # Check if any products are using this type
    linked_product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.type_id == type_id
    ).first()
    if linked_product:
        raise HTTPException(status_code=400, detail="Cannot delete type that is linked to products")
        
    db.delete(db_type)
    db.commit()
    return {"status": "deleted"}
