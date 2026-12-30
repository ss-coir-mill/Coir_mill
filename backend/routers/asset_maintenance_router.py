"""
Universal Asset Management Maintenance & Payment Voucher Router.
SS Coir Account Manager - Phase 6 Implementation.

Follows:
- Decision 20: 1 -> N Normalized Payment Voucher Entity (Advance payments, partial payments, settlements, refunds)
- Decision 34: Decoupled LONGBLOB Document Binary Storage for workshop bills and photos
- Decision 08: Financial & Audit Trail Safeguards
"""

import hashlib
import json
import os
from typing import List, Optional, Any, Dict
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Query, UploadFile, File, Form, status
from fastapi.responses import Response
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_, desc, func

import database
from tenant_db_manager import get_tenant_db, get_registry_db
import auth
import models
from models_assets import (
    UniversalAsset,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
    UniversalAssetDocument,
    AssetDocumentBlob,
    AssetDocumentNotification,
    AssetType,
    AssetFieldDefinition,
    AssetDocumentRequirement,
    AssetTypeVersion,
)
from rbac import RBACService
from services.governance_guard import VerificationLockGuard, GovernanceAuditHook


router = APIRouter(prefix="/api/v1/asset-maintenance", tags=["asset maintenance & payments"])


# =========================================================================
# Pydantic Data Contracts
# =========================================================================

class ParticularIn(BaseModel):
    particular_type: str = Field("Spare Part", max_length=50)  # Spare Part, Labour, Lubricant/Oil, Machining/Lathe, Other
    item_description: str = Field(..., max_length=255)
    spare_part_id: Optional[int] = None
    quantity: float = 1.0
    unit: Optional[str] = "Nos"
    unit_price: float = 0.0
    amount: float = 0.0
    notes: Optional[str] = None


class ParticularOut(BaseModel):
    id: int
    maintenance_id: int
    particular_type: str
    item_description: str
    spare_part_id: Optional[int] = None
    spare_part_name: Optional[str] = None
    quantity: float
    unit: Optional[str] = None
    unit_price: float
    amount: float
    notes: Optional[str] = None

    class Config:
        from_attributes = True


class PaymentVoucherIn(BaseModel):
    payment_date: Optional[datetime] = None
    payment_type: str = Field("Part Payment", max_length=50)  # Advance, Part Payment, Final Settlement, Refund, Adjustment
    payment_mode: str = Field("Bank Transfer", max_length=50)  # Cash, Bank Transfer, Cheque, UPI
    payment_account: str = Field(..., max_length=100)  # Bank/Cash account name
    amount: float = Field(..., gt=0)
    reference_number: Optional[str] = None
    notes: Optional[str] = None


class PaymentVoucherOut(BaseModel):
    id: int
    voucher_number: str
    company_id: int
    maintenance_id: int
    payment_date: datetime
    payment_type: str
    payment_mode: str
    payment_account: str
    amount: float
    reference_number: Optional[str] = None
    notes: Optional[str] = None
    financial_transaction_id: Optional[int] = None
    is_settled: bool
    created_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class MaintenanceCreateIn(BaseModel):
    asset_id: int
    maintenance_code: str = Field(..., max_length=50)
    maintenance_type: str = Field("Periodic Service", max_length=50)  # Preventive, Breakdown, Periodic Service, Inspection, Overhaul
    maintenance_date: Optional[datetime] = None
    completion_date: Optional[datetime] = None
    status: str = Field("Scheduled", max_length=50)  # Scheduled, In Progress, Completed, Cancelled
    priority: str = Field("Medium", max_length=20)  # Low, Medium, High, Critical
    service_center: Optional[str] = None
    technician_name: Optional[str] = None
    work_order_number: Optional[str] = None
    invoice_number: Optional[str] = None
    invoice_date: Optional[datetime] = None
    next_service_date: Optional[datetime] = None
    notes: Optional[str] = None
    custom_fields: Optional[Dict[str, Any]] = None
    particulars: Optional[List[ParticularIn]] = []
    initial_payment: Optional[PaymentVoucherIn] = None


class MaintenanceUpdateIn(BaseModel):
    maintenance_type: Optional[str] = None
    maintenance_date: Optional[datetime] = None
    completion_date: Optional[datetime] = None
    status: Optional[str] = None
    priority: Optional[str] = None
    service_center: Optional[str] = None
    technician_name: Optional[str] = None
    work_order_number: Optional[str] = None
    invoice_number: Optional[str] = None
    invoice_date: Optional[datetime] = None
    next_service_date: Optional[datetime] = None
    notes: Optional[str] = None
    custom_fields: Optional[Dict[str, Any]] = None
    particulars: Optional[List[ParticularIn]] = None
    additional_payment: Optional[PaymentVoucherIn] = None


class MaintenanceSummaryOut(BaseModel):
    id: int
    company_id: int
    asset_id: int
    asset_code: str
    asset_name: str
    maintenance_code: str
    maintenance_type: str
    maintenance_date: datetime
    completion_date: Optional[datetime] = None
    status: str
    priority: str
    service_center: Optional[str] = None
    technician_name: Optional[str] = None
    work_order_number: Optional[str] = None
    invoice_number: Optional[str] = None
    total_cost: float
    total_paid: float
    total_outstanding: float
    payment_status: str
    next_service_date: Optional[datetime] = None
    notes: Optional[str] = None
    asset_type_id: Optional[int] = None
    asset_category_name: Optional[str] = None
    documents_count: int = 0
    payments_count: int = 0
    created_at: Optional[datetime] = None


class MaintenanceDetailOut(MaintenanceSummaryOut):
    notes: Optional[str] = None
    custom_fields: Optional[Dict[str, Any]] = None
    particulars: List[ParticularOut] = []
    payments: List[PaymentVoucherOut] = []
    documents: List[Dict[str, Any]] = []


# =========================================================================
# RBAC & Authorization Helpers
# =========================================================================

