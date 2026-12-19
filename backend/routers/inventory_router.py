from fastapi import APIRouter, Depends, Header, HTTPException, Body
from sqlalchemy.orm import Session, joinedload
from sqlalchemy.exc import IntegrityError
from sqlalchemy import func, inspect
from datetime import datetime
from typing import Optional
import json
import math
import models, schemas, crud, auth
from tenant_db_manager import get_tenant_db, get_registry_db
from rbac import require_permission, RBACService
from services.lock_manager import LockManager
from services.tenant_guard import TenantGuard
from services.ledger_cascade_service import (
    delete_linked_ledger_transactions,
    upsert_linked_ledger_transaction,
)
from services.governance_guard import (
    VerificationLockGuard,
    GovernanceAuditHook,
    IdempotencyGuard
)

router = APIRouter(prefix="/inventory", tags=["inventory"])

def _require_product_permission(db: Session, reg_db: Session, user: models.User, company_id: int, action: str):
    """Checks granular product catalog permissions with fallback to inventory.*."""
    if RBACService.is_read_only_user(reg_db, user, company_id) and action not in ("read", "view"):
        raise HTTPException(status_code=403, detail="Read-only access: product modifications are not permitted.")
    checks = [
        ("inventory.products", action),
        ("inventory.products", "manage"),
        ("inventory.items", "manage"),
        ("inventory", action),
        ("inventory", "manage"),
    ]
    if action in ("read", "view"):
        checks.extend([("inventory.stock", "view"), ("inventory.valuation", "view"), ("inventory", "view")])
    if action == "update":
        checks.append(("inventory.products", "edit"))
        checks.append(("inventory", "edit"))
    for mod, act in checks:
        if RBACService.has_permission(reg_db, user, company_id, mod, act):
            return
    raise HTTPException(status_code=403, detail=f"Access Denied: Requires product {action} permission.")

# --- Products Lookup ---
def _validate_product_subtype(db: Session, type_id: Optional[int], sub_type_id: Optional[int]) -> Optional[models.ProductSubType]:
    if sub_type_id is None:
        return None
    sub = db.query(models.ProductSubType).filter(models.ProductSubType.id == sub_type_id).first()
    if not sub:
        raise HTTPException(status_code=400, detail="Selected Product Sub-Type not found.")
    if type_id is not None and int(sub.product_type_id) != int(type_id):
        raise HTTPException(status_code=400, detail="Selected Sub-Type does not belong to the chosen Product Type.")
    return sub


@router.post("/products", response_model=schemas.Product)
def create_product(
    product: schemas.ProductCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_product_permission(db, reg_db, current_user, company_id, "create")
    _validate_product_subtype(db, product.type_id, getattr(product, "sub_type_id", None))
    db_product = models.Product(company_id=company_id, **product.dict())
    if float(getattr(db_product, "opening_stock_primary", 0.0) or 0.0) > 0 and float(db_product.stock_primary or 0.0) == 0.0:
        db_product.stock_primary = float(db_product.opening_stock_primary)
    _sync_secondary_stock_from_primary(db_product, delta_primary=0.0)
    db.add(db_product)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"Product '{product.name}' already exists for this company.")
    db.refresh(db_product)
    # Re-fetch with relationships
    return db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None))
    ).options(
        joinedload(models.Product.product_type),
        joinedload(models.Product.sub_type),
    ).filter(models.Product.id == db_product.id).first()

@router.get("/products", response_model=list[schemas.Product])
def get_products(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_product_permission(db, reg_db, current_user, company_id, "read")
    return db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None))
    ).options(
        joinedload(models.Product.product_type),
        joinedload(models.Product.sub_type),
    ).all()

@router.get("/stock_at_date", response_model=list[schemas.Product])
def get_stock_at_date(
    target_date: datetime,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_product_permission(db, reg_db, current_user, company_id, "read")
    comp_filter = lambda col: (col == company_id) | (col.is_(None))
    products = db.query(models.Product).filter(
        comp_filter(models.Product.company_id)
    ).options(
        joinedload(models.Product.product_type),
        joinedload(models.Product.sub_type),
    ).all()
    prod_map = {p.id: p for p in products}
    ratios_by_rm: dict[int, list] = {}
    for ratio in db.query(models.RatioConfig).filter(comp_filter(models.RatioConfig.company_id)).all():
        ratios_by_rm.setdefault(ratio.raw_material_product_id, []).append(ratio)

    result = []
    for product in products:
        # 1. Production increases (finished goods) after date
        prod_entries_after = (
            db.query(models.ProductEntry)
            .filter(
                comp_filter(models.ProductEntry.company_id),
                models.ProductEntry.product_id == product.id,
                models.ProductEntry.date > target_date,
            )
            .all()
        )
        production_after = 0.0
        for pe in prod_entries_after:
            production_after += _calc_entry_primary_qty(pe, product)

        # 2. Purchases increases (raw materials) after date
        pur_after = (
            db.query(models.RawMaterialPurchase)
            .filter(
                comp_filter(models.RawMaterialPurchase.company_id),
                models.RawMaterialPurchase.product_id == product.id,
                models.RawMaterialPurchase.date > target_date,
            )
            .all()
        )
        purchases_after = 0.0
        for pur in pur_after:
            qp, _ = _calc_purchase_primary_and_secondary(pur, product)
            purchases_after += qp

        # 3. Sales decreases (finished goods) after date
        inv_items_after = (
            db.query(models.InvoiceItem, models.Invoice)
            .join(models.Invoice, models.InvoiceItem.invoice_id == models.Invoice.id)
            .filter(
                comp_filter(models.Invoice.company_id),
                models.InvoiceItem.product_id == product.id,
                models.Invoice.date > target_date,
            )
            .all()
        )
        sales_after = 0.0
        for item, inv in inv_items_after:
            if not _is_active_sales_invoice(inv):
                continue
            sales_after += _calc_invoice_item_primary_qty(item, product)

        # 4. Consumption decreases (raw materials) after date
        consumption_after = 0.0
        for ratio in ratios_by_rm.get(product.id, []):
            fg_entries = (
                db.query(models.ProductEntry)
                .filter(
                    comp_filter(models.ProductEntry.company_id),
                    models.ProductEntry.product_id == ratio.product_id,
                    models.ProductEntry.date > target_date,
                )
                .all()
            )
            fg_prod = prod_map.get(ratio.product_id)
            for fg_entry in fg_entries:
                consumption_after += _calc_ratio_consumption_qty(fg_entry, ratio, fg_prod, product)

        # 5. Manual RM adjustments/consumptions after date
        manual_rm_net_after = 0.0
        manual_rm_after = (
            db.query(models.InventoryLedger)
            .filter(
                comp_filter(models.InventoryLedger.company_id),
                models.InventoryLedger.item_id == product.id,
                models.InventoryLedger.item_type == "Product",
                models.InventoryLedger.date > target_date,
            )
            .all()
        )
        for lr in manual_rm_after:
            if "manual rm" in str(lr.source_module or "").lower():
                q = float(lr.quantity or 0.0)
                manual_rm_net_after += q if lr.transaction_type == "StockIn" else -q

        # Historical Stock = Current Stock - (Increases After) + (Decreases After)
        stock_at_date = round(
            float(product.stock_primary or 0.0)
            - (production_after + purchases_after)
            + (sales_after + consumption_after)
            - manual_rm_net_after,
            4,
        )
        conv = float(getattr(product, "conversion_factor", 1.0) or 1.0)
        sec_at_date = (
            round(stock_at_date / conv, 4)
            if (_has_secondary_unit(product) and conv > 0)
            else None
        )

        prod_dict = {
            "id": product.id,
            "name": product.name,
            "type_id": product.type_id,
            "sub_type_id": getattr(product, "sub_type_id", None),
            "primary_unit": product.primary_unit,
            "secondary_unit": product.secondary_unit,
            "conversion_factor": product.conversion_factor,
            "auto_convert": bool(getattr(product, "auto_convert", False)),
            "opening_stock_primary": round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4),
            "opening_stock_secondary": getattr(product, "opening_stock_secondary", None),
            "stock_primary": stock_at_date,
            "stock_secondary": sec_at_date,
            "product_type": {"id": product.product_type.id, "name": product.product_type.name} if product.product_type else None,
            "sub_type": {"id": product.sub_type.id, "name": product.sub_type.name} if getattr(product, "sub_type", None) else None,
        }
        result.append(prod_dict)

    return result


