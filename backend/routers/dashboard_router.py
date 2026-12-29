"""Role-Based Unified Dashboard Summaries API Router.

Provides cached, RBAC-gated real-database summaries for:
- Company Dashboard (/api/v1/dashboard/company-summary)
- Organization Dashboard & authorized company comparison (/api/v1/dashboard/organization-summary)
- System Administrator Global Home (/api/v1/dashboard/system-summary)
"""
from __future__ import annotations

import datetime
import hashlib
import threading
import time
from typing import Any, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from sqlalchemy import func, or_
from sqlalchemy.orm import Session, joinedload

import auth
import database
import models
from models_assets import AssetMaintenanceRecord, UniversalAsset, UniversalAssetDocument
from rbac import RBACService
from tenant_db_manager import get_registry_db

router = APIRouter(prefix="/api/v1/dashboard", tags=["Role-Based Dashboards"])

_DASHBOARD_CACHE: dict[str, tuple[float, dict[str, Any]]] = {}
_CACHE_LOCK = threading.Lock()
_CACHE_TTL_SECONDS = 30.0


def invalidate_dashboard_cache(company_id: Optional[int] = None) -> None:
    with _CACHE_LOCK:
        if company_id is None:
            _DASHBOARD_CACHE.clear()
        else:
            keys = [k for k in _DASHBOARD_CACHE if f"c{company_id}:" in k or k.startswith("org:") or k.startswith("sys:")]
            for k in keys:
                _DASHBOARD_CACHE.pop(k, None)


def _has_any_perm(eff: set[str], prefixes: tuple[str, ...]) -> bool:
    if "*" in eff or "*:*" in eff:
        return True
    for p in eff:
        pl = p.strip().lower()
        for pref in prefixes:
            if pl == pref or pl.startswith(f"{pref}.") or pl.startswith(f"{pref}:"):
                return True
    return False


