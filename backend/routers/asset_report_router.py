"""
Universal Asset Management Reporting Router.
SS Coir Account Manager - Phase 8 Implementation & Expiry Monitoring.

Reports:
1. Asset Register Summary (Total valuation, category breakdown, status distribution)
2. Total Cost of Ownership (TCO = Purchase Cost + Sum of Maintenance & Spare Parts)
3. Maintenance & Compliance Reminders (Upcoming & Overdue service dates)
4. Multi-Stage Document Expiry Pipeline & Notification Deduplication Engine
5. CSV Asset Register Export
"""

import io
import csv
import json
from datetime import datetime, date, timedelta
from typing import List, Optional, Dict, Any
from fastapi import APIRouter, Depends, HTTPException, Query, status
from fastapi.responses import Response
from pydantic import BaseModel
from sqlalchemy.orm import Session
from sqlalchemy import func, desc, or_

import database
from tenant_db_manager import get_tenant_db, get_registry_db
import auth
import models
from models_assets import (
    UniversalAsset,
    AssetType,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
    AssetFieldValue,
    AssetFieldDefinition,
    AssetLookupField,
    UniversalAssetDocument,
    AssetDocumentRequirement,
    AssetDocumentNotification,
)
from rbac import RBACService


router = APIRouter(prefix="/api/v1/asset-reports", tags=["asset reports"])


# =========================================================================
# Pydantic Output Contracts
# =========================================================================

class AssetRegisterItem(BaseModel):
    id: int
    asset_code: str
    name: str
    category: str
    asset_type: str
    status: str
    purchase_date: Optional[datetime] = None
    purchase_cost: float = 0.0
    model: Optional[str] = None
    serial_number: Optional[str] = None
    location: Optional[str] = None
    total_maintenance_cost: float = 0.0
    tco: float = 0.0


class AssetRegisterReportOut(BaseModel):
    total_assets: int
    active_assets: int
    under_maintenance_assets: int
    total_valuation: float
    total_lifetime_maintenance: float
    category_summary: Dict[str, int]
    items: List[AssetRegisterItem]


class TCOItem(BaseModel):
    asset_id: int
    asset_code: str
    name: str
    category: str
    purchase_cost: float
    maintenance_records_count: int
    total_maintenance_cost: float
    parts_cost: float
    labour_cost: float
    other_cost: float
    tco: float


class ReminderItem(BaseModel):
    maintenance_id: Optional[int] = None
    asset_id: int
    asset_code: str
    asset_name: str
    category: str
    reminder_type: str  # Scheduled Service, Overdue Service
    due_date: datetime
    days_remaining: int
    status: str
    service_center: Optional[str] = None
    notes: Optional[str] = None


class DocumentExpiryItem(BaseModel):
    document_id: int
    asset_id: int
    asset_code: str
    asset_name: str
    requirement_name: Optional[str] = None
    document_name: str
    document_category: str
    document_number: Optional[str] = None
    provider: Optional[str] = None
    expiry_date: datetime
    days_remaining: int
    stage: str  # Expired, Critical, Warning, Upcoming, Valid
    version_number: int


class DocumentExpiryReportOut(BaseModel):
    total_documents_monitored: int
    expired_count: int
    critical_count: int
    warning_count: int
    upcoming_count: int
    valid_count: int
    items: List[DocumentExpiryItem]


class ExpiryNotificationItem(BaseModel):
    id: str
    source_type: str  # document, date_field, core_date_field, maintenance_date_field
    asset_id: int
    asset_code: str
    asset_name: str
    asset_type_name: str
    category: str
    title: str
    subtitle: Optional[str] = None
    expiry_date: str  # YYYY-MM-DD
    days_remaining: int
    milestone_key: str  # expired, expiry_day, 1_day, 2_days, 3_days, 7_days, 15_days, 1_month
    milestone_label: str
    severity: str  # expired, critical, high, warning, notice, upcoming
    is_exact_milestone: bool = False
    document_id: Optional[int] = None
    field_code: Optional[str] = None
    maintenance_id: Optional[int] = None


class ExpiryNotificationsReportOut(BaseModel):
    reference_date: str
    max_days_ahead: int
    total_alerts: int
    milestone_counts: Dict[str, int]
    items: List[ExpiryNotificationItem]