def _verify_maintenance_access(db: Session, user: models.User, company_id: int, action: str):
    """Enforce granular maintenance permissions."""
    if RBACService.is_system_admin_user(db, user):
        return True

    if RBACService.is_read_only_user(db, user, company_id) or user.role in ("ReadOnly", "Viewer"):
        if action in ("create", "edit", "delete", "payment"):
            raise HTTPException(status_code=403, detail="Read-only access: maintenance modifications are not permitted.")
        return True

    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    valid_perms = {
        "*:*", "*", "assets:*", "assets.*",
        f"assets.maintenance.{action}", f"universal_assets.maintenance.{action}",
        f"assets.maintenance:{action}", f"universal_assets.maintenance:{action}",
        f"assets.{action}", f"universal_assets.{action}",
        "assets.manage", "universal_assets.manage",
    }
    if action == "view":
        valid_perms.update({
            "assets.view",
            "universal_assets.view",
            "assets.documents.view",
            "universal_assets.document.view",
            "assets.registry.view_details",
            "assets:read",
            "assets:view",
        })
    elif action == "create":
        valid_perms.update({"assets.documents.upload", "universal_assets.document.upload"})
    elif action == "payment":
        valid_perms.update({
            "assets.maintenance.pay", "universal_assets.maintenance.pay",
            "assets.maintenance:pay", "universal_assets.maintenance:pay",
            "assets.maintenance.payment", "universal_assets.maintenance.payment",
            "assets.maintenance.edit", "universal_assets.maintenance.edit",
            "assets.maintenance:payment", "universal_assets.maintenance:payment",
            "assets.maintenance:edit", "universal_assets.maintenance:edit",
        })

    if any(p in effective for p in valid_perms):
        return True

    if user.role in ("Admin", "OrgAdmin", "ORG_ADMIN"):
        if user.company_id == company_id:
            return True
        if user.role in ("OrgAdmin", "ORG_ADMIN"):
            comp = db.query(models.Company).filter(models.Company.id == company_id).first()
            user_org = getattr(user, "organization_id", None) or getattr(user, "organisation_id", None)
            if comp and user_org and (comp.organization_id == user_org or getattr(comp, "organisation_id", None) == user_org):
                return True

    raise HTTPException(status_code=403, detail=f"Permission denied: requires 'assets.maintenance.{action}' permission.")


def _recalculate_maintenance_financials(maint: AssetMaintenanceRecord, db: Session):
    """
    Recalculates total_cost, total_paid, total_outstanding, and payment_status
    based on itemized particulars and confirmed payment vouchers.
    
    Mandatory Rules:
    - Total Maintenance Expense = Sum of valid itemized particulars (or pre-set expense).
    - Total Paid = Sum of all valid, confirmed, settled payments minus refunds.
    - Outstanding = Max(0.0, Total Maintenance Expense - Total Paid).
    - Payment Status:
        * Total Paid == 0 -> UNPAID (Zero payment must ALWAYS display UNPAID).
        * Total Paid > 0 and Total Paid < Total Expense -> PARTIALLY PAID.
        * Total Paid == Total Expense (and Total Expense > 0) -> FULLY PAID.
        * Total Paid > Total Expense -> OVERPAID (or ADVANCE PAID if Total Expense == 0).
    - Unconfirmed, pending, failed, or zero-amount vouchers are strictly ignored.
    - Decimal-safe monetary rounding to 2 decimal places.
    """
    # 1. Particulars sum (Total Maintenance Expense)
    particulars = db.query(AssetMaintenanceParticular).filter(
        AssetMaintenanceParticular.maintenance_id == maint.id
    ).all()
    total_cost = sum(float(p.amount or 0.0) for p in particulars) if particulars else float(maint.total_cost or 0.0)
    total_cost = round(max(0.0, total_cost), 2)

    # 2. Payments sum: Only valid, settled, confirmed payments (Decision 20)
    payments = db.query(AssetMaintenancePayment).filter(
        AssetMaintenancePayment.maintenance_id == maint.id
    ).all()

    valid_paid = 0.0
    has_advance = False
    has_confirmed_payment = False

    for p in payments:
        # Ignore unconfirmed, failed, or unsettled payments
        if not getattr(p, "is_settled", True):
            continue
        amt = float(p.amount or 0.0)
        if amt <= 0.0:
            continue
        p_type = (p.payment_type or "").strip()
        if p_type.lower() == "refund":
            valid_paid -= amt
        else:
            valid_paid += amt
            has_confirmed_payment = True
            if p_type.lower() == "advance":
                has_advance = True

    total_paid = round(max(0.0, valid_paid), 2)
    total_outstanding = round(max(0.0, total_cost - total_paid), 2)

    # 3. Determine Payment Status
    if total_paid <= 0.0 or not has_confirmed_payment:
        payment_status = "UNPAID"
    elif total_cost > 0.0 and abs(total_paid - total_cost) < 0.005:
        payment_status = "FULLY PAID"
    elif total_cost > 0.0 and total_paid < total_cost:
        payment_status = "PARTIALLY PAID"
    elif total_paid > total_cost:
        payment_status = "OVERPAID" if total_cost > 0.0 else "ADVANCE PAID"
    else:
        payment_status = "UNPAID"

    maint.total_cost = total_cost
    maint.total_paid = total_paid
    maint.total_outstanding = total_outstanding
    maint.payment_status = payment_status
    maint.updated_at = datetime.utcnow()


def _recalculate_account_balance(db: Session, company_id: int, account_name: Optional[str]):
    """
    Recalculates and updates the current_balance of an Account in MySQL
    (including organization-wide sync for Common Org Accounts).
    """
    if not account_name or not account_name.strip():
        return
    clean_name = account_name.strip()
    acc = db.query(models.Account).filter(
        models.Account.company_id == company_id,
        models.Account.name == clean_name
    ).first()
    if not acc:
        acc_type = "Bank" if "bank" in clean_name.lower() else "Cash"
        acc = models.Account(
            company_id=company_id,
            name=clean_name,
            type=acc_type,
            opening_balance=0.0,
            current_balance=0.0,
            active=1,
            created_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"),
            updated_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
        )
        db.add(acc)
        db.flush()

    from services.ledger_cascade_service import recalculate_account_balance
    recalculate_account_balance(db, company_id, clean_name, acc.id)
    db.flush()


