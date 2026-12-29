import shutil
import os
import time
import uuid
from typing import Optional
from datetime import datetime
from fastapi import APIRouter, Body, Depends, UploadFile, File, HTTPException, Query, Response
from sqlalchemy import func, inspect, or_, text
from sqlalchemy.orm import Session
import models, schemas, database, auth
import registry_schemas as reg_schemas
from tenant_db_manager import get_tenant_db, get_registry_db
from rbac import require_permission, RBACService
from services.media_storage_service import delete_media_blob, get_media_blob, upsert_media_blob

DEFAULT_PAYMENT_MODES = [
    {"name": "Cash", "sort_order": 1, "description": "Physical cash payment"},
    {"name": "UPI", "sort_order": 2, "description": "Unified Payments Interface (GPay, PhonePe, Paytm, etc.)"},
    {"name": "Bank Transfer", "sort_order": 3, "description": "Direct bank to bank transfer"},
    {"name": "NEFT", "sort_order": 4, "description": "National Electronic Funds Transfer"},
    {"name": "RTGS", "sort_order": 5, "description": "Real Time Gross Settlement"},
    {"name": "IMPS", "sort_order": 6, "description": "Immediate Payment Service"},
    {"name": "Cheque", "sort_order": 7, "description": "Cheque or demand draft payment"},
    {"name": "Debit Card", "sort_order": 8, "description": "Bank debit card transaction"},
    {"name": "Credit Card", "sort_order": 9, "description": "Corporate or commercial credit card"},
    {"name": "Other", "sort_order": 10, "description": "Other payment instrument"},
]

DEFAULT_PAYMENT_ACCOUNT_TYPES = [
    {"name": "Cash", "sort_order": 1, "description": "Physical cash drawer or counter cash"},
    {"name": "Petty Cash", "sort_order": 2, "description": "Small day-to-day cash expenses"},
    {"name": "Bank Account", "sort_order": 3, "description": "General bank account"},
    {"name": "Current Account", "sort_order": 4, "description": "Business current bank account"},
    {"name": "Savings Account", "sort_order": 5, "description": "Savings bank account"},
    {"name": "UPI", "sort_order": 6, "description": "UPI / digital wallet payment account"},
]

DEFAULT_GENERAL_EXPENSE_CATEGORIES = [
    {"name": "Office Supplies & Stationery", "sort_order": 1, "description": "Stationery, office consumables and supplies"},
    {"name": "Rent & Utilities", "sort_order": 2, "description": "Rent and utility bills"},
    {"name": "Electricity & Water", "sort_order": 3, "description": "Power, electricity and water charges"},
    {"name": "Worker Food / Tea / Snacks", "sort_order": 4, "description": "Staff refreshments, tea and meals"},
    {"name": "Travel & Conveyance", "sort_order": 5, "description": "Local travel, fuel and conveyance"},
    {"name": "Repairs & Upkeep", "sort_order": 6, "description": "General building and facility upkeep"},
    {"name": "Printing & Courier", "sort_order": 7, "description": "Printing, postage and courier charges"},
    {"name": "Bank Charges & Fees", "sort_order": 8, "description": "Bank service fees and charges"},
    {"name": "Legal & Professional Fees", "sort_order": 9, "description": "Consultancy, legal and professional fees"},
    {"name": "Taxes & Licenses", "sort_order": 10, "description": "Statutory fees, taxes and licenses"},
    {"name": "Audit & Compliance", "sort_order": 11, "description": "Audit and regulatory compliance expenses"},
    {"name": "Miscellaneous Expense", "sort_order": 12, "description": "Other general expenses"},
]

DEFAULT_GENERAL_INCOME_CATEGORIES = [
    {"name": "Scrap & Waste Sale", "sort_order": 1, "description": "Sale of scrap, husk waste or surplus items"},
    {"name": "Bank Interest Received", "sort_order": 2, "description": "Interest earned on bank deposits"},
    {"name": "Rental Income", "sort_order": 3, "description": "Property, machinery or space rental income"},
    {"name": "Commission & Rebates", "sort_order": 4, "description": "Commissions, discounts and rebates received"},
    {"name": "Consulting / Service Income", "sort_order": 5, "description": "Other consulting or service receipts"},
    {"name": "Asset Disposal Gain", "sort_order": 6, "description": "Proceeds from asset sale or disposal"},
    {"name": "Miscellaneous Income", "sort_order": 7, "description": "Other general income"},
]

