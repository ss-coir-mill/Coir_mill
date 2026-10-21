from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session, joinedload
from sqlalchemy import func
from datetime import datetime
import models, schemas, crud, auth
from tenant_db_manager import get_tenant_db
from rbac import require_permission

router = APIRouter(prefix="/inventory", tags=["inventory"])

# --- Products Lookup ---
@router.post("/products", response_model=schemas.Product)
def create_product(
    product: schemas.ProductCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "create")),
    db: Session = Depends(get_tenant_db)
):
    db_product = models.Product(company_id=company_id, **product.dict())
    db.add(db_product)
    db.commit()
    db.refresh(db_product)
    # Re-fetch with relationships
    return db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None))
    ).options(joinedload(models.Product.product_type)).filter(models.Product.id == db_product.id).first()

@router.get("/products", response_model=list[schemas.Product])
def get_products(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "read")),
    db: Session = Depends(get_tenant_db)
):
    return db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None))
    ).options(joinedload(models.Product.product_type)).all()

@router.get("/stock_at_date", response_model=list[schemas.Product])
def get_stock_at_date(
    target_date: datetime,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "read")),
    db: Session = Depends(get_tenant_db)
):
    products = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None))
    ).options(joinedload(models.Product.product_type)).all()
    
    result = []
    for product in products:
        # 1. Production increases (finished goods) after date
        production_after = db.query(func.sum(models.ProductEntry.quantity_primary_produced))\
            .filter(models.ProductEntry.product_id == product.id, models.ProductEntry.date > target_date).scalar() or 0.0

        # 2. Purchases increases (raw materials) after date
        purchases_after = db.query(func.sum(models.RawMaterialPurchase.quantity_primary))\
            .filter(models.RawMaterialPurchase.product_id == product.id, models.RawMaterialPurchase.date > target_date).scalar() or 0.0

        # 3. Sales decreases (finished goods) after date
        sales_after = db.query(func.sum(models.InvoiceItem.quantity))\
            .join(models.Invoice, models.InvoiceItem.invoice_id == models.Invoice.id)\
            .filter(models.InvoiceItem.product_id == product.id, models.Invoice.date > target_date).scalar() or 0.0

        # 4. Consumption decreases (raw materials) after date
        consumption_after = 0.0
        # Find ratios where this product is the raw material
        ratios = db.query(models.RatioConfig).filter(
            (models.RatioConfig.company_id == company_id) | (models.RatioConfig.company_id.is_(None)),
            models.RatioConfig.raw_material_product_id == product.id
        ).all()
        for ratio in ratios:
            # Sum production of finished good that happened AFTER target_date
            prod_of_fg_after = db.query(func.sum(models.ProductEntry.quantity_primary_produced))\
                .filter(models.ProductEntry.product_id == ratio.product_id, models.ProductEntry.date > target_date).scalar() or 0.0
            consumption_after += (prod_of_fg_after * ratio.raw_material_qty_required)

        # Historical Stock = Current Stock - (Increases After) + (Decreases After)
        stock_at_date = product.stock_primary - (production_after + purchases_after) + (sales_after + consumption_after)
        
        prod_dict = {
            "id": product.id,
            "name": product.name,
            "type_id": product.type_id,
            "primary_unit": product.primary_unit,
            "secondary_unit": product.secondary_unit,
            "conversion_factor": product.conversion_factor,
            "stock_primary": stock_at_date,
            "product_type": {"id": product.product_type.id, "name": product.product_type.name} if product.product_type else None
        }
        result.append(prod_dict)
        
    return result

@router.put("/products/{product_id}", response_model=schemas.Product)
def update_product(
    product_id: int,
    product_update: schemas.ProductCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "update")),
    db: Session = Depends(get_tenant_db)
):
    db_product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id
    ).first()
    if not db_product:
        return {"error": "Not found"}
    
    update_data = product_update.dict(exclude_unset=True)
    for key, value in update_data.items():
        setattr(db_product, key, value)
    
    db.commit()
    db.refresh(db_product)
    return db_product

@router.delete("/products/{product_id}")
def delete_product(
    product_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "delete")),
    db: Session = Depends(get_tenant_db)
):
    db_product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id
    ).first()
    if not db_product:
        return {"error": "Not found"}
    db.delete(db_product)
    db.commit()
    return {"status": "deleted"}