# =========================================================================
# RBAC Access Guard (Strict Deny-by-Default, No Admin Bypass)
# =========================================================================

def _verify_report_access(db: Session, user: models.User, company_id: int):
    """Enforce asset report view access."""
    if RBACService.is_read_only_user(db, user, company_id) or user.role in ("ReadOnly", "Viewer"):
        return True

    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if any(p in effective for p in (
        "*:*", "*",
        "assets:*", "universal_assets:*",
        "assets.view", "universal_assets.view",
        "assets.report.view", "reports.view",
        "assets.overview.view", "assets.reminders.view",
        "assets.expiry_notifications.view", "assets.registry.view",
        "assets.reports.export",
    )):
        return True

    raise HTTPException(status_code=403, detail="Permission denied: requires 'universal_assets.view' permission.")


# =========================================================================
# 1. Asset Register Report
# =========================================================================

@router.get("/register", response_model=AssetRegisterReportOut)
def get_asset_register_report(
    category: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Generate universal asset register with valuation and maintenance totals."""
    _verify_report_access(db, current_user, company_id)

    effective = RBACService.get_user_effective_permissions(db, current_user.id, company_id)
    if not (
        RBACService.is_read_only_user(db, current_user, company_id)
        or current_user.role in ("ReadOnly", "Viewer")
        or any(
            p in effective
            for p in (
                "*:*", "*",
                "assets:*", "universal_assets:*",
                "assets.view", "universal_assets.view",
                "assets.expiry_notifications.view",
                "assets.reminders.view",
                "assets.overview.view",
                "assets.report.view", "reports.view",
            )
        )
    ):
        raise HTTPException(
            status_code=403,
            detail="Permission denied: requires 'assets.expiry_notifications.view' permission.",
        )

    query = db.query(UniversalAsset).filter(
        UniversalAsset.company_id == company_id,
        UniversalAsset.is_active == True
    )

    if category:
        query = query.join(AssetType).filter(AssetType.category == category)
    if status_filter:
        query = query.filter(UniversalAsset.status == status_filter)

    assets = query.all()

    # Preload types
    type_ids = {a.asset_type_id for a in assets}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}

    # Preload lifetime maintenance costs per asset
    maint_costs = (
        db.query(
            AssetMaintenanceRecord.asset_id,
            func.coalesce(func.sum(AssetMaintenanceRecord.total_cost), 0.0).label("maint_sum")
        )
        .filter(AssetMaintenanceRecord.company_id == company_id)
        .group_by(AssetMaintenanceRecord.asset_id)
        .all()
    )
    cost_map = {mc[0]: float(mc[1]) for mc in maint_costs}

    items = []
    cat_summary: Dict[str, int] = {}
    total_val = 0.0
    total_maint = 0.0
    active_cnt = 0
    under_maint_cnt = 0

    for a in assets:
        t = types_map.get(a.asset_type_id)
        cat = t.category if t else "General"
        tname = t.name if t else "Unknown"

        cat_summary[cat] = cat_summary.get(cat, 0) + 1
        pc = float(a.purchase_cost or 0.0)
        mc = cost_map.get(a.id, 0.0)
        total_val += pc
        total_maint += mc

        if a.status == "Active":
            active_cnt += 1
        elif a.status == "Under Maintenance":
            under_maint_cnt += 1

        items.append(
            AssetRegisterItem(
                id=a.id,
                asset_code=a.asset_code,
                name=a.name,
                category=cat,
                asset_type=tname,
                status=a.status,
                purchase_date=a.purchase_date,
                purchase_cost=pc,
                model=a.model,
                serial_number=a.serial_number,
                location=a.location,
                total_maintenance_cost=mc,
                tco=pc + mc
            )
        )

    return AssetRegisterReportOut(
        total_assets=len(assets),
        active_assets=active_cnt,
        under_maintenance_assets=under_maint_cnt,
        total_valuation=total_val,
        total_lifetime_maintenance=total_maint,
        category_summary=cat_summary,
        items=items
    )


# =========================================================================
# 2. Total Cost of Ownership (TCO) Report
# =========================================================================

@router.get("/tco", response_model=List[TCOItem])
def get_asset_tco_report(
    limit: int = Query(50, ge=1, le=200),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Calculate Total Cost of Ownership (TCO) ranked by lifetime maintenance expenditure.
    TCO = Purchase Cost + Parts + Labour + Other Costs.
    """
    _verify_report_access(db, current_user, company_id)

    effective = RBACService.get_user_effective_permissions(db, current_user.id, company_id)
    if not (
        RBACService.is_read_only_user(db, current_user, company_id)
        or current_user.role in ("ReadOnly", "Viewer")
        or any(
            p in effective
            for p in (
                "*:*", "*",
                "assets:*", "universal_assets:*",
                "assets.view", "universal_assets.view",
                "assets.expiry_notifications.view",
                "assets.reminders.view",
                "assets.overview.view",
                "assets.report.view", "reports.view",
            )
        )
    ):
        raise HTTPException(
            status_code=403,
            detail="Permission denied: requires 'assets.expiry_notifications.view' permission.",
        )

    assets = db.query(UniversalAsset).filter(
        UniversalAsset.company_id == company_id,
        UniversalAsset.is_active == True
    ).all()

    type_ids = {a.asset_type_id for a in assets}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}
    asset_ids = [a.id for a in assets]
    all_maint = (
        db.query(AssetMaintenanceRecord)
        .filter(
            AssetMaintenanceRecord.asset_id.in_(asset_ids),
            AssetMaintenanceRecord.company_id == company_id,
        )
        .all()
        if asset_ids
        else []
    )
    maint_by_asset: Dict[int, list] = {}
    for mr in all_maint:
        maint_by_asset.setdefault(mr.asset_id, []).append(mr)

    results = []
    for a in assets:
        records = maint_by_asset.get(a.id, [])

        parts_sum = sum(float(r.parts_cost or 0.0) for r in records)
        labour_sum = sum(float(r.labour_cost or 0.0) for r in records)
        other_sum = sum(float(r.other_cost or 0.0) for r in records)
        total_maint = sum(float(r.total_cost or 0.0) for r in records)
        pc = float(a.purchase_cost or 0.0)

        t = types_map.get(a.asset_type_id)
        cat = t.category if t else "General"

        results.append(
            TCOItem(
                asset_id=a.id,
                asset_code=a.asset_code,
                name=a.name,
                category=cat,
                purchase_cost=pc,
                maintenance_records_count=len(records),
                total_maintenance_cost=total_maint,
                parts_cost=parts_sum,
                labour_cost=labour_sum,
                other_cost=other_sum,
                tco=pc + total_maint
            )
        )

    results.sort(key=lambda x: x.tco, reverse=True)
    return results[:limit]


