"""Role-Based Unified Dashboard Summaries & Analytics API Router.

Provides cached, RBAC-gated real-database summaries and chart series for:
- Company Dashboard (/api/v1/dashboard/company-summary)
- Organization Dashboard & authorized company comparison (/api/v1/dashboard/organization-summary)
- System Dashboard (/api/v1/dashboard/system-summary)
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
from models_assets import AssetType, UniversalAsset, UniversalAssetDocument
from rbac import RBACService
from tenant_db_manager import TenantDatabaseManager, get_registry_db

router = APIRouter(prefix="/api/v1/dashboard", tags=["Role-Based Dashboards"])


def _run_with_company_session(
    reg_db: Session,
    fallback_db: Session,
    company: models.Company,
    fn,
):
    """Uses the company's dedicated tenant session when isolated, reusing fallback_db for shared central DB or tests."""
    import main

    overrides = getattr(main.app, "dependency_overrides", {}) or {}
    if database.get_db in overrides or TenantDatabaseManager.uses_shared_central_db(company):
        return fn(fallback_db)
    tenant_sess = TenantDatabaseManager.get_company_session(company)
    try:
        return fn(tenant_sess)
    finally:
        try:
            tenant_sess.close()
        except Exception:
            pass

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


def _parse_any_date(val: Any) -> Optional[datetime.date]:
    if val is None:
        return None
    if isinstance(val, datetime.datetime):
        return val.date()
    if isinstance(val, datetime.date):
        return val
    s = str(val).strip()
    if not s:
        return None
    head = s[:10]
    for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y"):
        try:
            return datetime.datetime.strptime(head, fmt).date()
        except Exception:
            pass
    try:
        return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).date()
    except Exception:
        return None


def _parse_date_range(
    from_date: Optional[str],
    to_date: Optional[str],
) -> tuple[bool, datetime.date, datetime.date]:
    has_explicit = bool((from_date and from_date.strip()) or (to_date and to_date.strip()))
    today = datetime.datetime.utcnow().date()
    d_from = _parse_any_date(from_date) or datetime.date(2000, 1, 1)
    d_to = _parse_any_date(to_date) or today
    if not has_explicit:
        d_from = today.replace(day=1)
        d_to = today
    if d_from > d_to:
        d_from, d_to = d_to, d_from
    return has_explicit, d_from, d_to


def _last_n_month_keys(end_date: datetime.date, n: int = 6) -> list[tuple[str, str]]:
    """Returns [(YYYY-MM, 'Dec 26'), ...] ordered chronologically."""
    months: list[tuple[str, str]] = []
    y, m = end_date.year, end_date.month
    for _ in range(n):
        dt = datetime.date(y, m, 1)
        months.append((dt.strftime("%Y-%m"), dt.strftime("%b %y")))
        m -= 1
        if m == 0:
            m = 12
            y -= 1
    months.reverse()
    return months


