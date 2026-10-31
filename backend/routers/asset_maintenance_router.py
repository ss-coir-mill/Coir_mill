"""
Universal Asset Management Maintenance & Payment Voucher Router.
SS Coir Account Manager - Phase 6 Implementation.

Follows:
- Decision 20: 1 -> N Normalized Payment Voucher Entity (Advance payments, partial payments, settlements, refunds)
- Decision 34: Decoupled LONGBLOB Document Binary Storage for workshop bills and photos
- Decision 08: Financial & Audit Trail Safeguards
"""

import hashlib
from typing import List, Optional, Any, Dict
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Query, UploadFile, File, Form, status
from fastapi.responses import Response
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_, desc

import database
import auth
import models
from models_assets import (
    UniversalAsset,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
    UniversalAssetDocument,
    AssetDocumentBlob,
)
from rbac import RBACService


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
    particulars: Optional[List[ParticularIn]] = None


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
    documents_count: int = 0
    payments_count: int = 0
    created_at: Optional[datetime] = None


class MaintenanceDetailOut(MaintenanceSummaryOut):
    notes: Optional[str] = None
    particulars: List[ParticularOut] = []
    payments: List[PaymentVoucherOut] = []


# =========================================================================
# RBAC & Authorization Helpers
# =========================================================================

def _verify_maintenance_access(db: Session, user: models.User, company_id: int, action: str):
    """Enforce granular maintenance permissions."""
    if (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16, 130))):
        return True

    if RBACService.is_read_only_user(db, user, company_id) or user.role in ("ReadOnly", "Viewer"):
        if action in ("create", "edit", "delete"):
            raise HTTPException(status_code=403, detail="Read-only access: maintenance modifications are not permitted.")
        return True

    effective = RBACService.get_user_effective_permissions(db, user.id, company_id)
    if any(p in effective for p in ("*:*", "*", "assets:*", f"assets.maintenance.{action}", "assets.view")):
        return True

    if user.role == "Admin" and user.company_id == company_id:
        return True

    raise HTTPException(status_code=403, detail=f"Permission denied: requires 'assets.maintenance.{action}' permission.")


def _recalculate_maintenance_financials(maint: AssetMaintenanceRecord, db: Session):
    """
    Recalculates total_cost, total_paid, total_outstanding, and payment_status
    based on particulars and payment vouchers.
    """
    # 1. Particulars sum
    particulars = db.query(AssetMaintenanceParticular).filter(
        AssetMaintenanceParticular.maintenance_id == maint.id
    ).all()
    total_cost = sum(p.amount for p in particulars) if particulars else (maint.total_cost or 0.0)

    # 2. Payments sum (Payments minus Refunds)
    payments = db.query(AssetMaintenancePayment).filter(
        AssetMaintenancePayment.maintenance_id == maint.id
    ).all()

    total_paid = 0.0
    has_advance = False
    for p in payments:
        if p.payment_type == "Refund":
            total_paid -= p.amount
        else:
            total_paid += p.amount
            if p.payment_type == "Advance":
                has_advance = True

    total_outstanding = max(0.0, total_cost - total_paid)

    # 3. Determine Payment Status
    if total_paid <= 0:
        payment_status = "Unpaid"
    elif total_paid >= total_cost and total_cost > 0:
        payment_status = "Fully Paid"
    elif has_advance and total_cost == 0:
        payment_status = "Advance Paid"
    else:
        payment_status = "Partially Paid"

    maint.total_cost = round(total_cost, 2)
    maint.total_paid = round(total_paid, 2)
    maint.total_outstanding = round(total_outstanding, 2)
    maint.payment_status = payment_status
    maint.updated_at = datetime.utcnow()


# =========================================================================
# Maintenance Endpoints
# =========================================================================

