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
from services.rounding_service import resolve_invoice_total_with_rule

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
    if float(getattr(db_product, "opening_stock_primary", 0.0) or 0.0) == 0.0 and float(db_product.stock_primary or 0.0) > 0.0:
        db_product.opening_stock_primary = float(db_product.stock_primary)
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
    products = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None))
    ).options(
        joinedload(models.Product.product_type),
        joinedload(models.Product.sub_type),
    ).all()
    if products:
        prod_map = {p.id: p for p in products}
        stock_map, sec_stock_map, _adj, details = _compute_detailed_company_stock_breakdown(
            db, company_id, prod_map
        )
        changed = False
        for prod in products:
            det = details.get(prod.id, {})
            comp_pri = float(det.get("computed_stock_primary", 0.0) or 0.0)
            if abs(round(float(prod.stock_primary or 0.0), 4) - comp_pri) > 1e-6:
                prod.stock_primary = comp_pri
                changed = True
            comp_sec = det.get("computed_stock_secondary")
            if _has_secondary_unit(prod) and comp_sec is not None:
                cur_sec = getattr(prod, "stock_secondary", None)
                if cur_sec is None or abs(round(float(cur_sec), 4) - float(comp_sec)) > 1e-6:
                    prod.stock_secondary = float(comp_sec)
                    changed = True
        if changed and not RBACService.is_read_only_user(reg_db, current_user, company_id):
            try:
                db.commit()
            except Exception:
                db.rollback()
    return products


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
    if not products:
        return []

    target_date_str = target_date.strftime("%Y-%m-%d")
    prod_map = {p.id: p for p in products}
    _stock_map, _sec_map, _adj, details = _compute_detailed_company_stock_breakdown(
        db, company_id, prod_map, as_of_date=target_date_str
    )

    result = []
    for product in products:
        det = details.get(product.id, {})
        stock_at_date = round(float(det.get("computed_stock_primary", 0.0) or 0.0), 4)
        sec_at_date = det.get("computed_stock_secondary")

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

    sync_product_stock_from_sources(db, company_id, product, skip_if_manually_adjusted=False)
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


def _parse_signed_stock_qty(raw_value, field_name: str) -> Optional[float]:
    """Parses a finite (positive, negative, or zero) stock adjustment quantity or raises HTTP 400."""
    if raw_value is None or (isinstance(raw_value, str) and not raw_value.strip()):
        return None
    if isinstance(raw_value, bool):
        raise HTTPException(status_code=400, detail=f"Invalid '{field_name}': must be a number.")
    try:
        val = float(raw_value)
    except (TypeError, ValueError):
        raise HTTPException(status_code=400, detail=f"Invalid '{field_name}': must be numeric.")
    if not math.isfinite(val):
        raise HTTPException(status_code=400, detail=f"Invalid '{field_name}': must be finite.")
    return val


def _normalize_iso_date_str(raw_date) -> str:
    """Normalizes an adjustment date input to YYYY-MM-DD (defaults to UTC today)."""
    if raw_date is None or not str(raw_date).strip():
        return datetime.utcnow().strftime("%Y-%m-%d")
    txt = str(raw_date).strip()
    candidate = txt[:10]
    try:
        datetime.strptime(candidate, "%Y-%m-%d")
        return candidate
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid adjustment_date format. Expected YYYY-MM-DD.")


def _resolve_stock_adjustment_deltas(product: models.Product, payload: dict):
    """Validates signed Primary/Secondary adjustment deltas honoring product auto_convert."""
    has_secondary = _has_secondary_unit(product)
    auto_conv = bool(getattr(product, "auto_convert", False))
    raw_conv = getattr(product, "conversion_factor", None)
    conv_factor = float(raw_conv) if raw_conv is not None else 0.0

    raw_pri = _parse_signed_stock_qty(payload.get("adjustment_primary"), "adjustment_primary")
    raw_sec = _parse_signed_stock_qty(payload.get("adjustment_secondary"), "adjustment_secondary")
    if raw_pri is None and raw_sec is None:
        raise HTTPException(status_code=400, detail="Missing 'adjustment_primary' or 'adjustment_secondary'.")

    if not has_secondary:
        adj_pri = round(float(raw_pri if raw_pri is not None else 0.0), 4)
        if abs(adj_pri) < 1e-9:
            raise HTTPException(status_code=400, detail="Adjustment quantity must be non-zero.")
        return adj_pri, None, conv_factor, False, auto_conv

    if auto_conv:
        if not math.isfinite(conv_factor) or conv_factor <= 0:
            raise HTTPException(
                status_code=400,
                detail="Invalid product conversion ratio: conversion_factor must be greater than 0.",
            )
        last_edited = str(payload.get("last_edited_unit") or "").strip().lower()
        if raw_pri is not None and raw_sec is not None:
            expected_pri = raw_sec * conv_factor
            tolerance = max(0.01, abs(conv_factor) * 0.00051)
            if abs(raw_pri - expected_pri) > tolerance:
                raise HTTPException(
                    status_code=400,
                    detail=(
                        f"Primary adjustment ({round(raw_pri, 4)}) and Secondary adjustment "
                        f"({round(raw_sec, 4)}) do not match conversion ratio {conv_factor}."
                    ),
                )
        if raw_pri is not None and (last_edited != "secondary" or raw_sec is None):
            adj_pri = round(raw_pri, 4)
            adj_sec = round(adj_pri / conv_factor, 4)
        else:
            adj_sec = round(float(raw_sec or 0.0), 4)
            adj_pri = round(adj_sec * conv_factor, 4)
        if abs(adj_pri) < 1e-9 and abs(adj_sec) < 1e-9:
            raise HTTPException(status_code=400, detail="Adjustment quantity must be non-zero.")
        return adj_pri, adj_sec, conv_factor, True, True

    # Auto Convert OFF: Primary and Secondary adjustments are completely independent
    adj_pri = round(float(raw_pri if raw_pri is not None else 0.0), 4)
    adj_sec = round(float(raw_sec if raw_sec is not None else 0.0), 4)
    if abs(adj_pri) < 1e-9 and abs(adj_sec) < 1e-9:
        raise HTTPException(status_code=400, detail="Enter a non-zero Primary or Secondary adjustment quantity.")
    return adj_pri, adj_sec, conv_factor, True, False


def _serialize_stock_adjustment(adj: models.StockAdjustment) -> dict:
    return {
        "id": adj.id,
        "company_id": adj.company_id,
        "offline_id": adj.offline_id,
        "product_id": adj.product_id,
        "adjustment_date": adj.adjustment_date,
        "adjustment_primary": round(float(adj.adjustment_primary or 0.0), 4),
        "adjustment_secondary": round(float(adj.adjustment_secondary), 4) if adj.adjustment_secondary is not None else None,
        "reason": adj.reason,
        "previous_stock_primary": round(float(adj.previous_stock_primary or 0.0), 4),
        "previous_stock_secondary": round(float(adj.previous_stock_secondary), 4) if adj.previous_stock_secondary is not None else None,
        "new_stock_primary": round(float(adj.new_stock_primary or 0.0), 4),
        "new_stock_secondary": round(float(adj.new_stock_secondary), 4) if adj.new_stock_secondary is not None else None,
        "status": adj.status or ("Reversed" if adj.is_reversed else "Active"),
        "is_reversed": bool(adj.is_reversed),
        "reversed_by": adj.reversed_by,
        "reversed_at": adj.reversed_at,
        "reversal_reason": adj.reversal_reason,
        "replaces_adjustment_id": adj.replaces_adjustment_id,
        "created_by": adj.created_by,
        "created_by_name": adj.created_by_name,
        "created_at": adj.created_at,
        "updated_by": adj.updated_by,
        "updated_at": adj.updated_at,
    }