# =========================================================================
# 3. Maintenance Reminders & Statutory Compliance
# =========================================================================

@router.get("/reminders", response_model=List[ReminderItem])
def get_asset_reminders(
    days_ahead: int = Query(30, ge=1, le=180),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Get upcoming and overdue scheduled maintenance services within the specified window.
    """
    _verify_report_access(db, current_user, company_id)

    effective = RBACService.get_user_effective_permissions(db, current_user.id, company_id)
    if not (
        RBACService.is_read_only_user(db, current_user, company_id)
        or current_user.role in ("ReadOnly", "Viewer")
        or any(
            p in effective
            for p in (
                "*:*", "*",
                "assets:*", "universal_assets:*",
                "assets.view", "universal_assets.view",
                "assets.expiry_notifications.view",
                "assets.reminders.view",
                "assets.overview.view",
                "assets.report.view", "reports.view",
            )
        )
    ):
        raise HTTPException(
            status_code=403,
            detail="Permission denied: requires 'assets.expiry_notifications.view' permission.",
        )

    today = datetime.utcnow().date()
    cutoff = today + timedelta(days=days_ahead)

    records = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.company_id == company_id,
        AssetMaintenanceRecord.next_service_date != None,
        AssetMaintenanceRecord.next_service_date <= cutoff
    ).all()

    asset_ids = {r.asset_id for r in records}
    assets_map = {a.id: a for a in db.query(UniversalAsset).filter(UniversalAsset.id.in_(asset_ids)).all()} if asset_ids else {}

    type_ids = {a.asset_type_id for a in assets_map.values()}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}

    reminders = []
    for r in records:
        a = assets_map.get(r.asset_id)
        if not a:
            continue
        t = types_map.get(a.asset_type_id)
        cat = t.category if t else "General"

        due_date = r.next_service_date.date() if isinstance(r.next_service_date, datetime) else r.next_service_date
        diff = (due_date - today).days

        if diff < 0:
            reminder_type = "Overdue Service"
            stat = "Overdue"
        elif diff <= 7:
            reminder_type = "Urgent Scheduled Service"
            stat = "Urgent"
        else:
            reminder_type = "Upcoming Scheduled Service"
            stat = "Upcoming"

        reminders.append(
            ReminderItem(
                maintenance_id=r.id,
                asset_id=a.id,
                asset_code=a.asset_code,
                asset_name=a.name,
                category=cat,
                reminder_type=reminder_type,
                due_date=r.next_service_date,
                days_remaining=diff,
                status=stat,
                service_center=r.service_center,
                notes=r.notes
            )
        )

    reminders.sort(key=lambda x: x.days_remaining)
    return reminders


# =========================================================================
# 4. Multi-Stage Document Expiry Pipeline & Deduplication Log
# =========================================================================

@router.get("/document-expiries", response_model=DocumentExpiryReportOut)
def get_document_expiries(
    stage: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Multi-stage statutory document expiry pipeline (Decision Spec Section 6.2).
    Evaluates active document instances into 5 standardized stages:
    - Expired (< 0 days)
    - Critical (0 to 7 days)
    - Warning (8 to 30 days)
    - Upcoming (31 to 60 days)
    - Valid (> 60 days)
    
    Automatically records stage transitions in asset_document_notifications to prevent duplicate alerts.
    """
    _verify_report_access(db, current_user, company_id)

    effective = RBACService.get_user_effective_permissions(db, current_user.id, company_id)
    if not (
        RBACService.is_read_only_user(db, current_user, company_id)
        or current_user.role in ("ReadOnly", "Viewer")
        or any(
            p in effective
            for p in (
                "*:*", "*",
                "assets:*", "universal_assets:*",
                "assets.view", "universal_assets.view",
                "assets.expiry_notifications.view",
                "assets.reminders.view",
                "assets.overview.view",
                "assets.report.view", "reports.view",
            )
        )
    ):
        raise HTTPException(
            status_code=403,
            detail="Permission denied: requires 'assets.expiry_notifications.view' permission.",
        )

    today = datetime.utcnow().date()

    docs = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.company_id == company_id,
        UniversalAssetDocument.is_active == True,
        UniversalAssetDocument.is_current_version == True,
        UniversalAssetDocument.expiry_date != None
    ).all()

    asset_ids = {d.asset_id for d in docs}
    assets_map = {a.id: a for a in db.query(UniversalAsset).filter(UniversalAsset.id.in_(asset_ids)).all()} if asset_ids else {}

    req_ids = {d.requirement_id for d in docs if d.requirement_id}
    reqs_map = {r.id: r for r in db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.id.in_(req_ids)).all()} if req_ids else {}

    all_items = []
    expired_count = 0
    critical_count = 0
    warning_count = 0
    upcoming_count = 0
    valid_count = 0

    new_notifications = []
    doc_ids = [d.id for d in docs]
    existing_notif_keys = (
        {
            (row[0], row[1])
            for row in db.query(
                AssetDocumentNotification.document_id,
                AssetDocumentNotification.notification_stage,
            )
            .filter(AssetDocumentNotification.document_id.in_(doc_ids))
            .all()
        }
        if doc_ids
        else set()
    )

    for d in docs:
        asset = assets_map.get(d.asset_id)
        if not asset:
            continue
        req = reqs_map.get(d.requirement_id)

        exp_date = d.expiry_date.date() if isinstance(d.expiry_date, datetime) else d.expiry_date
        diff = (exp_date - today).days

        # Classify stage
        if diff < 0:
            doc_stage = "Expired"
            expired_count += 1
        elif diff <= 7:
            doc_stage = "Critical"
            critical_count += 1
        elif diff <= 30:
            doc_stage = "Warning"
            warning_count += 1
        elif diff <= 60:
            doc_stage = "Upcoming"
            upcoming_count += 1
        else:
            doc_stage = "Valid"
            valid_count += 1

        # Deduplicated Notification Tracking for alert stages
        if doc_stage in ("Expired", "Critical", "Warning", "Upcoming"):
            if (d.id, doc_stage) not in existing_notif_keys:
                existing_notif_keys.add((d.id, doc_stage))
                new_notif = AssetDocumentNotification(
                    document_id=d.id,
                    asset_id=d.asset_id,
                    company_id=company_id,
                    notification_stage=doc_stage,
                    days_remaining=diff,
                    notified_at=datetime.utcnow()
                )
                db.add(new_notif)
                new_notifications.append(new_notif)

        item = DocumentExpiryItem(
            document_id=d.id,
            asset_id=d.asset_id,
            asset_code=asset.asset_code,
            asset_name=asset.name,
            requirement_name=req.document_name if req else None,
            document_name=d.title,
            document_category=d.document_category,
            document_number=d.document_number,
            provider=d.provider,
            expiry_date=d.expiry_date,
            days_remaining=diff,
            stage=doc_stage,
            version_number=d.version_number or 1
        )
        all_items.append(item)

    if new_notifications:
        db.commit()

    all_items.sort(key=lambda x: x.days_remaining)

    filtered_items = all_items
    if stage and stage.strip():
        s = stage.strip().lower()
        filtered_items = [it for it in all_items if it.stage.lower() == s]

    return DocumentExpiryReportOut(
        total_documents_monitored=len(docs),
        expired_count=expired_count,
        critical_count=critical_count,
        warning_count=warning_count,
        upcoming_count=upcoming_count,
        valid_count=valid_count,
        items=filtered_items
    )