@router.get("", response_model=List[MaintenanceSummaryOut])
def list_maintenance_records(
    asset_id: Optional[int] = Query(None),
    status_filter: Optional[str] = Query(None),
    payment_status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """Query company maintenance records with filters."""
    _verify_maintenance_access(db, current_user, company_id, "view")

    query = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.company_id == company_id)

    if asset_id is not None:
        query = query.filter(AssetMaintenanceRecord.asset_id == asset_id)
    if status_filter:
        query = query.filter(AssetMaintenanceRecord.status == status_filter)
    if payment_status:
        query = query.filter(AssetMaintenanceRecord.payment_status == payment_status)
    if search and search.strip():
        term = f"%{search.strip()}%"
        query = query.filter(
            or_(
                AssetMaintenanceRecord.maintenance_code.ilike(term),
                AssetMaintenanceRecord.service_center.ilike(term),
                AssetMaintenanceRecord.invoice_number.ilike(term),
                AssetMaintenanceRecord.work_order_number.ilike(term)
            )
        )

    records = query.order_by(desc(AssetMaintenanceRecord.maintenance_date)).all()

    # Preload asset names
    asset_ids = {r.asset_id for r in records}
    assets_map = {a.id: a for a in db.query(UniversalAsset).filter(UniversalAsset.id.in_(asset_ids)).all()} if asset_ids else {}

    results = []
    for r in records:
        a = assets_map.get(r.asset_id)
        doc_count = db.query(UniversalAssetDocument).filter(UniversalAssetDocument.maintenance_id == r.id).count()
        pay_count = db.query(AssetMaintenancePayment).filter(AssetMaintenancePayment.maintenance_id == r.id).count()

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
    db: Session = Depends(database.get_db)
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
        total_cost=0.0,
        total_paid=0.0,
        total_outstanding=0.0,
        payment_status="Unpaid"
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
    if payload.initial_payment:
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

    _recalculate_maintenance_financials(maint, db)
    db.commit()
    db.refresh(maint)

    return get_maintenance_detail(maint.id, company_id, current_user, db)


@router.get("/{maintenance_id}", response_model=MaintenanceDetailOut)
def get_maintenance_detail(
    maintenance_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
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
        particulars=particulars_out,
        payments=payments_out,
        documents_count=doc_count,
        payments_count=len(payments_out),
        created_at=maint.created_at
    )


# =========================================================================
# Payment Vouchers Endpoints (Decision 20: 1 -> N Multi-Payment & Advance)
# =========================================================================

@router.post("/{maintenance_id}/payments", response_model=MaintenanceDetailOut, status_code=status.HTTP_201_CREATED)
def record_maintenance_payment(
    maintenance_id: int,
    payload: PaymentVoucherIn,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Record an advance, installment, final settlement, or refund against a maintenance event.
    Decision 20: Every payment receives an immutable voucher ID.
    """
    _verify_maintenance_access(db, current_user, company_id, "edit")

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

    _recalculate_maintenance_financials(maint, db)
    db.commit()
    db.refresh(maint)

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
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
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

    # 1. Metadata row
    doc = UniversalAssetDocument(
        company_id=company_id,
        asset_id=maint.asset_id,
        maintenance_id=maint.id,
        document_category=document_category,
        title=title.strip(),
        file_name=file.filename or "attachment.pdf",
        file_size=file_size,
        mime_type=file.content_type or "application/octet-stream",
        sha256_hash=sha256,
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
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    """
    Stream attached document binary payload from decoupled LONGBLOB table.
    """
    _verify_maintenance_access(db, current_user, company_id, "view")

    doc = db.query(UniversalAssetDocument).filter(
        UniversalAssetDocument.id == doc_id,
        UniversalAssetDocument.company_id == company_id
    ).first()
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found.")

    blob = db.query(AssetDocumentBlob).filter(AssetDocumentBlob.document_id == doc.id).first()
    if not blob:
        raise HTTPException(status_code=404, detail="Document binary payload not found.")

    return Response(
        content=blob.blob_data,
        media_type=doc.mime_type,
        headers={"Content-Disposition": f'inline; filename="{doc.file_name}"'}
    )