def _require_adjustment_permission(reg_db: Session, current_user: models.User, company_id: int, action: str = "create"):
    if RBACService.is_read_only_user(reg_db, current_user, company_id) and action != "view":
        raise HTTPException(status_code=403, detail="Read-only access: stock adjustments are not permitted.")
    checks = []
    if action == "view":
        checks.extend([
            ("inventory.adjustments", "view"),
            ("inventory.adjustments", "manage"),
            ("inventory.stock", "view"),
            ("inventory.products", "view"),
            ("inventory", "view"),
            ("inventory", "manage"),
        ])
    else:
        checks.extend([
            ("inventory.adjustments", action),
            ("inventory.adjustments", "create"),
            ("inventory.adjustments", "edit"),
            ("inventory.adjustments", "manage"),
            ("inventory.items", "manage"),
            ("inventory", "update"),
            ("inventory", "manage"),
            ("inventory", "create"),
            ("inventory.products", "edit"),
            ("inventory.products", "manage"),
        ])
    if not any(RBACService.has_permission(reg_db, current_user, company_id, mod, act) for mod, act in checks):
        raise HTTPException(status_code=403, detail="Access Denied: Requires inventory adjustment permission.")


def _parse_non_negative_opt_qty(raw_value, field_name: str) -> Optional[float]:
    if raw_value is None or (isinstance(raw_value, str) and not raw_value.strip()):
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
        raise HTTPException(status_code=400, detail="Opening stock quantity cannot be negative.")
    return val