def _parse_date_only(raw_val: Any) -> Optional[date]:
    """Parse datetime/date/ISO string cleanly to a date object."""
    if raw_val is None:
        return None
    if isinstance(raw_val, datetime):
        return raw_val.date()
    if isinstance(raw_val, date):
        return raw_val
    if isinstance(raw_val, str):
        s = raw_val.strip()
        if not s:
            return None
        try:
            return datetime.fromisoformat(s.replace("Z", "+00:00")).date()
        except Exception:
            pass
        for fmt in ("%Y-%m-%d", "%d-%m-%Y", "%d/%m/%Y"):
            try:
                return datetime.strptime(s[:10], fmt).date()
            except Exception:
                continue
    return None


def _is_expiry_flagged_rules(validation_rules: Optional[str]) -> bool:
    if not validation_rules:
        return False
    try:
        parsed = json.loads(validation_rules)
        if isinstance(parsed, dict):
            return bool(parsed.get("is_expiry_date", False))
    except Exception:
        pass
    return False


def _classify_expiry_milestone(diff: int) -> tuple:
    """
    Classify days remaining into the requested notification milestone windows:
    - Expired (< 0)
    - Expiry Day (0)
    - 1, 2, 3 days before
    - 7 days before (4..7)
    - 15 days before (8..15)
    - 1 month before (16..31)
    """
    if diff < 0:
        overdue = abs(diff)
        return (
            "expired",
            f"Expired {overdue} day{'s' if overdue != 1 else ''} ago",
            "expired",
            True,
        )
    if diff == 0:
        return ("expiry_day", "Expires Today (Expiry Day)", "critical", True)
    if diff == 1:
        return ("1_day", "1 Day Before Expiry", "critical", True)
    if diff == 2:
        return ("2_days", "2 Days Before Expiry", "critical", True)
    if diff == 3:
        return ("3_days", "3 Days Before Expiry", "high", True)
    if diff <= 7:
        label = "7 Days Before Expiry" if diff == 7 else f"7-Day Reminder ({diff} days left)"
        return ("7_days", label, "warning", diff == 7)
    if diff <= 15:
        label = "15 Days Before Expiry" if diff == 15 else f"15-Day Reminder ({diff} days left)"
        return ("15_days", label, "notice", diff == 15)
    label = "1 Month Before Expiry" if diff in (30, 31) else f"1-Month Reminder ({diff} days left)"
    return ("1_month", label, "upcoming", diff in (30, 31))


