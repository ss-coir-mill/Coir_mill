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

def _get_matching_ratios(db: Session, product_id: int, company_id: int | None):
    q = db.query(models.RatioConfig).filter(models.RatioConfig.product_id == product_id)
    if company_id is not None:
        q = q.filter((models.RatioConfig.company_id == company_id) | (models.RatioConfig.company_id.is_(None)))
    return q.all()


def _resolve_product_entry_quantities(
    product,
    *,
    unit_type: str,
    quantity_entered: float,
    quantity_primary_produced: float | None,
    quantity_secondary_produced: float | None,
) -> tuple[float, float | None]:
    """Resolves (primary_qty, secondary_qty) honoring product auto_convert ON vs OFF."""
    if not product:
        return float(quantity_entered or 0.0), quantity_secondary_produced

    sec_str = str(getattr(product, "secondary_unit", "") or "").strip()
    has_sec = bool(sec_str) and sec_str.lower() != "none"
    conv = float(getattr(product, "conversion_factor", 1.0) or 1.0)
    if conv <= 0:
        conv = 1.0
    auto_conv = bool(getattr(product, "auto_convert", False))
    entered = float(quantity_entered or 0.0)
    unit_l = str(unit_type or "Primary").strip().lower()

    if auto_conv:
        if unit_l == "secondary" and has_sec:
            qty_primary = round(entered * conv, 4)
            qty_sec = round(entered, 4) if has_sec else None
        else:
            qty_primary = round(entered, 4)
            qty_sec = round(qty_primary / conv, 4) if has_sec else None
        return qty_primary, qty_sec

    # Auto Convert OFF: preserve independent Primary and Secondary quantities without syncing one from the other
    if quantity_primary_produced is not None and (
        quantity_secondary_produced is not None
        or float(quantity_primary_produced) != 0.0
        or unit_l != "secondary"
    ):
        qty_primary = round(float(quantity_primary_produced), 4)
    elif unit_l == "secondary" and has_sec:
        qty_primary = round(entered * conv, 4)
    else:
        qty_primary = round(entered, 4)

    if not has_sec:
        qty_sec = None
    elif quantity_secondary_produced is not None:
        qty_sec = round(float(quantity_secondary_produced), 4)
    elif unit_l == "secondary":
        qty_sec = round(entered, 4)
    else:
        qty_sec = round(qty_primary / conv, 4)
    return qty_primary, qty_sec


def create_product_entry(db: Session, entry: schemas.ProductEntryCreate, company_id: int | None = None):
    from routers.inventory_router import (
        _calc_ratio_consumption_qty,
        _sync_secondary_stock_from_primary,
        sync_product_stock_from_sources,
    )

    entry_data = entry.dict()
    if company_id is not None and "company_id" not in entry_data:
        entry_data["company_id"] = company_id
    # 1. Create entry
    db_entry = models.ProductEntry(**entry_data)
    db.add(db_entry)
    db.flush()

    affected_products = []
    # 2. Update Product Stock
    product = get_product(db, entry.product_id)
    if product:
        qty_primary, qty_sec = _resolve_product_entry_quantities(
            product,
            unit_type=entry.unit_type,
            quantity_entered=entry.quantity_entered,
            quantity_primary_produced=getattr(entry, "quantity_primary_produced", None)
            if "quantity_primary_produced" in entry.model_fields_set
            else None,
            quantity_secondary_produced=getattr(entry, "quantity_secondary_produced", None),
        )
        db_entry.quantity_primary_produced = qty_primary
        db_entry.quantity_secondary_produced = qty_sec
        product.stock_primary = round(float(product.stock_primary or 0.0) + qty_primary, 4)
        _sync_secondary_stock_from_primary(product, delta_primary=qty_primary, delta_secondary=qty_sec)
        affected_products.append(product)

        # 3. Deduct Raw Material based on all matching RatioConfigs
        eff_cid = getattr(db_entry, "company_id", None) or getattr(product, "company_id", None) or company_id
        ratios = _get_matching_ratios(db, product.id, eff_cid)
        for ratio in ratios:
            raw_material_product = get_product(db, ratio.raw_material_product_id)
            if raw_material_product:
                raw_material_needed = _calc_ratio_consumption_qty(db_entry, ratio, product, raw_material_product)
                raw_material_product.stock_primary = round(float(raw_material_product.stock_primary or 0.0) - raw_material_needed, 4)
                _sync_secondary_stock_from_primary(raw_material_product, delta_primary=-raw_material_needed)
                affected_products.append(raw_material_product)

    # 4. Calculate Wages
    employee = get_employee(db, entry.handled_by_employee_id)
    if employee and product:
        if employee.wage_type == "Per Unit":
            amount = db_entry.quantity_primary_produced * employee.wage_rate
            wage_record = models.WageRecord(
                company_id=getattr(db_entry, "company_id", None),
                employee_id=employee.id,
                description=f"Production of {db_entry.quantity_primary_produced} {product.primary_unit} {product.name}",
                amount=amount
            )
            db.add(wage_record)

    db.flush()
    eff_cid = getattr(db_entry, "company_id", None) or company_id
    if eff_cid is not None:
        seen_pids = set()
        for p_item in affected_products:
            if p_item and p_item.id not in seen_pids:
                seen_pids.add(p_item.id)
                sync_product_stock_from_sources(db, eff_cid, p_item, skip_if_manually_adjusted=False)

    db.commit()
    db.refresh(db_entry)
    return db_entry