# --- Raw Materials ---
@router.post("/raw_materials", response_model=schemas.RawMaterialPurchase)
def buy_raw_material(
    purchase: schemas.RawMaterialPurchaseCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "create")),
    db: Session = Depends(get_tenant_db)
):
    data = purchase.dict()
    if data.get('date') is None:
        del data['date'] # Use default (now) if not provided
    db_purchase = models.RawMaterialPurchase(company_id=company_id, **data)
    db.add(db_purchase)
    
    # Update Product Stock
    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == db_purchase.product_id
    ).first()
    if product:
        product.stock_primary += db_purchase.quantity_primary
    
    db.commit()
    # Re-fetch with relationships
    return db.query(models.RawMaterialPurchase).options(
        joinedload(models.RawMaterialPurchase.product),
        joinedload(models.RawMaterialPurchase.employee),
        joinedload(models.RawMaterialPurchase.vendor)
    ).filter(models.RawMaterialPurchase.id == db_purchase.id).first()

@router.get("/raw_materials", response_model=list[schemas.RawMaterialPurchase])
def get_raw_materials(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "read")),
    db: Session = Depends(get_tenant_db)
):
    return db.query(models.RawMaterialPurchase).filter(
        (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None))
    ).options(
        joinedload(models.RawMaterialPurchase.product),
        joinedload(models.RawMaterialPurchase.employee),
        joinedload(models.RawMaterialPurchase.vendor)
    ).all()

@router.put("/raw_materials/{purchase_id}", response_model=schemas.RawMaterialPurchase)
def update_raw_material(
    purchase_id: int,
    purchase_update: schemas.RawMaterialPurchaseUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "update")),
    db: Session = Depends(get_tenant_db)
):
    db_purchase = db.query(models.RawMaterialPurchase).filter(
        (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)),
        models.RawMaterialPurchase.id == purchase_id
    ).first()
    if not db_purchase:
        return {"error": "Not found"}
    
    update_data = purchase_update.dict(exclude_unset=True)
    
    # Adjust Product Stock
    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == db_purchase.product_id
    ).first()
    if product and 'quantity_primary' in update_data:
        diff = update_data['quantity_primary'] - db_purchase.quantity_primary
        product.stock_primary += diff
    
    for key, value in update_data.items():
        setattr(db_purchase, key, value)
    
    db.commit()
    db.refresh(db_purchase)
    return db_purchase

@router.delete("/raw_materials/{purchase_id}")
def delete_raw_material(
    purchase_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "delete")),
    db: Session = Depends(get_tenant_db)
):
    db_purchase = db.query(models.RawMaterialPurchase).filter(
        (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)),
        models.RawMaterialPurchase.id == purchase_id
    ).first()
    if not db_purchase:
        return {"error": "Not found"}
    
    # Reverse Product Stock
    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == db_purchase.product_id
    ).first()
    if product:
        product.stock_primary -= db_purchase.quantity_primary
        
    db.delete(db_purchase)
    db.commit()
    return {"status": "deleted"}

# --- Production Entry ---
@router.post("/production", response_model=schemas.ProductEntry)
def log_production(
    entry: schemas.ProductEntryCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "create")),
    db: Session = Depends(get_tenant_db)
):
    return crud.create_product_entry(db, entry)

@router.get("/production", response_model=list[schemas.ProductEntry])
def get_production_entries(
    product_id: int = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "read")),
    db: Session = Depends(get_tenant_db)
):
    query = db.query(models.ProductEntry).filter(
        (models.ProductEntry.company_id == company_id) | (models.ProductEntry.company_id.is_(None))
    )
    if product_id:
        query = query.filter(models.ProductEntry.product_id == product_id)
    return query.order_by(models.ProductEntry.date.desc()).all()

@router.put("/production/{entry_id}", response_model=schemas.ProductEntry)
def update_production(
    entry_id: int,
    entry_update: schemas.ProductEntryUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "update")),
    db: Session = Depends(get_tenant_db)
):
    entry = crud.update_product_entry(db, entry_id, entry_update)
    if not entry:
        return {"error": "Not found"}
    return entry

@router.delete("/production/{entry_id}")
def delete_production(
    entry_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "delete")),
    db: Session = Depends(get_tenant_db)
):
    success = crud.delete_product_entry(db, entry_id)
    if not success:
        return {"error": "Not found"}
    return {"status": "deleted"}
