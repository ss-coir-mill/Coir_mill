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
from datetime import datetime, timedelta
from typing import List, Optional, Dict, Any
from fastapi import APIRouter, Depends, HTTPException, Query, status
from fastapi.responses import Response
from pydantic import BaseModel
from sqlalchemy.orm import Session
from sqlalchemy import func, desc, or_

import database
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
        "assets.report.view", "reports.view"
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
    db: Session = Depends(database.get_db)
):
    """Generate universal asset register with valuation and maintenance totals."""
    _verify_report_access(db, current_user, company_id)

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
    db: Session = Depends(database.get_db)
):
    """
    Calculate Total Cost of Ownership (TCO) ranked by lifetime maintenance expenditure.
    TCO = Purchase Cost + Parts + Labour + Other Costs.
    """
    _verify_report_access(db, current_user, company_id)

    assets = db.query(UniversalAsset).filter(
        UniversalAsset.company_id == company_id,
        UniversalAsset.is_active == True
    ).all()

    type_ids = {a.asset_type_id for a in assets}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}

    results = []
    for a in assets:
        records = db.query(AssetMaintenanceRecord).filter(
            AssetMaintenanceRecord.asset_id == a.id,
            AssetMaintenanceRecord.company_id == company_id
        ).all()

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
    db: Session = Depends(database.get_db)
):
    """
    Get upcoming and overdue scheduled maintenance services within the specified window.
    """
    _verify_report_access(db, current_user, company_id)

    today = datetime.utcnow().date()
    cutoff = today + timedelta(days=days_ahead)

    records = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.company_id == company_id,
        AssetMaintenanceRecord.next_service_due != None,
        AssetMaintenanceRecord.next_service_due <= cutoff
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

        due_date = r.next_service_due.date() if isinstance(r.next_service_due, datetime) else r.next_service_due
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
                due_date=r.next_service_due,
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
    db: Session = Depends(database.get_db)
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
            existing_notif = db.query(AssetDocumentNotification).filter(
                AssetDocumentNotification.document_id == d.id,
                AssetDocumentNotification.notification_stage == doc_stage
            ).first()
            if not existing_notif:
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


# =========================================================================
# 5. CSV Export
# =========================================================================

@router.get("/export/csv")
def export_asset_register_csv(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Export complete Universal Asset Register to CSV."""
    _verify_report_access(db, current_user, company_id)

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