def update_product_entry(db: Session, entry_id: int, entry_update: schemas.ProductEntryUpdate):
    from routers.inventory_router import (
        _calc_entry_primary_qty,
        _calc_entry_secondary_qty,
        _calc_ratio_consumption_qty,
        _sync_secondary_stock_from_primary,
        sync_product_stock_from_sources,
    )

    db_entry = db.query(models.ProductEntry).filter(models.ProductEntry.id == entry_id).first()
    if not db_entry:
        return None

    affected_products = []
    old_product = get_product(db, db_entry.product_id)
    eff_cid = getattr(db_entry, "company_id", None) or (getattr(old_product, "company_id", None) if old_product else None)
    if old_product:
        old_qty_p = _calc_entry_primary_qty(db_entry, old_product)
        old_qty_s = _calc_entry_secondary_qty(db_entry, old_product)
        old_product.stock_primary = round(float(old_product.stock_primary or 0.0) - old_qty_p, 4)
        _sync_secondary_stock_from_primary(old_product, delta_primary=-old_qty_p, delta_secondary=-old_qty_s)
        affected_products.append(old_product)

        for ratio in _get_matching_ratios(db, old_product.id, eff_cid):
            rm_prod = get_product(db, ratio.raw_material_product_id)
            if rm_prod:
                rm_rev = _calc_ratio_consumption_qty(db_entry, ratio, old_product, rm_prod)
                rm_prod.stock_primary = round(float(rm_prod.stock_primary or 0.0) + rm_rev, 4)
                _sync_secondary_stock_from_primary(rm_prod, delta_primary=rm_rev)
                affected_products.append(rm_prod)

    update_data = entry_update.dict(exclude_unset=True)
    for key, value in update_data.items():
        setattr(db_entry, key, value)

    new_product = get_product(db, db_entry.product_id)
    if new_product:
        new_qty_primary, new_qty_s = _resolve_product_entry_quantities(
            new_product,
            unit_type=db_entry.unit_type,
            quantity_entered=db_entry.quantity_entered,
            quantity_primary_produced=update_data.get("quantity_primary_produced", db_entry.quantity_primary_produced),
            quantity_secondary_produced=update_data.get("quantity_secondary_produced", getattr(db_entry, "quantity_secondary_produced", None)),
        )

        db_entry.quantity_primary_produced = new_qty_primary
        db_entry.quantity_secondary_produced = new_qty_s
        new_product.stock_primary = round(float(new_product.stock_primary or 0.0) + new_qty_primary, 4)
        _sync_secondary_stock_from_primary(new_product, delta_primary=new_qty_primary, delta_secondary=new_qty_s)
        affected_products.append(new_product)

        for ratio in _get_matching_ratios(db, new_product.id, eff_cid):
            rm_prod = get_product(db, ratio.raw_material_product_id)
            if rm_prod:
                rm_need = _calc_ratio_consumption_qty(db_entry, ratio, new_product, rm_prod)
                rm_prod.stock_primary = round(float(rm_prod.stock_primary or 0.0) - rm_need, 4)
                _sync_secondary_stock_from_primary(rm_prod, delta_primary=-rm_need)
                affected_products.append(rm_prod)

    db.flush()
    if eff_cid is not None:
        seen_ids = set()
        for p_item in affected_products:
            if p_item.id not in seen_ids:
                seen_ids.add(p_item.id)
                sync_product_stock_from_sources(db, eff_cid, p_item, skip_if_manually_adjusted=False)

    db.commit()
    db.refresh(db_entry)
    return db_entry