@router.post("/stock/delta")
def apply_stock_delta(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Atomically applies a stock delta to a product for authorized inventory, purchase, production, or sales operations."""
    if RBACService.is_read_only_user(reg_db, current_user, company_id):
        raise HTTPException(status_code=403, detail="Read-only access: stock updates are not permitted.")

    source_module = str(payload.get("source_module") or "").lower().strip()
    allowed_checks = [
        ("inventory", "manage"),
        ("inventory", "update"),
        ("inventory.adjustments", "create"),
        ("inventory.products", "edit"),
        ("inventory.products", "manage"),
    ]
    if "purchase" in source_module:
        allowed_checks.extend([("purchases.orders", "create"), ("purchases.orders", "edit"), ("purchases.orders", "cancel"), ("purchases", "create"), ("purchases", "update"), ("purchases", "delete")])
    elif "production" in source_module:
        allowed_checks.extend([("production.logs", "create"), ("production.logs", "edit"), ("production.logs", "delete"), ("production", "create"), ("production", "update"), ("production", "delete")])
    elif "sales" in source_module or "invoice" in source_module:
        allowed_checks.extend([("sales.invoices", "create"), ("sales.invoices", "edit"), ("sales.invoices", "cancel"), ("sales", "create"), ("sales", "update"), ("sales", "delete")])
    else:
        allowed_checks.extend([
            ("purchases.orders", "create"), ("purchases.orders", "edit"), ("purchases.orders", "cancel"),
            ("production.logs", "create"), ("production.logs", "edit"), ("production.logs", "delete"),
            ("sales.invoices", "create"), ("sales.invoices", "edit"), ("sales.invoices", "cancel"),
        ])

    if not any(RBACService.has_permission(reg_db, current_user, company_id, mod, act) for mod, act in allowed_checks):
        raise HTTPException(status_code=403, detail="Access Denied: Insufficient permissions to update product stock.")

    product_id = payload.get("product_id")
    delta = float(payload.get("delta") or 0.0)
    if not product_id:
        raise HTTPException(status_code=400, detail="Missing 'product_id'.")

    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == int(product_id)
    ).first()
    if not product:
        raise HTTPException(status_code=404, detail="Product not found.")

    # Idempotency guard: if the product is NOT locked by a manual Inventory Adjustment,
    # recompute stock directly from Opening Balance + Purchases + Production - RM Consumption - Sales
    # so sync-router hooks and client delta calls never double-count the same bill/entry.
    _stock_map, _sec_map, adjusted_pids = _compute_company_stock_breakdown(
        db, getattr(product, "company_id", None) or company_id, {product.id: product}
    )
    if product.id not in adjusted_pids:
        sync_product_stock_from_sources(db, company_id, product, skip_if_manually_adjusted=True)
    else:
        product.stock_primary = round(float(product.stock_primary or 0.0) + delta, 4)
        delta_sec_raw = payload.get("delta_secondary")
        delta_sec = float(delta_sec_raw) if delta_sec_raw is not None else None
        _sync_secondary_stock_from_primary(product, delta_primary=delta, delta_secondary=delta_sec)
    db.commit()
    db.refresh(product)
    return {
        "id": product.id,
        "stock_primary": product.stock_primary,
        "stock_secondary": getattr(product, "stock_secondary", None),
    }


def _has_secondary_unit(product: models.Product) -> bool:
    """Returns True when the product defines a valid non-'None' secondary unit."""
    sec = str(getattr(product, "secondary_unit", "") or "").strip()
    return bool(sec) and sec.lower() != "none"


def _parse_non_negative_stock_qty(raw_value, field_name: str) -> Optional[float]:
    """Parses a finite, non-negative stock quantity or raises HTTP 400."""
    if raw_value is None:
        return None
    if isinstance(raw_value, bool):
        raise HTTPException(status_code=400, detail=f"Invalid '{field_name}': must be a number.")
    try:
        val = float(raw_value)
    except (TypeError, ValueError):
        raise HTTPException(status_code=400, detail=f"Invalid '{field_name}': must be numeric.")
    if not math.isfinite(val):
        raise HTTPException(status_code=400, detail=f"Invalid '{field_name}': must be finite.")
    if val < 0:
        raise HTTPException(status_code=400, detail="Stock quantity cannot be negative.")
    return val


def _resolve_adjusted_stock_quantities(product: models.Product, payload: dict):
    """Validates and resolves primary/secondary quantities using product conversion_factor."""
    has_secondary = _has_secondary_unit(product)
    raw_conv = getattr(product, "conversion_factor", None)
    conv_factor = float(raw_conv) if raw_conv is not None else 0.0

    new_primary = _parse_non_negative_stock_qty(payload.get("new_stock_primary"), "new_stock_primary")
    new_secondary = _parse_non_negative_stock_qty(payload.get("new_stock_secondary"), "new_stock_secondary")
    if new_primary is None and new_secondary is None:
        raise HTTPException(status_code=400, detail="Missing 'new_stock_primary' or 'new_stock_secondary'.")

    allow_independent = bool(payload.get("allow_independent_secondary")) or (
        not bool(getattr(product, "auto_convert", False))
        and (
            payload.get("opening_stock_primary") is not None
            or payload.get("opening_stock_secondary") is not None
        )
    )

    if (has_secondary or new_secondary is not None) and not allow_independent:
        if not math.isfinite(conv_factor) or conv_factor <= 0:
            raise HTTPException(
                status_code=400,
                detail="Invalid product conversion ratio: conversion_factor must be greater than 0.",
            )

    last_edited = str(payload.get("last_edited_unit") or "").strip().lower()
    if new_primary is not None and new_secondary is not None and not allow_independent:
        expected_primary = new_secondary * conv_factor
        tolerance = max(0.01, abs(conv_factor) * 0.00051)
        if abs(new_primary - expected_primary) > tolerance:
            raise HTTPException(
                status_code=400,
                detail=(
                    f"Primary quantity ({round(new_primary, 4)}) and Secondary quantity "
                    f"({round(new_secondary, 4)}) do not match conversion ratio {conv_factor}."
                ),
            )

    if allow_independent:
        final_primary = round(new_primary, 4) if new_primary is not None else (
            round(new_secondary * conv_factor, 4) if (new_secondary is not None and conv_factor > 0) else 0.0
        )
        final_secondary = round(new_secondary, 4) if (has_secondary and new_secondary is not None) else (
            round(final_primary / conv_factor, 4) if (has_secondary and conv_factor > 0) else None
        )
        return final_primary, final_secondary, conv_factor, has_secondary

    if new_primary is not None and (last_edited != "secondary" or new_secondary is None):
        final_primary = round(new_primary, 4)
    else:
        final_primary = round(new_secondary * conv_factor, 4)

    if new_secondary is not None and (last_edited == "secondary" or new_primary is None):
        final_secondary = round(new_secondary, 4)
    elif has_secondary:
        final_secondary = round(final_primary / conv_factor, 4)
    else:
        final_secondary = None

    return final_primary, final_secondary, conv_factor, has_secondary


@router.post("/products/{product_id}/adjust-stock")
def adjust_product_stock(
    product_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Sets physical stock level for a product and records an InventoryLedger adjustment entry."""
    if RBACService.is_read_only_user(reg_db, current_user, company_id):
        raise HTTPException(status_code=403, detail="Read-only access: stock adjustments are not permitted.")

    allowed = any(
        RBACService.has_permission(reg_db, current_user, company_id, mod, act)
        for mod, act in (
            ("inventory.adjustments", "create"),
            ("inventory.adjustments", "manage"),
            ("inventory", "update"),
            ("inventory", "manage"),
            ("inventory", "create"),
            ("inventory.products", "edit"),
            ("inventory.products", "manage"),
        )
    )
    if not allowed:
        raise HTTPException(status_code=403, detail="Access Denied: Requires inventory adjustment permission.")

    reason = str(payload.get("reason") or "Physical Stock Reconciliation").strip()
    if not reason:
        reason = "Physical Stock Reconciliation"
    idempotency_key = str(payload.get("idempotency_key") or "").strip()[:255] or None

    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id
    ).first()
    if not product:
        raise HTTPException(status_code=404, detail="Product not found.")

    opening_pri_raw = _parse_non_negative_stock_qty(payload.get("opening_stock_primary"), "opening_stock_primary")
    opening_sec_raw = _parse_non_negative_stock_qty(payload.get("opening_stock_secondary"), "opening_stock_secondary")
    opening_only_update = bool(payload.get("opening_only_update"))

    # Allow opening-stock-only calls by computing current stock cleanly from Opening + Purchases + Production - Sales
    effective_payload = dict(payload)
    caller_specified_current = (
        effective_payload.get("new_stock_primary") is not None
        or effective_payload.get("new_stock_secondary") is not None
    )
    if (opening_only_update or not caller_specified_current) and (opening_pri_raw is not None or opening_sec_raw is not None):
        stock_map_chk, sec_map_chk, _adjusted_pids_chk = _compute_company_stock_breakdown(
            db, company_id, {product.id: product}
        )
        old_op_pri = float(getattr(product, "opening_stock_primary", 0.0) or 0.0)
        new_op_pri_calc = round(opening_pri_raw, 4) if opening_pri_raw is not None else old_op_pri
        delta_op_pri = new_op_pri_calc - old_op_pri
        cur_p_calc = round(stock_map_chk.get(product.id, 0.0) + delta_op_pri, 4)
        effective_payload["new_stock_primary"] = max(0.0, cur_p_calc)
        if opening_sec_raw is not None and _has_secondary_unit(product):
            old_op_sec = float(getattr(product, "opening_stock_secondary", 0.0) or 0.0)
            old_cur_sec = sec_map_chk.get(product.id)
            if old_cur_sec is None:
                c = float(getattr(product, "conversion_factor", 1.0) or 1.0)
                old_cur_sec = round(cur_p_calc / c, 4) if c > 0 else 0.0
            effective_payload["new_stock_secondary"] = max(0.0, round(float(old_cur_sec) + (opening_sec_raw - old_op_sec), 4))

    final_primary, final_secondary, conv_factor, has_secondary = _resolve_adjusted_stock_quantities(product, effective_payload)

    new_opening_pri = None
    new_opening_sec = None
    opening_changed = False
    if opening_pri_raw is not None or opening_sec_raw is not None:
        old_op_pri = round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4)
        old_op_sec = getattr(product, "opening_stock_secondary", None)
        if opening_pri_raw is not None:
            new_opening_pri = round(opening_pri_raw, 4)
        elif opening_sec_raw is not None and conv_factor > 0 and bool(getattr(product, "auto_convert", False)):
            new_opening_pri = round(opening_sec_raw * conv_factor, 4)
        else:
            new_opening_pri = old_op_pri

        if has_secondary:
            if opening_sec_raw is not None:
                new_opening_sec = round(opening_sec_raw, 4)
            elif bool(getattr(product, "auto_convert", False)) and conv_factor > 0:
                new_opening_sec = round(new_opening_pri / conv_factor, 4)
            else:
                new_opening_sec = old_op_sec
        opening_changed = (
            abs((new_opening_pri or 0.0) - old_op_pri) > 1e-6
            or (
                has_secondary
                and new_opening_sec is not None
                and abs(float(new_opening_sec) - float(old_op_sec or 0.0)) > 1e-6
            )
        )

    if idempotency_key:
        existing_idempotent = db.query(models.InventoryLedger).filter(
            models.InventoryLedger.company_id == company_id,
            models.InventoryLedger.item_id == product.id,
            models.InventoryLedger.item_type == "Product",
            models.InventoryLedger.source_module.in_(("Inventory Adjustment", "Opening Balance")),
            models.InventoryLedger.offline_id == idempotency_key,
        ).first()
        if existing_idempotent:
            cur_primary = round(float(product.stock_primary or 0.0), 4)
            cur_secondary = (
                round(float(product.stock_secondary), 4)
                if getattr(product, "stock_secondary", None) is not None
                else (round(cur_primary / conv_factor, 4) if (has_secondary and conv_factor > 0) else None)
            )
            return {
                "id": product.id,
                "stock_primary": cur_primary,
                "stock_secondary": cur_secondary,
                "opening_stock_primary": round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4),
                "opening_stock_secondary": getattr(product, "opening_stock_secondary", None),
                "conversion_factor": conv_factor,
                "diff": 0.0,
                "diff_secondary": 0.0 if cur_secondary is not None else None,
                "duplicate_prevented": True,
            }

    current_stock = float(product.stock_primary or 0.0)
    diff = round(final_primary - current_stock, 4)
    current_secondary = (
        round(float(product.stock_secondary), 4)
        if getattr(product, "stock_secondary", None) is not None
        else (round(current_stock / conv_factor, 4) if (has_secondary and conv_factor > 0) else None)
    )
    diff_secondary = (
        round(final_secondary - current_secondary, 4)
        if (final_secondary is not None and current_secondary is not None)
        else None
    )

    p_unit = str(product.primary_unit or "Primary").strip()
    if final_secondary is not None:
        s_unit = str(product.secondary_unit or "Secondary").strip()
        notes = f"Stock Adjustment: {reason} ({final_primary:g} {p_unit} / {final_secondary:g} {s_unit})"[:255]
    else:
        notes = f"Stock Adjustment: {reason} ({final_primary:g} {p_unit})"[:255]

    # Record Opening Balance updates separately so they do not block
    # automatic bill-based stock recalculation for Purchases, Production & Sales.
    stock_map_pre, _sec_pre, adj_pre = _compute_company_stock_breakdown(db, company_id, {product.id: product})
    was_in_sync_with_bills = (product.id not in adj_pre) and abs(current_stock - stock_map_pre.get(product.id, 0.0)) < 1e-4

    is_pure_opening_update = False
    if opening_only_update or (opening_changed and not caller_specified_current):
        is_pure_opening_update = True
    elif opening_changed and was_in_sync_with_bills:
        delta_op_pri_chk = float(new_opening_pri or 0.0) - float(getattr(product, "opening_stock_primary", 0.0) or 0.0)
        shifted_only_by_opening = abs(final_primary - max(0.0, round(current_stock + delta_op_pri_chk, 4))) < 1e-4
        if shifted_only_by_opening:
            is_pure_opening_update = True

    ledger_source_module = "Opening Balance" if is_pure_opening_update else "Inventory Adjustment"

    if abs(diff) < 1e-6 and not opening_changed and (diff_secondary is None or abs(diff_secondary) < 1e-6) and not is_pure_opening_update:
        latest_adj = (
            db.query(models.InventoryLedger)
            .filter(
                models.InventoryLedger.company_id == company_id,
                models.InventoryLedger.item_id == product.id,
                models.InventoryLedger.item_type == "Product",
                models.InventoryLedger.source_module == ledger_source_module,
                models.InventoryLedger.notes == notes,
            )
            .order_by(models.InventoryLedger.id.desc())
            .first()
        )
        if latest_adj and latest_adj.created_at:
            try:
                elapsed = (datetime.utcnow() - datetime.fromisoformat(latest_adj.created_at)).total_seconds()
                if elapsed < 60:
                    return {
                        "id": product.id,
                        "stock_primary": round(current_stock, 4),
                        "stock_secondary": final_secondary,
                        "opening_stock_primary": round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4),
                        "opening_stock_secondary": getattr(product, "opening_stock_secondary", None),
                        "conversion_factor": conv_factor,
                        "diff": 0.0,
                        "diff_secondary": 0.0 if final_secondary is not None else None,
                        "duplicate_prevented": True,
                    }
            except ValueError:
                pass

    product.stock_primary = final_primary
    if has_secondary:
        product.stock_secondary = final_secondary
    if new_opening_pri is not None:
        product.opening_stock_primary = new_opening_pri
    if has_secondary and (opening_sec_raw is not None or opening_changed):
        product.opening_stock_secondary = new_opening_sec

    if is_pure_opening_update:
        sync_product_stock_from_sources(db, company_id, product, skip_if_manually_adjusted=False)
        final_primary = round(float(product.stock_primary or 0.0), 4)
        final_secondary = getattr(product, "stock_secondary", None) if has_secondary else None
        diff = round(final_primary - current_stock, 4)
        diff_secondary = (
            round(float(final_secondary) - float(current_secondary), 4)
            if (final_secondary is not None and current_secondary is not None)
            else None
        )

    ledger = models.InventoryLedger(
        company_id=company_id,
        offline_id=idempotency_key,
        date=datetime.utcnow().strftime("%Y-%m-%d"),
        item_id=product.id,
        item_type="Product",
        transaction_type="StockIn" if diff >= 0 else "StockOut",
        quantity=abs(diff),
        source_module=ledger_source_module,
        source_record_id=product.id,
        notes=notes,
        created_at=datetime.utcnow().isoformat()
    )
    db.add(ledger)
    db.commit()
    db.refresh(product)
    return {
        "id": product.id,
        "stock_primary": product.stock_primary,
        "stock_secondary": getattr(product, "stock_secondary", None) if getattr(product, "stock_secondary", None) is not None else final_secondary,
        "opening_stock_primary": round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4),
        "opening_stock_secondary": getattr(product, "opening_stock_secondary", None),
        "conversion_factor": conv_factor,
        "diff": diff,
        "diff_secondary": diff_secondary,
        "duplicate_prevented": False,
    }