def _compute_company_summary(
    db: Session,
    reg_db: Session,
    company: models.Company,
    current_user: models.User,
) -> dict[str, Any]:
    cid = company.id
    is_super = RBACService.is_system_admin_user(reg_db, current_user)
    eff = {"*:*"} if is_super else {
        p.strip().lower()
        for p in RBACService.get_user_effective_permissions(reg_db, current_user.id, cid)
    }

    can_sales = _has_any_perm(eff, ("sales", "billing", "clients"))
    can_purchases = _has_any_perm(eff, ("purchases", "vendors"))
    can_ledger = _has_any_perm(eff, ("ledger", "finance", "daily_ledger", "accounts"))
    can_hr = _has_any_perm(eff, ("hr", "employees", "payroll", "attendance"))
    can_inventory = _has_any_perm(eff, ("inventory", "production", "stock", "products"))
    can_assets = _has_any_perm(eff, ("assets", "universal_assets"))

    perm_hash = hashlib.md5(
        f"{int(can_sales)}{int(can_purchases)}{int(can_ledger)}{int(can_hr)}{int(can_inventory)}{int(can_assets)}".encode()
    ).hexdigest()[:8]
    cache_key = f"comp:c{cid}:{perm_hash}"
    now_ts = time.monotonic()
    with _CACHE_LOCK:
        cached = _DASHBOARD_CACHE.get(cache_key)
        if cached and now_ts - cached[0] < _CACHE_TTL_SECONDS:
            return cached[1]

    today = datetime.datetime.utcnow().date()
    month_start_str = today.replace(day=1).isoformat()
    today_str = today.isoformat()

    finance: Optional[dict[str, Any]] = None
    if can_sales or can_purchases or can_ledger:
        sales_total = 0.0
        sales_count = 0
        sales_outstanding = 0.0
        purchases_total = 0.0
        purchases_count = 0
        purchases_payable = 0.0
        cash_bank_balance = 0.0

        if can_sales:
            gst_rows = db.query(
                func.count(models.GstInvoice.id),
                func.coalesce(func.sum(models.GstInvoice.grand_total), 0.0),
                func.coalesce(func.sum(models.GstInvoice.balance_amount), 0.0),
            ).filter(models.GstInvoice.company_id == cid).first()
            inv_rows = db.query(
                func.count(models.Invoice.id),
                func.coalesce(func.sum(models.Invoice.total_amount), 0.0),
            ).filter(models.Invoice.company_id == cid).first()
            sales_count = int((gst_rows[0] or 0) + (inv_rows[0] or 0))
            sales_total = round(float((gst_rows[1] or 0.0) + (inv_rows[1] or 0.0)), 2)
            sales_outstanding = round(float(gst_rows[2] or 0.0), 2)

        if can_purchases:
            pur_rows = db.query(
                func.count(models.PurchaseInvoice.id),
                func.coalesce(func.sum(models.PurchaseInvoice.grand_total), 0.0),
                func.coalesce(func.sum(models.PurchaseInvoice.balance_amount), 0.0),
            ).filter(models.PurchaseInvoice.company_id == cid).first()
            rm_rows = db.query(
                func.count(models.RawMaterialPurchase.id),
                func.coalesce(func.sum(models.RawMaterialPurchase.cost), 0.0),
            ).filter(models.RawMaterialPurchase.company_id == cid).first()
            purchases_count = int((pur_rows[0] or 0) + (rm_rows[0] or 0))
            purchases_total = round(float((pur_rows[1] or 0.0) + (rm_rows[1] or 0.0)), 2)
            purchases_payable = round(float(pur_rows[2] or 0.0), 2)

        if can_ledger:
            acc_sum = db.query(func.coalesce(func.sum(models.Account.current_balance), 0.0)).filter(
                models.Account.company_id == cid,
                or_(models.Account.active == 1, models.Account.active.is_(None)),
            ).scalar()
            cash_bank_balance = round(float(acc_sum or 0.0), 2)

        finance = {
            "sales_count": sales_count,
            "sales_total": sales_total,
            "sales_outstanding": sales_outstanding,
            "purchases_count": purchases_count,
            "purchases_total": purchases_total,
            "purchases_payable": purchases_payable,
            "cash_bank_balance": cash_bank_balance,
        }

    hr: Optional[dict[str, Any]] = None
    if can_hr:
        active_emp_count = db.query(func.count(models.Employee.id)).filter(
            models.Employee.company_id == cid,
            or_(models.Employee.is_active == True, models.Employee.is_active.is_(None)),
        ).scalar() or 0
        day_start = datetime.datetime.combine(today, datetime.time.min)
        day_end = day_start + datetime.timedelta(days=1)
        today_att = db.query(models.Attendance.status, func.count(models.Attendance.id)).filter(
            models.Attendance.company_id == cid,
            models.Attendance.date >= day_start,
            models.Attendance.date < day_end,
        ).group_by(models.Attendance.status).all()
        present_today = 0
        absent_today = 0
        half_today = 0
        for st, cnt in today_att:
            stl = (st or "").strip().lower()
            if stl == "present":
                present_today += int(cnt or 0)
            elif stl == "half day":
                half_today += int(cnt or 0)
            elif stl == "absent":
                absent_today += int(cnt or 0)

        payroll_due = db.query(func.coalesce(func.sum(models.Payroll.balance), 0.0)).filter(
            models.Payroll.company_id == cid,
            models.Payroll.balance > 0,
        ).scalar() or 0.0

        hr = {
            "active_employees": int(active_emp_count),
            "present_today": present_today,
            "half_day_today": half_today,
            "absent_today": absent_today,
            "payroll_balance_due": round(float(payroll_due), 2),
        }

    inventory: Optional[dict[str, Any]] = None
    if can_inventory:
        prod_agg = db.query(
            func.count(models.Product.id),
            func.coalesce(func.sum(models.Product.stock_primary), 0.0),
        ).filter(models.Product.company_id == cid).first()
        prod_entries_month = db.query(func.count(models.ProductEntry.id)).filter(
            models.ProductEntry.company_id == cid,
            models.ProductEntry.date >= month_start_str,
        ).scalar() or 0
        inventory = {
            "products_count": int(prod_agg[0] or 0),
            "total_primary_stock": round(float(prod_agg[1] or 0.0), 2),
            "production_entries_this_month": int(prod_entries_month),
        }

    assets: Optional[dict[str, Any]] = None
    if can_assets:
        total_assets = db.query(func.count(UniversalAsset.id)).filter(
            UniversalAsset.company_id == cid,
            UniversalAsset.is_active == True,
        ).scalar() or 0
        under_maint = db.query(func.count(UniversalAsset.id)).filter(
            UniversalAsset.company_id == cid,
            UniversalAsset.is_active == True,
            UniversalAsset.status == "Under Maintenance",
        ).scalar() or 0
        cutoff_30 = datetime.datetime.combine(today + datetime.timedelta(days=30), datetime.time.max)
        expiring_docs = db.query(func.count(UniversalAssetDocument.id)).filter(
            UniversalAssetDocument.company_id == cid,
            UniversalAssetDocument.is_active == True,
            UniversalAssetDocument.is_current_version == True,
            UniversalAssetDocument.expiry_date.isnot(None),
            UniversalAssetDocument.expiry_date <= cutoff_30,
        ).scalar() or 0
        assets = {
            "total_assets": int(total_assets),
            "under_maintenance": int(under_maint),
            "expiring_or_expired_docs": int(expiring_docs),
        }

    payload = {
        "company_id": company.id,
        "company_name": company.name,
        "company_code": company.code,
        "logo_filename": company.logo_filename,
        "status": company.status or "Active",
        "as_of_date": today_str,
        "permissions_included": {
            "finance": finance is not None,
            "hr": hr is not None,
            "inventory": inventory is not None,
            "assets": assets is not None,
        },
        "finance": finance,
        "hr": hr,
        "inventory": inventory,
        "assets": assets,
    }
    with _CACHE_LOCK:
        if len(_DASHBOARD_CACHE) > 128:
            _DASHBOARD_CACHE.clear()
        _DASHBOARD_CACHE[cache_key] = (now_ts, payload)
    return payload