@router.post("/products/{product_id}/stock-adjustments")
def create_product_stock_adjustment(
    product_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    """Records a delta Stock Adjustment (and/or Opening Stock update) and automatically recalculates Current Stock."""
    _require_adjustment_permission(reg_db, current_user, company_id, "create")

    if any(payload.get(forbidden) is not None for forbidden in ("new_stock_primary", "new_stock_secondary")):
        raise HTTPException(
            status_code=400,
            detail="Current Stock is read-only and automatically calculated. Use Opening Stock or Stock Adjustment fields instead.",
        )

    opening_pri_raw = _parse_non_negative_opt_qty(payload.get("opening_stock_primary"), "opening_stock_primary")
    opening_sec_raw = _parse_non_negative_opt_qty(payload.get("opening_stock_secondary"), "opening_stock_secondary")

    reason = str(payload.get("reason") or "").strip()[:500]
    adj_date = _normalize_iso_date_str(payload.get("adjustment_date"))
    idempotency_key = str(payload.get("idempotency_key") or "").strip()[:255] or None

    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id,
    ).first()
    if not product:
        raise HTTPException(status_code=404, detail="Product not found.")

    eff_cid = getattr(product, "company_id", None) or company_id

    if idempotency_key:
        existing_adj = (
            db.query(models.StockAdjustment)
            .filter(
                models.StockAdjustment.company_id == eff_cid,
                models.StockAdjustment.product_id == product.id,
                models.StockAdjustment.offline_id == idempotency_key,
            )
            .first()
        )
        if existing_adj:
            sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=False)
            db.commit()
            _s, _sec, _a, det_map = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
            return {
                "adjustment": _serialize_stock_adjustment(existing_adj),
                "id": product.id,
                "stock_primary": round(float(product.stock_primary or 0.0), 4),
                "stock_secondary": round(float(product.stock_secondary), 4) if product.stock_secondary is not None else None,
                "opening_stock_primary": round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4),
                "opening_stock_secondary": getattr(product, "opening_stock_secondary", None),
                "breakdown": det_map.get(product.id, {}),
                "duplicate_prevented": True,
            }
        existing_open = (
            db.query(models.InventoryLedger)
            .filter(
                models.InventoryLedger.company_id == eff_cid,
                models.InventoryLedger.item_id == product.id,
                models.InventoryLedger.source_module == "Opening Balance",
                models.InventoryLedger.offline_id == idempotency_key,
            )
            .first()
        )
        if existing_open:
            sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=False)
            db.commit()
            _s, _sec, _a, det_map = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
            return {
                "adjustment": None,
                "id": product.id,
                "stock_primary": round(float(product.stock_primary or 0.0), 4),
                "stock_secondary": round(float(product.stock_secondary), 4) if product.stock_secondary is not None else None,
                "opening_stock_primary": round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4),
                "opening_stock_secondary": getattr(product, "opening_stock_secondary", None),
                "breakdown": det_map.get(product.id, {}),
                "duplicate_prevented": True,
            }

    raw_adj_pri = _parse_signed_stock_qty(payload.get("adjustment_primary"), "adjustment_primary")
    raw_adj_sec = _parse_signed_stock_qty(payload.get("adjustment_secondary"), "adjustment_secondary")
    has_nonzero_delta = (raw_adj_pri is not None and abs(raw_adj_pri) >= 1e-9) or (
        raw_adj_sec is not None and abs(raw_adj_sec) >= 1e-9
    )

    has_secondary = _has_secondary_unit(product)
    auto_conv = bool(getattr(product, "auto_convert", False))
    raw_conv = getattr(product, "conversion_factor", None)
    conv_factor = float(raw_conv) if raw_conv is not None else 0.0

    # Check Opening Stock edits first
    old_op_pri = round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4)
    old_op_sec_raw = getattr(product, "opening_stock_secondary", None)
    old_op_sec = round(float(old_op_sec_raw), 4) if old_op_sec_raw is not None else None
    new_op_pri = old_op_pri
    new_op_sec = old_op_sec
    opening_changed = False
    if opening_pri_raw is not None or opening_sec_raw is not None:
        last_open_unit = str(payload.get("opening_last_edited_unit") or payload.get("last_edited_unit") or "").strip().lower()
        if auto_conv and has_secondary:
            if not math.isfinite(conv_factor) or conv_factor <= 0:
                raise HTTPException(
                    status_code=400,
                    detail="Invalid product conversion ratio: conversion_factor must be greater than 0.",
                )
            if opening_pri_raw is not None and (last_open_unit != "secondary" or opening_sec_raw is None):
                new_op_pri = round(opening_pri_raw, 4)
                new_op_sec = round(new_op_pri / conv_factor, 4)
            elif opening_sec_raw is not None:
                new_op_sec = round(opening_sec_raw, 4)
                new_op_pri = round(new_op_sec * conv_factor, 4)
        else:
            if opening_pri_raw is not None:
                new_op_pri = round(opening_pri_raw, 4)
            if has_secondary and opening_sec_raw is not None:
                new_op_sec = round(opening_sec_raw, 4)
        opening_changed = abs(new_op_pri - old_op_pri) > 1e-6 or (
            has_secondary
            and new_op_sec is not None
            and abs(float(new_op_sec) - float(old_op_sec or 0.0)) > 1e-6
        )

    if not has_nonzero_delta and not opening_changed:
        raise HTTPException(
            status_code=400,
            detail="Enter a non-zero Stock Adjustment quantity or modify Opening Stock.",
        )

    if has_nonzero_delta and not reason:
        raise HTTPException(status_code=400, detail="Adjustment Reason is required.")

    _s_pre, _sec_pre, _adj_pre, det_pre = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
    pre_info = det_pre.get(product.id, {})
    prev_pri = round(float(pre_info.get("computed_stock_primary", 0.0) or 0.0), 4)
    prev_sec_raw = pre_info.get("computed_stock_secondary")
    prev_sec = round(float(prev_sec_raw), 4) if prev_sec_raw is not None else None

    now_iso = datetime.utcnow().isoformat()
    p_unit = str(product.primary_unit or "Primary").strip()
    s_unit = str(product.secondary_unit or "Secondary").strip()

    if opening_changed:
        product.opening_stock_primary = new_op_pri
        if has_secondary and new_op_sec is not None:
            product.opening_stock_secondary = new_op_sec
        op_diff_pri = round(new_op_pri - old_op_pri, 4)
        op_reason = reason or "Opening Balance Update"
        op_notes = (
            f"Opening Stock Updated: {op_reason} ({new_op_pri:g} {p_unit} / {new_op_sec or 0:g} {s_unit})"
            if has_secondary and new_op_sec is not None
            else f"Opening Stock Updated: {op_reason} ({new_op_pri:g} {p_unit})"
        )[:255]
        db.add(models.InventoryLedger(
            company_id=eff_cid,
            offline_id=None if has_nonzero_delta else idempotency_key,
            date=adj_date,
            item_id=product.id,
            item_type="Product",
            transaction_type="StockIn" if op_diff_pri >= 0 else "StockOut",
            quantity=abs(op_diff_pri),
            source_module="Opening Balance",
            source_record_id=product.id,
            notes=op_notes,
            created_at=now_iso,
        ))

    adj = None
    if has_nonzero_delta:
        adj_pri, adj_sec, conv_factor, has_secondary, _auto_conv = _resolve_stock_adjustment_deltas(product, payload)
        # Re-read base stock after opening update so previous/new snapshots on StockAdjustment are exact
        if opening_changed:
            db.flush()
            _s_mid, _sec_mid, _a_mid, det_mid = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
            mid_info = det_mid.get(product.id, {})
            prev_pri = round(float(mid_info.get("computed_stock_primary", 0.0) or 0.0), 4)
            prev_sec_raw = mid_info.get("computed_stock_secondary")
            prev_sec = round(float(prev_sec_raw), 4) if prev_sec_raw is not None else None

        adj = models.StockAdjustment(
            company_id=eff_cid,
            offline_id=idempotency_key,
            product_id=product.id,
            adjustment_date=adj_date,
            adjustment_primary=adj_pri,
            adjustment_secondary=adj_sec,
            reason=reason,
            previous_stock_primary=prev_pri,
            previous_stock_secondary=prev_sec,
            new_stock_primary=prev_pri,
            new_stock_secondary=prev_sec,
            status="Active",
            is_reversed=False,
            created_by=getattr(current_user, "id", None),
            created_by_name=getattr(current_user, "full_name", None) or getattr(current_user, "username", None),
            created_at=now_iso,
            updated_by=getattr(current_user, "id", None),
            updated_at=now_iso,
        )
        db.add(adj)
        db.flush()

        sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=False)
        new_pri = round(float(product.stock_primary or 0.0), 4)
        new_sec = round(float(product.stock_secondary), 4) if (has_secondary and product.stock_secondary is not None) else None
        adj.new_stock_primary = new_pri
        adj.new_stock_secondary = new_sec

        if has_secondary and adj_sec is not None:
            notes = f"Stock Adjustment: {reason} ({adj_pri:+g} {p_unit} / {adj_sec:+g} {s_unit} -> {new_pri:g} {p_unit} / {new_sec or 0:g} {s_unit})"[:255]
        else:
            notes = f"Stock Adjustment: {reason} ({adj_pri:+g} {p_unit} -> {new_pri:g} {p_unit})"[:255]

        tx_is_in = adj_pri > 0 or (abs(adj_pri) < 1e-9 and (adj_sec or 0.0) >= 0)
        db.add(models.InventoryLedger(
            company_id=eff_cid,
            offline_id=idempotency_key,
            date=adj_date,
            item_id=product.id,
            item_type="Product",
            transaction_type="StockIn" if tx_is_in else "StockOut",
            quantity=abs(adj_pri),
            source_module="Stock Adjustment",
            source_record_id=adj.id,
            notes=notes,
            created_at=now_iso,
        ))
        try:
            GovernanceAuditHook.record_audit(
                db=db,
                actor=current_user,
                action="STOCK_ADJUSTMENT_CREATE",
                entity_type="stock_adjustments",
                entity_id=adj.id,
                company_id=eff_cid,
                after_state={"product_id": product.id, "product": product.name, "adjustment_primary": adj_pri, "adjustment_secondary": adj_sec, "reason": reason},
            )
        except Exception:
            pass
    else:
        sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=False)

    db.commit()
    db.refresh(product)
    if adj is not None:
        db.refresh(adj)

    _s_post, _sec_post, _adj_post, det_post = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
    return {
        "adjustment": _serialize_stock_adjustment(adj) if adj is not None else None,
        "id": product.id,
        "stock_primary": round(float(product.stock_primary or 0.0), 4),
        "stock_secondary": round(float(product.stock_secondary), 4) if product.stock_secondary is not None else None,
        "opening_stock_primary": round(float(getattr(product, "opening_stock_primary", 0.0) or 0.0), 4),
        "opening_stock_secondary": getattr(product, "opening_stock_secondary", None),
        "conversion_factor": conv_factor,
        "breakdown": det_post.get(product.id, {}),
        "duplicate_prevented": False,
    }


@router.get("/products/{product_id}/stock-adjustments")
def list_product_stock_adjustments(
    product_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_adjustment_permission(reg_db, current_user, company_id, "view")
    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id,
    ).first()
    if not product:
        raise HTTPException(status_code=404, detail="Product not found.")
    eff_cid = getattr(product, "company_id", None) or company_id
    rows = (
        db.query(models.StockAdjustment)
        .filter(
            (models.StockAdjustment.company_id == eff_cid) | (models.StockAdjustment.company_id.is_(None)),
            models.StockAdjustment.product_id == product.id,
        )
        .order_by(models.StockAdjustment.id.desc())
        .all()
    )
    return [_serialize_stock_adjustment(r) for r in rows]