@router.get("/expiry-notifications", response_model=ExpiryNotificationsReportOut)
def get_dashboard_expiry_notifications(
    max_days_ahead: int = Query(31, ge=0, le=365),
    milestone: Optional[str] = Query(None),
    exact_only: bool = Query(False),
    reference_date: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db),
):
    """
    Unified Expiry Date Notifications feed for Home/Dashboard across:
    - Asset & Maintenance Documents (where track_expiry is enabled or ad-hoc expiry_date exists)
    - Custom/Suggestion & Core Date Fields marked 'Indicates Expiry Date'
    - Maintenance Date Fields marked 'Indicates Expiry Date'
    """
    _verify_report_access(db, current_user, company_id)

    effective = RBACService.get_user_effective_permissions(db, current_user.id, company_id)
    if not (
        RBACService.is_read_only_user(db, current_user, company_id)
        or current_user.role in ("ReadOnly", "Viewer")
        or any(
            p in effective
            for p in (
                "*:*", "*",
                "assets:*", "universal_assets:*",
                "assets.view", "universal_assets.view",
                "assets.expiry_notifications.view",
                "assets.reminders.view",
                "assets.overview.view",
                "assets.report.view", "reports.view",
            )
        )
    ):
        raise HTTPException(
            status_code=403,
            detail="Permission denied: requires 'assets.expiry_notifications.view' permission.",
        )

    today = _parse_date_only(reference_date) or datetime.utcnow().date()

    assets = db.query(UniversalAsset).filter(
        UniversalAsset.company_id == company_id,
        UniversalAsset.is_active == True,
    ).all()
    if not assets:
        return ExpiryNotificationsReportOut(
            reference_date=today.isoformat(),
            max_days_ahead=max_days_ahead,
            total_alerts=0,
            milestone_counts={
                "expired": 0,
                "expiry_day": 0,
                "1_day": 0,
                "2_days": 0,
                "3_days": 0,
                "7_days": 0,
                "15_days": 0,
                "1_month": 0,
            },
            items=[],
        )

    assets_map = {a.id: a for a in assets}
    asset_ids = list(assets_map.keys())
    type_ids = {a.asset_type_id for a in assets if a.asset_type_id}
    types_map = (
        {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()}
        if type_ids
        else {}
    )

    items: List[ExpiryNotificationItem] = []

    def _append_item(
        item_id: str,
        source_type: str,
        asset: UniversalAsset,
        title: str,
        subtitle: Optional[str],
        exp_d: date,
        document_id: Optional[int] = None,
        field_code: Optional[str] = None,
        maintenance_id: Optional[int] = None,
    ):
        diff = (exp_d - today).days
        if diff > max_days_ahead:
            return
        m_key, m_label, severity, is_exact = _classify_expiry_milestone(diff)
        if exact_only and not is_exact:
            return
        t_obj = types_map.get(asset.asset_type_id)
        items.append(
            ExpiryNotificationItem(
                id=item_id,
                source_type=source_type,
                asset_id=asset.id,
                asset_code=asset.asset_code,
                asset_name=asset.name,
                asset_type_name=t_obj.name if t_obj else "Asset",
                category=t_obj.category if t_obj else "General",
                title=title,
                subtitle=subtitle,
                expiry_date=exp_d.isoformat(),
                days_remaining=diff,
                milestone_key=m_key,
                milestone_label=m_label,
                severity=severity,
                is_exact_milestone=is_exact,
                document_id=document_id,
                field_code=field_code,
                maintenance_id=maintenance_id,
            )
        )

    # 1. Documents (Asset & Maintenance docs with expiry_date)
    docs = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.company_id == company_id,
        UniversalAssetDocument.asset_id.in_(asset_ids),
        UniversalAssetDocument.is_active == True,
        UniversalAssetDocument.is_current_version == True,
        UniversalAssetDocument.expiry_date != None,
    ).all()
    req_ids = {d.requirement_id for d in docs if d.requirement_id}
    reqs_map = (
        {r.id: r for r in db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.id.in_(req_ids)).all()}
        if req_ids
        else {}
    )
    for d in docs:
        asset = assets_map.get(d.asset_id)
        if not asset:
            continue
        req = reqs_map.get(d.requirement_id) if d.requirement_id else None
        if req is not None and not req.track_expiry:
            continue
        exp_d = _parse_date_only(d.expiry_date)
        if not exp_d:
            continue
        doc_label = req.document_name if req else d.title
        sub = f"Document • {d.document_category}"
        if d.document_number:
            sub += f" • Ref: {d.document_number}"
        _append_item(
            item_id=f"doc_{d.id}",
            source_type="document",
            asset=asset,
            title=doc_label,
            subtitle=sub,
            exp_d=exp_d,
            document_id=d.id,
            maintenance_id=d.maintenance_id,
        )

    # 2. Field definitions marked is_expiry_date=True (asset, core, maintenance)
    field_defs = (
        db.query(AssetFieldDefinition)
        .filter(
            AssetFieldDefinition.asset_type_id.in_(type_ids),
            AssetFieldDefinition.is_active == True,
            AssetFieldDefinition.field_type == "date",
        )
        .all()
        if type_ids
        else []
    )
    expiry_field_defs = [fd for fd in field_defs if _is_expiry_flagged_rules(fd.validation_rules)]
    has_core_defs_by_type = {fd.asset_type_id for fd in field_defs if getattr(fd, "target", "asset") == "core"}

    # Fallback check: if legacy category has no core field defs, check Central Core Lookup for purchase_date
    purchase_date_lookup = db.query(AssetLookupField).filter(
        AssetLookupField.category == "Core Configuration Fields",
        AssetLookupField.field_code == "purchase_date",
        AssetLookupField.is_active == True,
    ).first()
    purchase_date_lookup_is_expiry = (
        _is_expiry_flagged_rules(purchase_date_lookup.validation_rules)
        if purchase_date_lookup
        else False
    )

    core_purchase_expiry_types = {
        fd.asset_type_id
        for fd in expiry_field_defs
        if getattr(fd, "target", "asset") == "core" and (fd.field_code or "").lower() == "purchase_date"
    }
    core_purchase_label_by_type = {
        fd.asset_type_id: fd.field_name
        for fd in expiry_field_defs
        if getattr(fd, "target", "asset") == "core" and (fd.field_code or "").lower() == "purchase_date"
    }

    for asset in assets:
        is_core_exp = (
            asset.asset_type_id in core_purchase_expiry_types
            or (asset.asset_type_id not in has_core_defs_by_type and purchase_date_lookup_is_expiry)
        )
        if is_core_exp and asset.purchase_date is not None:
            exp_d = _parse_date_only(asset.purchase_date)
            if exp_d:
                label = core_purchase_label_by_type.get(asset.asset_type_id, "Purchase / Acquisition Date")
                _append_item(
                    item_id=f"core_purchase_date_{asset.id}",
                    source_type="core_date_field",
                    asset=asset,
                    title=label,
                    subtitle="Default Core Date Field",
                    exp_d=exp_d,
                    field_code="purchase_date",
                )

    # 3. Dynamic asset & custom core field values marked is_expiry_date=True
    asset_target_defs = {
        fd.id: fd
        for fd in expiry_field_defs
        if getattr(fd, "target", "asset") in ("asset", "core")
    }
    if asset_target_defs:
        fvals = db.query(AssetFieldValue).filter(
            AssetFieldValue.asset_id.in_(asset_ids),
            AssetFieldValue.field_def_id.in_(list(asset_target_defs.keys())),
        ).all()
        for fv in fvals:
            asset = assets_map.get(fv.asset_id)
            fd = asset_target_defs.get(fv.field_def_id)
            if not asset or not fd:
                continue
            exp_d = _parse_date_only(fv.value_date) or _parse_date_only(fv.value_text)
            if not exp_d:
                continue
            is_core_tgt = getattr(fd, "target", "asset") == "core"
            _append_item(
                item_id=f"fval_{fv.id}",
                source_type="core_date_field" if is_core_tgt else "date_field",
                asset=asset,
                title=fd.field_name,
                subtitle="Core Date Field" if is_core_tgt else "Asset Date Field",
                exp_d=exp_d,
                field_code=fd.field_code,
            )

    # 4. Maintenance date fields marked is_expiry_date=True
    maint_defs_by_type: Dict[int, List[AssetFieldDefinition]] = {}
    for fd in expiry_field_defs:
        if getattr(fd, "target", "asset") == "maintenance":
            maint_defs_by_type.setdefault(fd.asset_type_id, []).append(fd)
    if maint_defs_by_type:
        maint_records = db.query(AssetMaintenanceRecord).filter(
            AssetMaintenanceRecord.company_id == company_id,
            AssetMaintenanceRecord.asset_id.in_(asset_ids),
            AssetMaintenanceRecord.custom_fields_json != None,
        ).all()
        for mr in maint_records:
            asset = assets_map.get(mr.asset_id)
            if not asset:
                continue
            defs = maint_defs_by_type.get(asset.asset_type_id, [])
            if not defs:
                continue
            try:
                cf_data = json.loads(mr.custom_fields_json) if mr.custom_fields_json else {}
            except Exception:
                cf_data = {}
            if not isinstance(cf_data, dict):
                continue
            for fd in defs:
                exp_d = _parse_date_only(cf_data.get(fd.field_code))
                if not exp_d:
                    continue
                _append_item(
                    item_id=f"maint_{mr.id}_{fd.field_code}",
                    source_type="maintenance_date_field",
                    asset=asset,
                    title=fd.field_name,
                    subtitle="Maintenance Date Field",
                    exp_d=exp_d,
                    field_code=fd.field_code,
                    maintenance_id=mr.id,
                )

    items.sort(key=lambda x: (x.days_remaining, x.asset_name.lower(), x.title.lower()))

    counts = {
        "expired": 0,
        "expiry_day": 0,
        "1_day": 0,
        "2_days": 0,
        "3_days": 0,
        "7_days": 0,
        "15_days": 0,
        "1_month": 0,
    }
    for it in items:
        if it.milestone_key in counts:
            counts[it.milestone_key] += 1

    filtered = items
    if milestone and milestone.strip():
        ms = milestone.strip().lower()
        filtered = [it for it in items if it.milestone_key == ms]

    return ExpiryNotificationsReportOut(
        reference_date=today.isoformat(),
        max_days_ahead=max_days_ahead,
        total_alerts=len(items),
        milestone_counts=counts,
        items=filtered,
    )


