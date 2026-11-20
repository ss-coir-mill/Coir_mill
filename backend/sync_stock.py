
import models, database
from sqlalchemy import func

def sync_all_stocks():
    db = database.SessionLocal()
    try:
        products = db.query(models.Product).all()
        for product in products:
            print(f"Syncing {product.name}...")
            
            # 1. Start with 0
            new_stock = 0.0
            
            # 2. Add Production (as finished good)
            production = db.query(func.sum(models.ProductEntry.quantity_primary_produced))\
                .filter(models.ProductEntry.product_id == product.id).scalar() or 0.0
            new_stock += production
            
            # 3. Add Raw Material Purchases (as raw material)
            purchases = db.query(func.sum(models.RawMaterialPurchase.quantity_primary))\
                .filter(models.RawMaterialPurchase.product_id == product.id).scalar() or 0.0
            new_stock += purchases
            
            # 4. Deduct Sales
            sales = db.query(func.sum(models.InvoiceItem.quantity))\
                .filter(models.InvoiceItem.product_id == product.id).scalar() or 0.0
            new_stock -= sales
            
            # 5. Deduct Consumption (as raw material used in production)
            # Find all ratios where THIS product is the raw material
            ratios = db.query(models.RatioConfig).filter(models.RatioConfig.raw_material_product_id == product.id).all()
            for ratio in ratios:
                # Find all production of the finished good that uses this ratio
                consumption = db.query(func.sum(models.ProductEntry.quantity_primary_produced))\
                    .filter(models.ProductEntry.product_id == ratio.product_id).scalar() or 0.0
                new_stock -= (consumption * ratio.raw_material_qty_required)
            
            print(f"  Old: {product.stock_primary} -> New: {new_stock}")
            product.stock_primary = new_stock
            
        db.commit()
        print("Stock synchronization complete!")
    except Exception as e:
        db.rollback()
        print(f"Error during sync: {e}")
    finally:
        db.close()

if __name__ == "__main__":
    sync_all_stocks()