@router.get("/stock-adjustments")
def list_company_stock_adjustments(
    product_id: Optional[int] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_adjustment_permission(reg_db, current_user, company_id, "view")
    q = db.query(models.StockAdjustment).filter(
        (models.StockAdjustment.company_id == company_id) | (models.StockAdjustment.company_id.is_(None))
    )
    if product_id is not None:
        q = q.filter(models.StockAdjustment.product_id == product_id)
    rows = q.order_by(models.StockAdjustment.id.desc()).all()
    return [_serialize_stock_adjustment(r) for r in rows]


def _reverse_or_correct_adjustment(
    db: Session,
    reg_db: Session,
    company_id: int,
    current_user: models.User,
    adjustment_id: int,
    reversal_reason: str,
    replacement_payload: Optional[dict] = None,
) -> dict:
    adj = db.query(models.StockAdjustment).filter(models.StockAdjustment.id == adjustment_id).first()
    if not adj:
        raise HTTPException(status_code=404, detail="Stock adjustment record not found.")
    if adj.company_id is not None and int(adj.company_id) != int(company_id):
        raise HTTPException(status_code=403, detail="Access Denied: Adjustment belongs to a different company.")
    if adj.is_reversed:
        raise HTTPException(status_code=400, detail="This stock adjustment has already been reversed.")

    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="stock_adjustments",
        entity_id=adj.id,
        is_delete=False,
    )

    product = db.query(models.Product).filter(models.Product.id == adj.product_id).first()
    if not product:
        raise HTTPException(status_code=404, detail="Associated product not found.")
    eff_cid = getattr(product, "company_id", None) or company_id

    now_iso = datetime.utcnow().isoformat()
    adj.is_reversed = True
    adj.status = "Corrected" if replacement_payload is not None else "Reversed"
    adj.reversed_by = getattr(current_user, "id", None)
    adj.reversed_at = now_iso
    adj.reversal_reason = reversal_reason[:500]
    adj.updated_by = getattr(current_user, "id", None)
    adj.updated_at = now_iso
    db.flush()

    p_unit = str(product.primary_unit or "Primary").strip()
    s_unit = str(product.secondary_unit or "Secondary").strip()
    rev_pri = -round(float(adj.adjustment_primary or 0.0), 4)
    rev_sec = -round(float(adj.adjustment_secondary), 4) if adj.adjustment_secondary is not None else None
    if rev_sec is not None:
        rev_notes = f"Reversal of Adj #{adj.id}: {reversal_reason} ({rev_pri:+g} {p_unit} / {rev_sec:+g} {s_unit})"[:255]
    else:
        rev_notes = f"Reversal of Adj #{adj.id}: {reversal_reason} ({rev_pri:+g} {p_unit})"[:255]

    db.add(models.InventoryLedger(
        company_id=eff_cid,
        date=datetime.utcnow().strftime("%Y-%m-%d"),
        item_id=product.id,
        item_type="Product",
        transaction_type="StockIn" if rev_pri >= 0 else "StockOut",
        quantity=abs(rev_pri),
        source_module="Stock Adjustment (Reversal)",
        source_record_id=adj.id,
        notes=rev_notes,
        created_at=now_iso,
    ))

    sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=False)

    replacement_adj = None
    if replacement_payload is not None:
        rep_reason = str(replacement_payload.get("reason") or adj.reason or "").strip()
        if not rep_reason:
            raise HTTPException(status_code=400, detail="Replacement Adjustment Reason is required.")
        rep_date = _normalize_iso_date_str(replacement_payload.get("adjustment_date") or adj.adjustment_date)
        rep_pri, rep_sec, _conv, has_sec, _ac = _resolve_stock_adjustment_deltas(product, replacement_payload)

        _s_mid, _sec_mid, _a_mid, det_mid = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
        mid_info = det_mid.get(product.id, {})
        prev_pri = round(float(mid_info.get("computed_stock_primary", 0.0) or 0.0), 4)
        prev_sec_raw = mid_info.get("computed_stock_secondary")
        prev_sec = round(float(prev_sec_raw), 4) if prev_sec_raw is not None else None

        replacement_adj = models.StockAdjustment(
            company_id=eff_cid,
            product_id=product.id,
            adjustment_date=rep_date,
            adjustment_primary=rep_pri,
            adjustment_secondary=rep_sec,
            reason=rep_reason[:500],
            previous_stock_primary=prev_pri,
            previous_stock_secondary=prev_sec,
            new_stock_primary=prev_pri,
            new_stock_secondary=prev_sec,
            status="Active",
            is_reversed=False,
            replaces_adjustment_id=adj.id,
            created_by=getattr(current_user, "id", None),
            created_by_name=getattr(current_user, "full_name", None) or getattr(current_user, "username", None),
            created_at=now_iso,
            updated_by=getattr(current_user, "id", None),
            updated_at=now_iso,
        )
        db.add(replacement_adj)
        db.flush()

        sync_product_stock_from_sources(db, eff_cid, product, skip_if_manually_adjusted=False)
        new_pri = round(float(product.stock_primary or 0.0), 4)
        new_sec = round(float(product.stock_secondary), 4) if (has_sec and product.stock_secondary is not None) else None
        replacement_adj.new_stock_primary = new_pri
        replacement_adj.new_stock_secondary = new_sec

        if has_sec and rep_sec is not None:
            rep_notes = f"Corrected Adj #{adj.id}: {rep_reason} ({rep_pri:+g} {p_unit} / {rep_sec:+g} {s_unit} -> {new_pri:g} {p_unit} / {new_sec or 0:g} {s_unit})"[:255]
        else:
            rep_notes = f"Corrected Adj #{adj.id}: {rep_reason} ({rep_pri:+g} {p_unit} -> {new_pri:g} {p_unit})"[:255]

        tx_is_in = rep_pri > 0 or (abs(rep_pri) < 1e-9 and (rep_sec or 0.0) >= 0)
        db.add(models.InventoryLedger(
            company_id=eff_cid,
            date=rep_date,
            item_id=product.id,
            item_type="Product",
            transaction_type="StockIn" if tx_is_in else "StockOut",
            quantity=abs(rep_pri),
            source_module="Stock Adjustment",
            source_record_id=replacement_adj.id,
            notes=rep_notes,
            created_at=now_iso,
        ))

    db.commit()
    db.refresh(product)
    db.refresh(adj)
    if replacement_adj is not None:
        db.refresh(replacement_adj)

    _s_end, _sec_end, _a_end, det_end = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
    return {
        "reversed_adjustment": _serialize_stock_adjustment(adj),
        "replacement_adjustment": _serialize_stock_adjustment(replacement_adj) if replacement_adj else None,
        "id": product.id,
        "stock_primary": round(float(product.stock_primary or 0.0), 4),
        "stock_secondary": round(float(product.stock_secondary), 4) if product.stock_secondary is not None else None,
        "breakdown": det_end.get(product.id, {}),
    }