def _sync_voucher_to_ledger(
    db: Session,
    company_id: int,
    maint: AssetMaintenanceRecord,
    voucher: AssetMaintenancePayment,
    asset: Optional[UniversalAsset] = None
) -> Optional[models.Transaction]:
    """
    Connects Asset Management Maintenance payment vouchers to the Central Daily Ledger (transactions).
    Posts actual paid amount under unified 'Asset' module with breakdown by maintenance type.
    Synchronizes Account current_balance automatically.
    """
    if not voucher or not voucher.amount or voucher.amount <= 0:
        return None

    if not asset:
        asset = db.query(UniversalAsset).filter(
            UniversalAsset.id == maint.asset_id,
            UniversalAsset.company_id == company_id
        ).first()

    asset_display = f"{asset.name} ({asset.asset_code})" if asset else f"Asset #{maint.asset_id}"
    maint_type = maint.maintenance_type or "Maintenance"
    is_refund = (voucher.payment_type or "").lower() == "refund"
    txn_type = "Credit" if is_refund else "Debit"
    pay_type = voucher.payment_type or "Payment"

    date_val = voucher.payment_date or maint.maintenance_date or datetime.utcnow()
    date_str = date_val.strftime("%Y-%m-%d") if isinstance(date_val, datetime) else str(date_val).split("T")[0]

    existing_tx = None
    if voucher.financial_transaction_id:
        existing_tx = db.query(models.Transaction).filter(
            models.Transaction.id == voucher.financial_transaction_id,
            models.Transaction.company_id == company_id
        ).first()

    if not existing_tx:
        existing_tx = db.query(models.Transaction).filter(
            models.Transaction.company_id == company_id,
            models.Transaction.source_module == "ASSET_MAINTENANCE",
            models.Transaction.source_record_id == voucher.id,
            models.Transaction.source_transaction_type == pay_type
        ).first()

    desc = f"Asset Maintenance - {asset_display} - {maint_type} ({pay_type})"
    detail = f"Voucher: {voucher.voucher_number} | Asset: {asset.asset_code if asset else maint.asset_id}"
    from services.remark_utils import append_remark
    merged_remark = append_remark(getattr(maint, "notes", None), getattr(voucher, "notes", None))
    old_account = None

    if existing_tx:
        old_account = existing_tx.payment_account
        existing_tx.txn_date = date_str
        existing_tx.txn_type = txn_type
        existing_tx.module = "Asset"
        existing_tx.category = "Asset Maintenance"
        existing_tx.subcategory = maint_type
        existing_tx.detail = detail
        existing_tx.amount = float(voucher.amount)
        existing_tx.payment_account = voucher.payment_account or "Cash"
        existing_tx.related_record_id = maint.id
        existing_tx.reference = voucher.reference_number or voucher.voucher_number
        existing_tx.description = desc
        existing_tx.remarks = merged_remark
        existing_tx.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
        db.flush()
        voucher.financial_transaction_id = existing_tx.id

        if old_account and old_account != existing_tx.payment_account:
            _recalculate_account_balance(db, company_id, old_account)
        _recalculate_account_balance(db, company_id, existing_tx.payment_account)
        return existing_tx
    else:
        new_tx = models.Transaction(
            company_id=company_id,
            offline_id=f"ASSET_MAINTENANCE_{voucher.id}_{pay_type}",
            txn_date=date_str,
            txn_type=txn_type,
            module="Asset",
            category="Asset Maintenance",
            subcategory=maint_type,
            detail=detail,
            amount=float(voucher.amount),
            payment_account=voucher.payment_account or "Cash",
            related_record_id=maint.id,
            reference=voucher.reference_number or voucher.voucher_number,
            description=desc,
            remarks=merged_remark,
            source_module="ASSET_MAINTENANCE",
            source_section="MAINTENANCE_VOUCHER",
            source_record_id=voucher.id,
            source_transaction_type=pay_type,
            created_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"),
            updated_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
        )
        db.add(new_tx)
        db.flush()
        voucher.financial_transaction_id = new_tx.id
        _recalculate_account_balance(db, company_id, new_tx.payment_account)
        return new_tx


# =========================================================================
# Maintenance Endpoints
# =========================================================================

