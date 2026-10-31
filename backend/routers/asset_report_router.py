"""
Universal Asset Management Reporting Router.
SS Coir Account Manager - Phase 8 Implementation.

Reports:
1. Asset Register Summary (Total valuation, category breakdown, status distribution)
2. Total Cost of Ownership (TCO = Purchase Cost + Sum of Maintenance & Spare Parts)
3. Maintenance & Compliance Reminders (Upcoming & Overdue service dates)
4. CSV Asset Register Export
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


# =========================================================================
# RBAC Access Guard
# =========================================================================

def _verify_report_access(db: Session, user: models.User, company_id: int):
    """Enforce asset report view access."""
    if (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16, 130))):
        return True

    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if any(p in effective for p in ("*:*", "*", "assets:*", "assets.view", "assets.report.view")):
        return True

    if user.role in ("Admin", "ReadOnly", "Viewer") and user.company_id == company_id:
        return True

    raise HTTPException(status_code=403, detail="Permission denied: requires 'assets.view' permission.")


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

    assets = query.order_by(UniversalAsset.asset_code.asc()).all()

    # Preload asset types
    type_ids = {a.asset_type_id for a in assets}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}

    # Preload maintenance sum per asset
    maint_sums = dict(
        db.query(
            AssetMaintenanceRecord.asset_id,
            func.coalesce(func.sum(AssetMaintenanceRecord.total_cost), 0.0)
        ).filter(
            AssetMaintenanceRecord.company_id == company_id
        ).group_by(AssetMaintenanceRecord.asset_id).all()
    )

    items = []
    total_val = 0.0
    total_maint = 0.0
    cat_summary: Dict[str, int] = {}
    active_count = 0
    maint_count = 0

    for a in assets:
        t = types_map.get(a.asset_type_id)
        cat = t.category if t else "General"
        t_name = t.name if t else "Standard"

        pc = a.purchase_cost or 0.0
        mc = maint_sums.get(a.id, 0.0)
        tco_val = pc + mc

        total_val += pc
        total_maint += mc
        cat_summary[cat] = cat_summary.get(cat, 0) + 1

        if a.status == "Active":
            active_count += 1
        elif a.status in ("Under Maintenance", "Breakdown"):
            maint_count += 1

        items.append(
            AssetRegisterItem(
                id=a.id,
                asset_code=a.asset_code,
                name=a.name,
                category=cat,
                asset_type=t_name,
                status=a.status,
                purchase_date=a.purchase_date,
                purchase_cost=round(pc, 2),
                model=a.model,
                serial_number=a.serial_number,
                location=a.location,
                total_maintenance_cost=round(mc, 2),
                tco=round(tco_val, 2)
            )
        )

    return AssetRegisterReportOut(
        total_assets=len(assets),
        active_assets=active_count,
        under_maintenance_assets=maint_count,
        total_valuation=round(total_val, 2),
        total_lifetime_maintenance=round(total_maint, 2),
        category_summary=cat_summary,
        items=items
    )


# =========================================================================
# 2. Total Cost of Ownership (TCO) Leaderboard
# =========================================================================

@router.get("/tco", response_model=List[TCOItem])
def get_asset_tco_report(
    limit: int = Query(50, ge=1, le=200),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Calculate Total Cost of Ownership (TCO) ranked by highest maintenance spend.
    TCO = Purchase Cost + Spare Parts + Labour + Lubricants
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
        t = types_map.get(a.asset_type_id)
        cat = t.category if t else "General"
        pc = a.purchase_cost or 0.0

        # Query particulars grouped by type
        maint_ids = [m.id for m in db.query(AssetMaintenanceRecord.id).filter(
            AssetMaintenanceRecord.asset_id == a.id,
            AssetMaintenanceRecord.company_id == company_id
        ).all()]

        parts_cost = 0.0
        labour_cost = 0.0
        other_cost = 0.0
        maint_cost = 0.0

        if maint_ids:
            particulars = db.query(AssetMaintenanceParticular).filter(
                AssetMaintenanceParticular.maintenance_id.in_(maint_ids)
            ).all()

            for p in particulars:
                amt = p.amount or 0.0
                if p.particular_type == "Spare Part":
                    parts_cost += amt
                elif p.particular_type == "Labour":
                    labour_cost += amt
                else:
                    other_cost += amt
            maint_cost = parts_cost + labour_cost + other_cost

        tco_val = pc + maint_cost

        results.append(
            TCOItem(
                asset_id=a.id,
                asset_code=a.asset_code,
                name=a.name,
                category=cat,
                purchase_cost=round(pc, 2),
                maintenance_records_count=len(maint_ids),
                total_maintenance_cost=round(maint_cost, 2),
                parts_cost=round(parts_cost, 2),
                labour_cost=round(labour_cost, 2),
                other_cost=round(other_cost, 2),
                tco=round(tco_val, 2)
            )
        )

    # Sort descending by TCO
    results.sort(key=lambda x: x.tco, reverse=True)
    return results[:limit]


# =========================================================================
# 3. Maintenance & Statutory Reminders
# =========================================================================

@router.get("/reminders", response_model=List[ReminderItem])
def get_asset_reminders(
    days_ahead: int = Query(30, ge=1, le=180),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Return all upcoming and overdue service dates within window.
    """
    _verify_report_access(db, current_user, company_id)

    now = datetime.utcnow()
    window_end = now + timedelta(days=days_ahead)

    records = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.company_id == company_id,
        AssetMaintenanceRecord.next_service_date.isnot(None),
        AssetMaintenanceRecord.next_service_date <= window_end
    ).order_by(AssetMaintenanceRecord.next_service_date.asc()).all()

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

        diff_days = (r.next_service_date - now).days
        rem_type = "Overdue Service" if diff_days < 0 else "Upcoming Service"

        reminders.append(
            ReminderItem(
                maintenance_id=r.id,
                asset_id=a.id,
                asset_code=a.asset_code,
                asset_name=a.name,
                category=cat,
                reminder_type=rem_type,
                due_date=r.next_service_date,
                days_remaining=diff_days,
                status=r.status,
                service_center=r.service_center,
                notes=r.notes
            )
        )

    return reminders


# =========================================================================
# 4. CSV Export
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

    # Header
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