@router.post("/stock-adjustments/{adjustment_id}/reverse")
def reverse_stock_adjustment(
    adjustment_id: int,
    payload: dict = Body(default={}),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_adjustment_permission(reg_db, current_user, company_id, "edit")
    rev_reason = str((payload or {}).get("reason") or "Adjustment Reversed").strip() or "Adjustment Reversed"
    return _reverse_or_correct_adjustment(db, reg_db, company_id, current_user, adjustment_id, rev_reason)


@router.put("/stock-adjustments/{adjustment_id}")
def correct_stock_adjustment(
    adjustment_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    """Safely reverses the prior adjustment (preserving audit history) and records the corrected adjustment."""
    _require_adjustment_permission(reg_db, current_user, company_id, "edit")
    rev_reason = str(payload.get("reversal_reason") or f"Corrected: {payload.get('reason') or 'Updated adjustment'}").strip()
    return _reverse_or_correct_adjustment(
        db, reg_db, company_id, current_user, adjustment_id, rev_reason, replacement_payload=payload
    )


@router.get("/ledger")
def get_inventory_ledger(
    product_id: Optional[int] = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db),
):
    _require_adjustment_permission(reg_db, current_user, company_id, "view")
    q = db.query(models.InventoryLedger).filter(
        (models.InventoryLedger.company_id == company_id) | (models.InventoryLedger.company_id.is_(None))
    )
    if product_id is not None:
        q = q.filter(models.InventoryLedger.item_id == product_id)
    rows = q.order_by(models.InventoryLedger.id.desc()).limit(200).all()
    return [
        {
            "id": r.id,
            "company_id": r.company_id,
            "date": r.date,
            "item_id": r.item_id,
            "item_type": r.item_type,
            "transaction_type": r.transaction_type,
            "quantity": r.quantity,
            "source_module": r.source_module,
            "source_record_id": r.source_record_id,
            "notes": r.notes,
            "created_at": r.created_at,
        }
        for r in rows
    ]


@router.post("/products/{product_id}/adjust-stock")
def adjust_product_stock(
    product_id: int,
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Legacy entrypoint: routes signed adjustment deltas or Opening Stock edits to stock_adjustments; blocks direct Current Stock overwrites."""
    if (
        payload.get("adjustment_primary") is not None
        or payload.get("adjustment_secondary") is not None
        or (
            payload.get("new_stock_primary") is None
            and payload.get("new_stock_secondary") is None
            and (
                payload.get("opening_stock_primary") is not None
                or payload.get("opening_stock_secondary") is not None
            )
        )
    ):
        return create_product_stock_adjustment(
            product_id=product_id,
            payload=payload,
            company_id=company_id,
            current_user=current_user,
            reg_db=reg_db,
            db=db,
        )
    raise HTTPException(
        status_code=400,
        detail="Direct Current Stock overwrite is disabled. Use Opening Stock or Stock Adjustment fields instead.",
    )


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
    if fg_conv <= 0:
        fg_conv = 1.0
    ratio_fg_unit = getattr(ratio, "fg_unit_type", None) or "Primary"
    explicit_pri = getattr(entry, "quantity_primary_produced", None)
    explicit_sec = getattr(entry, "quantity_secondary_produced", None)

    if ratio_fg_unit == "Secondary" and explicit_sec is not None:
        produced_in_ratio_unit = float(explicit_sec)
    elif ratio_fg_unit == "Primary" and explicit_pri is not None:
        produced_in_ratio_unit = float(explicit_pri)
    elif unit_type != ratio_fg_unit:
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
    auto_conv = bool(getattr(prod, "auto_convert", False)) if prod else True
    qp = getattr(entry, "quantity_primary_produced", None)
    qs = getattr(entry, "quantity_secondary_produced", None)
    entered = float(getattr(entry, "quantity_entered", 0.0) or 0.0)
    if not auto_conv and qs is not None and qp is not None:
        return float(qp)
    if qp is None or (float(qp) == 0.0 and entered > 0.0):
        return entered * conv if _is_entry_secondary_unit(entry, prod) else entered
    return float(qp or 0.0)


def _calc_entry_secondary_qty(entry, prod) -> float:
    """Computes secondary-unit produced quantity for a ProductEntry without overwriting manual values."""
    conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0) if prod else 1.0
    if conv <= 0:
        conv = 1.0
    qty_primary = _calc_entry_primary_qty(entry, prod)
    if bool(getattr(prod, "auto_convert", False)):
        return round(qty_primary / conv, 4)
    qs = getattr(entry, "quantity_secondary_produced", None)
    if qs is not None:
        return float(qs)
    if _is_entry_secondary_unit(entry, prod):
        return float(entry.quantity_entered or 0.0)
    return round(qty_primary / conv, 4)


def _date_lte_as_of(raw_val, as_of_date_str: Optional[str]) -> bool:
    if not as_of_date_str:
        return True
    if raw_val is None:
        return True
    if isinstance(raw_val, datetime):
        return raw_val.strftime("%Y-%m-%d") <= as_of_date_str
    txt = str(raw_val).strip()
    if not txt:
        return True
    return txt[:10] <= as_of_date_str


def _compute_detailed_company_stock_breakdown(
    db: Session,
    company_id: int,
    prod_map: dict,
    as_of_date: Optional[str] = None,
):
    """Calculates per-product Primary & Secondary stock: Opening + Purchases + Production - RM Consumption - Sales + Stock Adjustments."""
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
            "purchases_secondary": 0.0 if _has_secondary_unit(prod) else None,
            "production_primary": 0.0,
            "production_secondary": 0.0 if _has_secondary_unit(prod) else None,
            "rm_consumption_primary": 0.0,
            "rm_consumption_secondary": 0.0 if _has_secondary_unit(prod) else None,
            "sales_primary": 0.0,
            "sales_secondary": 0.0 if _has_secondary_unit(prod) else None,
            "manual_rm_primary": 0.0,
            "manual_rm_secondary": 0.0 if _has_secondary_unit(prod) else None,
            "adjustments_primary": 0.0,
            "adjustments_secondary": 0.0 if _has_secondary_unit(prod) else None,
        }

    comp_filter = lambda col: (col == company_id) | (col.is_(None))

    purchases = db.query(models.RawMaterialPurchase).filter(comp_filter(models.RawMaterialPurchase.company_id)).all()
    for pur in purchases:
        if not _date_lte_as_of(pur.date, as_of_date):
            continue
        pid = pur.product_id
        if pid not in stock_map:
            continue
        prod = prod_map[pid]
        qty_p, qty_s = _calc_purchase_primary_and_secondary(pur, prod)
        stock_map[pid] += qty_p
        details[pid]["purchases_primary"] += qty_p
        if pid in sec_stock_map and qty_s is not None:
            conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
            if conv <= 0:
                conv = 1.0
            eff_qs = (qty_p / conv) if bool(getattr(prod, "auto_convert", False)) else qty_s
            sec_stock_map[pid] += eff_qs
            details[pid]["purchases_secondary"] += eff_qs

    ratios = db.query(models.RatioConfig).filter(comp_filter(models.RatioConfig.company_id)).all()
    ratios_by_fg = {}
    for r in ratios:
        ratios_by_fg.setdefault(r.product_id, []).append(r)

    entries = db.query(models.ProductEntry).filter(comp_filter(models.ProductEntry.company_id)).all()
    for entry in entries:
        if not _date_lte_as_of(entry.date, as_of_date):
            continue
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
                prod_sec_qty = _calc_entry_secondary_qty(entry, prod)
                sec_stock_map[pid] += prod_sec_qty
                details[pid]["production_secondary"] += prod_sec_qty
        for r in ratios_by_fg.get(pid, []):
            rm_id = r.raw_material_product_id
            if rm_id in stock_map:
                rm_prod = prod_map[rm_id]
                rm_used = _calc_ratio_consumption_qty(entry, r, prod_map.get(pid), rm_prod)
                stock_map[rm_id] -= rm_used
                details[rm_id]["rm_consumption_primary"] += rm_used
                if rm_id in sec_stock_map:
                    rm_conv = float(getattr(rm_prod, "conversion_factor", 1.0) or 1.0)
                    rm_sec_used = (rm_used / rm_conv) if rm_conv > 0 else rm_used
                    sec_stock_map[rm_id] -= rm_sec_used
                    details[rm_id]["rm_consumption_secondary"] += rm_sec_used

    inv_items = (
        db.query(models.InvoiceItem, models.Invoice)
        .join(models.Invoice, models.InvoiceItem.invoice_id == models.Invoice.id)
        .filter(comp_filter(models.Invoice.company_id))
        .all()
    )
    for item, inv in inv_items:
        if not _is_active_sales_invoice(inv):
            continue
        if not _date_lte_as_of(inv.date, as_of_date):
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
                    sold_sec = float(item.secondary_quantity or 0.0)
                else:
                    sold_sec = sold_pri / conv
                sec_stock_map[pid] -= sold_sec
                details[pid]["sales_secondary"] += sold_sec

    # Include manual RM ledger entries (from production entries without a RatioConfig).
    # Historical 'Inventory Adjustment' rows in inventory_ledger never lock or override calculation.
    ledger_rows = (
        db.query(models.InventoryLedger)
        .filter(comp_filter(models.InventoryLedger.company_id))
        .order_by(models.InventoryLedger.id.asc())
        .all()
    )
    for row in ledger_rows:
        if not _date_lte_as_of(row.date, as_of_date):
            continue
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
                delta_s = (delta_q / c) if c > 0 else delta_q
                sec_stock_map[pid] += delta_s
                details[pid]["manual_rm_secondary"] += delta_s

    # Active Stock Adjustments (dedicated delta movements)
    adj_rows = (
        db.query(models.StockAdjustment)
        .filter(
            comp_filter(models.StockAdjustment.company_id),
            (models.StockAdjustment.is_reversed.is_(False)) | (models.StockAdjustment.is_reversed.is_(None)),
        )
        .order_by(models.StockAdjustment.id.asc())
        .all()
    )
    for adj in adj_rows:
        if str(adj.status or "").strip().lower() == "reversed":
            continue
        if not _date_lte_as_of(adj.adjustment_date, as_of_date):
            continue
        pid = adj.product_id
        if pid not in stock_map:
            continue
        prod = prod_map[pid]
        adj_p = float(adj.adjustment_primary or 0.0)
        stock_map[pid] += adj_p
        details[pid]["adjustments_primary"] += adj_p
        if pid in sec_stock_map:
            conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
            if conv <= 0:
                conv = 1.0
            if bool(getattr(prod, "auto_convert", False)):
                adj_s = adj_p / conv
            else:
                adj_s = float(adj.adjustment_secondary or 0.0)
            sec_stock_map[pid] += adj_s
            details[pid]["adjustments_secondary"] += adj_s

    for pid in details:
        details[pid]["purchases_primary"] = round(details[pid]["purchases_primary"], 4)
        details[pid]["production_primary"] = round(details[pid]["production_primary"], 4)
        details[pid]["rm_consumption_primary"] = round(details[pid]["rm_consumption_primary"], 4)
        details[pid]["sales_primary"] = round(details[pid]["sales_primary"], 4)
        details[pid]["manual_rm_primary"] = round(details[pid]["manual_rm_primary"], 4)
        details[pid]["adjustments_primary"] = round(details[pid]["adjustments_primary"], 4)
        details[pid]["computed_stock_primary"] = round(stock_map.get(pid, 0.0), 4)
        if pid in sec_stock_map:
            details[pid]["purchases_secondary"] = round(details[pid]["purchases_secondary"], 4)
            details[pid]["production_secondary"] = round(details[pid]["production_secondary"], 4)
            details[pid]["rm_consumption_secondary"] = round(details[pid]["rm_consumption_secondary"], 4)
            details[pid]["sales_secondary"] = round(details[pid]["sales_secondary"], 4)
            details[pid]["manual_rm_secondary"] = round(details[pid]["manual_rm_secondary"], 4)
            details[pid]["adjustments_secondary"] = round(details[pid]["adjustments_secondary"], 4)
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

    return stock_map, sec_stock_map, set(), details


def _compute_company_stock_breakdown(db: Session, company_id: int, prod_map: dict):
    """Calculates each product's primary & secondary net stock: Opening + Purchases + Production - RM Consumption - Sales + Stock Adjustments."""
    stock_map, sec_stock_map, adjusted_pids, _details = _compute_detailed_company_stock_breakdown(
        db, company_id, prod_map
    )
    return stock_map, sec_stock_map, adjusted_pids


def _compute_company_stock_from_bills(db: Session, company_id: int, prod_map: dict):
    """Calculates each product's net stock from Opening Stock + Purchases + Production - Ratio/Manual RM Consumption - Sales + Stock Adjustments."""
    stock_map, _sec_map, adjusted_pids = _compute_company_stock_breakdown(db, company_id, prod_map)
    return stock_map, adjusted_pids


def sync_product_stock_from_sources(
    db: Session,
    company_id: int,
    product: models.Product,
    skip_if_manually_adjusted: bool = False,
) -> bool:
    """Recomputes a product's stock_primary and stock_secondary from Opening + Purchases + Production - RM - Sales + Stock Adjustments."""
    if not product:
        return False
    db.flush()
    eff_cid = getattr(product, "company_id", None) or company_id
    stock_map, sec_stock_map, _adjusted_pids, details = _compute_detailed_company_stock_breakdown(
        db, eff_cid, {product.id: product}
    )
    det = details.get(product.id, {})
    computed_pri = round(float(det.get("computed_stock_primary", 0.0) or 0.0), 4)
    changed = abs(round(float(product.stock_primary or 0.0), 4) - computed_pri) > 1e-6
    product.stock_primary = computed_pri
    if _has_secondary_unit(product):
        computed_sec = det.get("computed_stock_secondary")
        if computed_sec is None:
            conv = float(getattr(product, "conversion_factor", 1.0) or 1.0)
            if conv <= 0:
                conv = 1.0
            computed_sec = round(computed_pri / conv, 4)
        else:
            computed_sec = round(float(computed_sec), 4)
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
    """Recalculates products.stock_primary and stock_secondary from Opening Balance, Purchases, Production, Sales, and Stock Adjustments."""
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
    _stock_map, _sec_stock_map, _adjusted_pids, details = _compute_detailed_company_stock_breakdown(
        db, company_id, prod_map
    )

    updated = 0
    for prod in products:
        det = details.get(prod.id, {})
        computed = round(float(det.get("computed_stock_primary", 0.0) or 0.0), 4)
        current = round(float(prod.stock_primary or 0.0), 4)
        prod_changed = abs(current - computed) > 1e-6
        if prod_changed:
            prod.stock_primary = computed
        if _has_secondary_unit(prod):
            computed_sec = det.get("computed_stock_secondary")
            if computed_sec is None:
                conv = float(getattr(prod, "conversion_factor", 1.0) or 1.0)
                if conv <= 0:
                    conv = 1.0
                computed_sec = round(computed / conv, 4)
            else:
                computed_sec = round(float(computed_sec), 4)
            cur_sec = getattr(prod, "stock_secondary", None)
            if cur_sec is None or abs(round(float(cur_sec), 4) - computed_sec) > 1e-6:
                prod.stock_secondary = computed_sec
                prod_changed = True
        if prod_changed:
            updated += 1

    if updated > 0:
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
    """Returns full Primary & Secondary breakdown: Opening + Purchases + Production - RM Consumption - Sales + Stock Adjustments."""
    allowed = any(
        RBACService.has_permission(reg_db, current_user, company_id, mod, act)
        for mod, act in (
            ("inventory.stock", "view"),
            ("inventory.products", "view"),
            ("inventory", "view"),
            ("inventory.adjustments", "view"),
            ("inventory.adjustments", "create"),
            ("inventory.adjustments", "manage"),
        )
    )
    if not allowed:
        raise HTTPException(status_code=403, detail="Access Denied: Requires inventory view permission.")

    product = db.query(models.Product).filter(
        (models.Product.company_id == company_id) | (models.Product.company_id.is_(None)),
        models.Product.id == product_id,
    ).options(
        joinedload(models.Product.product_type),
        joinedload(models.Product.sub_type),
    ).first()
    if not product:
        raise HTTPException(status_code=404, detail="Product not found.")

    eff_cid = getattr(product, "company_id", None) or company_id
    _s, _sec, _adjusted_pids, details = _compute_detailed_company_stock_breakdown(db, eff_cid, {product.id: product})
    info = details.get(product.id, {})
    adj_history = (
        db.query(models.StockAdjustment)
        .filter(
            (models.StockAdjustment.company_id == eff_cid) | (models.StockAdjustment.company_id.is_(None)),
            models.StockAdjustment.product_id == product.id,
        )
        .order_by(models.StockAdjustment.id.desc())
        .all()
    )
    return {
        "product_id": product.id,
        "name": product.name,
        "product_type": product.product_type.name if product.product_type else None,
        "primary_unit": product.primary_unit,
        "secondary_unit": product.secondary_unit,
        "conversion_factor": float(getattr(product, "conversion_factor", 1.0) or 1.0),
        "auto_convert": bool(getattr(product, "auto_convert", False)),
        "opening_stock_primary": info.get("opening_stock_primary", 0.0),
        "opening_stock_secondary": info.get("opening_stock_secondary"),
        "purchases_primary": info.get("purchases_primary", 0.0),
        "purchases_secondary": info.get("purchases_secondary"),
        "production_primary": info.get("production_primary", 0.0),
        "production_secondary": info.get("production_secondary"),
        "rm_consumption_primary": info.get("rm_consumption_primary", 0.0),
        "rm_consumption_secondary": info.get("rm_consumption_secondary"),
        "sales_primary": info.get("sales_primary", 0.0),
        "sales_secondary": info.get("sales_secondary"),
        "manual_rm_primary": info.get("manual_rm_primary", 0.0),
        "manual_rm_secondary": info.get("manual_rm_secondary"),
        "adjustments_primary": info.get("adjustments_primary", 0.0),
        "adjustments_secondary": info.get("adjustments_secondary"),
        "computed_stock_primary": info.get("computed_stock_primary", 0.0),
        "computed_stock_secondary": info.get("computed_stock_secondary"),
        "saved_stock_primary": round(float(product.stock_primary or 0.0), 4),
        "saved_stock_secondary": (
            round(float(product.stock_secondary), 4)
            if getattr(product, "stock_secondary", None) is not None
            else None
        ),
        "has_manual_adjustment": False,
        "adjustments": [_serialize_stock_adjustment(a) for a in adj_history],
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
    # Never manually overwrite Current Stock during product metadata edits;
    # always recalculate from Opening Stock + Purchases + Production - RM - Sales + Adjustments.
    update_data.pop("stock_primary", None)
    update_data.pop("stock_secondary", None)
    _validate_product_subtype(db, eff_type_id, eff_sub_type_id)
    for key, value in update_data.items():
        setattr(db_product, key, value)

    sync_product_stock_from_sources(db, company_id, db_product, skip_if_manually_adjusted=False)
    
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
    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="products",
        entity_id=db_product.id,
        parent_record=db_product,
        actor=current_user,
        company_id=db_product.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted Product: {db_product.name}",
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="products",
        entity_id=product_id,
        company_id=db_product.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state={"id": db_product.id, "name": db_product.name, "primary_unit": db_product.primary_unit},
    )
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
    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="raw_material_purchases",
        entity_id=purchase_id,
        parent_record=db_purchase,
        actor=current_user,
        company_id=eff_cid,
        organisation_id=getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted Raw Material Purchase #{purchase_id} (Cost {float(db_purchase.cost or 0):.2f})",
    )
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

def _ensure_product_entry_columns(db: Session):
    """Safely adds nullable product_entries columns (quantity_secondary_produced, remarks) on legacy tables."""
    try:
        from sqlalchemy import text as _text
        bind = db.get_bind()
        if bind is None:
            return
        cols = {c["name"] for c in inspect(bind).get_columns("product_entries")}
        changed = False
        if "quantity_secondary_produced" not in cols:
            if bind.dialect.name == "sqlite":
                db.execute(_text("ALTER TABLE product_entries ADD COLUMN quantity_secondary_produced FLOAT"))
            else:
                db.execute(_text("ALTER TABLE product_entries ADD COLUMN quantity_secondary_produced DOUBLE NULL"))
            changed = True
        if "remarks" not in cols:
            db.execute(_text("ALTER TABLE product_entries ADD COLUMN remarks TEXT NULL"))
            changed = True
        if changed:
            db.commit()
    except Exception:
        try:
            db.rollback()
        except Exception:
            pass


# --- Production Entry ---
@router.post("/production", response_model=schemas.ProductEntry)
def log_production(
    entry: schemas.ProductEntryCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "create", fallback="production.logs.create")),
    db: Session = Depends(get_tenant_db)
):
    _ensure_product_entry_columns(db)
    return crud.create_product_entry(db, entry, company_id=company_id)