@router.get("", response_model=List[MaintenanceSummaryOut])
def list_maintenance_records(
    asset_id: Optional[int] = Query(None),
    asset_type_id: Optional[int] = Query(None),
    status_filter: Optional[str] = Query(None),
    payment_status: Optional[str] = Query(None),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Query company maintenance records with category, date-range, asset, status, payment, and search filters."""
    _verify_maintenance_access(db, current_user, company_id, "view")

    query = db.query(AssetMaintenanceRecord).join(
        UniversalAsset, UniversalAsset.id == AssetMaintenanceRecord.asset_id
    ).filter(AssetMaintenanceRecord.company_id == company_id)

    asset_id_val = asset_id if isinstance(asset_id, int) else None
    if asset_id_val is not None:
        query = query.filter(AssetMaintenanceRecord.asset_id == asset_id_val)

    asset_type_id_val = asset_type_id if isinstance(asset_type_id, int) else None
    if asset_type_id_val is not None:
        query = query.filter(UniversalAsset.asset_type_id == asset_type_id_val)

    from_date_val = from_date if isinstance(from_date, str) else None
    if from_date_val and from_date_val.strip():
        try:
            dt_from = datetime.strptime(from_date_val.strip()[:10], "%Y-%m-%d")
            query = query.filter(AssetMaintenanceRecord.maintenance_date >= dt_from)
        except ValueError:
            pass

    to_date_val = to_date if isinstance(to_date, str) else None
    if to_date_val and to_date_val.strip():
        try:
            dt_to = datetime.strptime(to_date_val.strip()[:10], "%Y-%m-%d").replace(
                hour=23, minute=59, second=59, microsecond=999999
            )
            query = query.filter(AssetMaintenanceRecord.maintenance_date <= dt_to)
        except ValueError:
            pass

    status_filter_val = status_filter if isinstance(status_filter, str) else None
    if status_filter_val and status_filter_val.strip() and status_filter_val.strip().upper() != "ALL":
        query = query.filter(AssetMaintenanceRecord.status == status_filter_val.strip())

    payment_status_val = payment_status if isinstance(payment_status, str) else None
    if payment_status_val and payment_status_val.strip() and payment_status_val.strip().upper() != "ALL":
        query = query.filter(func.lower(AssetMaintenanceRecord.payment_status) == payment_status_val.strip().lower())

    search_val = search if isinstance(search, str) else None
    if search_val and search_val.strip():
        term = f"%{search_val.strip()}%"
        query = query.filter(
            or_(
                AssetMaintenanceRecord.maintenance_code.ilike(term),
                AssetMaintenanceRecord.maintenance_type.ilike(term),
                AssetMaintenanceRecord.technician_name.ilike(term),
                AssetMaintenanceRecord.service_center.ilike(term),
                AssetMaintenanceRecord.invoice_number.ilike(term),
                AssetMaintenanceRecord.work_order_number.ilike(term),
                UniversalAsset.name.ilike(term),
                UniversalAsset.asset_code.ilike(term),
            )
        )

    records = query.order_by(desc(AssetMaintenanceRecord.maintenance_date)).all()

    # Preload asset names, categories, document counts, and payment counts in bulk
    maint_ids = [r.id for r in records]
    asset_ids = {r.asset_id for r in records}
    assets_map = {a.id: a for a in db.query(UniversalAsset).filter(UniversalAsset.id.in_(asset_ids)).all()} if asset_ids else {}
    type_ids = {a.asset_type_id for a in assets_map.values() if a.asset_type_id is not None}
    types_map = {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()} if type_ids else {}
    doc_counts = (
        dict(
            db.query(UniversalAssetDocument.maintenance_id, func.count(UniversalAssetDocument.id))
            .filter(UniversalAssetDocument.maintenance_id.in_(maint_ids))
            .group_by(UniversalAssetDocument.maintenance_id)
            .all()
        )
        if maint_ids
        else {}
    )
    pay_counts = (
        dict(
            db.query(AssetMaintenancePayment.maintenance_id, func.count(AssetMaintenancePayment.id))
            .filter(AssetMaintenancePayment.maintenance_id.in_(maint_ids))
            .group_by(AssetMaintenancePayment.maintenance_id)
            .all()
        )
        if maint_ids
        else {}
    )

    results = []
    for r in records:
        a = assets_map.get(r.asset_id)
        t = types_map.get(a.asset_type_id) if a else None
        doc_count = int(doc_counts.get(r.id, 0) or 0)
        pay_count = int(pay_counts.get(r.id, 0) or 0)

        results.append(
            MaintenanceSummaryOut(
                id=r.id,
                company_id=r.company_id,
                asset_id=r.asset_id,
                asset_code=a.asset_code if a else "Unknown",
                asset_name=a.name if a else "Unknown",
                maintenance_code=r.maintenance_code,
                maintenance_type=r.maintenance_type,
                maintenance_date=r.maintenance_date,
                completion_date=r.completion_date,
                status=r.status,
                priority=r.priority,
                service_center=r.service_center,
                technician_name=r.technician_name,
                work_order_number=r.work_order_number,
                invoice_number=r.invoice_number,
                total_cost=r.total_cost or 0.0,
                total_paid=r.total_paid or 0.0,
                total_outstanding=r.total_outstanding or 0.0,
                payment_status=r.payment_status,
                next_service_date=r.next_service_date,
                notes=r.notes,
                asset_type_id=a.asset_type_id if a else None,
                asset_category_name=t.name if t else None,
                documents_count=doc_count,
                payments_count=pay_count,
                created_at=r.created_at
            )
        )
    return results


@router.post("", response_model=MaintenanceDetailOut, status_code=status.HTTP_201_CREATED)
def create_maintenance_record(
    payload: MaintenanceCreateIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Log a maintenance event, line-item particulars, and optional initial payment voucher (Decision 20).
    """
    _verify_maintenance_access(db, current_user, company_id, "create")

    # 1. Verify Asset belongs to company
    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == payload.asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=400, detail="Invalid asset ID for this company.")

    # 2. Check code uniqueness in company
    existing = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.company_id == company_id,
        AssetMaintenanceRecord.maintenance_code == payload.maintenance_code.strip()
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Maintenance record '{payload.maintenance_code}' already exists.")

    maint = AssetMaintenanceRecord(
        company_id=company_id,
        asset_id=payload.asset_id,
        maintenance_code=payload.maintenance_code.strip(),
        maintenance_type=payload.maintenance_type,
        maintenance_date=payload.maintenance_date or datetime.utcnow(),
        completion_date=payload.completion_date,
        status=payload.status,
        priority=payload.priority,
        service_center=payload.service_center,
        technician_name=payload.technician_name,
        work_order_number=payload.work_order_number,
        invoice_number=payload.invoice_number,
        invoice_date=payload.invoice_date,
        next_service_date=payload.next_service_date,
        notes=payload.notes,
        custom_fields_json=json.dumps(payload.custom_fields) if payload.custom_fields else None,
        total_cost=0.0,
        total_paid=0.0,
        total_outstanding=0.0,
        payment_status="UNPAID"
    )
    db.add(maint)
    db.flush()

    # 3. Insert Line Particulars
    if payload.particulars:
        for p in payload.particulars:
            calculated_amount = p.amount if p.amount > 0 else round(p.quantity * p.unit_price, 2)
            part = AssetMaintenanceParticular(
                maintenance_id=maint.id,
                particular_type=p.particular_type,
                item_description=p.item_description.strip(),
                spare_part_id=p.spare_part_id,
                quantity=p.quantity,
                unit=p.unit,
                unit_price=p.unit_price,
                amount=calculated_amount,
                notes=p.notes
            )
            db.add(part)
        db.flush()

    # 4. Insert Initial Payment Voucher if provided (Decision 20)
    if payload.initial_payment and payload.initial_payment.amount and payload.initial_payment.amount > 0:
        import uuid
        ip = payload.initial_payment
        v_num = f"V-{maint.maintenance_code}-{int(datetime.utcnow().timestamp())}-{uuid.uuid4().hex[:4].upper()}"
        voucher = AssetMaintenancePayment(
            voucher_number=v_num,
            company_id=company_id,
            maintenance_id=maint.id,
            payment_date=ip.payment_date or datetime.utcnow(),
            payment_type=ip.payment_type,
            payment_mode=ip.payment_mode,
            payment_account=ip.payment_account.strip(),
            amount=ip.amount,
            reference_number=ip.reference_number,
            notes=ip.notes,
            is_settled=True,
            created_by_user_id=current_user.id
        )
        db.add(voucher)
        db.flush()
        _sync_voucher_to_ledger(db, company_id, maint, voucher, asset)

    _recalculate_maintenance_financials(maint, db)
    db.commit()
    db.refresh(maint)

    try:
        from services.inapp_notification_service import InAppNotificationService
        from routers.dashboard_router import invalidate_dashboard_cache
        asset_obj = db.query(UniversalAsset).filter(UniversalAsset.id == maint.asset_id).first()
        InAppNotificationService.emit_record_activity(
            db,
            actor=current_user,
            module="Asset Management",
            section="Asset Maintenance Payment",
            action="Paid",
            entity_type="asset_maintenance_records",
            entity_id=maint.id,
            entity_name=f"{asset_obj.name if asset_obj else 'Asset'} — {voucher.voucher_number}",
            company_id=company_id,
            after_state={
                "amount": voucher.amount,
                "payment_mode": voucher.payment_mode,
                "payment_account": voucher.payment_account,
                "status": maint.status,
            },
            media_url=f"/api/v1/assets/{asset_obj.id}/picture?v={asset_obj.primary_image_id}" if (asset_obj and asset_obj.primary_image_id) else None,
            fallback_icon="payments",
            target_route="assets.maintenance",
            target_params={"asset_id": maint.asset_id, "maintenance_id": maint.id, "company_id": company_id},
            required_permission="assets.view",
            event_key=f"maint_paid:{company_id}:{voucher.id}",
            commit=True,
        )
        invalidate_dashboard_cache(company_id)
    except Exception:
        pass

    return get_maintenance_detail(maint.id, company_id, current_user, db)