def _calc_ratio_consumption_qty(entry, ratio, fg_prod, rm_prod) -> float:
    """Computes primary-unit raw material consumption for a production entry and ratio config."""
    qty_entered = float(entry.quantity_entered or 0.0)
    unit_type = entry.unit_type or "Primary"
    fg_ratio_qty = float(getattr(ratio, "fg_qty", 0.0) or 0.0)
    rm_ratio_qty = float(getattr(ratio, "rm_qty", 0.0) or 0.0)

    if fg_ratio_qty <= 0 or rm_ratio_qty <= 0:
        legacy_req = float(getattr(ratio, "raw_material_qty_required", 0.0) or 0.0)
        qty_primary = float(entry.quantity_primary_produced if entry.quantity_primary_produced is not None else qty_entered)
        return qty_primary * legacy_req

    fg_conv = float(getattr(fg_prod, "conversion_factor", 1.0) or 1.0) if fg_prod else 1.0
    ratio_fg_unit = getattr(ratio, "fg_unit_type", None) or "Primary"

    if unit_type != ratio_fg_unit:
        produced_primary = qty_entered * fg_conv if unit_type == "Secondary" else qty_entered
        ratio_fg_primary = fg_ratio_qty * fg_conv if ratio_fg_unit == "Secondary" else fg_ratio_qty
        produced_in_ratio_unit = (produced_primary / ratio_fg_primary) * fg_ratio_qty if ratio_fg_primary > 0 else produced_primary
    else:
        produced_in_ratio_unit = qty_entered

    rm_qty = (produced_in_ratio_unit / fg_ratio_qty) * rm_ratio_qty
    if (getattr(ratio, "rm_unit_type", None) or "Primary") == "Secondary" and rm_prod:
        rm_qty *= float(getattr(rm_prod, "conversion_factor", 1.0) or 1.0)
    return rm_qty


def _calc_invoice_item_primary_qty(item, prod) -> float:
    """Resolves primary-unit sold quantity from an InvoiceItem, handling secondary-only items."""
    conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
    qty = float(item.quantity or 0.0)
    if qty == 0.0 and float(getattr(item, "secondary_quantity", 0.0) or 0.0) > 0:
        return float(item.secondary_quantity) * conv
    if item.unit_type and prod.secondary_unit and item.unit_type == prod.secondary_unit:
        return qty * conv
    return qty


def _is_active_sales_invoice(inv) -> bool:
    """Excludes cancelled/void/rejected/deleted/draft sales invoices from active stock deductions."""
    status = str(getattr(inv, "payment_status", None) or getattr(inv, "status", "") or "").strip().lower()
    return status not in ("cancelled", "canceled", "void", "rejected", "deleted", "draft")


def _calc_purchase_primary_and_secondary(pur, prod) -> tuple[float, Optional[float]]:
    """Computes primary and secondary quantities for a RawMaterialPurchase."""
    conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0) if prod else 1.0
    if conv <= 0:
        conv = 1.0
    qty_p = float(getattr(pur, "quantity_primary", 0.0) or 0.0)
    raw_sec = getattr(pur, "quantity_secondary", None)
    qty_s = float(raw_sec) if raw_sec is not None else None
    if qty_p == 0.0 and qty_s is not None and qty_s > 0:
        qty_p = round(qty_s * conv, 4)
    if prod and _has_secondary_unit(prod) and qty_s is None and conv > 0:
        qty_s = round(qty_p / conv, 4)
    return qty_p, qty_s


def _sync_secondary_stock_from_primary(
    product: models.Product,
    delta_primary: float = 0.0,
    delta_secondary: Optional[float] = None,
):
    """Keeps stock_secondary in sync whenever stock_primary or opening balance changes."""
    if not product or not _has_secondary_unit(product):
        return
    conv = float(getattr(product, "conversion_factor", 1.0) or 1.0)
    if conv <= 0:
        conv = 1.0
    auto_conv = bool(getattr(product, "auto_convert", False))
    cur_pri = float(getattr(product, "stock_primary", 0.0) or 0.0)
    if auto_conv or getattr(product, "stock_secondary", None) is None:
        product.stock_secondary = round(cur_pri / conv, 4)
    else:
        cur_sec = float(getattr(product, "stock_secondary", 0.0) or 0.0)
        sec_step = float(delta_secondary) if delta_secondary is not None else (float(delta_primary) / conv)
        product.stock_secondary = round(cur_sec + sec_step, 4)


def _is_entry_secondary_unit(entry, prod) -> bool:
    unit = str(getattr(entry, "unit_type", None) or "Primary").strip().lower()
    if unit == "secondary":
        return True
    sec = str(getattr(prod, "secondary_unit", None) or "").strip().lower()
    return bool(sec) and sec != "none" and unit == sec


def _calc_entry_primary_qty(entry, prod) -> float:
    """Computes primary-unit produced quantity for a ProductEntry."""
    conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0) if prod else 1.0
    if conv <= 0:
        conv = 1.0
    qp = getattr(entry, "quantity_primary_produced", None)
    entered = float(getattr(entry, "quantity_entered", 0.0) or 0.0)
    if qp is None or (float(qp) == 0.0 and entered > 0.0):
        return entered * conv if _is_entry_secondary_unit(entry, prod) else entered
    return float(qp or 0.0)


def _compute_detailed_company_stock_breakdown(db: Session, company_id: int, prod_map: dict):
    """Calculates detailed per-product movement components and net stock: Opening + Purchases + Production - RM Consumption - Sales."""
    details = {}
    stock_map = {}
    sec_stock_map = {}
    for pid, prod in prod_map.items():
        open_p = float(getattr(prod, "opening_stock_primary", 0.0) or 0.0)
        stock_map[pid] = open_p
        open_sec_val = None
        if _has_secondary_unit(prod):
            conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
            if conv <= 0:
                conv = 1.0
            open_sec = getattr(prod, "opening_stock_secondary", None)
            if bool(getattr(prod, "auto_convert", False)):
                open_sec_val = round(open_p / conv, 4)
            else:
                open_sec_val = float(open_sec) if open_sec is not None else round(open_p / conv, 4)
            sec_stock_map[pid] = open_sec_val
        details[pid] = {
            "opening_stock_primary": round(open_p, 4),
            "opening_stock_secondary": round(open_sec_val, 4) if open_sec_val is not None else None,
            "purchases_primary": 0.0,
            "production_primary": 0.0,
            "rm_consumption_primary": 0.0,
            "sales_primary": 0.0,
            "manual_rm_primary": 0.0,
        }

    comp_filter = lambda col: (col == company_id) | (col.is_(None))

    purchases = db.query(models.RawMaterialPurchase).filter(comp_filter(models.RawMaterialPurchase.company_id)).all()
    for pur in purchases:
        pid = pur.product_id
        if pid not in stock_map:
            continue
        qty_p, qty_s = _calc_purchase_primary_and_secondary(pur, prod_map[pid])
        stock_map[pid] += qty_p
        details[pid]["purchases_primary"] += qty_p
        if pid in sec_stock_map and qty_s is not None:
            sec_stock_map[pid] += qty_s

    ratios = db.query(models.RatioConfig).filter(comp_filter(models.RatioConfig.company_id)).all()
    ratios_by_fg = {}
    for r in ratios:
        ratios_by_fg.setdefault(r.product_id, []).append(r)

    entries = db.query(models.ProductEntry).filter(comp_filter(models.ProductEntry.company_id)).all()
    for entry in entries:
        pid = entry.product_id
        if pid in stock_map:
            prod = prod_map[pid]
            conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
            if conv <= 0:
                conv = 1.0
            qty_primary = _calc_entry_primary_qty(entry, prod)
            stock_map[pid] += qty_primary
            details[pid]["production_primary"] += qty_primary
            if pid in sec_stock_map:
                if _is_entry_secondary_unit(entry, prod):
                    sec_stock_map[pid] += float(entry.quantity_entered or 0.0)
                else:
                    sec_stock_map[pid] += qty_primary / conv
        for r in ratios_by_fg.get(pid, []):
            rm_id = r.raw_material_product_id
            if rm_id in stock_map:
                rm_used = _calc_ratio_consumption_qty(entry, r, prod_map.get(pid), prod_map.get(rm_id))
                stock_map[rm_id] -= rm_used
                details[rm_id]["rm_consumption_primary"] += rm_used
                if rm_id in sec_stock_map:
                    rm_conv = float(getattr(prod_map[rm_id], "conversion_factor", 1.0) or 1.0)
                    sec_stock_map[rm_id] -= (rm_used / rm_conv) if rm_conv > 0 else rm_used

    inv_items = (
        db.query(models.InvoiceItem, models.Invoice)
        .join(models.Invoice, models.InvoiceItem.invoice_id == models.Invoice.id)
        .filter(comp_filter(models.Invoice.company_id))
        .all()
    )
    for item, inv in inv_items:
        if not _is_active_sales_invoice(inv):
            continue
        pid = item.product_id
        if pid in stock_map:
            prod = prod_map[pid]
            sold_pri = _calc_invoice_item_primary_qty(item, prod)
            stock_map[pid] -= sold_pri
            details[pid]["sales_primary"] += sold_pri
            if pid in sec_stock_map:
                conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
                if conv <= 0:
                    conv = 1.0
                if not bool(getattr(prod, "auto_convert", False)) and getattr(item, "secondary_quantity", None) is not None:
                    sec_stock_map[pid] -= float(item.secondary_quantity or 0.0)
                else:
                    sec_stock_map[pid] -= (sold_pri / conv)

    adjusted_pids = set()
    ledger_rows = (
        db.query(models.InventoryLedger)
        .filter(comp_filter(models.InventoryLedger.company_id))
        .order_by(models.InventoryLedger.id.asc())
        .all()
    )
    for row in ledger_rows:
        pid = row.item_id
        if pid not in stock_map:
            continue
        src = str(row.source_module or "").strip().lower()
        if "manual rm" in src:
            q = float(row.quantity or 0.0)
            delta_q = q if row.transaction_type == "StockIn" else -q
            stock_map[pid] += delta_q
            details[pid]["manual_rm_primary"] += delta_q
            if pid in sec_stock_map:
                c = float(getattr(prod_map[pid], "conversion_factor", 1.0) or 1.0)
                sec_stock_map[pid] += (delta_q / c) if c > 0 else delta_q
        elif src in ("opening balance", "bills reconciliation"):
            adjusted_pids.discard(pid)
        elif "adjustment" in src:
            adjusted_pids.add(pid)

    for pid in details:
        details[pid]["purchases_primary"] = round(details[pid]["purchases_primary"], 4)
        details[pid]["production_primary"] = round(details[pid]["production_primary"], 4)
        details[pid]["rm_consumption_primary"] = round(details[pid]["rm_consumption_primary"], 4)
        details[pid]["sales_primary"] = round(details[pid]["sales_primary"], 4)
        details[pid]["manual_rm_primary"] = round(details[pid]["manual_rm_primary"], 4)
        details[pid]["computed_stock_primary"] = round(stock_map.get(pid, 0.0), 4)
        if pid in sec_stock_map:
            conv = float(getattr(prod_map[pid], "conversion_factor", 1.0) or 1.0)
            if conv <= 0:
                conv = 1.0
            details[pid]["computed_stock_secondary"] = (
                round(stock_map[pid] / conv, 4)
                if bool(getattr(prod_map[pid], "auto_convert", False))
                else round(sec_stock_map[pid], 4)
            )
        else:
            details[pid]["computed_stock_secondary"] = None

    return stock_map, sec_stock_map, adjusted_pids, details


def _compute_company_stock_breakdown(db: Session, company_id: int, prod_map: dict):
    """Calculates each product's primary & secondary net stock: Opening + Purchases + Production - RM Consumption - Sales."""
    stock_map, sec_stock_map, adjusted_pids, _details = _compute_detailed_company_stock_breakdown(
        db, company_id, prod_map
    )
    return stock_map, sec_stock_map, adjusted_pids


def _compute_company_stock_from_bills(db: Session, company_id: int, prod_map: dict):
    """Calculates each product's net stock from Opening Stock + Purchases + Production - Ratio/Manual RM Consumption - Sales."""
    stock_map, _sec_map, adjusted_pids = _compute_company_stock_breakdown(db, company_id, prod_map)
    return stock_map, adjusted_pids


def sync_product_stock_from_sources(
    db: Session,
    company_id: int,
    product: models.Product,
    skip_if_manually_adjusted: bool = True,
) -> bool:
    """Recomputes a product's stock_primary and stock_secondary from Opening + Purchases + Production - RM - Sales."""
    if not product:
        return False
    db.flush()
    eff_cid = getattr(product, "company_id", None) or company_id
    stock_map, sec_stock_map, adjusted_pids = _compute_company_stock_breakdown(db, eff_cid, {product.id: product})
    if skip_if_manually_adjusted and product.id in adjusted_pids:
        return False
    computed_pri = round(stock_map.get(product.id, 0.0), 4)
    changed = abs(round(float(product.stock_primary or 0.0), 4) - computed_pri) > 1e-6
    product.stock_primary = computed_pri
    if _has_secondary_unit(product):
        conv = float(getattr(product, "conversion_factor", 1.0) or 1.0)
        if conv <= 0:
            conv = 1.0
        if bool(getattr(product, "auto_convert", False)) or product.id not in sec_stock_map:
            computed_sec = round(computed_pri / conv, 4)
        else:
            computed_sec = round(sec_stock_map[product.id], 4)
        old_sec = getattr(product, "stock_secondary", None)
        if old_sec is None or abs(round(float(old_sec), 4) - computed_sec) > 1e-6:
            product.stock_secondary = computed_sec
            changed = True
    return changed


