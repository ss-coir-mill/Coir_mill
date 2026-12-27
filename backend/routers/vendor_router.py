from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
import models, schemas, auth
from tenant_db_manager import get_tenant_db
from rbac import require_permission
from services.governance_guard import GovernanceAuditHook, VerificationLockGuard

router = APIRouter(prefix="/vendors", tags=["vendors"])

@router.post("/", response_model=schemas.Vendor)
def create_vendor(
    vendor: schemas.VendorCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "create")),
    db: Session = Depends(get_tenant_db)
):
    db_vendor = models.Vendor(company_id=company_id, **vendor.dict())
    db.add(db_vendor)
    db.commit()
    db.refresh(db_vendor)
    return db_vendor

@router.get("/", response_model=list[schemas.Vendor])
def get_vendors(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "read")),
    db: Session = Depends(get_tenant_db)
):
    return db.query(models.Vendor).filter(
        (models.Vendor.company_id == company_id) | (models.Vendor.company_id.is_(None))
    ).all()

@router.put("/{vendor_id}", response_model=schemas.Vendor)
def update_vendor(
    vendor_id: int,
    vendor_update: schemas.VendorCreate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "update")),
    db: Session = Depends(get_tenant_db)
):
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="vendors",
        entity_id=vendor_id
    )
    db_vendor = db.query(models.Vendor).filter(
        (models.Vendor.company_id == company_id) | (models.Vendor.company_id.is_(None)),
        models.Vendor.id == vendor_id
    ).first()
    if not db_vendor:
        raise HTTPException(status_code=404, detail="Vendor not found")
    for key, value in vendor_update.dict().items():
        setattr(db_vendor, key, value)
    db.commit()
    db.refresh(db_vendor)
    VerificationLockGuard.apply_post_mutation_transition("vendors", vendor_id)
    return db_vendor

@router.delete("/{vendor_id}")
def delete_vendor(
    vendor_id: int,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("purchases", "delete")),
    db: Session = Depends(get_tenant_db)
):
    VerificationLockGuard.check_mutation_allowed(
        db=db,
        current_user=current_user,
        entity_type="vendors",
        entity_id=vendor_id
    )
    db_vendor = db.query(models.Vendor).filter(
        (models.Vendor.company_id == company_id) | (models.Vendor.company_id.is_(None)),
        models.Vendor.id == vendor_id
    ).first()
    if not db_vendor:
        raise HTTPException(status_code=404, detail="Vendor not found")
    from services.audit_recycle_service import archive_to_recycle_bin
    archive_to_recycle_bin(
        db,
        entity_type="vendors",
        entity_id=db_vendor.id,
        parent_record=db_vendor,
        actor=current_user,
        company_id=db_vendor.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        action="DELETE",
        summary=f"Deleted Vendor: {db_vendor.name}",
    )
    GovernanceAuditHook.record_audit(
        db=db,
        actor=current_user,
        action="DELETE",
        entity_type="vendors",
        entity_id=vendor_id,
        company_id=db_vendor.company_id or company_id,
        organisation_id=getattr(current_user, "organization_id", None),
        before_state={"id": db_vendor.id, "name": db_vendor.name, "phone": db_vendor.phone, "gstin": db_vendor.gstin},
        metadata={"deleted": True},
    )
    db.delete(db_vendor)
    db.commit()
    VerificationLockGuard.apply_post_mutation_transition("vendors", vendor_id, is_delete=True)
    return {"status": "deleted"}
