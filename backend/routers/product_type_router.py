from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
import models, schemas, auth
from tenant_db_manager import get_tenant_db
from rbac import require_permission

router = APIRouter(
    prefix="/config/product_types",
    tags=["Product Types"]
)

@router.post("/", response_model=schemas.ProductType)
def create_product_type(
    product_type: schemas.ProductTypeCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "create")),
    db: Session = Depends(get_tenant_db)
):
    db_type = db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
        models.ProductType.name == product_type.name
    ).first()
    if db_type:
        raise HTTPException(status_code=400, detail="Product type already exists")
    db_type = models.ProductType(company_id=company_id, name=product_type.name)
    db.add(db_type)
    db.commit()
    db.refresh(db_type)
    return db_type

@router.get("/", response_model=list[schemas.ProductType])
def get_product_types(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "read")),
    db: Session = Depends(get_tenant_db)
):
    return db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None))
    ).all()

@router.put("/{type_id}", response_model=schemas.ProductType)
def update_product_type(
    type_id: int,
    product_type: schemas.ProductTypeCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "update")),
    db: Session = Depends(get_tenant_db)
):
    db_type = db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
        models.ProductType.id == type_id
    ).first()
    if not db_type:
        raise HTTPException(status_code=404, detail="Product type not found")
    db_type.name = product_type.name
    db.commit()
    db.refresh(db_type)
    return db_type

@router.delete("/{type_id}")
def delete_product_type(
    type_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "delete")),
    db: Session = Depends(get_tenant_db)
):
    db_type = db.query(models.ProductType).filter(
        (models.ProductType.company_id == company_id) | (models.ProductType.company_id.is_(None)),
        models.ProductType.id == type_id
    ).first()
    if not db_type:
        raise HTTPException(status_code=404, detail="Product type not found")
    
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