@router.get("/{maintenance_id}", response_model=MaintenanceDetailOut)
def get_maintenance_detail(
    maintenance_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """Get complete maintenance details, line particulars, and payment vouchers."""
    _verify_maintenance_access(db, current_user, company_id, "view")

    maint = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.id == maintenance_id,
        AssetMaintenanceRecord.company_id == company_id
    ).first()
    if not maint:
        raise HTTPException(status_code=404, detail="Maintenance record not found.")

    asset = db.query(UniversalAsset).filter(UniversalAsset.id == maint.asset_id).first()

    particulars = db.query(AssetMaintenanceParticular).filter(
        AssetMaintenanceParticular.maintenance_id == maint.id
    ).order_by(AssetMaintenanceParticular.id.asc()).all()

    # Preload spare part names
    spare_ids = {p.spare_part_id for p in particulars if p.spare_part_id}
    spare_map = {s.id: s.name for s in db.query(models.SparePart).filter(models.SparePart.id.in_(spare_ids)).all()} if spare_ids else {}

    particulars_out = [
        ParticularOut(
            id=p.id,
            maintenance_id=p.maintenance_id,
            particular_type=p.particular_type,
            item_description=p.item_description,
            spare_part_id=p.spare_part_id,
            spare_part_name=spare_map.get(p.spare_part_id),
            quantity=p.quantity,
            unit=p.unit,
            unit_price=p.unit_price,
            amount=p.amount,
            notes=p.notes
        )
        for p in particulars
    ]

    payments = db.query(AssetMaintenancePayment).filter(
        AssetMaintenancePayment.maintenance_id == maint.id
    ).order_by(AssetMaintenancePayment.payment_date.asc()).all()

    payments_out = [
        PaymentVoucherOut(
            id=pv.id,
            voucher_number=pv.voucher_number,
            company_id=pv.company_id,
            maintenance_id=pv.maintenance_id,
            payment_date=pv.payment_date,
            payment_type=pv.payment_type,
            payment_mode=pv.payment_mode,
            payment_account=pv.payment_account,
            amount=pv.amount,
            reference_number=pv.reference_number,
            notes=pv.notes,
            financial_transaction_id=pv.financial_transaction_id,
            is_settled=pv.is_settled,
            created_at=pv.created_at
        )
        for pv in payments
    ]

    doc_count = db.query(UniversalAssetDocument).filter(UniversalAssetDocument.maintenance_id == maint.id).count()
    maint_docs = db.query(UniversalAssetDocument).filter(UniversalAssetDocument.maintenance_id == maint.id).all()
    docs_out = [
        {
            "id": d.id,
            "title": d.title,
            "document_category": d.document_category,
            "document_number": d.document_number,
            "effective_date": d.effective_date.isoformat() if d.effective_date else None,
            "expiry_date": d.expiry_date.isoformat() if d.expiry_date else None,
            "file_name": d.file_name,
            "file_size": d.file_size,
            "mime_type": d.mime_type,
            "created_at": d.created_at.isoformat() if d.created_at else None,
        }
        for d in maint_docs
    ]

    return MaintenanceDetailOut(
        id=maint.id,
        company_id=maint.company_id,
        asset_id=maint.asset_id,
        asset_code=asset.asset_code if asset else "Unknown",
        asset_name=asset.name if asset else "Unknown",
        maintenance_code=maint.maintenance_code,
        maintenance_type=maint.maintenance_type,
        maintenance_date=maint.maintenance_date,
        completion_date=maint.completion_date,
        status=maint.status,
        priority=maint.priority,
        service_center=maint.service_center,
        technician_name=maint.technician_name,
        work_order_number=maint.work_order_number,
        invoice_number=maint.invoice_number,
        total_cost=maint.total_cost or 0.0,
        total_paid=maint.total_paid or 0.0,
        total_outstanding=maint.total_outstanding or 0.0,
        payment_status=maint.payment_status,
        next_service_date=maint.next_service_date,
        notes=maint.notes,
        custom_fields=json.loads(maint.custom_fields_json) if getattr(maint, 'custom_fields_json', None) else None,
        particulars=particulars_out,
        payments=payments_out,
        documents=docs_out,
        documents_count=doc_count,
        payments_count=len(payments_out),
        created_at=maint.created_at
    )