DEFAULT_EMPLOYEE_TYPES = [
    {"name": "Company Employee", "sort_order": 1, "description": "Internal payroll staff"},
    {"name": "External Employee", "sort_order": 2, "description": "Contractor, freelancer, agency / vendor worker"},
    {"name": "Intern / Trainee", "sort_order": 3, "description": "Intern or trainee on training / stipend"},
    {"name": "Temporary / Seasonal", "sort_order": 4, "description": "Temporary or seasonal workforce"},
    {"name": "Consultant", "sort_order": 5, "description": "External advisory / specialist consultant"},
]

def _ensure_category_defaults_seeded(
    db: Session,
    category: str,
    defaults: list[dict],
    company_id: Optional[int] = None,
):
    """Idempotently seed default lookup items for a category only when none exist yet."""
    from services.schema_cache import is_guard_done, mark_guard_done
    guard_key = f"cfg_defaults:{category}:{company_id or 0}"
    if is_guard_done(db, guard_key):
        return
    query = db.query(models.AppConfiguration).filter(
        models.AppConfiguration.category == category
    )
    if company_id:
        query = query.filter(
            (models.AppConfiguration.company_id == company_id) |
            (models.AppConfiguration.scope == "global") |
            (models.AppConfiguration.company_id.is_(None))
        )
    existing_items = query.all()
    if category in ("General Expense Category", "General Income Category") and existing_items:
        # Preserve user deletions/customisations once initialized for the tenant
        return
    existing = {item.name.strip().lower() for item in existing_items}
    added = False
    for mode in defaults:
        if mode["name"].lower() not in existing:
            new_item = models.AppConfiguration(
                category=category,
                name=mode["name"],
                scope="company" if company_id else "global",
                company_id=company_id,
                status="Active",
                sort_order=mode["sort_order"],
                description=mode["description"],
                created_at=datetime.utcnow(),
                updated_at=datetime.utcnow()
            )
            db.add(new_item)
            existing.add(mode["name"].lower())
            added = True
    if added:
        try:
            db.commit()
        except Exception as e:
            db.rollback()
    mark_guard_done(db, guard_key)

def _ensure_payment_modes_seeded(db: Session, company_id: Optional[int] = None):
    """Idempotently seed default payment modes if none exist."""
    _ensure_category_defaults_seeded(db, "Payment Mode", DEFAULT_PAYMENT_MODES, company_id)


def _ensure_employee_types_seeded(db: Session, company_id: Optional[int] = None):
    """Idempotently seed default + existing Employee Types once per company without reviving deactivated items."""
    from services.schema_cache import is_guard_done, mark_guard_done
    guard_key = f"cfg_defaults:Employee Type:{company_id or 0}"
    if is_guard_done(db, guard_key):
        return
    query = db.query(models.AppConfiguration).filter(
        func.lower(func.trim(models.AppConfiguration.category)) == "employee type"
    )
    if company_id:
        query = query.filter(
            (models.AppConfiguration.company_id == company_id) |
            (models.AppConfiguration.scope == "global") |
            (models.AppConfiguration.company_id.is_(None))
        )
    existing_items = query.all()
    if not existing_items:
        existing_names: set[str] = set()
        now = datetime.utcnow()
        for row in DEFAULT_EMPLOYEE_TYPES:
            key = row["name"].strip().lower()
            if key not in existing_names:
                db.add(models.AppConfiguration(
                    category="Employee Type",
                    name=row["name"],
                    scope="company" if company_id else "global",
                    company_id=company_id,
                    status="Active",
                    sort_order=row["sort_order"],
                    description=row["description"],
                    created_at=now,
                    updated_at=now,
                ))
                existing_names.add(key)
        if company_id:
            emp_rows = (
                db.query(models.Employee.employee_type)
                .filter(
                    models.Employee.company_id == company_id,
                    models.Employee.employee_type.isnot(None),
                )
                .distinct()
                .all()
            )
            order_idx = len(DEFAULT_EMPLOYEE_TYPES) + 1
            for (raw_et,) in emp_rows:
                clean_et = (raw_et or "").strip()
                if clean_et and clean_et.lower() not in existing_names:
                    db.add(models.AppConfiguration(
                        category="Employee Type",
                        name=clean_et,
                        scope="company",
                        company_id=company_id,
                        status="Active",
                        sort_order=order_idx,
                        description="Preserved from existing employee records",
                        created_at=now,
                        updated_at=now,
                    ))
                    existing_names.add(clean_et.lower())
                    order_idx += 1
        try:
            db.commit()
        except Exception:
            db.rollback()
    mark_guard_done(db, guard_key)