@router.get("/production", response_model=list[schemas.ProductEntry])
def get_production_entries(
    product_id: int = None,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "read", fallback="production.logs.view")),
    db: Session = Depends(get_tenant_db)
):
    _ensure_product_entry_columns(db)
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
    _ensure_product_entry_columns(db)
    existing = db.query(models.ProductEntry).filter(
        models.ProductEntry.id == entry_id,
        (models.ProductEntry.company_id == company_id) | (models.ProductEntry.company_id.is_(None)),
    ).first()
    if not existing:
        raise HTTPException(status_code=404, detail="Production entry not found.")
    entry = crud.update_product_entry(db, entry_id, entry_update)
    if not entry:
        raise HTTPException(status_code=404, detail="Production entry not found.")
    return entry

@router.delete("/production/{entry_id}")
def delete_production(
    entry_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("inventory", "delete", fallback="production.logs.delete")),
    db: Session = Depends(get_tenant_db)
):
    _ensure_product_entry_columns(db)
    existing = db.query(models.ProductEntry).filter(
        models.ProductEntry.id == entry_id,
        (models.ProductEntry.company_id == company_id) | (models.ProductEntry.company_id.is_(None)),
    ).first()
    if not existing:
        raise HTTPException(status_code=404, detail="Production entry not found.")
    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="product_entries",
        entity_id=entry_id,
        parent_record=existing,
        actor=current_user,
        company_id=existing.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted Production Entry #{entry_id} (Qty {float(existing.quantity_primary_produced or 0):.2f})",
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="product_entries",
        entity_id=entry_id,
        company_id=existing.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state={
            "id": existing.id,
            "product_id": existing.product_id,
            "quantity_primary_produced": existing.quantity_primary_produced,
            "remarks": existing.remarks,
        },
    )
    success = crud.delete_product_entry(db, entry_id)
    if not success:
        raise HTTPException(status_code=404, detail="Production entry not found.")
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
    period_balance: Optional[dict] = None,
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
        **({"period_balance": period_balance} if period_balance is not None else {}),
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
    if not invs:
        return []
    vendor_ids = {inv.vendor_id for inv in invs if inv.vendor_id is not None}
    vendors_by_id = {}
    if vendor_ids:
        for v in db.query(models.Vendor).filter(models.Vendor.id.in_(vendor_ids)).all():
            vendors_by_id[v.id] = v
    inv_ids = [inv.id for inv in invs]
    items_by_inv: dict[int, list] = {}
    for it in (
        db.query(models.PurchaseInvoiceItem)
        .filter(models.PurchaseInvoiceItem.purchase_invoice_id.in_(inv_ids))
        .order_by(models.PurchaseInvoiceItem.s_no.asc())
        .all()
    ):
        items_by_inv.setdefault(it.purchase_invoice_id, []).append(it)
    return [
        _serialize_purchase_invoice(inv, items_by_inv.get(inv.id, []), vendors_by_id.get(inv.vendor_id))
        for inv in invs
    ]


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
    period_bal = None
    try:
        from services.financial_period_service import get_invoice_party_period_summary
        period_bal = get_invoice_party_period_summary(
            db,
            company_id=inv.company_id or company_id,
            entity_type="vendor",
            entity_id=inv.vendor_id,
            party_name=vendor_obj.name if vendor_obj else None,
            party_gstin=vendor_obj.gstin if vendor_obj else None,
            invoice_id=inv.id,
            linked_order_id=inv.purchase_id,
            invoice_date=inv.invoice_date,
            invoice_grand_total=float(inv.grand_total or 0.0),
            reg_db=reg_db,
        )
    except Exception:
        period_bal = None
    return _serialize_purchase_invoice(
        inv,
        items,
        vendor_obj,
        recorded_payment_totals=(from_paise(rec_p), from_paise(rec_d), rec_cnt),
        period_balance=period_bal,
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
        if "grand_total" not in payload or payload.get("apply_round_off") is True:
            grand_tot, comp_ro = resolve_invoice_total_with_rule(
                reg_db,
                company_id,
                is_purchase=True,
                payload=payload,
            )
            inv_fields["grand_total"] = grand_tot
            inv_fields["round_off"] = comp_ro
        else:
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
                "round_off": db_inv.round_off,
                "original_calculated_total": round(float(db_inv.grand_total or 0.0) - float(db_inv.round_off or 0.0), 2),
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
    period_bal = None
    try:
        from services.financial_period_service import get_invoice_party_period_summary
        period_bal = get_invoice_party_period_summary(
            db,
            company_id=db_inv.company_id or company_id,
            entity_type="vendor",
            entity_id=db_inv.vendor_id,
            party_name=vendor_obj.name if vendor_obj else None,
            party_gstin=vendor_obj.gstin if vendor_obj else None,
            invoice_id=db_inv.id,
            linked_order_id=db_inv.purchase_id,
            invoice_date=db_inv.invoice_date,
            invoice_grand_total=float(db_inv.grand_total or 0.0),
            reg_db=reg_db,
        )
    except Exception:
        period_bal = None
    result = _serialize_purchase_invoice(db_inv, created_items, vendor_obj, period_balance=period_bal)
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

        if payload.get("apply_round_off") is True or ("grand_total" not in payload and ("taxable_amount" in payload or "raw_total" in payload)):
            fallback_raw = (
                float(db_inv.taxable_amount or 0.0)
                + float(db_inv.cgst_amount or 0.0)
                + float(db_inv.sgst_amount or 0.0)
                + float(db_inv.igst_amount or 0.0)
            )
            resolved_gt, resolved_ro = resolve_invoice_total_with_rule(
                reg_db,
                db_inv.company_id or company_id,
                is_purchase=True,
                payload=payload,
                fallback_raw_total=fallback_raw,
            )
            db_inv.grand_total = resolved_gt
            db_inv.round_off = resolved_ro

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
                "round_off": db_inv.round_off,
                "original_calculated_total": round(float(db_inv.grand_total or 0.0) - float(db_inv.round_off or 0.0), 2),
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
    period_bal = None
    try:
        from services.financial_period_service import get_invoice_party_period_summary
        period_bal = get_invoice_party_period_summary(
            db,
            company_id=db_inv.company_id or company_id,
            entity_type="vendor",
            entity_id=db_inv.vendor_id,
            party_name=vendor_obj.name if vendor_obj else None,
            party_gstin=vendor_obj.gstin if vendor_obj else None,
            invoice_id=db_inv.id,
            linked_order_id=db_inv.purchase_id,
            invoice_date=db_inv.invoice_date,
            invoice_grand_total=float(db_inv.grand_total or 0.0),
            reg_db=reg_db,
        )
    except Exception:
        period_bal = None
    return _serialize_purchase_invoice(
        db_inv,
        created_items,
        vendor_obj,
        recorded_payment_totals=(from_paise(rec_p), from_paise(rec_d), rec_cnt),
        period_balance=period_bal,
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
        from services.audit_recycle_service import archive_to_recycle_bin
        inv_items = db.query(models.PurchaseInvoiceItem).filter(
            models.PurchaseInvoiceItem.purchase_invoice_id == invoice_id
        ).all()
        archive_to_recycle_bin(
            db,
            entity_type="purchase_invoices",
            entity_id=invoice_id,
            parent_record=db_inv,
            children={"items": inv_items},
            actor=current_user,
            company_id=db_inv.company_id or company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            action="DELETE",
            summary=f"Deleted Purchase Invoice {db_inv.invoice_no} (Total {float(db_inv.grand_total or 0):.2f})",
        )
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
