from sqlalchemy.orm import Session
import models, schemas
from datetime import datetime

# --- Employee ---
def get_employee(db: Session, employee_id: int):
    return db.query(models.Employee).filter(models.Employee.id == employee_id).first()

# --- Products ---
def get_product(db: Session, product_id: int):
    return db.query(models.Product).filter(models.Product.id == product_id).first()

def get_product_by_name(db: Session, name: str):
    return db.query(models.Product).filter(models.Product.name == name).first()

# --- Core Business Logic ---

def create_product_entry(db: Session, entry: schemas.ProductEntryCreate):
    # 1. Create entry
    db_entry = models.ProductEntry(**entry.dict())
    db.add(db_entry)
    
    # 2. Update Product Stock
    product = get_product(db, entry.product_id)
    if product:
        # Calculate primary produced based on selected unit
        qty_primary = entry.quantity_entered
        if entry.unit_type == "Secondary":
            qty_primary = entry.quantity_entered * product.conversion_factor
        
        db_entry.quantity_primary_produced = qty_primary
        product.stock_primary += qty_primary
    
    # 3. Deduct Raw Material based on Ratio
    if product:
        ratio = db.query(models.RatioConfig).filter(
            models.RatioConfig.product_id == product.id
        ).first()
        
        if ratio:
            # e.g., 1 KG brown fiber needs 1.5 Coconut husks
            raw_material_needed = db_entry.quantity_primary_produced * ratio.raw_material_qty_required
            
            # Update the main Product stock for the raw material
            raw_material_product = get_product(db, ratio.raw_material_product_id)
            if raw_material_product:
                raw_material_product.stock_primary -= raw_material_needed
    
    # 4. Calculate Wages
    employee = get_employee(db, entry.handled_by_employee_id)
    if employee and product:
        # Check wage type
        if employee.wage_type == "Per Unit":
            # wage_rate is per primary unit produced
            amount = entry.quantity_primary_produced * employee.wage_rate
            wage_record = models.WageRecord(
                employee_id=employee.id,
                description=f"Production of {entry.quantity_primary_produced} {product.primary_unit} {product.name}",
                amount=amount
            )
            db.add(wage_record)

    db.commit()
    db.refresh(db_entry)
    return db_entry

def update_product_entry(db: Session, entry_id: int, entry_update: schemas.ProductEntryUpdate):
    db_entry = db.query(models.ProductEntry).filter(models.ProductEntry.id == entry_id).first()
    if not db_entry:
        return None
    
    product = get_product(db, db_entry.product_id)
    if product:
        # Reverse old quantity and old consumption
        product.stock_primary -= db_entry.quantity_primary_produced
        
        # Reverse consumption
        ratio = db.query(models.RatioConfig).filter(models.RatioConfig.product_id == product.id).first()
        if ratio:
            raw_material_product = get_product(db, ratio.raw_material_product_id)
            if raw_material_product:
                raw_material_product.stock_primary += (db_entry.quantity_primary_produced * ratio.raw_material_qty_required)
        
        # Apply new update to db_entry temporarily to calculate new qty
        update_data = entry_update.dict(exclude_unset=True)
        for key, value in update_data.items():
            setattr(db_entry, key, value)
            
        # Re-calculate primary produced
        new_qty_primary = db_entry.quantity_entered
        if db_entry.unit_type == "Secondary":
            new_qty_primary = db_entry.quantity_entered * product.conversion_factor
            
        db_entry.quantity_primary_produced = new_qty_primary
        product.stock_primary += new_qty_primary
        
        # Re-apply consumption
        if ratio and raw_material_product:
            raw_material_product.stock_primary -= (new_qty_primary * ratio.raw_material_qty_required)
    
    db.commit()
    db.refresh(db_entry)
    return db_entry

def delete_product_entry(db: Session, entry_id: int):
    db_entry = db.query(models.ProductEntry).filter(models.ProductEntry.id == entry_id).first()
    if not db_entry:
        return False
    
    product = get_product(db, db_entry.product_id)
    if product:
        # Reverse stock
        product.stock_primary -= db_entry.quantity_primary_produced
        
        # Reverse consumption
        ratio = db.query(models.RatioConfig).filter(models.RatioConfig.product_id == product.id).first()
        if ratio:
            raw_material_product = get_product(db, ratio.raw_material_product_id)
            if raw_material_product:
                raw_material_product.stock_primary += (db_entry.quantity_primary_produced * ratio.raw_material_qty_required)
        
    db.delete(db_entry)
    db.commit()
    return True