# =========================================================================
# 5. CSV Export
# =========================================================================

@router.get("/export/csv")
def export_asset_register_csv(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Export complete Universal Asset Register to CSV."""
    _verify_report_access(db, current_user, company_id)

    effective = RBACService.get_user_effective_permissions(db, current_user.id, company_id)
    if not (
        RBACService.is_read_only_user(db, current_user, company_id)
        or current_user.role in ("ReadOnly", "Viewer")
        or any(
            p in effective
            for p in (
                "*:*", "*",
                "assets:*", "universal_assets:*",
                "assets.view", "universal_assets.view",
                "assets.expiry_notifications.view",
                "assets.reminders.view",
                "assets.overview.view",
                "assets.report.view", "reports.view",
            )
        )
    ):
        raise HTTPException(
            status_code=403,
            detail="Permission denied: requires 'assets.expiry_notifications.view' permission.",
        )

    report = get_asset_register_report(None, None, company_id, current_user, db)

    output = io.StringIO()
    writer = csv.writer(output)

    writer.writerow([
        "Asset Code", "Asset Name", "Category", "Asset Type", "Status",
        "Purchase Date", "Purchase Cost (INR)", "Total Maintenance (INR)",
        "TCO (INR)", "Model", "Serial Number", "Location"
    ])

    for item in report.items:
        p_date = item.purchase_date.strftime("%Y-%m-%d") if item.purchase_date else ""
        writer.writerow([
            item.asset_code,
            item.name,
            item.category,
            item.asset_type,
            item.status,
            p_date,
            f"{item.purchase_cost:.2f}",
            f"{item.total_maintenance_cost:.2f}",
            f"{item.tco:.2f}",
            item.model or "",
            item.serial_number or "",
            item.location or ""
        ])

    csv_data = output.getvalue()
    filename = f"asset_register_{datetime.utcnow().strftime('%Y%m%d_%H%M%S')}.csv"

    return Response(
        content=csv_data,
        media_type="text/csv",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'}
    )