def delete_product_entry(db: Session, entry_id: int):
    from routers.inventory_router import (
        _calc_entry_primary_qty,
        _calc_entry_secondary_qty,
        _calc_ratio_consumption_qty,
        _sync_secondary_stock_from_primary,
        sync_product_stock_from_sources,
    )

    db_entry = db.query(models.ProductEntry).filter(models.ProductEntry.id == entry_id).first()
    if not db_entry:
        return False

    affected_products = []
    product = get_product(db, db_entry.product_id)
    eff_cid = getattr(db_entry, "company_id", None) or (getattr(product, "company_id", None) if product else None)
    if product:
        old_qty_p = _calc_entry_primary_qty(db_entry, product)
        old_qty_s = _calc_entry_secondary_qty(db_entry, product)
        product.stock_primary = round(float(product.stock_primary or 0.0) - old_qty_p, 4)
        _sync_secondary_stock_from_primary(product, delta_primary=-old_qty_p, delta_secondary=-old_qty_s)
        affected_products.append(product)

        for ratio in _get_matching_ratios(db, product.id, eff_cid):
            raw_material_product = get_product(db, ratio.raw_material_product_id)
            if raw_material_product:
                rm_rev = _calc_ratio_consumption_qty(db_entry, ratio, product, raw_material_product)
                raw_material_product.stock_primary = round(float(raw_material_product.stock_primary or 0.0) + rm_rev, 4)
                _sync_secondary_stock_from_primary(raw_material_product, delta_primary=rm_rev)
                affected_products.append(raw_material_product)

    db.delete(db_entry)
    db.flush()
    if eff_cid is not None:
        seen_ids = set()
        for p_item in affected_products:
            if p_item.id not in seen_ids:
                seen_ids.add(p_item.id)
                sync_product_stock_from_sources(db, eff_cid, p_item, skip_if_manually_adjusted=False)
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
    from routers.inventory_router import _sync_secondary_stock_from_primary, sync_product_stock_from_sources
    req_pids = {item.product_id for item in invoice.items if getattr(item, "product_id", None)}
    req_sids = {getattr(item, "sub_type_id", None) for item in invoice.items if getattr(item, "sub_type_id", None)}
    prods_map = {
        p.id: p for p in db.query(models.Product).filter(models.Product.id.in_(req_pids)).all()
    } if req_pids else {}
    subs_map = {
        s.id: s for s in db.query(models.ProductSubType).filter(models.ProductSubType.id.in_(req_sids)).all()
    } if req_sids else {}
    affected_products_by_id = {}

    for item in invoice.items:
        product = prods_map.get(item.product_id)
        resolved = _resolve_invoice_item_values(item, product)
        computed_total += resolved["amount"]
        sub_id = getattr(item, "sub_type_id", None)
        sub_name = getattr(item, "sub_type_name", None)
        if sub_id and not sub_name:
            sub_obj = subs_map.get(sub_id)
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
            qty_p = float(resolved["quantity"] or 0.0)
            qty_s = resolved["secondary_quantity"]
            product.stock_primary = round(float(product.stock_primary or 0.0) - qty_p, 4)
            _sync_secondary_stock_from_primary(
                product,
                delta_primary=-qty_p,
                delta_secondary=(-float(qty_s) if (not getattr(product, "auto_convert", False) and qty_s is not None) else None),
            )
            affected_products_by_id[product.id] = product

    if affected_products_by_id:
        db.flush()
        for prod_obj in affected_products_by_id.values():
            eff_cid = company_id or getattr(prod_obj, "company_id", None)
            if eff_cid is not None:
                sync_product_stock_from_sources(db, eff_cid, prod_obj, skip_if_manually_adjusted=False)

    if float(db_invoice.total_amount or 0.0) <= 0.0 and computed_total > 0.0:
        db_invoice.total_amount = round(computed_total, 2)

    db.commit()
    db.refresh(db_invoice)
    return db_invoice