def _ensure_designations_seeded(db: Session, company_id: Optional[int] = None):
    """Safely maps distinct existing Employee designations into the Designation lookup once per company."""
    from services.schema_cache import is_guard_done, mark_guard_done
    guard_key = f"cfg_defaults:Designation:{company_id or 0}"
    if is_guard_done(db, guard_key):
        return
    if company_id:
        query = db.query(models.AppConfiguration).filter(
            func.lower(func.trim(models.AppConfiguration.category)) == "designation",
            (models.AppConfiguration.company_id == company_id) |
            (models.AppConfiguration.scope == "global") |
            (models.AppConfiguration.company_id.is_(None)),
        )
        existing_items = query.all()
        if not existing_items:
            emp_rows = (
                db.query(models.Employee.designation)
                .filter(
                    models.Employee.company_id == company_id,
                    models.Employee.designation.isnot(None),
                )
                .distinct()
                .all()
            )
            seen: set[str] = set()
            now = datetime.utcnow()
            added = False
            order_idx = 1
            for (raw_desig,) in emp_rows:
                clean_d = (raw_desig or "").strip()
                if clean_d and clean_d.lower() not in seen:
                    db.add(models.AppConfiguration(
                        category="Designation",
                        name=clean_d,
                        scope="company",
                        company_id=company_id,
                        status="Active",
                        sort_order=order_idx,
                        description="Mapped from existing employee records",
                        created_at=now,
                        updated_at=now,
                    ))
                    seen.add(clean_d.lower())
                    order_idx += 1
                    added = True
            if added:
                try:
                    db.commit()
                except Exception:
                    db.rollback()
    mark_guard_done(db, guard_key)

def _clean_category_code(category: str) -> str:
    return category.strip().lower().replace(" ", "_").replace("-", "_")

def _check_lookup_permission(db: Session, user: models.User, company_id: int, category: str, action: str):
    # 1. SuperAdmin universal bypass
    if (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16))):
        return True

    # 2. Check Read-Only user
    read_actions = {"read", "view", "list"}
    if RBACService.is_read_only_user(db, user, company_id):
        if action not in read_actions:
            raise HTTPException(status_code=403, detail="Read-only access: lookup modifications are not permitted.")

    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)

    # 0. Modern settings permissions (Phase 2.1 taxonomy)
    if action in read_actions and ("settings.lookups.view" in effective or "settings.lookups.manage" in effective):
        return True
    if action in ("create", "edit", "update", "delete") and "settings.lookups.manage" in effective:
        return True

    # 3. Check effective permissions
    clean_cat = _clean_category_code(category)
    specific_perm_code = f"lookup.{clean_cat}.{action}"
    clean_act = "edit" if action == "update" else action

    if "*:*" in effective or "*" in effective or "lookup:*" in effective or "lookup.*" in effective:
        return True
    
    if specific_perm_code in effective or specific_perm_code.replace('.', ':') in effective:
        return True
    if f"lookup.{clean_cat}.{clean_act}" in effective or f"lookup.{clean_cat}:{clean_act}" in effective:
        return True
    if f"lookup.{clean_cat}:*" in effective or f"lookup.{clean_cat}.*" in effective:
        return True
    if f"lookup.all.{action}" in effective or f"lookup.all:{action}" in effective or "lookup.all:*" in effective or "lookup.all.*" in effective:
        return True
    if "lookup.general.create" in effective and action == "create":
        return True
    if "lookup.general.edit" in effective and action in ("update", "edit"):
        return True
    if "lookup.general.delete" in effective and action == "delete":
        return True
    if "lookup.general.view" in effective and action in read_actions:
        return True

    # Allow users with HR wage configuration permissions to manage Wage Type / Wage-Based Pay lookups
    if clean_cat in ("wage_type", "wage_based_pay"):
        if f"lookup.wage_based_pay.{action}" in effective or f"lookup.wage_type.{action}" in effective:
            return True
        if f"lookup.wage_based_pay.{clean_act}" in effective or f"lookup.wage_type.{clean_act}" in effective:
            return True
        if "hr.wage_based_pay.configure" in effective or "hr.wages.configure" in effective or "hr.wage_based_pay:configure" in effective or "hr.wages:configure" in effective:
            return True
        if action in read_actions and ("hr.wages.view" in effective or "hr.wages:view" in effective or "hr.wages.read" in effective or "hr.wages:read" in effective or "lookup.wage_based_pay.view" in effective or "lookup.wage_type.view" in effective):
            return True

    # Allow users with HR / Employee management permissions to manage Designation and Employee Type lookups
    if clean_cat in ("designation", "employee_type"):
        hr_lookup_perms = {
            f"lookup.{clean_cat}.{action}",
            f"lookup.{clean_cat}.{clean_act}",
            "hr.manage",
            "hr:manage",
            "hr.config.manage",
            "hr.config:manage",
            "hr.employees.manage",
            "hr.employees:manage",
        }
        if action in read_actions:
            hr_lookup_perms.update({
                "hr.view",
                "hr.read",
                "hr.employees.view",
                "hr.employees.read",
                "hr.attendance.view",
                "hr.payroll.view",
            })
        if hr_lookup_perms.intersection(effective):
            return True

    # Allow Finance / Ledger Accounts users to manage Payment Account lookups
    if clean_cat in ("payment_account", "payment_account_type"):
        acc_perms = {
            f"ledger.accounts.{action}",
            f"ledger.accounts.{clean_act}",
            "ledger.accounts.manage",
            "ledger.accounts:manage",
            f"ledger.{action}",
            f"ledger.{clean_act}",
            "ledger.manage",
            "ledger:manage",
        }
        if action in read_actions:
            acc_perms.update({"ledger.accounts.view", "ledger.accounts.read", "ledger.view", "ledger.read"})
        if acc_perms.intersection(effective):
            return True

    # Allow Finance / Daily Ledger users to manage General Transaction & Payment Mode lookups
    if clean_cat in (
        "payment_mode",
        "general_expense_category",
        "general_income_category",
        "transaction_category",
    ):
        ledger_perms = {
            f"ledger.daily.{action}",
            f"ledger.daily.{clean_act}",
            "ledger.daily.manage",
            "ledger.daily:manage",
            "ledger.vouchers.create",
            "ledger.vouchers:create",
            "ledger.vouchers.manage",
            "ledger.vouchers:manage",
            f"ledger.{action}",
            f"ledger.{clean_act}",
            "ledger.manage",
            "ledger:manage",
        }
        if action in read_actions:
            ledger_perms.update({"ledger.daily.view", "ledger.daily.read", "ledger.view", "ledger.read"})
        if ledger_perms.intersection(effective):
            return True

    # Fallback to config / settings management permissions
    if "config.items.manage" in effective or "config.settings.manage" in effective:
        return True

    raise HTTPException(
        status_code=403,
        detail=f"Permission denied: you do not have permission to {action} '{category}' lookup values."
    )