@router.post("/stock/reconcile")
def reconcile_product_stock(
    force_from_bills: bool = False,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Recalculates products.stock_primary and stock_secondary from Opening Balance, Purchases, Production, and Sales."""
    allowed = any(
        RBACService.has_permission(reg_db, current_user, company_id, mod, act)
        for mod, act in (
            ("inventory.stock", "view"), ("inventory.products", "view"), ("inventory", "view"),
            ("inventory.adjustments", "create"), ("inventory.adjustments", "manage"),
            ("inventory", "update"), ("inventory", "manage"),
            ("purchases.orders", "view"), ("purchases.orders", "create"), ("purchases.orders", "edit"),
            ("production.logs", "view"), ("production.logs", "create"), ("production.logs", "edit"),
            ("sales.invoices", "view"), ("sales.invoices", "create"), ("sales.invoices", "edit"),
        )
    )
    if not allowed:
        raise HTTPException(status_code=403, detail="Access Denied: Insufficient permissions to reconcile stock.")

    if RBACService.is_read_only_user(reg_db, current_user, company_id):
        if force_from_bills:
            raise HTTPException(status_code=403, detail="Read-only access: stock reconciliation is not permitted.")
        return {"updated": 0, "skipped_readonly": True, "products": []}

    products = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None))
    ).all()
    prod_map = {p.id: p for p in products}
    stock_map, sec_stock_map, adjusted_pids = _compute_company_stock_breakdown(db, company_id, prod_map)

    updated = 0
    reconcile_markers = 0
    for prod in products:
        computed = round(stock_map.get(prod.id, 0.0), 4)
        current = round(float(prod.stock_primary or 0.0), 4)
        should_update = force_from_bills or (prod.id not in adjusted_pids)
        if should_update:
            prod_changed = abs(current - computed) > 1e-6
            if prod_changed:
                prod.stock_primary = computed
            if _has_secondary_unit(prod):
                conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
                if conv <= 0:
                    conv = 1.0
                computed_sec = (
                    round(computed / conv, 4)
                    if bool(getattr(prod, "auto_convert", False)) or prod.id not in sec_stock_map
                    else round(sec_stock_map[prod.id], 4)
                )
                cur_sec = getattr(prod, "stock_secondary", None)
                if cur_sec is None or abs(round(float(cur_sec), 4) - computed_sec) > 1e-6:
                    prod.stock_secondary = computed_sec
                    prod_changed = True
            if force_from_bills and prod.id in adjusted_pids:
                db.add(models.InventoryLedger(
                    company_id=company_id,
                    date=datetime.utcnow().strftime("%Y-%m-%d"),
                    item_id=prod.id,
                    item_type="Product",
                    transaction_type="StockIn" if computed >= current else "StockOut",
                    quantity=abs(round(computed - current, 4)),
                    source_module="Bills Reconciliation",
                    source_record_id=prod.id,
                    notes=f"Recalculated from bills ({computed:g})",
                    created_at=datetime.utcnow().isoformat(),
                ))
                reconcile_markers += 1
            if prod_changed:
                updated += 1
        elif bool(getattr(prod, "auto_convert", False)) and _has_secondary_unit(prod):
            conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
            if conv > 0:
                expected_sec = round(current / conv, 4)
                cur_sec = getattr(prod, "stock_secondary", None)
                if cur_sec is None or abs(round(float(cur_sec), 4) - expected_sec) > 1e-6:
                    prod.stock_secondary = expected_sec
                    updated += 1

    if updated > 0 or reconcile_markers > 0:
        db.commit()

    return {
        "updated": updated,
        "products": [
            {
                "id": p.id,
                "name": p.name,
                "stock_primary": round(float(p.stock_primary or 0.0), 4),
                "stock_secondary": (
                    round(float(p.stock_secondary), 4)
                    if getattr(p, "stock_secondary", None) is not None
                    else None
                ),
            }
            for p in products
        ],
    }


@router.get("/products/{product_id}/stock-breakdown")
def get_product_stock_breakdown(
    product_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    """Returns component breakdown (Opening + Purchases + Production - RM Consumption - Sales) for a product."""
    allowed = any(
        RBACService.has_permission(reg_db, current_user, company_id, mod, act)
        for mod, act in (
            ("inventory.stock", "view"),
            ("inventory.products", "view"),
            ("inventory", "view"),
            ("inventory.adjustments", "create"),
            ("inventory.adjustments", "manage"),
        )
    )
    if not allowed:
        raise HTTPException(status_code=403, detail="Access Denied: Requires inventory view permission.")

    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id,
    ).first()
    if not product:
        raise HTTPException(status_code=404, detail="Product not found.")

    eff_cid = getattr(product, "company_id", None) or company_id
    _s, _sec, adjusted_pids, details = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
    info = details.get(product.id, {})
    return {
        "product_id": product.id,
        "name": product.name,
        "opening_stock_primary": info.get("opening_stock_primary", 0.0),
        "opening_stock_secondary": info.get("opening_stock_secondary"),
        "purchases_primary": info.get("purchases_primary", 0.0),
        "production_primary": info.get("production_primary", 0.0),
        "rm_consumption_primary": info.get("rm_consumption_primary", 0.0),
        "sales_primary": info.get("sales_primary", 0.0),
        "manual_rm_primary": info.get("manual_rm_primary", 0.0),
        "computed_stock_primary": info.get("computed_stock_primary", 0.0),
        "computed_stock_secondary": info.get("computed_stock_secondary"),
        "saved_stock_primary": round(float(product.stock_primary or 0.0), 4),
        "saved_stock_secondary": (
            round(float(product.stock_secondary), 4)
            if getattr(product, "stock_secondary", None) is not None
            else None
        ),
        "has_manual_adjustment": product.id in adjusted_pids,
    }

@router.put("/products/{product_id}", response_model=schemas.Product)
def update_product(
    product_id: int,
    product_update: schemas.ProductCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_product_permission(db, reg_db, current_user, company_id, "update")
    db_product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id
    ).first()
    if not db_product:
        raise HTTPException(status_code=404, detail="Product not found.")
    
    update_data = product_update.dict(exclude_unset=True)
    eff_type_id = update_data.get("type_id", db_product.type_id)
    eff_sub_type_id = update_data.get("sub_type_id", db_product.sub_type_id)
    if "type_id" in update_data and "sub_type_id" not in update_data and eff_sub_type_id is not None:
        # Clear incompatible sub-type when product type changes unless explicitly provided
        old_sub = db.query(models.ProductSubType).filter(models.ProductSubType.id == eff_sub_type_id).first()
        if old_sub and eff_type_id is not None and int(old_sub.product_type_id) != int(eff_type_id):
            update_data["sub_type_id"] = None
            eff_sub_type_id = None
    old_op_pri = float(getattr(db_product, "opening_stock_primary", 0.0) or 0.0)
    old_op_sec = getattr(db_product, "opening_stock_secondary", None)
    _validate_product_subtype(db, eff_type_id, eff_sub_type_id)
    for key, value in update_data.items():
        setattr(db_product, key, value)

    op_pri_changed = "opening_stock_primary" in update_data and abs(float(getattr(db_product, "opening_stock_primary", 0.0) or 0.0) - old_op_pri) > 1e-6
    op_sec_changed = "opening_stock_secondary" in update_data and getattr(db_product, "opening_stock_secondary", None) != old_op_sec
    if (op_pri_changed or op_sec_changed) and "stock_primary" not in update_data:
        if not sync_product_stock_from_sources(db, company_id, db_product, skip_if_manually_adjusted=True):
            delta_op = float(getattr(db_product, "opening_stock_primary", 0.0) or 0.0) - old_op_pri
            db_product.stock_primary = round(max(0.0, float(db_product.stock_primary or 0.0) + delta_op), 4)
            delta_sec = (
                (float(getattr(db_product, "opening_stock_secondary", 0.0) or 0.0) - float(old_op_sec or 0.0))
                if op_sec_changed
                else None
            )
            _sync_secondary_stock_from_primary(db_product, delta_primary=delta_op, delta_secondary=delta_sec)
    elif "stock_primary" in update_data or "conversion_factor" in update_data or "auto_convert" in update_data:
        if "stock_secondary" not in update_data:
            _sync_secondary_stock_from_primary(db_product, delta_primary=0.0)
    
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"Product '{product_update.name}' already exists for this company.")
    db.refresh(db_product)
    return db.query(models.Product).options(
        joinedload(models.Product.product_type),
        joinedload(models.Product.sub_type),
    ).filter(models.Product.id == db_product.id).first()

@router.delete("/products/{product_id}")
def delete_product(
    product_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_product_permission(db, reg_db, current_user, company_id, "delete")
    db_product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id
    ).first()
    if not db_product:
        raise HTTPException(status_code=404, detail="Product not found.")
    db.delete(db_product)
    db.commit()
    return {"status": "deleted"}

# --- Raw Materials ---
@router.post("/raw_materials", response_model=schemas.RawMaterialPurchase)
def buy_raw_material(
    purchase: schemas.RawMaterialPurchaseCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "create")),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None)
):
    data = purchase.dict()
    if data.get('date') is None:
        del data['date'] # Use default (now) if not provided
    
    # Check idempotency
    cached = IdempotencyGuard.check_or_reserve(x_idempotency_key, current_user.id, data)
    if cached:
        return cached[1]

    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, company_id, data.get("date"), action_label="record raw material purchase")

    # Resolve Product & Sub-Type safely
    product = None
    if data.get("product_id"):
        product = db.query(models.Product).filter(
            (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
            models.Product.id == data["product_id"]
        ).first()
    if data.get("sub_type_id") is not None:
        sub_obj = _validate_product_subtype(db, product.type_id if product else None, data["sub_type_id"])
        if sub_obj and not data.get("sub_type_name"):
            data["sub_type_name"] = sub_obj.name

    db_purchase = models.RawMaterialPurchase(company_id=company_id, **data)
    db.add(db_purchase)
    db.flush()

    # Update Product Stock (and keep secondary synced / recompute from sources)
    if product:
        qty_p, qty_s = _calc_purchase_primary_and_secondary(db_purchase, product)
        if not sync_product_stock_from_sources(db, company_id, product, skip_if_manually_adjusted=True):
            product.stock_primary = round(float(product.stock_primary or 0.0) + qty_p, 4)
            _sync_secondary_stock_from_primary(product, delta_primary=qty_p, delta_secondary=qty_s)
    
    # Atomic Canonical Audit Hook
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="CREATE",
        entity_type="raw_material_purchases",
        entity_id=db_purchase.id,
        company_id=company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        after_state=data
    )

    db.commit()
    # Re-fetch with relationships
    result = db.query(models.RawMaterialPurchase).options(
        joinedload(models.RawMaterialPurchase.product),
        joinedload(models.RawMaterialPurchase.sub_type),
        joinedload(models.RawMaterialPurchase.employee),
        joinedload(models.RawMaterialPurchase.vendor)
    ).filter(models.RawMaterialPurchase.id == db_purchase.id).first()

    if x_idempotency_key:
        IdempotencyGuard.record_completed(x_idempotency_key, current_user.id, 200, result)

    return result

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
        joinedload(models.RawMaterialPurchase.sub_type),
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
    # Level 1 Entity Lock
    db_purchase = LockManager.acquire_level1_entity(db, models.RawMaterialPurchase, purchase_id)
    if not db_purchase:
        return {"error": "Not found"}
    
    # Three-Tier Tenant Boundary Enforcement
    TenantGuard.validate_record_access(db, current_user, db_purchase)

    # Verification & Record-Lock Guard (Sealed records require unlock grant)
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="raw_material_purchases",
        entity_id=purchase_id
    )

    update_data = purchase_update.dict(exclude_unset=True)
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, db_purchase.company_id or company_id, db_purchase.date, action_label="edit raw material purchase")
    if update_data.get("date"):
        ensure_period_open_for_date(db, db_purchase.company_id or company_id, update_data.get("date"), action_label="move raw material purchase")

    before_state = {
        "quantity_primary": db_purchase.quantity_primary,
        "cost": float(db_purchase.cost) if db_purchase.cost is not None else None,
        "vendor_id": db_purchase.vendor_id
    }
    
    # Reverse/adjust Product Stock when quantity or product changes
    old_pid = db_purchase.product_id
    old_qty_p, old_qty_s = _calc_purchase_primary_and_secondary(db_purchase, db.query(models.Product).filter(models.Product.id == old_pid).first())

    product = db.query(models.Product).filter(
        (models.Product.company_id == db_purchase.company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == db_purchase.product_id
    ).first()

    if update_data.get("sub_type_id") is not None:
        target_prod_id = update_data.get("product_id") or old_pid
        target_prod = db.query(models.Product).filter(models.Product.id == target_prod_id).first()
        sub_obj = _validate_product_subtype(db, target_prod.type_id if target_prod else None, update_data["sub_type_id"])
        if sub_obj and not update_data.get("sub_type_name"):
            update_data["sub_type_name"] = sub_obj.name

    for key, value in update_data.items():
        setattr(db_purchase, key, value)
    db.flush()

    eff_cid = db_purchase.company_id or company_id
    new_pid = db_purchase.product_id
    if product and old_pid == new_pid:
        if any(k in update_data for k in ("quantity_primary", "quantity_secondary", "unit_type")):
            new_qty_p, new_qty_s = _calc_purchase_primary_and_secondary(db_purchase, product)
            if not sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=True):
                diff_p = new_qty_p - old_qty_p
                diff_s = (new_qty_s - old_qty_s) if (new_qty_s is not None and old_qty_s is not None) else None
                product.stock_primary = round(float(product.stock_primary or 0.0) + diff_p, 4)
                _sync_secondary_stock_from_primary(product, delta_primary=diff_p, delta_secondary=diff_s)
    else:
        if product:
            if not sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=True):
                product.stock_primary = round(float(product.stock_primary or 0.0) - old_qty_p, 4)
                _sync_secondary_stock_from_primary(product, delta_primary=-old_qty_p, delta_secondary=(-old_qty_s if old_qty_s is not None else None))
        new_product = db.query(models.Product).filter(
            (models.Product.company_id == eff_cid) | (models.Product.company_id.is_(None)),
            models.Product.id == new_pid,
        ).first()
        if new_product:
            new_qty_p, new_qty_s = _calc_purchase_primary_and_secondary(db_purchase, new_product)
            if not sync_product_stock_from_sources(db, eff_cid, new_product, skip_if_manually_adjusted=True):
                new_product.stock_primary = round(float(new_product.stock_primary or 0.0) + new_qty_p, 4)
                _sync_secondary_stock_from_primary(new_product, delta_primary=new_qty_p, delta_secondary=new_qty_s)

    if any(k in update_data for k in ("paid_amount", "payment_account", "payment_date", "cost", "discount", "vendor_id", "date")):
        paid_amt = float(db_purchase.paid_amount or 0.0)
        net_cost = max(0.0, float(db_purchase.cost or 0.0) - float(db_purchase.discount or 0.0))
        if "payment_status" not in update_data:
            if paid_amt >= net_cost - 0.01 and net_cost > 0:
                db_purchase.payment_status = "Paid"
            elif paid_amt > 0:
                db_purchase.payment_status = "Partial"
            else:
                db_purchase.payment_status = "Unpaid"
        supplier_label = db_purchase.supplier or "Unknown"
        if db_purchase.vendor_id:
            v_obj = db.query(models.Vendor).filter(models.Vendor.id == db_purchase.vendor_id).first()
            if v_obj and v_obj.name:
                supplier_label = v_obj.name
        upsert_linked_ledger_transaction(
            db,
            db_purchase.company_id or company_id,
            source_module="PURCHASE",
            source_record_id=purchase_id,
            module="Purchase",
            related_record_id=purchase_id,
            source_section="NEW_PURCHASE",
            source_txn_type="PURCHASE_PAYMENT",
            txn_type="Debit",
            txn_date=db_purchase.payment_date or db_purchase.date,
            category="Raw Material",
            amount=paid_amt,
            payment_account=db_purchase.payment_account or "Petty Cash",
            description=f"Raw Material Purchase - Supplier: {supplier_label}",
        )

    # Post-mutation transition (invalidates verification if verified)
    VerificationLockGuard.apply_post_mutation_transition("raw_material_purchases", purchase_id)

    # Atomic Canonical Audit Hook
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="UPDATE",
        entity_type="raw_material_purchases",
        entity_id=purchase_id,
        company_id=db_purchase.company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
        after_state=update_data
    )

    db.commit()
    db.refresh(db_purchase)
    return db_purchase

def cleanup_raw_material_purchase_dependents(
    db: Session,
    eff_cid: Optional[int],
    purchase_id: int,
):
    """Removes linked Daily Ledger entries, InvoicePayments, PurchaseInvoiceItems, and PurchaseInvoices for a Purchase before deleting the parent purchase row."""
    from services.ledger_cascade_service import delete_linked_ledger_transactions, recalculate_account_balance

    delete_linked_ledger_transactions(
        db,
        eff_cid,
        source_modules=("PURCHASE", "RAW_MATERIAL_PURCHASE"),
        record_ids=[purchase_id],
        module_names=("Purchase",),
    )

    pinv_ids: list[int] = []
    if inspect(db.get_bind()).has_table("purchase_invoices"):
        linked_pinvs = db.query(models.PurchaseInvoice).filter(
            models.PurchaseInvoice.purchase_id == purchase_id
        ).all()
        pinv_ids = [pi.id for pi in linked_pinvs]
        if pinv_ids:
            delete_linked_ledger_transactions(
                db,
                eff_cid,
                source_modules=("PURCHASE_INVOICE",),
                record_ids=pinv_ids,
                module_names=("Purchase",),
            )

        if inspect(db.get_bind()).has_table("invoice_payments"):
            pay_filters = [models.InvoicePayment.source_order_id == purchase_id]
            if pinv_ids:
                pay_filters.append(
                    (models.InvoicePayment.invoice_type == "purchase_invoice")
                    & (models.InvoicePayment.invoice_id.in_(pinv_ids))
                )
            from sqlalchemy import or_ as sa_or
            linked_pays = db.query(models.InvoicePayment).filter(sa_or(*pay_filters)).all()
            if linked_pays:
                affected_accounts: set[tuple[Optional[int], Optional[str]]] = set()
                txn_ids = [p.ledger_transaction_id for p in linked_pays if p.ledger_transaction_id]
                off_ids = [f"INVPAY_{p.id}" for p in linked_pays]
                for p in linked_pays:
                    if p.payment_account_id or (p.payment_account or "").strip():
                        affected_accounts.add((p.payment_account_id, p.payment_account))
                matched_txns = db.query(models.Transaction).filter(
                    sa_or(
                        models.Transaction.id.in_(txn_ids) if txn_ids else False,
                        models.Transaction.offline_id.in_(off_ids),
                    )
                ).all()
                for t in matched_txns:
                    if t.payment_account_id or (t.payment_account or "").strip():
                        affected_accounts.add((t.payment_account_id, t.payment_account))
                    db.delete(t)
                for p in linked_pays:
                    db.delete(p)
                db.flush()
                for acc_id, acc_name in affected_accounts:
                    recalculate_account_balance(db, eff_cid, account_name=acc_name, account_id=acc_id)

        if pinv_ids:
            if inspect(db.get_bind()).has_table("purchase_invoice_items"):
                db.query(models.PurchaseInvoiceItem).filter(
                    models.PurchaseInvoiceItem.purchase_invoice_id.in_(pinv_ids)
                ).delete(synchronize_session=False)
            for pi in linked_pinvs:
                db.delete(pi)
        db.flush()


@router.delete("/raw_materials/{purchase_id}")
def delete_raw_material(
    purchase_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    _require_purchase_invoice_perm(reg_db, current_user, company_id, "delete")
    # Level 1 Entity Lock
    db_purchase = LockManager.acquire_level1_entity(db, models.RawMaterialPurchase, purchase_id)
    if not db_purchase:
        return {"error": "Not found"}
    
    # Three-Tier Tenant Boundary Enforcement
    TenantGuard.validate_record_access(db, current_user, db_purchase)

    # Verification & Record-Lock Guard (Sealed records require unlock grant)
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="raw_material_purchases",
        entity_id=purchase_id,
        is_delete=True
    )

    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, db_purchase.company_id or company_id, db_purchase.date, action_label="delete raw material purchase")

    before_state = {
        "quantity_primary": db_purchase.quantity_primary,
        "cost": float(db_purchase.cost) if db_purchase.cost is not None else None,
        "vendor_id": db_purchase.vendor_id
    }

    eff_cid = db_purchase.company_id or company_id
    # Reverse Product Stock
    product = db.query(models.Product).filter(
        (models.Product.company_id == db_purchase.company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == db_purchase.product_id
    ).first()
    rev_qty_p, rev_qty_s = _calc_purchase_primary_and_secondary(db_purchase, product) if product else (0.0, None)
    cleanup_raw_material_purchase_dependents(db, eff_cid, purchase_id)

    db.delete(db_purchase)
    db.flush()
    if product:
        if not sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=True):
            product.stock_primary = round(float(product.stock_primary or 0.0) - rev_qty_p, 4)
            _sync_secondary_stock_from_primary(
                product,
                delta_primary=-rev_qty_p,
                delta_secondary=(-rev_qty_s if rev_qty_s is not None else None),
            )

    # Post-mutation transition (tombstone UUID generation)
    VerificationLockGuard.apply_post_mutation_transition("raw_material_purchases", purchase_id, is_delete=True)

    # Atomic Canonical Audit Hook
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="raw_material_purchases",
        entity_id=purchase_id,
        company_id=db_purchase.company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state=before_state,
        metadata={"deleted": True}
    )

    db.commit()
    return {"status": "deleted"}

# --- Production Entry ---
@router.post("/production", response_model=schemas.ProductEntry)
def log_production(
    entry: schemas.ProductEntryCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "create", fallback="production.logs.create")),
    db: Session = Depends(get_tenant_db)
):
    return crud.create_product_entry(db, entry, company_id=company_id)

@router.get("/production", response_model=list[schemas.ProductEntry])
def get_production_entries(
    product_id: int = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "read", fallback="production.logs.view")),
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
    current_user: models.User = Depends(require_permission("inventory", "update", fallback="production.logs.edit")),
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
    current_user: models.User = Depends(require_permission("inventory", "delete", fallback="production.logs.delete")),
    db: Session = Depends(get_tenant_db)
):
    success = crud.delete_product_entry(db, entry_id)
    if not success:
        return {"error": "Not found"}
    return {"status": "deleted"}


def _sync_purchase_payment_summary_backend(db: Session, purchase_id: Optional[int], company_id: int):
    """Recalculates cumulative paid_amount, discount, and payment_status on raw_material_purchases."""
    if not purchase_id:
        return
    purchase = db.query(models.RawMaterialPurchase).filter(
        models.RawMaterialPurchase.id == purchase_id,
        (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)),
    ).first()
    if not purchase:
        return

    linked = (
        db.query(models.PurchaseInvoice)
        .filter(
            models.PurchaseInvoice.purchase_id == purchase_id,
            (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
        )
        .order_by(models.PurchaseInvoice.id.asc())
        .all()
    )
    active = [
        inv for inv in linked
        if str(inv.status or "").strip().lower() not in ("cancelled", "void", "reversed", "deleted")
    ]
    cumulative_paid = sum(float(inv.paid_amount or 0.0) for inv in active if float(inv.paid_amount or 0.0) > 0)
    fixed_disc = sum(float(inv.discount or 0.0) for inv in active if float(inv.discount or 0.0) > 0)
    max_grand = 0.0
    last_inv = None
    for inv in active:
        if float(inv.grand_total or 0.0) > max_grand:
            max_grand = float(inv.grand_total or 0.0)
        last_inv = inv

    orig_total = max_grand if max_grand > 0 else float(purchase.cost or 0.0)
    remaining = max(0.0, orig_total - cumulative_paid - fixed_disc)
    if remaining <= 0.01 and orig_total > 0:
        status = "Paid"
    elif cumulative_paid > 0.01:
        status = "Partial"
    else:
        status = "Unpaid"

    purchase.paid_amount = round(cumulative_paid, 2)
    purchase.discount = round(fixed_disc, 2)
    purchase.payment_status = status
    if last_inv and last_inv.payment_account:
        purchase.payment_account = last_inv.payment_account
    if last_inv and last_inv.payment_date:
        purchase.payment_date = last_inv.payment_date


def _ensure_purchase_invoice_tables(db: Session):
    """Non-destructively ensures purchase_invoices, purchase_invoice_items & payment management schema exist."""
    from services.invoice_payment_service import ensure_payment_management_schema
    ensure_payment_management_schema(db)


def _generate_unique_purchase_invoice_no(
    db: Session,
    company_id: int,
    requested_no: Optional[str],
) -> str:
    clean_req = (requested_no or "").strip()
    if clean_req:
        dup = (
            db.query(models.PurchaseInvoice.id)
            .filter(
                (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
                models.PurchaseInvoice.invoice_no == clean_req,
            )
            .first()
        )
        if not dup:
            return clean_req

    now = datetime.utcnow()
    prefix = f"PINV/{str(now.year)[2:]}{now.month:02d}/"
    existing_rows = (
        db.query(models.PurchaseInvoice.invoice_no)
        .filter(
            (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
            models.PurchaseInvoice.invoice_no.like(f"{prefix}%"),
        )
        .all()
    )
    max_seq = 0
    for (no_val,) in existing_rows:
        parts = str(no_val or "").strip().split("/")
        if parts:
            try:
                seq = int(parts[-1])
                if seq > max_seq:
                    max_seq = seq
            except ValueError:
                pass
    next_seq = max_seq + 1
    while True:
        candidate = f"{prefix}{next_seq:04d}"
        exists = (
            db.query(models.PurchaseInvoice.id)
            .filter(models.PurchaseInvoice.invoice_no == candidate)
            .first()
        )
        if not exists:
            return candidate
        next_seq += 1


def _parse_ledger_date_str(raw_date: Optional[str]) -> str:
    s = (raw_date or "").strip()
    if "/" in s:
        parts = s.split("/")
        if len(parts) == 3:
            return f"{parts[2]}-{parts[1].zfill(2)}-{parts[0].zfill(2)}"
    if "-" in s:
        return s.split("T")[0]
    return datetime.utcnow().strftime("%Y-%m-%d")


def _resolve_company_account(
    db: Session,
    company_id: int,
    account_id: Optional[int],
    account_name: Optional[str],
) -> Optional[models.Account]:
    if account_id:
        acc = (
            db.query(models.Account)
            .filter(
                models.Account.id == account_id,
                (models.Account.company_id == company_id) | (models.Account.company_id.is_(None)),
            )
            .first()
        )
        if acc:
            return acc
    clean = (account_name or "").strip()
    if not clean:
        return None
    acc = (
        db.query(models.Account)
        .filter(
            models.Account.name == clean,
            (models.Account.company_id == company_id) | (models.Account.company_id.is_(None)),
        )
        .first()
    )
    if acc:
        return acc
    # Case-insensitive fallback match within company scope
    all_accs = (
        db.query(models.Account)
        .filter((models.Account.company_id == company_id) | (models.Account.company_id.is_(None)))
        .all()
    )
    for cand in all_accs:
        if (cand.name or "").strip().lower() == clean.lower():
            return cand
    return None


def _recalc_account_balance(db: Session, company_id: int, account_name: Optional[str], account_id: Optional[int] = None):
    clean_name = (account_name or "").strip()
    if not clean_name and not account_id:
        return
    acc = _resolve_company_account(db, company_id, account_id, clean_name)
    if not acc:
        if not clean_name:
            return
        acc_type = "Bank" if "bank" in clean_name.lower() else "Cash"
        acc = models.Account(
            company_id=company_id,
            name=clean_name,
            type=acc_type,
            opening_balance=0.0,
            current_balance=0.0,
            active=1,
            created_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"),
            updated_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"),
        )
        db.add(acc)
        db.flush()

    from services.ledger_cascade_service import recalculate_account_balance
    recalculate_account_balance(db, company_id, acc.name, acc.id)
    db.flush()


def _compute_authoritative_invoice_financials(
    db: Session,
    company_id: int,
    purchase_id: Optional[int],
    grand_total: float,
    paid_amount: float,
    discount: float,
    exclude_invoice_id: Optional[int] = None,
) -> tuple[float, float, str]:
    prev_paid = 0.0
    max_grand = float(grand_total or 0.0)
    if purchase_id:
        linked_q = db.query(models.PurchaseInvoice).filter(
            models.PurchaseInvoice.purchase_id == purchase_id,
            (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
        )
        if exclude_invoice_id is not None:
            linked_q = linked_q.filter(models.PurchaseInvoice.id != exclude_invoice_id)
        for row in linked_q.all():
            if str(row.status or "").strip().lower() in ("cancelled", "void", "reversed", "deleted"):
                continue
            p = float(row.paid_amount or 0.0)
            if p > 0:
                prev_paid += p
            g = float(row.grand_total or 0.0)
            if g > max_grand:
                max_grand = g

    remaining = round(max(0.0, max_grand - prev_paid - paid_amount - discount), 2)
    cumulative = round(prev_paid + paid_amount, 2)
    if remaining <= 0.01 and max_grand > 0:
        status = "Paid"
    elif cumulative > 0.01:
        status = "Partial"
    else:
        status = "Unpaid"
    return round(prev_paid, 2), remaining, status


def _sync_purchase_invoice_ledger_backend(
    db: Session,
    inv: models.PurchaseInvoice,
    company_id: int,
    current_user: Optional[models.User] = None,
    old_payment_account: Optional[str] = None,
    delete_only: bool = False,
):
    """Creates, updates, or reverses the Daily Ledger Debit transaction for a Purchase Invoice payment."""
    try:
        bind = db.get_bind()
        if not inspect(bind).has_table("transactions"):
            return
    except Exception:
        return

    offline_id = f"PURCHASE_INVOICE_{inv.id}_PURCHASE_INVOICE_PAYMENT"
    existing = (
        db.query(models.Transaction)
        .filter(
            (models.Transaction.company_id == company_id) | (models.Transaction.company_id.is_(None)),
            (
                (models.Transaction.offline_id == offline_id)
                | (
                    (models.Transaction.source_module == "PURCHASE_INVOICE")
                    & (models.Transaction.source_record_id == inv.id)
                    & (
                        models.Transaction.offline_id.is_(None)
                        | (~models.Transaction.offline_id.like("INVPAY_%"))
                    )
                )
            ),
        )
        .first()
    )

    # Preserve independent InvoicePayment-backed Daily Ledger transactions during invoice metadata edits
    inv_pay_total = 0.0
    try:
        if inspect(db.get_bind()).has_table("invoice_payments"):
            inv_pay_rows = (
                db.query(models.InvoicePayment.amount)
                .filter(
                    models.InvoicePayment.invoice_type == "purchase_invoice",
                    models.InvoicePayment.invoice_id == inv.id,
                )
                .all()
            )
            inv_pay_total = sum(float(r[0] or 0.0) for r in inv_pay_rows)
    except Exception:
        inv_pay_total = 0.0

    paid_amt = max(0.0, float(inv.paid_amount or 0.0) - inv_pay_total)
    disc_amt = float(inv.discount or 0.0)
    bal_amt = float(inv.balance_amount or 0.0)
    raw_pay_acc = (inv.payment_account or "").strip()
    matched_acc = _resolve_company_account(db, company_id, inv.payment_account_id, raw_pay_acc)
    pay_acc = matched_acc.name if matched_acc else raw_pay_acc
    if matched_acc:
        if inv.payment_account != matched_acc.name:
            inv.payment_account = matched_acc.name
        if inv.payment_account_id != matched_acc.id:
            inv.payment_account_id = matched_acc.id

    should_remove = delete_only or paid_amt <= 0 or not pay_acc

    if existing and current_user is not None:
        VerificationLockGuard.check_mutation_allowed(
            db=db,
            current_user=current_user,
            entity_type="transactions",
            entity_id=existing.id,
            is_delete=should_remove,
        )

    before_txn = (
        {
            "id": existing.id,
            "txn_date": existing.txn_date,
            "txn_type": existing.txn_type,
            "payment_account": existing.payment_account,
            "amount": float(existing.amount or 0.0),
            "description": existing.description,
        }
        if existing
        else None
    )

    if should_remove:
        prev_acc = existing.payment_account if existing else old_payment_account
        if existing:
            if current_user is not None:
                GovernanceAuditHook.record_audit(
                    db=db,
                    actor=current_user,
                    action="DELETE_REVERSAL",
                    entity_type="transactions",
                    entity_id=existing.id,
                    company_id=company_id,
                    organisation_id=getattr(current_user, "organization_id", None),
                    before_state=before_txn,
                    metadata={
                        "reason": "Purchase Invoice deleted" if delete_only else "Purchase Invoice payment cleared",
                        "purchase_invoice_id": inv.id,
                        "purchase_id": inv.purchase_id,
                        "invoice_no": inv.invoice_no,
                    },
                )
            db.delete(existing)
            db.flush()
        if prev_acc:
            _recalc_account_balance(db, company_id, prev_acc)
        if old_payment_account and old_payment_account != prev_acc:
            _recalc_account_balance(db, company_id, old_payment_account)
        return

    status_label = "Paid" if (str(inv.status or "") == "Paid" or bal_amt <= 0.01) else "Partially Paid"
    pay_mode = (inv.payment_method or inv.payment_account_type or "").strip()
    pur_note = f" | Purchase #{inv.purchase_id}" if inv.purchase_id else ""
    mode_note = f" | Mode: {pay_mode}" if pay_mode else ""
    disc_note = f" | Discount: ₹{disc_amt:.2f}" if disc_amt > 0 else ""
    rem_clean = (getattr(inv, "remarks", None) or "").strip()
    rem_note = f" | Remark: {rem_clean}" if rem_clean else ""
    desc = f"Payment for Purchase Invoice {inv.invoice_no or ''} ({status_label}){disc_note}{rem_note}".strip()
    detail = f"Account: {pay_acc}{mode_note}{pur_note} | Status: {status_label}{disc_note}{rem_note}"
    txn_date = _parse_ledger_date_str(inv.payment_date or inv.invoice_date)
    now_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")

    prev_acc = existing.payment_account if existing else old_payment_account
    if existing:
        existing.txn_date = txn_date
        existing.txn_type = "Debit"
        existing.module = "Purchase"
        existing.category = "Raw Material"
        existing.subcategory = pay_mode or "Purchase Invoice"
        existing.payment_account = pay_acc
        existing.amount = round(paid_amt, 2)
        existing.related_record_id = inv.id
        existing.reference = inv.invoice_no
        existing.description = desc
        existing.detail = detail
        existing.remarks = rem_clean or None
        existing.updated_at = now_str
        db.flush()
        VerificationLockGuard.apply_post_mutation_transition("transactions", existing.id)
        if current_user is not None:
            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="UPDATE",
                entity_type="transactions",
                entity_id=existing.id,
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                before_state=before_txn,
                after_state={
                    "txn_date": txn_date,
                    "txn_type": "Debit",
                    "payment_account": pay_acc,
                    "amount": round(paid_amt, 2),
                    "purchase_invoice_id": inv.id,
                    "purchase_id": inv.purchase_id,
                },
            )
    else:
        new_txn = models.Transaction(
            company_id=company_id,
            offline_id=offline_id,
            txn_date=txn_date,
            txn_type="Debit",
            module="Purchase",
            category="Raw Material",
            subcategory=pay_mode or "Purchase Invoice",
            payment_account=pay_acc,
            amount=round(paid_amt, 2),
            related_record_id=inv.id,
            reference=inv.invoice_no,
            description=desc,
            detail=detail,
            remarks=rem_clean or None,
            source_module="PURCHASE_INVOICE",
            source_section="PURCHASE_INVOICE",
            source_record_id=inv.id,
            source_transaction_type="PURCHASE_INVOICE_PAYMENT",
            created_at=now_str,
            updated_at=now_str,
        )
        db.add(new_txn)
        db.flush()
        if current_user is not None:
            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="CREATE",
                entity_type="transactions",
                entity_id=new_txn.id,
                company_id=company_id,
                organisation_id=getattr(current_user, "organization_id", None),
                after_state={
                    "txn_date": txn_date,
                    "txn_type": "Debit",
                    "payment_account": pay_acc,
                    "amount": round(paid_amt, 2),
                    "purchase_invoice_id": inv.id,
                    "purchase_id": inv.purchase_id,
                },
            )

    if prev_acc and prev_acc != pay_acc:
        _recalc_account_balance(db, company_id, prev_acc)
    _recalc_account_balance(db, company_id, pay_acc, inv.payment_account_id)


def _serialize_purchase_invoice(
    inv: models.PurchaseInvoice,
    items: list[models.PurchaseInvoiceItem],
    vendor_obj: Optional[models.Vendor] = None,
    recorded_payment_totals: Optional[tuple[float, float, int]] = None,
) -> dict:
    vendor_dict = None
    if inv.vendor_snapshot:
        try:
            parsed = json.loads(inv.vendor_snapshot)
            if isinstance(parsed, dict):
                vendor_dict = parsed
        except Exception:
            vendor_dict = None
    if vendor_dict is None and vendor_obj is not None:
        vendor_dict = {
            "id": vendor_obj.id,
            "name": vendor_obj.name,
            "gstin": vendor_obj.gstin,
            "state": vendor_obj.state,
            "address": vendor_obj.address,
            "contact_person": vendor_obj.contact_person,
            "phone": vendor_obj.phone,
        }
    return {
        "id": inv.id,
        "company_id": inv.company_id,
        "purchase_id": inv.purchase_id,
        "invoice_no": inv.invoice_no,
        "invoice_date": inv.invoice_date,
        "purchase_date": inv.purchase_date,
        "vendor_id": inv.vendor_id,
        "vendor_name": (vendor_dict or {}).get("name") or (vendor_obj.name if vendor_obj else None),
        "vendor": vendor_dict,
        "vendor_snapshot": inv.vendor_snapshot,
        "same_as_vendor": inv.same_as_vendor,
        "delivery_name": inv.delivery_name,
        "delivery_address": inv.delivery_address,
        "delivery_state": inv.delivery_state,
        "delivery_contact": inv.delivery_contact,
        "delivery_phone": inv.delivery_phone,
        "weight": inv.weight,
        "weight_adj": inv.weight_adj,
        "total_weight": inv.total_weight,
        "loading_charges": inv.loading_charges,
        "freight_charges": inv.freight_charges,
        "freight_paid_by": inv.freight_paid_by,
        "vehicle_no": inv.vehicle_no,
        "lr_no": inv.lr_no,
        "transporter": inv.transporter,
        "gst_rate": inv.gst_rate,
        "is_inter_state": inv.is_inter_state,
        "subtotal": inv.subtotal,
        "taxable_amount": inv.taxable_amount,
        "cgst_amount": inv.cgst_amount,
        "sgst_amount": inv.sgst_amount,
        "igst_amount": inv.igst_amount,
        "round_off": inv.round_off,
        "grand_total": inv.grand_total,
        "previous_paid": inv.previous_paid,
        "paid_amount": inv.paid_amount,
        "discount": inv.discount,
        "balance_amount": inv.balance_amount,
        "status": inv.status,
        "payment_account": inv.payment_account,
        "payment_account_type": inv.payment_account_type,
        "payment_account_id": inv.payment_account_id,
        "payment_method": inv.payment_method,
        "payment_date": inv.payment_date,
        "remarks": inv.remarks,
        "bank_details": inv.bank_details,
        "vendor_bank_name": inv.vendor_bank_name,
        "vendor_account_no": inv.vendor_account_no,
        "vendor_ifsc": inv.vendor_ifsc,
        "vendor_account_type": inv.vendor_account_type,
        "vendor_bank_address": inv.vendor_bank_address,
        "vendor_upi_id": getattr(inv, "vendor_upi_id", None),
        "cheque_no": getattr(inv, "cheque_no", None),
        "cheque_date": getattr(inv, "cheque_date", None),
        "reference_no": getattr(inv, "reference_no", None),
        "recorded_payment_total": recorded_payment_totals[0] if recorded_payment_totals else 0.0,
        "recorded_discount_total": recorded_payment_totals[1] if recorded_payment_totals else 0.0,
        "payment_history_count": recorded_payment_totals[2] if recorded_payment_totals else 0,
        "created_at": inv.created_at,
        "items": [
            {
                "id": it.id,
                "purchase_invoice_id": it.purchase_invoice_id,
                "s_no": it.s_no,
                "product_id": it.product_id,
                "sub_type_id": getattr(it, "sub_type_id", None),
                "sub_type_name": getattr(it, "sub_type_name", None),
                "description": it.description,
                "hsn": it.hsn,
                "primary_qty": it.primary_qty,
                "secondary_qty": it.secondary_qty,
                "primary_unit": it.primary_unit,
                "secondary_unit": it.secondary_unit,
                "conversion_factor": it.conversion_factor,
                "price_per_primary": it.price_per_primary,
                "price_per_secondary": it.price_per_secondary,
                "gst_rate": it.gst_rate,
                "taxable_amount": it.taxable_amount,
                "cgst_amount": it.cgst_amount,
                "sgst_amount": it.sgst_amount,
                "igst_amount": it.igst_amount,
                "amount": it.amount,
            }
            for it in items
        ],
    }


def _require_purchase_invoice_perm(reg_db: Session, user: models.User, company_id: int, action: str):
    if RBACService.is_read_only_user(reg_db, user, company_id) and action not in ("read", "view"):
        raise HTTPException(status_code=403, detail="Read-only access: purchase invoice modifications are not permitted.")
    checks = [
        ("purchases.invoices", action),
        ("purchases.orders", action),
        ("purchases", action),
        ("purchases", "manage"),
    ]
    if action in ("update", "edit"):
        checks.extend([
            ("purchases.invoices", "edit"),
            ("purchases.orders", "edit"),
            ("purchases", "edit"),
            ("purchases", "update"),
        ])
    elif action in ("delete", "cancel"):
        checks.extend([
            ("purchases.invoices", "delete"),
            ("purchases.orders", "cancel"),
            ("purchases", "delete"),
        ])
    elif action in ("read", "view"):
        checks.extend([
            ("purchases.invoices", "view"),
            ("purchases.invoices", "view_details"),
            ("purchases.invoices", "print"),
            ("purchases.orders", "view"),
            ("purchases", "view"),
        ])
    if not any(RBACService.has_permission(reg_db, user, company_id, mod, act) for mod, act in checks):
        raise HTTPException(status_code=403, detail=f"Access Denied: Requires purchase {action} permission.")


@router.get("/purchase-invoices")
def list_purchase_invoices(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_purchase_invoice_perm(reg_db, current_user, company_id, "read")
    _ensure_purchase_invoice_tables(db)
    invs = (
        db.query(models.PurchaseInvoice)
        .filter((models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)))
        .order_by(models.PurchaseInvoice.id.desc())
        .all()
    )
    vendor_ids = {inv.vendor_id for inv in invs if inv.vendor_id is not None}
    vendors_by_id = {}
    if vendor_ids:
        for v in db.query(models.Vendor).filter(models.Vendor.id.in_(vendor_ids)).all():
            vendors_by_id[v.id] = v
    out = []
    for inv in invs:
        items = (
            db.query(models.PurchaseInvoiceItem)
            .filter(models.PurchaseInvoiceItem.purchase_invoice_id == inv.id)
            .order_by(models.PurchaseInvoiceItem.s_no.asc())
            .all()
        )
        out.append(_serialize_purchase_invoice(inv, items, vendors_by_id.get(inv.vendor_id)))
    return out


@router.get("/purchase-invoices/bulk-payments")
def list_purchase_bulk_payments(
    vendor_id: Optional[int] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_purchase_invoice_perm(reg_db, current_user, company_id, "read")
    from services.invoice_payment_service import list_bulk_payments
    return list_bulk_payments(
        db,
        is_purchase=True,
        company_id=company_id,
        party_id=vendor_id,
    )


@router.post("/purchase-invoices/bulk-payment")
def create_purchase_bulk_payment(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    _require_purchase_payment_perm(reg_db, current_user, company_id, "disburse")
    from services.invoice_payment_service import process_bulk_payment
    return process_bulk_payment(
        db,
        is_purchase=True,
        payload=payload,
        company_id=company_id,
        current_user=current_user,
        reg_db=reg_db,
        idempotency_key=x_idempotency_key,
    )


@router.get("/purchase-invoices/{invoice_id}")
def get_purchase_invoice(
    invoice_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_purchase_invoice_perm(reg_db, current_user, company_id, "read")
    _ensure_purchase_invoice_tables(db)
    inv = (
        db.query(models.PurchaseInvoice)
        .filter(
            models.PurchaseInvoice.id == invoice_id,
            (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
        )
        .first()
    )
    if not inv:
        raise HTTPException(status_code=404, detail="Purchase Invoice not found.")
    items = (
        db.query(models.PurchaseInvoiceItem)
        .filter(models.PurchaseInvoiceItem.purchase_invoice_id == inv.id)
        .order_by(models.PurchaseInvoiceItem.s_no.asc())
        .all()
    )
    vendor_obj = (
        db.query(models.Vendor).filter(models.Vendor.id == inv.vendor_id).first()
        if inv.vendor_id
        else None
    )
    from services.invoice_payment_service import from_paise, get_recorded_invoice_payment_totals
    rec_p, rec_d, rec_cnt = get_recorded_invoice_payment_totals(
        db, is_purchase=True, invoice_id=inv.id, company_id=inv.company_id or company_id
    )
    return _serialize_purchase_invoice(
        inv, items, vendor_obj, recorded_payment_totals=(from_paise(rec_p), from_paise(rec_d), rec_cnt)
    )


@router.post("/purchase-invoices")
def create_purchase_invoice(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    _require_purchase_invoice_perm(reg_db, current_user, company_id, "create")
    _ensure_purchase_invoice_tables(db)

    if x_idempotency_key:
        cached = IdempotencyGuard.check_or_reserve(x_idempotency_key, current_user.id, payload, tenant_id=company_id)
        if cached:
            return cached[1]

    items_payload = payload.get("items") or []
    inv_fields = {
        k: v for k, v in payload.items()
        if k not in ("items", "id", "company_id") and hasattr(models.PurchaseInvoice, k)
    }
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, company_id, inv_fields.get("invoice_date"), action_label="create purchase invoice")
    raw_freight_by = str(inv_fields.get("freight_paid_by") or "Buyer").strip()
    if raw_freight_by.lower() == "none":
        inv_fields["freight_paid_by"] = "None"
        inv_fields["loading_charges"] = 0.0
        inv_fields["freight_charges"] = 0.0
    elif raw_freight_by.lower() == "seller":
        inv_fields["freight_paid_by"] = "Seller"
    elif raw_freight_by.lower() == "buyer":
        inv_fields["freight_paid_by"] = "Buyer"

    try:
        paid_amt = float(inv_fields.get("paid_amount") or 0.0)
        disc_amt = float(inv_fields.get("discount") or 0.0)
        grand_tot = float(inv_fields.get("grand_total") or 0.0)
    except (TypeError, ValueError):
        if x_idempotency_key:
            IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
        raise HTTPException(status_code=400, detail="Invalid numeric payment or total amount.")

    if paid_amt < 0 or disc_amt < 0:
        if x_idempotency_key:
            IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
        raise HTTPException(status_code=400, detail="Paid amount and discount cannot be negative.")

    if paid_amt > 0 and not (str(inv_fields.get("payment_account") or "").strip() or inv_fields.get("payment_account_id")):
        if x_idempotency_key:
            IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
        raise HTTPException(status_code=400, detail="Payment Account is required when Paid Amount > 0.")

    purchase_id = inv_fields.get("purchase_id")
    if purchase_id is not None:
        try:
            purchase_id = int(purchase_id)
            inv_fields["purchase_id"] = purchase_id
        except (TypeError, ValueError):
            if x_idempotency_key:
                IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
            raise HTTPException(status_code=400, detail="Invalid linked purchase_id.")

    vendor_obj = None
    purchase = None
    if purchase_id is not None:
        purchase = (
            db.query(models.RawMaterialPurchase)
            .filter(
                models.RawMaterialPurchase.id == purchase_id,
                (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)),
            )
            .first()
        )
        if not purchase:
            if x_idempotency_key:
                IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
            raise HTTPException(status_code=404, detail=f"Linked purchase #{purchase_id} not found.")
        if purchase.vendor_id is not None:
            if inv_fields.get("vendor_id") is not None and int(inv_fields["vendor_id"]) != int(purchase.vendor_id):
                if x_idempotency_key:
                    IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
                raise HTTPException(status_code=400, detail="Invoice vendor must match the linked purchase vendor.")
            inv_fields["vendor_id"] = purchase.vendor_id
        if not inv_fields.get("purchase_date") and purchase.date:
            inv_fields["purchase_date"] = purchase.date.strftime("%d/%m/%Y") if hasattr(purchase.date, "strftime") else str(purchase.date)[:10]

    if inv_fields.get("vendor_id") is not None:
        vendor_obj = (
            db.query(models.Vendor)
            .filter(
                models.Vendor.id == inv_fields["vendor_id"],
                (models.Vendor.company_id == company_id) | (models.Vendor.company_id.is_(None)),
            )
            .first()
        )
        if vendor_obj and not inv_fields.get("vendor_snapshot"):
            inv_fields["vendor_snapshot"] = json.dumps(
                {
                    "id": vendor_obj.id,
                    "name": vendor_obj.name,
                    "gstin": vendor_obj.gstin or "",
                    "state": vendor_obj.state or "",
                    "address": vendor_obj.address or "",
                    "contact_person": vendor_obj.contact_person or "",
                    "phone": vendor_obj.phone or "",
                }
            )

    prev_paid, auth_balance, auth_status = _compute_authoritative_invoice_financials(
        db=db,
        company_id=company_id,
        purchase_id=purchase_id,
        grand_total=grand_tot,
        paid_amount=paid_amt,
        discount=disc_amt,
    )
    inv_fields["previous_paid"] = prev_paid
    inv_fields["balance_amount"] = auth_balance
    if str(inv_fields.get("status") or "").strip().lower() not in ("cancelled", "void", "reversed", "deleted"):
        inv_fields["status"] = auth_status

    inv_fields["invoice_no"] = _generate_unique_purchase_invoice_no(
        db, company_id, inv_fields.get("invoice_no")
    )
    inv_fields["company_id"] = company_id
    inv_fields.setdefault("created_at", datetime.utcnow().isoformat())

    try:
        db_inv = models.PurchaseInvoice(**inv_fields)
        db.add(db_inv)
        db.flush()

        created_items = []
        for idx, it in enumerate(items_payload, start=1):
            item_fields = {
                k: v for k, v in it.items()
                if k not in ("id", "company_id", "purchase_invoice_id") and hasattr(models.PurchaseInvoiceItem, k)
            }
            if item_fields.get("sub_type_id") is not None:
                sub_obj = db.query(models.ProductSubType).filter(
                    models.ProductSubType.id == item_fields["sub_type_id"]
                ).first()
                if sub_obj and not item_fields.get("sub_type_name"):
                    item_fields["sub_type_name"] = sub_obj.name
            item_fields["company_id"] = company_id
            item_fields["purchase_invoice_id"] = db_inv.id
            item_fields.setdefault("s_no", idx)
            db_item = models.PurchaseInvoiceItem(**item_fields)
            db.add(db_item)
            created_items.append(db_item)

        _sync_purchase_payment_summary_backend(db, db_inv.purchase_id, company_id)
        _sync_purchase_invoice_ledger_backend(db, db_inv, company_id, current_user=current_user)
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="CREATE",
            entity_type="purchase_invoices",
            entity_id=db_inv.id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            after_state={
                "invoice_no": db_inv.invoice_no,
                "grand_total": db_inv.grand_total,
                "paid_amount": db_inv.paid_amount,
                "balance_amount": db_inv.balance_amount,
                "status": db_inv.status,
                "purchase_id": db_inv.purchase_id,
            },
        )
        db.commit()
    except HTTPException:
        db.rollback()
        if x_idempotency_key:
            IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
        raise
    except Exception as exc:
        db.rollback()
        if x_idempotency_key:
            IdempotencyGuard.record_failed(x_idempotency_key, current_user.id, tenant_id=company_id)
        raise HTTPException(status_code=400, detail=f"Failed to create purchase invoice: {str(exc)}")

    db.refresh(db_inv)
    for it in created_items:
        db.refresh(it)
    result = _serialize_purchase_invoice(db_inv, created_items, vendor_obj)
    if x_idempotency_key:
        IdempotencyGuard.record_completed(x_idempotency_key, current_user.id, 200, result, tenant_id=company_id)
    return result


@router.put("/purchase-invoices/{invoice_id}")
def update_purchase_invoice(
    invoice_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_purchase_invoice_perm(reg_db, current_user, company_id, "update")
    _ensure_purchase_invoice_tables(db)
    db_inv = LockManager.acquire_level1_entity(db, models.PurchaseInvoice, invoice_id)
    if not db_inv:
        raise HTTPException(status_code=404, detail="Purchase Invoice not found.")
    TenantGuard.validate_record_access(db, current_user, db_inv)
    VerificationLockGuard.check_mutation_allowed(
        db=db, current_user=current_user, entity_type="purchase_invoices", entity_id=invoice_id
    )
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, company_id, db_inv.invoice_date, action_label="edit purchase invoice")
    if payload.get("invoice_date"):
        ensure_period_open_for_date(db, company_id, payload.get("invoice_date"), action_label="move purchase invoice")

    old_purchase_id = db_inv.purchase_id
    old_payment_account = db_inv.payment_account
    before_state = {
        "invoice_no": db_inv.invoice_no,
        "grand_total": db_inv.grand_total,
        "paid_amount": db_inv.paid_amount,
        "balance_amount": db_inv.balance_amount,
        "payment_account": db_inv.payment_account,
    }
    try:
        for k, v in payload.items():
            if k in ("items", "id", "company_id", "created_at"):
                continue
            if k == "invoice_no":
                clean_no = str(v or "").strip()
                if not clean_no:
                    clean_no = _generate_unique_purchase_invoice_no(db, company_id, None)
                else:
                    dup_no = (
                        db.query(models.PurchaseInvoice.id)
                        .filter(
                            models.PurchaseInvoice.id != invoice_id,
                            (models.PurchaseInvoice.company_id == company_id) | (models.PurchaseInvoice.company_id.is_(None)),
                            models.PurchaseInvoice.invoice_no == clean_no,
                        )
                        .first()
                    )
                    if dup_no:
                        raise HTTPException(status_code=400, detail=f"Purchase Invoice number '{clean_no}' already exists.")
                db_inv.invoice_no = clean_no
                continue
            if hasattr(models.PurchaseInvoice, k):
                setattr(db_inv, k, v)
        raw_freight_by = str(db_inv.freight_paid_by or "Buyer").strip()
        if raw_freight_by.lower() == "none":
            db_inv.freight_paid_by = "None"
            db_inv.loading_charges = 0.0
            db_inv.freight_charges = 0.0
        elif raw_freight_by.lower() == "seller":
            db_inv.freight_paid_by = "Seller"
        elif raw_freight_by.lower() == "buyer":
            db_inv.freight_paid_by = "Buyer"
        if "payment_account" in payload and "payment_account_id" not in payload:
            db_inv.payment_account_id = None

        new_paid = float(db_inv.paid_amount or 0.0)
        new_disc = float(db_inv.discount or 0.0)
        if new_paid < 0 or new_disc < 0:
            raise HTTPException(status_code=400, detail="Paid amount and discount cannot be negative.")
        if new_paid > 0 and not (str(db_inv.payment_account or "").strip() or db_inv.payment_account_id):
            raise HTTPException(status_code=400, detail="Payment Account is required when Paid Amount > 0.")

        if db_inv.purchase_id is not None:
            pur_chk = (
                db.query(models.RawMaterialPurchase)
                .filter(
                    models.RawMaterialPurchase.id == db_inv.purchase_id,
                    (models.RawMaterialPurchase.company_id == company_id) | (models.RawMaterialPurchase.company_id.is_(None)),
                )
                .first()
            )
            if not pur_chk:
                raise HTTPException(status_code=404, detail=f"Linked purchase #{db_inv.purchase_id} not found.")

        prev_paid, auth_balance, auth_status = _compute_authoritative_invoice_financials(
            db=db,
            company_id=company_id,
            purchase_id=db_inv.purchase_id,
            grand_total=float(db_inv.grand_total or 0.0),
            paid_amount=new_paid,
            discount=new_disc,
            exclude_invoice_id=invoice_id,
        )
        from services.invoice_payment_service import (
            from_paise,
            validate_invoice_edit_against_payment_history,
        )
        rec_p, rec_d, rec_cnt = validate_invoice_edit_against_payment_history(
            db,
            is_purchase=True,
            invoice_id=invoice_id,
            new_grand_total=float(db_inv.grand_total or 0.0),
            new_paid_amount=new_paid,
            new_discount=new_disc,
            previous_paid=prev_paid,
            company_id=db_inv.company_id or company_id,
        )
        db_inv.previous_paid = prev_paid
        db_inv.balance_amount = auth_balance
        if str(db_inv.status or "").strip().lower() not in ("cancelled", "void", "reversed", "deleted"):
            db_inv.status = auth_status

        if "items" in payload:
            db.query(models.PurchaseInvoiceItem).filter(
                models.PurchaseInvoiceItem.purchase_invoice_id == invoice_id
            ).delete()
            created_items = []
            for idx, it in enumerate(payload.get("items") or [], start=1):
                item_fields = {
                    k: v for k, v in it.items()
                    if k not in ("id", "company_id", "purchase_invoice_id") and hasattr(models.PurchaseInvoiceItem, k)
                }
                if item_fields.get("sub_type_id") is not None:
                    sub_obj = db.query(models.ProductSubType).filter(
                        models.ProductSubType.id == item_fields["sub_type_id"]
                    ).first()
                    if sub_obj and not item_fields.get("sub_type_name"):
                        item_fields["sub_type_name"] = sub_obj.name
                item_fields["company_id"] = db_inv.company_id
                item_fields["purchase_invoice_id"] = db_inv.id
                item_fields.setdefault("s_no", idx)
                db_item = models.PurchaseInvoiceItem(**item_fields)
                db.add(db_item)
                created_items.append(db_item)
        else:
            created_items = (
                db.query(models.PurchaseInvoiceItem)
                .filter(models.PurchaseInvoiceItem.purchase_invoice_id == invoice_id)
                .order_by(models.PurchaseInvoiceItem.s_no.asc())
                .all()
            )

        if old_purchase_id and old_purchase_id != db_inv.purchase_id:
            _sync_purchase_payment_summary_backend(db, old_purchase_id, company_id)
        _sync_purchase_payment_summary_backend(db, db_inv.purchase_id, company_id)
        _sync_purchase_invoice_ledger_backend(
            db, db_inv, company_id, current_user=current_user, old_payment_account=old_payment_account
        )

        VerificationLockGuard.apply_post_mutation_transition("purchase_invoices", invoice_id)
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="UPDATE",
            entity_type="purchase_invoices",
            entity_id=invoice_id,
            company_id=db_inv.company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
            after_state={
                "invoice_no": db_inv.invoice_no,
                "grand_total": db_inv.grand_total,
                "paid_amount": db_inv.paid_amount,
                "balance_amount": db_inv.balance_amount,
                "payment_account": db_inv.payment_account,
            },
        )
        db.commit()
    except HTTPException:
        db.rollback()
        raise
    except Exception as exc:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"Failed to update purchase invoice: {str(exc)}")

    db.refresh(db_inv)
    for it in created_items:
        db.refresh(it)
    vendor_obj = (
        db.query(models.Vendor).filter(models.Vendor.id == db_inv.vendor_id).first()
        if db_inv.vendor_id
        else None
    )
    return _serialize_purchase_invoice(
        db_inv,
        created_items,
        vendor_obj,
        recorded_payment_totals=(from_paise(rec_p), from_paise(rec_d), rec_cnt),
    )


@router.delete("/purchase-invoices/{invoice_id}")
def delete_purchase_invoice(
    invoice_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_purchase_invoice_perm(reg_db, current_user, company_id, "delete")
    _ensure_purchase_invoice_tables(db)
    db_inv = LockManager.acquire_level1_entity(db, models.PurchaseInvoice, invoice_id)
    if not db_inv:
        raise HTTPException(status_code=404, detail="Purchase Invoice not found.")
    TenantGuard.validate_record_access(db, current_user, db_inv)
    VerificationLockGuard.check_mutation_allowed(
        db=db, current_user=current_user, entity_type="purchase_invoices", entity_id=invoice_id, is_delete=True
    )
    from services.financial_period_service import ensure_period_open_for_date
    ensure_period_open_for_date(db, db_inv.company_id or company_id, db_inv.invoice_date, action_label="delete purchase invoice")

    purchase_id = db_inv.purchase_id
    before_state = {
        "invoice_no": db_inv.invoice_no,
        "grand_total": db_inv.grand_total,
        "paid_amount": db_inv.paid_amount,
        "payment_account": db_inv.payment_account,
    }
    try:
        _sync_purchase_invoice_ledger_backend(db, db_inv, company_id, current_user=current_user, delete_only=True)
        delete_linked_ledger_transactions(
            db,
            company_id,
            source_modules=("PURCHASE_INVOICE",),
            record_ids=[invoice_id],
        )
        if inspect(db.get_bind()).has_table("invoice_payments"):
            db.query(models.InvoicePayment).filter(
                models.InvoicePayment.invoice_type == "purchase_invoice",
                models.InvoicePayment.invoice_id == invoice_id,
            ).delete()
        db.query(models.PurchaseInvoiceItem).filter(
            models.PurchaseInvoiceItem.purchase_invoice_id == invoice_id
        ).delete()
        db.delete(db_inv)
        db.flush()
        _sync_purchase_payment_summary_backend(db, purchase_id, company_id)
        VerificationLockGuard.apply_post_mutation_transition("purchase_invoices", invoice_id, is_delete=True)
        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="DELETE",
            entity_type="purchase_invoices",
            entity_id=invoice_id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
            metadata={"deleted": True},
        )
        db.commit()
    except HTTPException:
        db.rollback()
        raise
    except Exception as exc:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"Failed to delete purchase invoice: {str(exc)}")
    return {"status": "deleted"}


def _require_purchase_payment_perm(reg_db: Session, user: models.User, company_id: int, action: str = "disburse"):
    if RBACService.is_read_only_user(reg_db, user, company_id) and action not in ("read", "view"):
        raise HTTPException(status_code=403, detail="Read-only access: payment modifications are not permitted.")
    if action in ("read", "view"):
        checks = [
            ("purchases.payments", "view"),
            ("purchases.invoices", "view"),
            ("purchases.orders", "view"),
            ("purchases", "view"),
            ("purchases", "read"),
        ]
    else:
        checks = [
            ("purchases.payments", "disburse"),
            ("purchases.payments", "manage"),
            ("purchases.orders", "edit"),
            ("purchases.orders", "create"),
            ("purchases", "update"),
            ("purchases", "edit"),
            ("purchases", "manage"),
        ]
    if not any(RBACService.has_permission(reg_db, user, company_id, mod, act) for mod, act in checks):
        raise HTTPException(status_code=403, detail="Access Denied: Requires purchase payment permission.")


@router.get("/vendors/{vendor_id}/eligible-purchase-invoices")
def get_vendor_eligible_purchase_invoices(
    vendor_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_purchase_payment_perm(reg_db, current_user, company_id, "read")
    from services.invoice_payment_service import resolve_eligible_purchase_invoices
    return resolve_eligible_purchase_invoices(db, company_id, vendor_id)


@router.get("/purchase-invoices/{invoice_id}/payments")
def get_purchase_invoice_payments(
    invoice_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_purchase_payment_perm(reg_db, current_user, company_id, "read")
    from services.invoice_payment_service import list_invoice_payments
    return list_invoice_payments(db, is_purchase=True, invoice_id=invoice_id, company_id=company_id)





@router.post("/purchase-invoices/{invoice_id}/payments")
def create_purchase_invoice_payment(
    invoice_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
    x_idempotency_key: Optional[str] = Header(None),
):
    _require_purchase_payment_perm(reg_db, current_user, company_id, "disburse")
    from services.invoice_payment_service import process_individual_payment
    return process_individual_payment(
        db,
        is_purchase=True,
        invoice_id=invoice_id,
        payload=payload,
        company_id=company_id,
        current_user=current_user,
        reg_db=reg_db,
        idempotency_key=x_idempotency_key,
    )
