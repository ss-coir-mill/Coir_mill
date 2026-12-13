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
def _resolve_invoice_item_values(item, product):
    """Resolves primary/secondary quantities, unit prices, and line amount consistently.
    When product.auto_convert is False (OFF), preserves manually entered Primary and Secondary
    quantities independently without auto-calculating or overwriting one from the other.
    """
    conv = float(getattr(product, "conversion_factor", 1.0) or 1.0) if product else 1.0
    if conv <= 0:
        conv = 1.0
    auto_convert = bool(getattr(product, "auto_convert", False)) if product else True
    sec_unit_prod = str(getattr(product, "secondary_unit", "") or "").strip() if product else ""
    sec_unit = str(getattr(item, "secondary_unit", None) or sec_unit_prod or "").strip() or None
    if sec_unit and sec_unit.lower() == "none":
        sec_unit = None

    qty = float(getattr(item, "quantity", 0.0) or 0.0)
    sec_qty = getattr(item, "secondary_quantity", None)
    sec_qty_f = float(sec_qty) if sec_qty is not None else None

    if auto_convert:
        if qty == 0.0 and sec_qty_f is not None and sec_qty_f > 0:
            qty = round(sec_qty_f * conv, 4)
        elif product and getattr(item, "unit_type", None) and product.secondary_unit and item.unit_type == product.secondary_unit:
            if sec_qty_f is None:
                sec_qty_f = round(qty, 4)
            qty = round(qty * conv, 4)
        elif sec_unit and sec_qty_f is None and conv > 0:
            sec_qty_f = round(qty / conv, 4)
    else:
        qty = round(qty, 4)
        if sec_qty_f is not None:
            sec_qty_f = round(sec_qty_f, 4)

    pri_price = float(getattr(item, "price_per_unit", 0.0) or 0.0)
    sec_price = getattr(item, "secondary_price_per_unit", None)
    sec_price_f = float(sec_price) if sec_price is not None else None

    if auto_convert:
        if pri_price == 0.0 and sec_price_f is not None and sec_price_f > 0 and conv > 0:
            pri_price = round(sec_price_f / conv, 4)
        elif sec_unit and sec_price_f is None and conv > 0:
            sec_price_f = round(pri_price * conv, 4)

    amount = float(getattr(item, "amount", 0.0) or 0.0)
    if amount <= 0.0:
        if pri_price > 0 and qty > 0:
            amount = round(qty * pri_price, 2)
        elif sec_qty_f is not None and sec_price_f is not None and sec_qty_f > 0 and sec_price_f > 0:
            amount = round(sec_qty_f * sec_price_f, 2)

    unit_type = getattr(item, "unit_type", None)
    if product and product.primary_unit and (not unit_type or (auto_convert and unit_type == product.secondary_unit)):
        unit_type = product.primary_unit

    return {
        "quantity": qty,
        "unit_type": unit_type or "Primary",
        "price_per_unit": pri_price,
        "amount": amount,
        "secondary_unit": sec_unit,
        "secondary_quantity": sec_qty_f,
        "secondary_price_per_unit": sec_price_f,
    }


def _calc_invoice_item_primary_qty(item, product) -> float:
    """Computes primary-unit stock quantity for deducting or reversing an InvoiceItem."""
    if not product:
        return float(getattr(item, "quantity", 0.0) or 0.0)
    conv = float(getattr(product, "conversion_factor", 1.0) or 1.0)
    if conv <= 0:
        conv = 1.0
    qty = float(getattr(item, "quantity", 0.0) or 0.0)
    sec_qty = float(getattr(item, "secondary_quantity", 0.0) or 0.0)
    if not getattr(product, "auto_convert", False):
        return qty
    if qty == 0.0 and sec_qty > 0.0:
        return sec_qty * conv
    if getattr(item, "unit_type", None) == getattr(product, "secondary_unit", None) and product.secondary_unit:
        return qty * conv
    return qty