# --- Invoices ---
def create_invoice(db: Session, invoice: schemas.InvoiceCreate):
    db_invoice = models.Invoice(client_id=invoice.client_id, total_amount=invoice.total_amount, additional_notes=invoice.additional_notes)
    db.add(db_invoice)
    db.commit()
    db.refresh(db_invoice)
    
    for item in invoice.items:
        db_item = models.InvoiceItem(
            invoice_id=db_invoice.id,
            product_id=item.product_id,
            quantity=item.quantity,
            unit_type=item.unit_type,
            price_per_unit=item.price_per_unit,
            amount=item.amount,
            secondary_unit=item.secondary_unit,
            secondary_quantity=item.secondary_quantity,
            secondary_price_per_unit=item.secondary_price_per_unit
        )
        db.add(db_item)
        
        # Deduct from product inventory
        product = get_product(db, item.product_id)
        if product:
            qty_primary = item.quantity
            # If unit_type is the secondary unit, convert to primary
            if item.unit_type == product.secondary_unit:
                qty_primary = item.quantity * product.conversion_factor
            product.stock_primary -= qty_primary
            
    db.commit()
    db.refresh(db_invoice)
    return db_invoice

def update_invoice(db: Session, invoice_id: int, invoice_update: schemas.InvoiceCreate):
    db_invoice = db.query(models.Invoice).filter(models.Invoice.id == invoice_id).first()
    if not db_invoice:
        return None
    
    # 1. Reverse old stock deductions
    for item in db_invoice.items:
        product = get_product(db, item.product_id)
        if product:
            qty_primary = item.quantity
            if item.unit_type == product.secondary_unit:
                qty_primary = item.quantity * product.conversion_factor
            product.stock_primary += qty_primary
    
    # 2. Delete old items
    db.query(models.InvoiceItem).filter(models.InvoiceItem.invoice_id == invoice_id).delete()
    
    # 3. Update main invoice
    db_invoice.client_id = invoice_update.client_id
    db_invoice.total_amount = invoice_update.total_amount
    db_invoice.additional_notes = invoice_update.additional_notes
    
    # 4. Add new items and apply stock deductions
    for item in invoice_update.items:
        db_item = models.InvoiceItem(
            invoice_id=db_invoice.id,
            product_id=item.product_id,
            quantity=item.quantity,
            unit_type=item.unit_type,
            price_per_unit=item.price_per_unit,
            amount=item.amount
        )
        db.add(db_item)
        
        product = get_product(db, item.product_id)
        if product:
            qty_primary = item.quantity
            if item.unit_type == product.secondary_unit:
                qty_primary = item.quantity * product.conversion_factor
            product.stock_primary -= qty_primary
            
    db.commit()
    db.refresh(db_invoice)
    return db_invoice

def delete_invoice(db: Session, invoice_id: int):
    db_invoice = db.query(models.Invoice).filter(models.Invoice.id == invoice_id).first()
    if not db_invoice:
        return False
    
    # Reverse stock deductions
    for item in db_invoice.items:
        product = get_product(db, item.product_id)
        if product:
            qty_primary = item.quantity
            if item.unit_type == product.secondary_unit:
                qty_primary = item.quantity * product.conversion_factor
            product.stock_primary += qty_primary
            
    db.delete(db_invoice)
    db.commit()
    return True

# --- Clients ---
def update_client(db: Session, client_id: int, client_update: schemas.ClientCreate):
    db_client = db.query(models.Client).filter(models.Client.id == client_id).first()
    if not db_client:
        return None
    for key, value in client_update.dict().items():
        setattr(db_client, key, value)
    db.commit()
    db.refresh(db_client)
    return db_client

def delete_client(db: Session, client_id: int):
    db_client = db.query(models.Client).filter(models.Client.id == client_id).first()
    if not db_client:
        return False
    db.delete(db_client)
    db.commit()
    return True