@router.get("/company-summary")
def get_company_dashboard_summary(
    company_id: Optional[int] = Query(None),
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    target_cid = company_id or x_company_id or getattr(current_user, "company_id", None)
    if not target_cid:
        raise HTTPException(status_code=400, detail="Company ID is required.")
    comp = reg_db.query(models.Company).filter(models.Company.id == target_cid).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")

    if not RBACService.is_system_admin_user(reg_db, current_user):
        # Verify user has access to this company (direct, UserRole, or org-admin of parent org)
        eff = RBACService.get_user_effective_permissions(reg_db, current_user.id, target_cid)
        user_org = getattr(current_user, "organization_id", None)
        comp_org = getattr(comp, "organisation_id", None) or getattr(comp, "organization_id", None)
        same_comp = getattr(current_user, "company_id", None) == target_cid
        same_org_admin = bool(
            user_org and comp_org == user_org and (getattr(current_user, "role", "") or "").lower() in ("orgadmin", "owner", "director", "ceo")
        )
        if not eff and not same_comp and not same_org_admin:
            raise HTTPException(status_code=403, detail="Access denied for this company.")

    return _compute_company_summary(db, reg_db, comp, current_user)


@router.get("/organization-summary")
def get_organization_dashboard_summary(
    organisation_id: Optional[int] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    is_super = RBACService.is_system_admin_user(reg_db, current_user)
    active_roles = (
        reg_db.query(models.UserRole)
        .options(joinedload(models.UserRole.role))
        .filter(
            models.UserRole.user_id == current_user.id,
            or_(models.UserRole.is_active == True, models.UserRole.is_active.is_(None), models.UserRole.status == "Active"),
        )
        .all()
    )

    user_org_ids: set[int] = set()
    if getattr(current_user, "organization_id", None):
        user_org_ids.add(int(current_user.organization_id))
    for ur in active_roles:
        if ur.organization_id:
            user_org_ids.add(int(ur.organization_id))

    is_org_user = is_super or any(
        bool(ur.is_org_admin or (getattr(ur.role, "scope", "") or "").lower() in ("organisation", "organization") or (ur.organization_id and not ur.company_id))
        for ur in active_roles
    ) or (getattr(current_user, "role", "") or "").lower().replace(" ", "") in ("orgadmin", "organizationadmin", "organisationadmin", "owner", "director", "ceo")

    if not is_org_user:
        raise HTTPException(status_code=403, detail="Organization Dashboard requires Organization-level access.")

    target_org_id = organisation_id or (next(iter(user_org_ids), None))
    if not target_org_id:
        raise HTTPException(status_code=400, detail="Organization ID is required.")
    if not is_super and target_org_id not in user_org_ids:
        raise HTTPException(status_code=403, detail="Access denied for requested organization.")

    org = reg_db.query(models.Organization).filter(models.Organization.id == target_org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organization not found.")

    org_companies = (
        reg_db.query(models.Company)
        .filter(
            or_(models.Company.organization_id == target_org_id, models.Company.organisation_id == target_org_id),
            or_(models.Company.is_active == True, models.Company.is_active.is_(None)),
        )
        .order_by(models.Company.name.asc())
        .all()
    )

    company_summaries = [_compute_company_summary(db, reg_db, c, current_user) for c in org_companies]

    agg_finance = {"sales_total": 0.0, "sales_outstanding": 0.0, "purchases_total": 0.0, "purchases_payable": 0.0, "cash_bank_balance": 0.0}
    agg_hr = {"active_employees": 0, "present_today": 0, "payroll_balance_due": 0.0}
    agg_inventory = {"products_count": 0, "total_primary_stock": 0.0, "production_entries_this_month": 0}
    agg_assets = {"total_assets": 0, "under_maintenance": 0, "expiring_or_expired_docs": 0}

    any_fin = any_hr = any_inv = any_ast = False
    for cs in company_summaries:
        if cs.get("finance"):
            any_fin = True
            for k in agg_finance:
                agg_finance[k] = round(agg_finance[k] + float(cs["finance"].get(k) or 0.0), 2)
        if cs.get("hr"):
            any_hr = True
            agg_hr["active_employees"] += int(cs["hr"].get("active_employees") or 0)
            agg_hr["present_today"] += int(cs["hr"].get("present_today") or 0)
            agg_hr["payroll_balance_due"] = round(agg_hr["payroll_balance_due"] + float(cs["hr"].get("payroll_balance_due") or 0.0), 2)
        if cs.get("inventory"):
            any_inv = True
            agg_inventory["products_count"] += int(cs["inventory"].get("products_count") or 0)
            agg_inventory["total_primary_stock"] = round(agg_inventory["total_primary_stock"] + float(cs["inventory"].get("total_primary_stock") or 0.0), 2)
            agg_inventory["production_entries_this_month"] += int(cs["inventory"].get("production_entries_this_month") or 0)
        if cs.get("assets"):
            any_ast = True
            agg_assets["total_assets"] += int(cs["assets"].get("total_assets") or 0)
            agg_assets["under_maintenance"] += int(cs["assets"].get("under_maintenance") or 0)
            agg_assets["expiring_or_expired_docs"] += int(cs["assets"].get("expiring_or_expired_docs") or 0)

    return {
        "organisation": {
            "id": org.id,
            "name": org.name,
            "code": org.code,
            "logo_filename": org.logo_filename,
            "status": org.status or "Active",
        },
        "company_count": len(company_summaries),
        "comparison_permitted": len(company_summaries) > 1 and (any_fin or any_hr or any_inv or any_ast),
        "totals": {
            "finance": agg_finance if any_fin else None,
            "hr": agg_hr if any_hr else None,
            "inventory": agg_inventory if any_inv else None,
            "assets": agg_assets if any_ast else None,
        },
        "companies": company_summaries,
    }


@router.get("/system-summary")
def get_system_dashboard_summary(
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(status_code=403, detail="System Administrator access required.")

    total_orgs = reg_db.query(func.count(models.Organization.id)).scalar() or 0
    total_comps = reg_db.query(func.count(models.Company.id)).scalar() or 0
    active_comps = reg_db.query(func.count(models.Company.id)).filter(
        models.Company.status == "Active"
    ).scalar() or 0
    total_users = reg_db.query(func.count(models.User.id)).filter(
        or_(models.User.is_active == True, models.User.is_active.is_(None))
    ).scalar() or 0
    total_employees = db.query(func.count(models.Employee.id)).filter(
        or_(models.Employee.is_active == True, models.Employee.is_active.is_(None))
    ).scalar() or 0
    total_assets = db.query(func.count(UniversalAsset.id)).filter(
        UniversalAsset.is_active == True
    ).scalar() or 0

    return {
        "total_organisations": int(total_orgs),
        "total_companies": int(total_comps),
        "active_companies": int(active_comps),
        "active_users": int(total_users),
        "total_employees": int(total_employees),
        "total_assets": int(total_assets),
    }