@router.put("/{maintenance_id}", response_model=MaintenanceDetailOut)
def update_maintenance_record(
    maintenance_id: int,
    payload: MaintenanceUpdateIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Update maintenance record non-destructively.
    Guards financial integrity: if payments or vouchers exist, preserves audit trail.
    """
    _verify_maintenance_access(db, current_user, company_id, "edit")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="asset_maintenance_records",
        entity_id=maintenance_id
    )

    maint = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.id == maintenance_id,
        AssetMaintenanceRecord.company_id == company_id
    ).first()
    if not maint:
        raise HTTPException(status_code=404, detail="Maintenance record not found.")

    try:
        # 1. Update Core Fields
        if payload.maintenance_type is not None:
            maint.maintenance_type = payload.maintenance_type
        if payload.maintenance_date is not None:
            maint.maintenance_date = payload.maintenance_date
        if payload.completion_date is not None:
            maint.completion_date = payload.completion_date
        if payload.status is not None:
            maint.status = payload.status
        if payload.priority is not None:
            maint.priority = payload.priority
        if payload.service_center is not None:
            maint.service_center = payload.service_center
        if payload.technician_name is not None:
            maint.technician_name = payload.technician_name
        if payload.work_order_number is not None:
            maint.work_order_number = payload.work_order_number
        if payload.invoice_number is not None:
            maint.invoice_number = payload.invoice_number
        if payload.invoice_date is not None:
            maint.invoice_date = payload.invoice_date
        if payload.next_service_date is not None:
            maint.next_service_date = payload.next_service_date
        if payload.notes is not None:
            maint.notes = payload.notes
        if payload.custom_fields is not None:
            maint.custom_fields_json = json.dumps(payload.custom_fields)

        maint.updated_at = datetime.utcnow()

        # 2. Update Particulars if provided
        if payload.particulars is not None:
            # Replace particulars
            db.query(AssetMaintenanceParticular).filter(
                AssetMaintenanceParticular.maintenance_id == maint.id
            ).delete(synchronize_session=False)

            for p_in in payload.particulars:
                amount = p_in.amount if p_in.amount > 0 else (p_in.quantity * p_in.unit_price)
                new_p = AssetMaintenanceParticular(
                    maintenance_id=maint.id,
                    particular_type=p_in.particular_type,
                    item_description=p_in.item_description,
                    spare_part_id=p_in.spare_part_id,
                    quantity=p_in.quantity,
                    unit=p_in.unit,
                    unit_price=p_in.unit_price,
                    amount=amount,
                    notes=p_in.notes
                )
                db.add(new_p)

        # 3. Add Additional Payment Voucher if provided
        if payload.additional_payment and payload.additional_payment.amount and payload.additional_payment.amount > 0:
            import uuid
            ap = payload.additional_payment
            v_num = f"V-{maint.maintenance_code}-{int(datetime.utcnow().timestamp())}-{uuid.uuid4().hex[:4].upper()}"
            voucher = AssetMaintenancePayment(
                voucher_number=v_num,
                company_id=company_id,
                maintenance_id=maint.id,
                payment_date=ap.payment_date or datetime.utcnow(),
                payment_type=ap.payment_type,
                payment_mode=ap.payment_mode,
                payment_account=ap.payment_account.strip(),
                amount=ap.amount,
                reference_number=ap.reference_number,
                notes=ap.notes or "Additional payment recorded during maintenance update",
                is_settled=True,
                created_by_user_id=current_user.id
            )
            db.add(voucher)
            db.flush()
            _sync_voucher_to_ledger(db, company_id, maint, voucher, None)

        # 4. Recalculate Financials
        _recalculate_maintenance_financials(maint, db)

        # 4. Re-sync any existing vouchers to Central Ledger with updated attributes
        existing_vouchers = db.query(AssetMaintenancePayment).filter(
            AssetMaintenancePayment.maintenance_id == maint.id
        ).all()
        for v in existing_vouchers:
            _sync_voucher_to_ledger(db, company_id, maint, v, None)

        db.commit()
        db.refresh(maint)
        VerificationLockGuard.apply_post_mutation_transition("asset_maintenance_records", maint.id)
        try:
            from services.inapp_notification_service import InAppNotificationService
            from routers.dashboard_router import invalidate_dashboard_cache
            asset_obj = db.query(UniversalAsset).filter(UniversalAsset.id == maint.asset_id).first()
            InAppNotificationService.emit_record_activity(
                db,
                actor=current_user,
                module="Asset Management",
                section="Asset Maintenance",
                action="Updated",
                entity_type="asset_maintenance_records",
                entity_id=maint.id,
                entity_name=f"{asset_obj.name if asset_obj else 'Asset'} — {maint.maintenance_code}",
                company_id=company_id,
                after_state={
                    "status": maint.status,
                    "total_cost": maint.total_cost,
                    "next_service_date": maint.next_service_date,
                },
                media_url=f"/api/v1/assets/{asset_obj.id}/picture?v={asset_obj.primary_image_id}" if (asset_obj and asset_obj.primary_image_id) else None,
                fallback_icon="build_circle",
                target_route="assets.maintenance",
                target_params={"asset_id": maint.asset_id, "maintenance_id": maint.id, "company_id": company_id},
                required_permission="assets.view",
                commit=True,
            )
            invalidate_dashboard_cache(company_id)
        except Exception:
            pass
        return get_maintenance_detail(maint.id, company_id, current_user, db)
    except HTTPException:
        db.rollback()
        raise
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Failed to update maintenance record: {str(e)}")


# =========================================================================
# Payment Vouchers Endpoints (Decision 20: 1 -> N Multi-Payment & Advance)
# =========================================================================

@router.post("/{maintenance_id}/payments", response_model=MaintenanceDetailOut, status_code=status.HTTP_201_CREATED)
def record_maintenance_payment(
    maintenance_id: int,
    payload: PaymentVoucherIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Record an advance, installment, final settlement, or refund against a maintenance event.
    Decision 20: Every payment receives an immutable voucher ID.
    """
    _verify_maintenance_access(db, current_user, company_id, "payment")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="asset_maintenance_records",
        entity_id=maintenance_id
    )

    maint = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.id == maintenance_id,
        AssetMaintenanceRecord.company_id == company_id
    ).first()
    if not maint:
        raise HTTPException(status_code=404, detail="Maintenance record not found.")

    import uuid
    v_num = f"V-{maint.maintenance_code}-{int(datetime.utcnow().timestamp())}-{uuid.uuid4().hex[:4].upper()}"
    voucher = AssetMaintenancePayment(
        voucher_number=v_num,
        company_id=company_id,
        maintenance_id=maint.id,
        payment_date=payload.payment_date or datetime.utcnow(),
        payment_type=payload.payment_type,
        payment_mode=payload.payment_mode,
        payment_account=payload.payment_account.strip(),
        amount=payload.amount,
        reference_number=payload.reference_number,
        notes=payload.notes,
        is_settled=True,
        created_by_user_id=current_user.id
    )
    db.add(voucher)
    db.flush()
    _sync_voucher_to_ledger(db, company_id, maint, voucher, None)

    _recalculate_maintenance_financials(maint, db)
    db.commit()
    db.refresh(maint)

    try:
        from services.inapp_notification_service import InAppNotificationService
        from routers.dashboard_router import invalidate_dashboard_cache
        asset_obj = db.query(UniversalAsset).filter(UniversalAsset.id == maint.asset_id).first()
        InAppNotificationService.emit_record_activity(
            db,
            actor=current_user,
            module="Asset Management",
            section="Asset Maintenance Payment",
            action="Paid",
            entity_type="asset_maintenance_records",
            entity_id=maint.id,
            entity_name=f"{asset_obj.name if asset_obj else 'Asset'} — {voucher.voucher_number}",
            company_id=company_id,
            after_state={
                "amount": voucher.amount,
                "payment_mode": voucher.payment_mode,
                "payment_account": voucher.payment_account,
                "status": maint.status,
            },
            media_url=f"/api/v1/assets/{asset_obj.id}/picture?v={asset_obj.primary_image_id}" if (asset_obj and asset_obj.primary_image_id) else None,
            fallback_icon="payments",
            target_route="assets.maintenance",
            target_params={"asset_id": maint.asset_id, "maintenance_id": maint.id, "company_id": company_id},
            required_permission="assets.view",
            event_key=f"maint_paid:{company_id}:{voucher.id}",
            commit=True,
        )
        invalidate_dashboard_cache(company_id)
    except Exception:
        pass

    return get_maintenance_detail(maint.id, company_id, current_user, db)


# =========================================================================
# Decoupled Document Binary Upload & Streaming (Decision 34 Option A)
# =========================================================================