def _compute_company_summary(
    db: Session,
    reg_db: Session,
    company: models.Company,
    current_user: models.User,
    *,
    from_date: Optional[str] = None,
    to_date: Optional[str] = None,
) -> dict[str, Any]:
    cid = company.id
    is_super = RBACService.is_system_admin_user(reg_db, current_user)
    eff = {"*:*"} if is_super else {
        p.strip().lower()
        for p in RBACService.get_user_effective_permissions(reg_db, current_user.id, cid)
    }

    if not is_super and not eff:
        # Fallback for legacy CompanyAdmin / OrgAdmin / Owner accounts lacking explicit UserRole mapping
        user_org = getattr(current_user, "organization_id", None)
        comp_org = getattr(company, "organisation_id", None) or getattr(company, "organization_id", None)
        role_norm = (getattr(current_user, "role", "") or "").lower().replace(" ", "").replace("_", "")
        is_legacy_comp_admin = (
            getattr(current_user, "company_id", None) == cid
            and role_norm in ("companyadmin", "owner", "admin", "director", "ceo", "manager")
        )
        is_legacy_org_admin = (
            bool(user_org and comp_org == user_org)
            and role_norm in ("orgadmin", "organizationadmin", "organisationadmin", "owner", "director", "ceo")
        )
        if is_legacy_comp_admin or is_legacy_org_admin:
            eff = {"sales.view", "purchases.view", "ledger.view", "hr.view", "inventory.view", "assets.view"}

    can_sales = _has_any_perm(eff, ("sales", "billing", "clients"))
    can_purchases = _has_any_perm(eff, ("purchases", "vendors"))
    can_ledger = _has_any_perm(eff, ("ledger", "finance", "daily_ledger", "accounts"))
    can_hr = _has_any_perm(eff, ("hr", "employees", "payroll", "attendance"))
    can_inventory = _has_any_perm(eff, ("inventory", "production", "stock", "products"))
    can_assets = _has_any_perm(eff, ("assets", "universal_assets"))

    has_explicit_range, d_from, d_to = _parse_date_range(from_date, to_date)
    from_str = d_from.isoformat()
    to_str = d_to.isoformat()

    perm_hash = hashlib.md5(
        f"{int(can_sales)}{int(can_purchases)}{int(can_ledger)}{int(can_hr)}{int(can_inventory)}{int(can_assets)}".encode()
    ).hexdigest()[:8]
    cache_key = f"comp:c{cid}:{perm_hash}:{int(has_explicit_range)}:{from_str}:{to_str}"
    now_ts = time.monotonic()
    with _CACHE_LOCK:
        cached = _DASHBOARD_CACHE.get(cache_key)
        if cached and now_ts - cached[0] < _CACHE_TTL_SECONDS:
            return cached[1]

    month_buckets = _last_n_month_keys(d_to, 6)
    month_map: dict[str, dict[str, Any]] = {
        ym: {"month": ym, "label": lbl, "income": 0.0, "expenses": 0.0, "sales": 0.0, "purchases": 0.0}
        for ym, lbl in month_buckets
    }
    dynamic_fin_months: dict[str, dict[str, Any]] = {}

    def _record_fin_month(dt_val: Optional[datetime.date], field: str, amount: float) -> None:
        if dt_val is None or amount == 0:
            return
        ym = dt_val.strftime("%Y-%m")
        lbl = dt_val.strftime("%b %y")
        if ym not in dynamic_fin_months:
            dynamic_fin_months[ym] = {
                "month": ym,
                "label": lbl,
                "income": 0.0,
                "expenses": 0.0,
                "sales": 0.0,
                "purchases": 0.0,
            }
        dynamic_fin_months[ym][field] = round(dynamic_fin_months[ym][field] + amount, 2)
        if ym in month_map:
            month_map[ym][field] = round(month_map[ym][field] + amount, 2)

    charts: dict[str, Any] = {}
    finance: Optional[dict[str, Any]] = None

    def _in_period(dt_val: Optional[datetime.date]) -> bool:
        if not has_explicit_range:
            return True
        if dt_val is None:
            return False
        return d_from <= dt_val <= d_to

    if can_sales or can_purchases or can_ledger:
        sales_total = 0.0
        sales_count = 0
        sales_outstanding = 0.0
        purchases_total = 0.0
        purchases_count = 0
        purchases_payable = 0.0
        cash_bank_balance = 0.0
        income_total = 0.0
        expenses_total = 0.0

        if can_sales:
            for g_date, g_amt, g_bal in db.query(
                models.GstInvoice.date,
                models.GstInvoice.grand_total,
                models.GstInvoice.balance_amount,
            ).filter(models.GstInvoice.company_id == cid).all():
                amt = float(g_amt or 0.0)
                sales_outstanding = round(sales_outstanding + float(g_bal or 0.0), 2)
                dt = _parse_any_date(g_date)
                if _in_period(dt):
                    sales_count += 1
                    sales_total = round(sales_total + amt, 2)
                if dt is not None:
                    _record_fin_month(dt, "sales", amt)

            for i_date, i_amt in db.query(
                models.Invoice.date,
                models.Invoice.total_amount,
            ).filter(models.Invoice.company_id == cid).all():
                amt = float(i_amt or 0.0)
                dt = _parse_any_date(i_date)
                if _in_period(dt):
                    sales_count += 1
                    sales_total = round(sales_total + amt, 2)
                if dt is not None:
                    _record_fin_month(dt, "sales", amt)

        if can_purchases:
            for p_date, p_amt, p_bal in db.query(
                models.PurchaseInvoice.invoice_date,
                models.PurchaseInvoice.grand_total,
                models.PurchaseInvoice.balance_amount,
            ).filter(models.PurchaseInvoice.company_id == cid).all():
                amt = float(p_amt or 0.0)
                purchases_payable = round(purchases_payable + float(p_bal or 0.0), 2)
                dt = _parse_any_date(p_date)
                if _in_period(dt):
                    purchases_count += 1
                    purchases_total = round(purchases_total + amt, 2)
                if dt is not None:
                    _record_fin_month(dt, "purchases", amt)

            for r_date, r_amt in db.query(
                models.RawMaterialPurchase.date,
                models.RawMaterialPurchase.cost,
            ).filter(models.RawMaterialPurchase.company_id == cid).all():
                amt = float(r_amt or 0.0)
                dt = _parse_any_date(r_date)
                if _in_period(dt):
                    purchases_count += 1
                    purchases_total = round(purchases_total + amt, 2)
                if dt is not None:
                    _record_fin_month(dt, "purchases", amt)

        if can_ledger:
            acc_sum = db.query(func.coalesce(func.sum(models.Account.current_balance), 0.0)).filter(
                models.Account.company_id == cid,
                or_(models.Account.active == 1, models.Account.active.is_(None)),
            ).scalar()
            cash_bank_balance = round(float(acc_sum or 0.0), 2)

            for t_date, t_type, t_amt in db.query(
                models.Transaction.txn_date,
                models.Transaction.txn_type,
                models.Transaction.amount,
            ).filter(models.Transaction.company_id == cid).all():
                amt = float(t_amt or 0.0)
                tl = (t_type or "").strip().lower()
                is_inc = tl in ("credit", "income", "receipt", "in", "deposit")
                dt = _parse_any_date(t_date)
                if _in_period(dt):
                    if is_inc:
                        income_total = round(income_total + amt, 2)
                    else:
                        expenses_total = round(expenses_total + amt, 2)
                if dt is not None:
                    _record_fin_month(dt, "income" if is_inc else "expenses", amt)

        # Ensure trend chart displays actual active months even if records predate the trailing 6 calendar months
        has_recent_fin = any(
            (pt["income"] > 0 or pt["expenses"] > 0 or pt["sales"] > 0 or pt["purchases"] > 0)
            for pt in month_map.values()
        )
        if not has_explicit_range and dynamic_fin_months and not has_recent_fin:
            selected_keys = sorted(dynamic_fin_months.keys())[-6:]
            charts["monthly_financial_trend"] = [dynamic_fin_months[k] for k in selected_keys]
        else:
            charts["monthly_financial_trend"] = [month_map[ym] for ym, _ in month_buckets]
        finance = {
            "sales_count": sales_count,
            "sales_total": sales_total,
            "sales_outstanding": sales_outstanding,
            "purchases_count": purchases_count,
            "purchases_total": purchases_total,
            "purchases_payable": purchases_payable,
            "cash_bank_balance": cash_bank_balance,
            "income_total": income_total,
            "expenses_total": expenses_total,
        }

    hr: Optional[dict[str, Any]] = None
    if can_hr:
        active_emp_count = db.query(func.count(models.Employee.id)).filter(
            models.Employee.company_id == cid,
            or_(models.Employee.is_active == True, models.Employee.is_active.is_(None)),
        ).scalar() or 0

        present_cnt = 0
        absent_cnt = 0
        half_cnt = 0
        other_cnt = 0
        present_today = 0
        absent_today = 0
        half_today = 0

        for a_date, a_status in db.query(
            models.Attendance.date,
            models.Attendance.status,
        ).filter(models.Attendance.company_id == cid).all():
            dt = _parse_any_date(a_date)
            stl = (a_status or "").strip().lower()
            if dt == d_to:
                if stl == "present":
                    present_today += 1
                elif stl == "half day":
                    half_today += 1
                elif stl == "absent":
                    absent_today += 1
            if _in_period(dt):
                if stl == "present":
                    present_cnt += 1
                elif stl == "half day":
                    half_cnt += 1
                elif stl == "absent":
                    absent_cnt += 1
                else:
                    other_cnt += 1

        payroll_net_total = 0.0
        payroll_paid_total = 0.0
        payroll_due = 0.0
        for p_to, p_net, p_paid, p_bal in db.query(
            models.Payroll.to_date,
            models.Payroll.net_salary,
            models.Payroll.paid_amount,
            models.Payroll.balance,
        ).filter(models.Payroll.company_id == cid).all():
            dt = _parse_any_date(p_to)
            if _in_period(dt):
                payroll_net_total = round(payroll_net_total + float(p_net or 0.0), 2)
                payroll_paid_total = round(payroll_paid_total + float(p_paid or 0.0), 2)
            if float(p_bal or 0.0) > 0:
                payroll_due = round(payroll_due + float(p_bal or 0.0), 2)

        charts["attendance_breakdown"] = {
            "present": present_cnt,
            "half_day": half_cnt,
            "absent": absent_cnt,
            "other": other_cnt,
            "total": present_cnt + half_cnt + absent_cnt + other_cnt,
        }
        charts["payroll_summary"] = {
            "net_salary": payroll_net_total,
            "paid_amount": payroll_paid_total,
            "balance_due": payroll_due,
        }
        hr = {
            "active_employees": int(active_emp_count),
            "present_today": present_today,
            "half_day_today": half_today,
            "absent_today": absent_today,
            "payroll_net_total": payroll_net_total,
            "payroll_paid_total": payroll_paid_total,
            "payroll_balance_due": payroll_due,
        }

    inventory: Optional[dict[str, Any]] = None
    if can_inventory:
        prod_agg = db.query(
            func.count(models.Product.id),
            func.coalesce(func.sum(models.Product.stock_primary), 0.0),
        ).filter(models.Product.company_id == cid).first()

        prod_entries_period = 0
        prod_trend_map = {ym: {"month": ym, "label": lbl, "qty_primary": 0.0, "entries_count": 0} for ym, lbl in month_buckets}
        dynamic_prod_months: dict[str, dict[str, Any]] = {}
        for pe_date, pe_qty in db.query(
            models.ProductEntry.date,
            models.ProductEntry.quantity_primary_produced,
        ).filter(models.ProductEntry.company_id == cid).all():
            dt = _parse_any_date(pe_date)
            qty = float(pe_qty or 0.0)
            if _in_period(dt):
                prod_entries_period += 1
            if dt is not None:
                ym = dt.strftime("%Y-%m")
                lbl = dt.strftime("%b %y")
                if ym not in dynamic_prod_months:
                    dynamic_prod_months[ym] = {"month": ym, "label": lbl, "qty_primary": 0.0, "entries_count": 0}
                dynamic_prod_months[ym]["qty_primary"] = round(dynamic_prod_months[ym]["qty_primary"] + qty, 2)
                dynamic_prod_months[ym]["entries_count"] += 1
                if ym in prod_trend_map:
                    prod_trend_map[ym]["qty_primary"] = round(prod_trend_map[ym]["qty_primary"] + qty, 2)
                    prod_trend_map[ym]["entries_count"] += 1

        top_products = db.query(
            models.Product.name,
            models.Product.stock_primary,
            models.Product.primary_unit,
        ).filter(
            models.Product.company_id == cid,
        ).order_by(models.Product.stock_primary.desc()).limit(6).all()
        charts["inventory_top_products"] = [
            {
                "name": str(nm or "Item"),
                "stock_primary": round(float(st or 0.0), 2),
                "unit": str(un or ""),
            }
            for nm, st, un in top_products
        ]
        has_recent_prod = any((pt["qty_primary"] > 0) for pt in prod_trend_map.values())
        if not has_explicit_range and dynamic_prod_months and not has_recent_prod:
            prod_keys = sorted(dynamic_prod_months.keys())[-6:]
            charts["production_trend"] = [dynamic_prod_months[k] for k in prod_keys]
        else:
            charts["production_trend"] = [prod_trend_map[ym] for ym, _ in month_buckets]

        inventory = {
            "products_count": int(prod_agg[0] or 0),
            "total_primary_stock": round(float(prod_agg[1] or 0.0), 2),
            "production_entries_this_month": prod_entries_period,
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
        cutoff_30 = datetime.datetime.combine(d_to + datetime.timedelta(days=30), datetime.time.max)
        expiring_docs = db.query(func.count(UniversalAssetDocument.id)).filter(
            UniversalAssetDocument.company_id == cid,
            UniversalAssetDocument.is_active == True,
            UniversalAssetDocument.is_current_version == True,
            UniversalAssetDocument.expiry_date.isnot(None),
            UniversalAssetDocument.expiry_date <= cutoff_30,
        ).scalar() or 0

        status_rows = db.query(UniversalAsset.status, func.count(UniversalAsset.id)).filter(
            UniversalAsset.company_id == cid,
            UniversalAsset.is_active == True,
        ).group_by(UniversalAsset.status).all()
        cat_rows = db.query(AssetType.name, func.count(UniversalAsset.id)).join(
            AssetType, UniversalAsset.asset_type_id == AssetType.id
        ).filter(
            UniversalAsset.company_id == cid,
            UniversalAsset.is_active == True,
        ).group_by(AssetType.name).all()
        charts["asset_breakdown"] = {
            "by_status": [{"status": str(st or "Active"), "count": int(cnt or 0)} for st, cnt in status_rows],
            "by_category": [{"category": str(cn or "General"), "count": int(cnt or 0)} for cn, cnt in cat_rows],
        }
        assets = {
            "total_assets": int(total_assets),
            "under_maintenance": int(under_maint),
            "expiring_or_expired_docs": int(expiring_docs),
        }

    payload = {
        "company_id": company.id,
        "id": company.id,
        "company_name": company.name,
        "name": company.name,
        "company_code": company.code,
        "code": company.code,
        "logo_filename": company.logo_filename,
        "status": company.status or "Active",
        "as_of_date": to_str,
        "from_date": from_str,
        "to_date": to_str,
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
        "charts": charts,
    }
    with _CACHE_LOCK:
        if len(_DASHBOARD_CACHE) > 128:
            _DASHBOARD_CACHE.clear()
        _DASHBOARD_CACHE[cache_key] = (now_ts, payload)
    return payload


@router.get("/company-summary")
def get_company_dashboard_summary(
    company_id: Optional[int] = Query(None),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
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
        eff = RBACService.get_user_effective_permissions(reg_db, current_user.id, target_cid)
        user_org = getattr(current_user, "organization_id", None)
        comp_org = getattr(comp, "organisation_id", None) or getattr(comp, "organization_id", None)
        same_comp = getattr(current_user, "company_id", None) == target_cid
        same_org_admin = bool(
            user_org and comp_org == user_org and (getattr(current_user, "role", "") or "").lower() in ("orgadmin", "owner", "director", "ceo")
        )
        if not eff and not same_comp and not same_org_admin:
            raise HTTPException(status_code=403, detail="Access denied for this company.")

    return _run_with_company_session(
        reg_db,
        db,
        comp,
        lambda tdb: _compute_company_summary(
            tdb,
            reg_db,
            comp,
            current_user,
            from_date=from_date,
            to_date=to_date,
        ),
    )


@router.get("/organization-summary")
def get_organization_dashboard_summary(
    organisation_id: Optional[int] = Query(None),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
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

    has_explicit_range, d_from, d_to = _parse_date_range(from_date, to_date)
    company_summaries = [
        _run_with_company_session(
            reg_db,
            db,
            c,
            lambda tdb, comp_row=c: _compute_company_summary(
                tdb,
                reg_db,
                comp_row,
                current_user,
                from_date=d_from.isoformat() if has_explicit_range else None,
                to_date=d_to.isoformat() if has_explicit_range else None,
            ),
        )
        for c in org_companies
    ]

    agg_finance = {
        "sales_total": 0.0,
        "sales_outstanding": 0.0,
        "purchases_total": 0.0,
        "purchases_payable": 0.0,
        "cash_bank_balance": 0.0,
        "income_total": 0.0,
        "expenses_total": 0.0,
    }
    agg_hr = {"active_employees": 0, "present_today": 0, "payroll_net_total": 0.0, "payroll_paid_total": 0.0, "payroll_balance_due": 0.0}
    agg_inventory = {"products_count": 0, "total_primary_stock": 0.0, "production_entries_this_month": 0}
    agg_assets = {"total_assets": 0, "under_maintenance": 0, "expiring_or_expired_docs": 0}

    any_fin = any_hr = any_inv = any_ast = False
    trend_acc: dict[str, dict[str, Any]] = {}
    company_comparison: list[dict[str, Any]] = []

    for cs in company_summaries:
        fin = cs.get("finance")
        hr_c = cs.get("hr")
        inv_c = cs.get("inventory")
        ast_c = cs.get("assets")
        if fin:
            any_fin = True
            for k in agg_finance:
                agg_finance[k] = round(agg_finance[k] + float(fin.get(k) or 0.0), 2)
        if hr_c:
            any_hr = True
            agg_hr["active_employees"] += int(hr_c.get("active_employees") or 0)
            agg_hr["present_today"] += int(hr_c.get("present_today") or 0)
            agg_hr["payroll_net_total"] = round(agg_hr["payroll_net_total"] + float(hr_c.get("payroll_net_total") or 0.0), 2)
            agg_hr["payroll_paid_total"] = round(agg_hr["payroll_paid_total"] + float(hr_c.get("payroll_paid_total") or 0.0), 2)
            agg_hr["payroll_balance_due"] = round(agg_hr["payroll_balance_due"] + float(hr_c.get("payroll_balance_due") or 0.0), 2)
        if inv_c:
            any_inv = True
            agg_inventory["products_count"] += int(inv_c.get("products_count") or 0)
            agg_inventory["total_primary_stock"] = round(agg_inventory["total_primary_stock"] + float(inv_c.get("total_primary_stock") or 0.0), 2)
            agg_inventory["production_entries_this_month"] += int(inv_c.get("production_entries_this_month") or 0)
        if ast_c:
            any_ast = True
            agg_assets["total_assets"] += int(ast_c.get("total_assets") or 0)
            agg_assets["under_maintenance"] += int(ast_c.get("under_maintenance") or 0)
            agg_assets["expiring_or_expired_docs"] += int(ast_c.get("expiring_or_expired_docs") or 0)

        for pt in (cs.get("charts") or {}).get("monthly_financial_trend", []):
            ym = pt["month"]
            if ym not in trend_acc:
                trend_acc[ym] = {"month": ym, "label": pt["label"], "income": 0.0, "expenses": 0.0, "sales": 0.0, "purchases": 0.0}
            for k in ("income", "expenses", "sales", "purchases"):
                trend_acc[ym][k] = round(trend_acc[ym][k] + float(pt.get(k) or 0.0), 2)

        company_comparison.append({
            "company_id": cs["company_id"],
            "company_name": cs["company_name"],
            "company_code": cs.get("company_code"),
            "sales_total": fin.get("sales_total", 0.0) if fin else None,
            "purchases_total": fin.get("purchases_total", 0.0) if fin else None,
            "cash_bank_balance": fin.get("cash_bank_balance", 0.0) if fin else None,
            "active_employees": hr_c.get("active_employees", 0) if hr_c else None,
            "payroll_balance_due": hr_c.get("payroll_balance_due", 0.0) if hr_c else None,
            "total_assets": ast_c.get("total_assets", 0) if ast_c else None,
        })

    return {
        "organisation": {
            "id": org.id,
            "name": org.name,
            "code": org.code,
            "logo_filename": org.logo_filename,
            "status": org.status or "Active",
        },
        "from_date": d_from.isoformat(),
        "to_date": d_to.isoformat(),
        "company_count": len(company_summaries),
        "comparison_permitted": len(company_summaries) > 1 and (any_fin or any_hr or any_inv or any_ast),
        "totals": {
            "finance": agg_finance if any_fin else None,
            "hr": agg_hr if any_hr else None,
            "inventory": agg_inventory if any_inv else None,
            "assets": agg_assets if any_ast else None,
        },
        "charts": {
            "monthly_financial_trend": [trend_acc[k] for k in sorted(trend_acc.keys())] if any_fin else [],
            "company_comparison": company_comparison,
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

    orgs = reg_db.query(models.Organization).order_by(models.Organization.name.asc()).all()
    comps = reg_db.query(models.Company).all()
    active_comps = [c for c in comps if (c.status or "Active") == "Active"]

    total_users = reg_db.query(func.count(models.User.id)).filter(
        or_(models.User.is_active == True, models.User.is_active.is_(None))
    ).scalar() or 0
    total_employees = db.query(func.count(models.Employee.id)).filter(
        or_(models.Employee.is_active == True, models.Employee.is_active.is_(None))
    ).scalar() or 0
    total_assets = db.query(func.count(UniversalAsset.id)).filter(
        UniversalAsset.is_active == True
    ).scalar() or 0

    comp_by_org: dict[int, list[models.Company]] = {}
    status_counts: dict[str, int] = {}
    for c in comps:
        oid = getattr(c, "organization_id", None) or getattr(c, "organisation_id", None)
        if oid:
            comp_by_org.setdefault(int(oid), []).append(c)
        st = (c.status or "Active").strip()
        status_counts[st] = status_counts.get(st, 0) + 1

    asset_status_rows = db.query(UniversalAsset.status, func.count(UniversalAsset.id)).filter(
        UniversalAsset.is_active == True,
    ).group_by(UniversalAsset.status).all()

    return {
        "total_organisations": len(orgs),
        "total_companies": len(comps),
        "active_companies": len(active_comps),
        "active_users": int(total_users),
        "total_employees": int(total_employees),
        "total_assets": int(total_assets),
        "organisations_summary": [
            {
                "id": o.id,
                "name": o.name,
                "code": o.code,
                "status": o.status or "Active",
                "logo_filename": o.logo_filename,
                "company_count": len(comp_by_org.get(o.id, [])),
                "active_company_count": sum(1 for c in comp_by_org.get(o.id, []) if (c.status or "Active") == "Active"),
            }
            for o in orgs
        ],
        "companies_status": [{"status": st, "count": cnt} for st, cnt in status_counts.items()],
        "asset_status": [{"status": str(st or "Active"), "count": int(cnt or 0)} for st, cnt in asset_status_rows],
    }