def update_invoice(
    db: Session,
    invoice_id: int,
    invoice_update: schemas.InvoiceCreate,
    *,
    preserve_payments: bool = False,
    commit: bool = True,
):
    db_invoice = db.query(models.Invoice).filter(models.Invoice.id == invoice_id).first()
    if not db_invoice:
        return None
    
    from routers.inventory_router import _sync_secondary_stock_from_primary, sync_product_stock_from_sources

    affected_products = []
    # 1. Reverse old stock deductions
    for item in db_invoice.items:
        product = get_product(db, item.product_id)
        if product:
            rev_p = _calc_invoice_item_primary_qty(item, product)
            rev_s = getattr(item, "secondary_quantity", None)
            product.stock_primary = round(float(product.stock_primary or 0.0) + rev_p, 4)
            _sync_secondary_stock_from_primary(
                product,
                delta_primary=rev_p,
                delta_secondary=(float(rev_s) if (not getattr(product, "auto_convert", False) and rev_s is not None) else None),
            )
            affected_products.append(product)
    
    # 2. Delete old items
    db.query(models.InvoiceItem).filter(models.InvoiceItem.invoice_id == invoice_id).delete()
    
    # 3. Update main invoice
    db_invoice.client_id = invoice_update.client_id
    db_invoice.total_amount = invoice_update.total_amount
    db_invoice.additional_notes = invoice_update.additional_notes
    raw_date = getattr(invoice_update, "date", None)
    if raw_date is not None:
        if isinstance(raw_date, datetime):
            db_invoice.date = raw_date
        else:
            date_txt = str(raw_date).strip()
            if date_txt:
                try:
                    db_invoice.date = datetime.fromisoformat(date_txt.replace("Z", "+00:00")).replace(tzinfo=None)
                except ValueError:
                    try:
                        db_invoice.date = datetime.strptime(date_txt[:10], "%Y-%m-%d")
                    except ValueError:
                        pass
    if not preserve_payments:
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
            qty_p = float(resolved["quantity"] or 0.0)
            qty_s = resolved["secondary_quantity"]
            product.stock_primary = round(float(product.stock_primary or 0.0) - qty_p, 4)
            _sync_secondary_stock_from_primary(
                product,
                delta_primary=-qty_p,
                delta_secondary=(-float(qty_s) if (not getattr(product, "auto_convert", False) and qty_s is not None) else None),
            )
            affected_products.append(product)

    eff_cid = getattr(db_invoice, "company_id", None)
    if eff_cid is not None:
        db.flush()
        seen_pids = set()
        for p_item in affected_products:
            if p_item.id not in seen_pids:
                seen_pids.add(p_item.id)
                sync_product_stock_from_sources(db, eff_cid, p_item, skip_if_manually_adjusted=False)

    if float(db_invoice.total_amount or 0.0) <= 0.0 and computed_total > 0.0:
        db_invoice.total_amount = round(computed_total, 2)
            
    if commit:
        db.commit()
    else:
        db.flush()
    db.refresh(db_invoice)
    return db_invoice

def delete_invoice(db: Session, invoice_id: int):
    db_invoice = db.query(models.Invoice).filter(models.Invoice.id == invoice_id).first()
    if not db_invoice:
        return False
    
    from routers.inventory_router import _sync_secondary_stock_from_primary, sync_product_stock_from_sources

    affected_products = []
    # Reverse stock deductions
    for item in db_invoice.items:
        product = get_product(db, item.product_id)
        if product:
            rev_p = _calc_invoice_item_primary_qty(item, product)
            rev_s = getattr(item, "secondary_quantity", None)
            product.stock_primary = round(float(product.stock_primary or 0.0) + rev_p, 4)
            _sync_secondary_stock_from_primary(
                product,
                delta_primary=rev_p,
                delta_secondary=(float(rev_s) if (not getattr(product, "auto_convert", False) and rev_s is not None) else None),
            )
            affected_products.append(product)
            
    from services.ledger_cascade_service import delete_linked_ledger_transactions

    delete_linked_ledger_transactions(
        db,
        db_invoice.company_id,
        source_modules=("SALES",),
        record_ids=[invoice_id],
        module_names=("Sales",),
    )

    eff_cid = db_invoice.company_id
    db.delete(db_invoice)
    db.flush()
    if eff_cid is not None:
        seen_pids = set()
        for p_item in affected_products:
            if p_item.id not in seen_pids:
                seen_pids.add(p_item.id)
                sync_product_stock_from_sources(db, eff_cid, p_item, skip_if_manually_adjusted=False)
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