@router.post("/{maintenance_id}/documents", status_code=status.HTTP_201_CREATED)
def attach_maintenance_document(
    maintenance_id: int,
    title: str = Form(...),
    document_category: str = Form("Invoice"),
    file: UploadFile = File(...),
    requirement_id: Optional[int] = Form(None),
    document_number: Optional[str] = Form(None),
    effective_date: Optional[str] = Form(None),
    expiry_date: Optional[str] = Form(None),
    comments: Optional[str] = Form(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Upload and attach workshop invoices, bills, or replaced parts photos.
    Decision 34: Decouples binary LONGBLOB into asset_document_blobs.
    Strict 10MB cap enforced.
    """
    _verify_maintenance_access(db, current_user, company_id, "create")

    maint = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.id == maintenance_id,
        AssetMaintenanceRecord.company_id == company_id
    ).first()
    if not maint:
        raise HTTPException(status_code=404, detail="Maintenance record not found.")

    file_bytes = file.file.read()
    file_size = len(file_bytes)

    # 10 MB strict limit (Decision 34 safeguard)
    if file_size > 10 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File size exceeds maximum allowed limit of 10 MB.")

    sha256 = hashlib.sha256(file_bytes).hexdigest()

    parsed_eff = None
    if effective_date:
        try:
            parsed_eff = datetime.fromisoformat(effective_date.replace("Z", "+00:00"))
        except Exception:
            pass

    parsed_exp = None
    if expiry_date:
        try:
            parsed_exp = datetime.fromisoformat(expiry_date.replace("Z", "+00:00"))
        except Exception:
            pass

    # 1. Metadata row
    doc = UniversalAssetDocument(
        company_id=company_id,
        asset_id=maint.asset_id,
        maintenance_id=maint.id,
        requirement_id=requirement_id,
        document_category=document_category,
        title=title.strip(),
        file_name=file.filename or "attachment.pdf",
        file_size=file_size,
        mime_type=(
            file.content_type
            if (file.content_type and file.content_type != "application/octet-stream")
            else {
                ".pdf": "application/pdf",
                ".jpg": "image/jpeg",
                ".jpeg": "image/jpeg",
                ".png": "image/png",
                ".webp": "image/webp",
                ".gif": "image/gif",
            }.get(os.path.splitext((file.filename or "").strip())[1].lower(), "application/octet-stream")
        ),
        sha256_hash=sha256,
        document_number=document_number.strip() if document_number else None,
        effective_date=parsed_eff,
        expiry_date=parsed_exp,
        comments=comments.strip() if comments else None,
        is_active=True
    )
    db.add(doc)
    db.flush()

    # 2. Decoupled LONGBLOB row
    blob = AssetDocumentBlob(
        document_id=doc.id,
        blob_data=file_bytes,
        chunk_count=1,
        is_compressed=False
    )
    db.add(blob)
    db.commit()

    return {
        "status": "success",
        "document_id": doc.id,
        "file_name": doc.file_name,
        "file_size": doc.file_size,
        "message": "Document uploaded and stored securely in MySQL LONGBLOB."
    }


@router.get("/documents/{doc_id}/download")
def download_document(
    doc_id: int,
    download: bool = Query(False),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Stream attached document binary payload from decoupled LONGBLOB table.
    """
    _verify_maintenance_access(db, current_user, company_id, "view")

    doc = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.id == doc_id,
        UniversalAssetDocument.company_id == company_id,
        UniversalAssetDocument.is_active == True
    ).first()
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found.")

    blob = db.query(AssetDocumentBlob).filter(AssetDocumentBlob.document_id == doc.id).first()
    if not blob:
        raise HTTPException(status_code=404, detail="Document binary payload not found.")

    disposition = "attachment" if download else "inline"
    safe_name = os.path.basename(doc.file_name or "document").replace('"', '')
    ct = (doc.mime_type or "").strip().lower()
    if not ct or ct == "application/octet-stream":
        ct = {
            ".pdf": "application/pdf",
            ".jpg": "image/jpeg",
            ".jpeg": "image/jpeg",
            ".png": "image/png",
            ".webp": "image/webp",
            ".gif": "image/gif",
        }.get(os.path.splitext(safe_name)[1].lower(), "application/octet-stream")

    return Response(
        content=blob.blob_data,
        media_type=ct,
        headers={"Content-Disposition": f'{disposition}; filename="{safe_name}"'}
    )


@router.get("/asset-config/{asset_id}")
def get_asset_maintenance_configuration(
    asset_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Retrieve category-level dynamic maintenance configuration (fields & doc rules) for a given asset.
    """
    _verify_maintenance_access(db, current_user, company_id, "view")

    asset = db.query(UniversalAsset).filter(
        UniversalAsset.id == asset_id,
        UniversalAsset.company_id == company_id
    ).first()
    if not asset:
        raise HTTPException(status_code=404, detail="Asset not found.")

    type_id = asset.asset_type_id
    asset_type = db.query(AssetType).filter(AssetType.id == type_id).first()

    # Check if asset has a matching category version snapshot; if the category has since been edited
    # (current_version differs), fall through to live AssetFieldDefinition / AssetDocumentRequirement.
    if asset.category_version_id:
        v_snap = db.query(AssetTypeVersion).filter(AssetTypeVersion.id == asset.category_version_id).first()
        current_ver = getattr(asset_type, "current_version", None) if asset_type else None
        if v_snap and v_snap.schema_snapshot_json and (asset_type is None or v_snap.version_number == current_ver):
            try:
                snap_data = json.loads(v_snap.schema_snapshot_json)
                snap_type = snap_data.get("asset_type", {})
                is_enabled = snap_type.get("is_maintenance_enabled", True)
                if not is_enabled:
                    return {
                        "is_maintenance_enabled": False,
                        "category_name": snap_type.get("name", asset_type.name if asset_type else "Asset"),
                        "fields": [],
                        "document_requirements": []
                    }
                
                m_fields = snap_data.get("maintenance_fields")
                if m_fields is None:
                    m_fields = [f for f in snap_data.get("fields", []) if f.get("target") == "maintenance"]
                m_docs = snap_data.get("maintenance_document_requirements")
                if m_docs is None:
                    m_docs = [d for d in snap_data.get("document_requirements", []) if d.get("target") == "maintenance"]
                
                return {
                    "is_maintenance_enabled": True,
                    "category_id": type_id,
                    "category_name": snap_type.get("name", asset_type.name if asset_type else "Asset"),
                    "asset_code": asset.asset_code,
                    "asset_name": asset.name,
                    "version_number": v_snap.version_number,
                    "fields": m_fields,
                    "document_requirements": m_docs
                }
            except Exception:
                pass

    if not asset_type:
        return {
            "is_maintenance_enabled": True,
            "fields": [],
            "document_requirements": []
        }

    is_enabled = getattr(asset_type, "is_maintenance_enabled", True)
    if not is_enabled:
        return {
            "is_maintenance_enabled": False,
            "category_name": asset_type.name,
            "fields": [],
            "document_requirements": []
        }

    fields = db.query(AssetFieldDefinition).filter(
        AssetFieldDefinition.asset_type_id == type_id,
        AssetFieldDefinition.is_active == True,
        AssetFieldDefinition.target == "maintenance"
    ).order_by(AssetFieldDefinition.sort_order.asc()).all()

    doc_reqs = db.query(AssetDocumentRequirement).filter(
        AssetDocumentRequirement.asset_type_id == type_id,
        AssetDocumentRequirement.is_active == True,
        AssetDocumentRequirement.target == "maintenance"
    ).order_by(AssetDocumentRequirement.sort_order.asc()).all()

    return {
        "is_maintenance_enabled": True,
        "category_id": asset_type.id,
        "category_name": asset_type.name,
        "asset_code": asset.asset_code,
        "asset_name": asset.name,
        "fields": [
            {
                "id": f.id,
                "field_name": f.field_name,
                "field_code": f.field_code,
                "field_type": f.field_type,
                "unit": f.unit,
                "is_required": f.is_required,
                "default_value": f.default_value,
                "placeholder": f.placeholder,
                "options_json": f.options_json,
                "sort_order": f.sort_order
            }
            for f in fields
        ],
        "document_requirements": [
            {
                "id": d.id,
                "document_name": d.document_name,
                "document_code": d.document_code,
                "description": d.description,
                "is_required": d.is_required,
                "allow_multiple": d.allow_multiple,
                "track_expiry": d.track_expiry,
                "lead_days_critical": d.lead_days_critical,
                "lead_days_warning": d.lead_days_warning,
                "lead_days_upcoming": d.lead_days_upcoming,
                "sort_order": d.sort_order
            }
            for d in doc_reqs
        ]
    }

@router.delete("/{maintenance_id}", status_code=status.HTTP_200_OK)
def delete_maintenance_record(
    maintenance_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Deletes a Maintenance record and cleanly cascades its particulars, attached
    documents/blobs, payment vouchers, and Daily Ledger entries while recalculating
    affected Payment Account balances.
    """
    _verify_maintenance_access(db, current_user, company_id, "delete")
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="asset_maintenance_records",
        entity_id=maintenance_id
    )

    record = db.query(AssetMaintenanceRecord).filter(
        AssetMaintenanceRecord.id == maintenance_id,
        AssetMaintenanceRecord.company_id == company_id
    ).first()
    if not record:
        raise HTTPException(status_code=404, detail="Maintenance record not found.")

    maint_code = record.maintenance_code
    before_state = {
        "id": record.id,
        "maintenance_code": maint_code,
        "asset_id": record.asset_id,
        "status": record.status,
        "total_cost": float(record.total_cost or 0.0),
        "total_paid": float(record.total_paid or 0.0),
    }

    try:
        # 1. Remove attached maintenance documents, notifications, and binary blobs
        doc_ids = [
            d[0] for d in db.query(UniversalAssetDocument.id).filter(
                UniversalAssetDocument.maintenance_id == maintenance_id
            ).all()
        ]
        if doc_ids:
            db.query(AssetDocumentNotification).filter(
                AssetDocumentNotification.document_id.in_(doc_ids)
            ).delete(synchronize_session=False)
            db.query(AssetDocumentBlob).filter(
                AssetDocumentBlob.document_id.in_(doc_ids)
            ).delete(synchronize_session=False)
            db.query(UniversalAssetDocument).filter(
                UniversalAssetDocument.id.in_(doc_ids)
            ).delete(synchronize_session=False)

        # 2. Remove linked payment vouchers and their Daily Ledger transactions safely
        payments = db.query(AssetMaintenancePayment).filter(
            AssetMaintenancePayment.maintenance_id == maintenance_id
        ).all()
        affected_accounts = set()
        voucher_ids = []
        fin_tx_ids = []
        for pv in payments:
            voucher_ids.append(pv.id)
            if pv.payment_account and pv.payment_account.strip():
                affected_accounts.add(pv.payment_account.strip())
            if pv.financial_transaction_id:
                fin_tx_ids.append(pv.financial_transaction_id)

        tx_filters = [
            and_(
                models.Transaction.related_record_id == maintenance_id,
                or_(
                    models.Transaction.source_module == "ASSET_MAINTENANCE",
                    and_(
                        models.Transaction.module == "Asset",
                        models.Transaction.category == "Asset Maintenance",
                    ),
                ),
            )
        ]
        if fin_tx_ids:
            tx_filters.append(models.Transaction.id.in_(fin_tx_ids))
        if voucher_ids:
            tx_filters.append(
                and_(
                    models.Transaction.source_module == "ASSET_MAINTENANCE",
                    models.Transaction.source_record_id.in_(voucher_ids),
                )
            )

        linked_txns = db.query(models.Transaction).filter(
            models.Transaction.company_id == company_id,
            or_(*tx_filters),
        ).all()
        for tx in linked_txns:
            if tx.payment_account and tx.payment_account.strip():
                affected_accounts.add(tx.payment_account.strip())
            db.delete(tx)

        if voucher_ids:
            db.query(AssetMaintenancePayment).filter(
                AssetMaintenancePayment.maintenance_id == maintenance_id
            ).delete(synchronize_session=False)

        from services.audit_recycle_service import archive_to_recycle_bin
        particulars_snap = db.query(AssetMaintenanceParticular).filter(
            AssetMaintenanceParticular.maintenance_id == maintenance_id
        ).all()
        archive_to_recycle_bin(
            db,
            entity_type="asset_maintenance_records",
            entity_id=maintenance_id,
            parent_record=record,
            children={"particulars": particulars_snap},
            actor=current_user,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            action="ASSET_MAINTENANCE_DELETED",
            summary=f"Deleted Asset Maintenance {maint_code} (Rs.{float(getattr(record, 'total_cost', 0) or 0):.2f})",
        )

        # 3. Remove itemized particulars and the maintenance record itself
        db.query(AssetMaintenanceParticular).filter(
            AssetMaintenanceParticular.maintenance_id == maintenance_id
        ).delete(synchronize_session=False)

        db.flush()
        db.expire(record)
        db.query(AssetMaintenanceRecord).filter(
            AssetMaintenanceRecord.id == maintenance_id,
            AssetMaintenanceRecord.company_id == company_id,
        ).delete(synchronize_session=False)
        db.flush()

        # 4. Recalculate affected Payment Account balances (supports Org Common Accounts)
        from services.ledger_cascade_service import recalculate_account_balance
        for acc_name in affected_accounts:
            recalculate_account_balance(db, company_id, acc_name)

        GovernanceAuditHook.record_audit(
            db=db,
            actor=current_user,
            action="ASSET_MAINTENANCE_DELETED",
            entity_type="asset_maintenance_records",
            entity_id=maintenance_id,
            company_id=company_id,
            organisation_id=getattr(current_user, "organization_id", None),
            before_state=before_state,
        )
        db.commit()
        VerificationLockGuard.apply_post_mutation_transition("asset_maintenance_records", maintenance_id, is_delete=True)

        return {
            "status": "deleted",
            "id": maintenance_id,
            "message": f"Maintenance record {maint_code} deleted successfully."
        }
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Failed to delete maintenance record: {str(e)}")