def create_invoice(db: Session, invoice: schemas.InvoiceCreate, company_id: int | None = None):
    db_invoice = models.Invoice(
        company_id=company_id,
        client_id=invoice.client_id,
        total_amount=invoice.total_amount,
        additional_notes=invoice.additional_notes,
    )
    db.add(db_invoice)
    db.commit()
    db.refresh(db_invoice)

    computed_total = 0.0
    for item in invoice.items:
        product = get_product(db, item.product_id)
        resolved = _resolve_invoice_item_values(item, product)
        computed_total += resolved["amount"]
        sub_id = getattr(item, "sub_type_id", None)
        sub_name = getattr(item, "sub_type_name", None)
        if sub_id and not sub_name:
            sub_obj = db.query(models.ProductSubType).filter(models.ProductSubType.id == sub_id).first()
            if sub_obj:
                sub_name = sub_obj.name
        db_item = models.InvoiceItem(
            company_id=company_id,
            invoice_id=db_invoice.id,
            product_id=item.product_id,
            sub_type_id=sub_id,
            sub_type_name=sub_name,
            quantity=resolved["quantity"],
            unit_type=resolved["unit_type"],
            price_per_unit=resolved["price_per_unit"],
            amount=resolved["amount"],
            secondary_unit=resolved["secondary_unit"],
            secondary_quantity=resolved["secondary_quantity"],
            secondary_price_per_unit=resolved["secondary_price_per_unit"],
        )
        db.add(db_item)

        if product:
            product.stock_primary -= resolved["quantity"]

    if float(db_invoice.total_amount or 0.0) <= 0.0 and computed_total > 0.0:
        db_invoice.total_amount = round(computed_total, 2)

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
            product.stock_primary += _calc_invoice_item_primary_qty(item, product)
    
    # 2. Delete old items
    db.query(models.InvoiceItem).filter(models.InvoiceItem.invoice_id == invoice_id).delete()
    
    # 3. Update main invoice
    db_invoice.client_id = invoice_update.client_id
    db_invoice.total_amount = invoice_update.total_amount
    db_invoice.additional_notes = invoice_update.additional_notes
    if getattr(invoice_update, "paid_amount", None) is not None:
        db_invoice.paid_amount = invoice_update.paid_amount
    if getattr(invoice_update, "discount", None) is not None:
        db_invoice.discount = invoice_update.discount
    if getattr(invoice_update, "payment_status", None) is not None:
        db_invoice.payment_status = invoice_update.payment_status
    if getattr(invoice_update, "payment_date", None) is not None:
        db_invoice.payment_date = invoice_update.payment_date
    if getattr(invoice_update, "payment_account", None) is not None:
        db_invoice.payment_account = invoice_update.payment_account
    
    # 4. Add new items and apply stock deductions
    computed_total = 0.0
    for item in invoice_update.items:
        product = get_product(db, item.product_id)
        resolved = _resolve_invoice_item_values(item, product)
        computed_total += resolved["amount"]
        sub_id = getattr(item, "sub_type_id", None)
        sub_name = getattr(item, "sub_type_name", None)
        if sub_id and not sub_name:
            sub_obj = db.query(models.ProductSubType).filter(models.ProductSubType.id == sub_id).first()
            if sub_obj:
                sub_name = sub_obj.name
        db_item = models.InvoiceItem(
            company_id=db_invoice.company_id,
            invoice_id=db_invoice.id,
            product_id=item.product_id,
            sub_type_id=sub_id,
            sub_type_name=sub_name,
            quantity=resolved["quantity"],
            unit_type=resolved["unit_type"],
            price_per_unit=resolved["price_per_unit"],
            amount=resolved["amount"],
            secondary_unit=resolved["secondary_unit"],
            secondary_quantity=resolved["secondary_quantity"],
            secondary_price_per_unit=resolved["secondary_price_per_unit"],
        )
        db.add(db_item)
        
        if product:
            product.stock_primary -= resolved["quantity"]

    if float(db_invoice.total_amount or 0.0) <= 0.0 and computed_total > 0.0:
        db_invoice.total_amount = round(computed_total, 2)
            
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
            product.stock_primary += _calc_invoice_item_primary_qty(item, product)
            
    from services.ledger_cascade_service import delete_linked_ledger_transactions

    delete_linked_ledger_transactions(
        db,
        db_invoice.company_id,
        source_modules=("SALES",),
        record_ids=[invoice_id],
        module_names=("Sales",),
    )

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

