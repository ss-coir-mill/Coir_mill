from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
import models

# This script fills defaults for existing records after schema changes
# price_per_unit: 0.0
# date: now (if null)
# vendor_id: None (handled by schemas as Optional)

engine = create_engine("sqlite:///sql_app.db")
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
db = SessionLocal()

try:
    # 1. Raw Materials
    purchases = db.query(models.RawMaterialPurchase).all()
    for p in purchases:
        if p.price_per_unit is None:
            p.price_per_unit = 0.0
        if p.date is None:
            from datetime import datetime
            p.date = datetime.now()
    
    # 2. Products (ensure stock is initialized)
    products = db.query(models.Product).all()
    for prod in products:
        if prod.stock_primary is None:
            prod.stock_primary = 0.0
            
    db.commit()
    print("Migration complete: Null values updated with defaults.")
finally:
    db.close()