router = APIRouter(prefix="/config", tags=["config"])

# --- Company Profile ---
@router.post("/company/logo")
async def upload_logo(
    file: UploadFile = File(...),
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    """Uploads and persists company logo in the database so all connected devices can view it."""
    orig_name = os.path.basename(file.filename or "company_logo.png")
    _, ext = os.path.splitext(orig_name)
    ext = ext.lower()
    allowed_exts = {".png", ".jpg", ".jpeg", ".webp", ".svg", ".bmp", ".ico", ".gif"}
    if ext not in allowed_exts:
        ext = ".png"

    raw_bytes = await file.read()
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Logo file cannot be empty")
    if len(raw_bytes) > 10 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Logo file size exceeds 10 MB limit")

    unique_name = f"comp_{company_id}_{int(time.time())}_{uuid.uuid4().hex[:6]}{ext}"

    # Remove old company logo blob if replacing
    reg_comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    old_logo = (getattr(reg_comp, "logo_filename", None) or "").strip() if reg_comp else ""
    if old_logo:
        delete_media_blob(reg_db, storage_key=os.path.basename(old_logo), media_category="company_logo")

    upsert_media_blob(
        reg_db,
        media_category="company_logo",
        storage_key=unique_name,
        original_filename=orig_name,
        content_type=file.content_type,
        blob_data=raw_bytes,
        company_id=company_id,
    )

    logo_url = f"/config/company/logo/{unique_name}"
    if reg_comp:
        reg_comp.logo_filename = logo_url
    reg_db.commit()

    comp = db.query(models.Company).filter(models.Company.id == company_id).first()
    if comp:
        comp.logo_filename = logo_url
        db.commit()

    try:
        os.makedirs(os.path.join("uploads", "company_logos"), exist_ok=True)
        with open(os.path.join("uploads", "company_logos", unique_name), "wb+") as file_object:
            file_object.write(raw_bytes)
    except Exception:
        pass

    return {
        "status": "success",
        "logo_filename": logo_url,
        "file_url": logo_url,
        "info": f"file '{orig_name}' stored persistently in database",
    }


@router.get("/company/logo/{filename}")
def get_company_logo(
    filename: str,
    download: int = Query(0),
    reg_db: Session = Depends(get_registry_db),
):
    """Streams persisted company logo from DB (with non-destructive disk backfill)."""
    safe_name = os.path.basename(filename)
    found = get_media_blob(reg_db, storage_key=safe_name, media_category="company_logo")
    if not found:
        found = get_media_blob(reg_db, storage_key=safe_name)
    if found:
        data_bytes, media_type, orig_name = found
        dl_name = orig_name or safe_name
        disp = "attachment" if download else "inline"
        return Response(
            content=data_bytes,
            media_type=media_type,
            headers={
                "Content-Disposition": f'{disp}; filename="{dl_name}"',
                "Cache-Control": "public, max-age=3600",
            },
        )
    for disk_path in (
        os.path.join("uploads", "company_logos", safe_name),
        os.path.join("uploads", safe_name),
    ):
        if os.path.isfile(disk_path):
            try:
                with open(disk_path, "rb") as fh:
                    raw_bytes = fh.read()
                if raw_bytes:
                    upsert_media_blob(
                        reg_db,
                        media_category="company_logo",
                        storage_key=safe_name,
                        original_filename=safe_name,
                        content_type=None,
                        blob_data=raw_bytes,
                    )
                    reg_db.commit()
            except Exception:
                pass
            from fastapi.responses import FileResponse
            return FileResponse(disk_path, filename=safe_name if download else None)
    raise HTTPException(status_code=404, detail="Company logo not found")


@router.post("/company", response_model=schemas.CompanyProfile)
def create_or_update_company(
    profile: schemas.CompanyProfileBase,
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    comp = db.query(models.Company).filter(models.Company.id == company_id).first()
    reg_comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    update_data = profile.dict(exclude_unset=True)
    for target in (comp, reg_comp):
        if not target:
            continue
        for key, value in update_data.items():
            if key == "company_name":
                target.name = value
            elif key == "logo_filename" and value is None:
                continue
            elif hasattr(target, key):
                setattr(target, key, value)
    if comp:
        db.commit()
        db.refresh(comp)
    if reg_comp:
        reg_db.commit()
        reg_db.refresh(reg_comp)
    src = comp or reg_comp
    logo_val = (getattr(reg_comp, "logo_filename", None) or (getattr(comp, "logo_filename", None) if comp else None))
    return schemas.CompanyProfile(
        id=src.id if src else company_id,
        company_id=company_id,
        company_name=src.name if src else "",
        address=src.address if src else "",
        phone=src.phone if src else "",
        gst=src.gst if src else "",
        email=src.email if src else "",
        owner=src.owner if src else "",
        managing_director_name=getattr(src, 'managing_director_name', None) or (src.owner if src else ""),
        description=getattr(src, 'description', None) or "",
        logo_filename=logo_val,
    )

@router.get("/company", response_model=schemas.CompanyProfile | None)
def get_company(
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    comp = db.query(models.Company).filter(models.Company.id == company_id).first()
    reg_comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    src = comp or reg_comp
    if not src:
        return None
    reg_logo = getattr(reg_comp, "logo_filename", None) if reg_comp else None
    comp_logo = getattr(comp, "logo_filename", None) if comp else None
    resolved_logo = (
        reg_logo
        if (reg_logo and (reg_logo.startswith("/") or reg_logo.startswith("http") or not comp_logo))
        else (comp_logo or reg_logo)
    )
    return schemas.CompanyProfile(
        id=src.id,
        company_id=src.id,
        company_name=src.name,
        address=src.address,
        phone=src.phone,
        gst=src.gst,
        email=src.email,
        owner=src.owner,
        managing_director_name=getattr(src, 'managing_director_name', None) or (src.owner or ""),
        description=getattr(src, 'description', None) or "",
        logo_filename=resolved_logo,
    )

# --- Unit Settings ---
@router.post("/units", response_model=schemas.UnitConfig)
def create_unit(unit: schemas.UnitConfigBase, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_unit = models.UnitConfig(company_id=company_id, **unit.dict())
    db.add(db_unit)
    db.commit()
    db.refresh(db_unit)
    return db_unit

@router.get("/units", response_model=list[schemas.UnitConfig])
def get_units( company_id: int = Depends(auth.get_current_company_id),db: Session = Depends(get_tenant_db)):
    return db.query(models.UnitConfig).filter(models.UnitConfig.company_id == company_id).all()

# --- Ratio Settings ---
def _apply_ratio_calc(db: Session, ratio_obj):
    fg = db.query(models.Product).filter(models.Product.company_id == company_id, models.Product.id == ratio_obj.product_id).first()
    rm = db.query(models.Product).filter(models.Product.company_id == company_id, models.Product.id == ratio_obj.raw_material_product_id).first()
    
    fg_primary_qty = ratio_obj.fg_qty
    if fg and ratio_obj.fg_unit_type == fg.secondary_unit:
        fg_primary_qty = ratio_obj.fg_qty * fg.conversion_factor
        
    rm_primary_qty = ratio_obj.rm_qty
    if rm and ratio_obj.rm_unit_type == rm.secondary_unit:
        rm_primary_qty = ratio_obj.rm_qty * rm.conversion_factor
        
    if fg_primary_qty != 0:
        ratio_obj.raw_material_qty_required = rm_primary_qty / fg_primary_qty
    else:
        ratio_obj.raw_material_qty_required = 0

@router.post("/ratios", response_model=schemas.RatioConfig)
def create_ratio(ratio: schemas.RatioConfigBase, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_ratio = models.RatioConfig(company_id=company_id, **ratio.dict())
    _apply_ratio_calc(db, db_ratio)
    db.add(db_ratio)
    db.commit()
    db.refresh(db_ratio)
    return db_ratio

@router.get("/ratios", response_model=list[schemas.RatioConfig])
def get_ratios( company_id: int = Depends(auth.get_current_company_id),db: Session = Depends(get_tenant_db)):
    return db.query(models.RatioConfig).filter(models.RatioConfig.company_id == company_id).all()

@router.put("/ratios/{ratio_id}", response_model=schemas.RatioConfig)
def update_ratio(ratio_id: int, ratio_update: schemas.RatioConfigBase, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_ratio = db.query(models.RatioConfig).filter(models.RatioConfig.company_id == company_id, models.RatioConfig.id == ratio_id).first()
    if not db_ratio:
        return {"error": "Not found"}
    
    update_data = ratio_update.dict(exclude_unset=True)
    for key, value in update_data.items():
        setattr(db_ratio, key, value)
    
    _apply_ratio_calc(db, db_ratio)
    db.commit()
    db.refresh(db_ratio)
    return db_ratio

@router.delete("/ratios/{ratio_id}")
def delete_ratio(ratio_id: int, company_id: int = Depends(auth.get_current_company_id), db: Session = Depends(get_tenant_db)):
    db_ratio = db.query(models.RatioConfig).filter(models.RatioConfig.company_id == company_id, models.RatioConfig.id == ratio_id).first()
    if not db_ratio:
        return {"error": "Not found"}
    db.delete(db_ratio)
    db.commit()
    return {"status": "deleted"}


# =========================================================================
# Scoped System & Business Configurations
# =========================================================================

@router.get("/items", response_model=list[reg_schemas.ConfigItemOut])
def get_config_items(
    category: Optional[str] = None,
    scope: Optional[str] = None,
    status: Optional[str] = None,
    company_id: Optional[int] = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Retrieves configuration items with scope hierarchy:
    Global defaults, Organisation standards, and Company-specific overrides.
    """
    clean_cat = category.strip() if category else None
    if clean_cat == "Payment Mode":
        _ensure_payment_modes_seeded(db, company_id)
    elif clean_cat == "Payment Account Type":
        _ensure_category_defaults_seeded(db, "Payment Account Type", DEFAULT_PAYMENT_ACCOUNT_TYPES, company_id)
    elif clean_cat == "General Expense Category":
        _ensure_category_defaults_seeded(db, "General Expense Category", DEFAULT_GENERAL_EXPENSE_CATEGORIES, company_id)
    elif clean_cat == "General Income Category":
        _ensure_category_defaults_seeded(db, "General Income Category", DEFAULT_GENERAL_INCOME_CATEGORIES, company_id)
    elif clean_cat == "Employee Type":
        _ensure_employee_types_seeded(db, company_id)
    elif clean_cat == "Designation":
        _ensure_designations_seeded(db, company_id)
    elif clean_cat is None:
        _ensure_employee_types_seeded(db, company_id)
        _ensure_designations_seeded(db, company_id)

    query = db.query(models.AppConfiguration)
    if clean_cat:
        query = query.filter(func.lower(func.trim(models.AppConfiguration.category)) == clean_cat.lower())
    if scope:
        query = query.filter(models.AppConfiguration.scope == scope)
    else:
        # Default: return items for this company or global items
        query = query.filter(
            (models.AppConfiguration.scope == "global") |
            (models.AppConfiguration.company_id == company_id) |
            (models.AppConfiguration.company_id.is_(None))
        )
    if status and status.strip():
        clean_status = status.strip().lower()
        if clean_status == "active":
            query = query.filter(
                (func.lower(func.trim(models.AppConfiguration.status)) == "active") |
                (models.AppConfiguration.status.is_(None)) |
                (func.trim(models.AppConfiguration.status) == "")
            )
        else:
            query = query.filter(func.lower(func.trim(models.AppConfiguration.status)) == clean_status)
    return query.order_by(models.AppConfiguration.sort_order.asc(), models.AppConfiguration.name.asc()).all()


@router.post("/items", response_model=reg_schemas.ConfigItemOut)
def create_config_item(
    item_in: reg_schemas.ConfigItemCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    effective_company_id = (item_in.company_id or company_id) if item_in.scope == "company" else None
    
    # 1. Check lookup permission
    _check_lookup_permission(reg_db, current_user, company_id, item_in.category, "create")

    # 2. Check for duplicate lookup value (case-insensitive)
    clean_name = item_in.name.strip()
    clean_cat = item_in.category.strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Lookup name cannot be empty.")
    if item_in.extra_data and len(item_in.extra_data) > 255:
        raise HTTPException(status_code=400, detail="Lookup configuration metadata exceeds maximum length.")
    existing = db.query(models.AppConfiguration).filter(
        func.lower(func.trim(models.AppConfiguration.category)) == clean_cat.lower(),
        func.lower(func.trim(models.AppConfiguration.name)) == clean_name.lower(),
        (models.AppConfiguration.company_id == effective_company_id) | (models.AppConfiguration.scope == "global")
    ).first()
    if existing:
        raise HTTPException(
            status_code=400,
            detail=f"Lookup value '{clean_name}' already exists in '{clean_cat}'."
        )

    new_item = models.AppConfiguration(
        category=clean_cat,
        name=clean_name,
        scope=item_in.scope,
        organisation_id=item_in.organisation_id,
        company_id=effective_company_id,
        status=item_in.status,
        sort_order=item_in.sort_order or 0,
        description=item_in.description,
        extra_data=item_in.extra_data,
        created_at=datetime.utcnow()
    )
    db.add(new_item)
    db.commit()
    db.refresh(new_item)
    return new_item


@router.put("/items/{item_id}", response_model=reg_schemas.ConfigItemOut)
def update_config_item(
    item_id: int,
    item_update: reg_schemas.ConfigItemUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    item = db.query(models.AppConfiguration).filter(models.AppConfiguration.id == item_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Configuration item not found.")
    
    # 1. Check lookup permission
    target_category = item_update.category or item.category
    _check_lookup_permission(reg_db, current_user, company_id, target_category, "update")

    # 2. Check for duplicate if name is updated (case-insensitive)
    if item_update.name is not None:
        clean_name = item_update.name.strip()
        if not clean_name:
            raise HTTPException(status_code=400, detail="Lookup name cannot be empty.")
        existing = db.query(models.AppConfiguration).filter(
            func.lower(func.trim(models.AppConfiguration.category)) == target_category.strip().lower(),
            func.lower(func.trim(models.AppConfiguration.name)) == clean_name.lower(),
            models.AppConfiguration.id != item.id,
            (models.AppConfiguration.company_id == item.company_id) | (models.AppConfiguration.scope == "global")
        ).first()
        if existing:
            raise HTTPException(
                status_code=400,
                detail=f"Lookup value '{clean_name}' already exists in '{target_category}'."
            )
    if item_update.extra_data and len(item_update.extra_data) > 255:
        raise HTTPException(status_code=400, detail="Lookup configuration metadata exceeds maximum length.")

    update_data = item_update.dict(exclude_unset=True)
    if "name" in update_data and update_data["name"] is not None:
        update_data["name"] = update_data["name"].strip()
    for k, v in update_data.items():
        if v is not None:
            setattr(item, k, v)
    item.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(item)
    return item


def _account_has_fk_references(db: Session, account_id: int) -> bool:
    """Checks whether any FK table (e.g., daily_ledger_balances) references accounts.id without deleting child data."""
    try:
        insp = inspect(db.bind)
        existing_tables = set(insp.get_table_names())
    except Exception:
        return False

    checked_pairs: set[tuple[str, str]] = set()
    ref_pairs: list[tuple[str, str]] = [("daily_ledger_balances", "account_id")]
    for tbl in existing_tables:
        if tbl == "accounts":
            continue
        try:
            for fk in insp.get_foreign_keys(tbl) or []:
                if fk.get("referred_table") == "accounts":
                    for col in (fk.get("constrained_columns") or []):
                        ref_pairs.append((tbl, col))
        except Exception:
            continue

    for tbl, col in ref_pairs:
        if tbl not in existing_tables or (tbl, col) in checked_pairs:
            continue
        checked_pairs.add((tbl, col))
        try:
            row = db.execute(
                text(f"SELECT 1 FROM `{tbl}` WHERE `{col}` = :aid LIMIT 1"),
                {"aid": int(account_id)},
            ).fetchone()
            if row is not None:
                return True
        except Exception:
            continue
    return False


def _safe_delete_payment_account(
    db: Session,
    company_id: int,
    *,
    account_id: Optional[int] = None,
    config_id: Optional[int] = None,
    name: Optional[str] = None,
) -> dict:
    """
    Removes a Payment Account from active listings (`app_configurations` and `accounts`)
    without deleting any existing transactions, invoices, payrolls, or reconciliation history.
    Accounts referenced by FK history (e.g. `daily_ledger_balances`) are archived (`active = -1`).
    """
    target_name = (name or "").strip()
    cfg_rows = []
    if config_id is not None:
        cfg_by_id = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.id == int(config_id),
            models.AppConfiguration.category == "Payment Account",
        ).first()
        if cfg_by_id:
            cfg_rows.append(cfg_by_id)
            if not target_name and cfg_by_id.name:
                target_name = cfg_by_id.name.strip()

    acc_rows = []
    if account_id is not None:
        acc_by_id = db.query(models.Account).filter(
            models.Account.id == int(account_id),
            or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)),
        ).first()
        if acc_by_id:
            acc_rows.append(acc_by_id)
            if not target_name and acc_by_id.name:
                target_name = acc_by_id.name.strip()

    if target_name:
        extra_cfgs = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.category == "Payment Account",
            func.lower(models.AppConfiguration.name) == target_name.lower(),
            or_(models.AppConfiguration.company_id == company_id, models.AppConfiguration.company_id.is_(None)),
        ).all()
        seen_cfg_ids = {c.id for c in cfg_rows}
        for c in extra_cfgs:
            if c.id not in seen_cfg_ids:
                cfg_rows.append(c)
                seen_cfg_ids.add(c.id)

        extra_accs = db.query(models.Account).filter(
            func.lower(models.Account.name) == target_name.lower(),
            or_(models.Account.company_id == company_id, models.Account.company_id.is_(None)),
        ).all()
        seen_acc_ids = {a.id for a in acc_rows}
        for a in extra_accs:
            if a.id not in seen_acc_ids:
                acc_rows.append(a)
                seen_acc_ids.add(a.id)

    if not cfg_rows and not acc_rows:
        raise HTTPException(status_code=404, detail="Payment Account not found.")

    for c in cfg_rows:
        db.delete(c)

    from services.common_account_service import delete_or_archive_common_org_mirrors

    archived_any = False
    for a in acc_rows:
        delete_or_archive_common_org_mirrors(db, company_id, a)
        if _account_has_fk_references(db, int(a.id)):
            a.active = -1
            archived_any = True
        else:
            db.delete(a)

    db.commit()
    return {
        "status": "deleted",
        "archived": archived_any,
        "preserved_existing_data": True,
        "name": target_name,
    }


@router.post("/payment-accounts/delete")
def delete_payment_account(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    """Deletes (or safely archives if FK-referenced) a Payment Account without deleting existing ledger data."""
    _check_lookup_permission(reg_db, current_user, company_id, "Payment Account", "delete")
    account_id = payload.get("account_id")
    config_id = payload.get("config_id")
    name = payload.get("name")
    return _safe_delete_payment_account(
        db,
        company_id,
        account_id=int(account_id) if account_id is not None else None,
        config_id=int(config_id) if config_id is not None else None,
        name=str(name) if name is not None else None,
    )


@router.delete("/items/{item_id}")
def delete_config_item(
    item_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
    reg_db: Session = Depends(get_registry_db),
):
    item = db.query(models.AppConfiguration).filter(models.AppConfiguration.id == item_id).first()
    if not item:
        raise HTTPException(status_code=404, detail="Configuration item not found.")

    # Check lookup permission
    _check_lookup_permission(reg_db, current_user, company_id, item.category, "delete")

    if (item.category or "").strip() == "Payment Account":
        return _safe_delete_payment_account(
            db,
            company_id,
            config_id=item.id,
            name=item.name,
        )

    from services.audit_recycle_service import archive_to_recycle_bin
    from services.governance_guard import GovernanceAuditHook
    archive_to_recycle_bin(
        db,
        entity_type="app_configurations",
        entity_id=item.id,
        parent_record=item,
        actor=current_user,
        company_id=item.company_id or company_id,
        organisation_id=item.organisation_id or getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted {item.category}: {item.name}",
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="app_configurations",
        entity_id=item_id,
        company_id=item.company_id or company_id,
        organisation_id=item.organisation_id or getattr(current_user, "organization_id", None),
        before_state={"category": item.category, "name": item.name, "scope": item.scope},
    )
    db.delete(item)
    db.commit()
    return {"status": "success", "message": "Configuration item deleted."}
