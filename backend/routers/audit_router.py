from typing import List, Optional
from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session
import models
import auth
import registry_schemas as schemas
from tenant_db_manager import get_registry_db

router = APIRouter(prefix="/audit-logs", tags=["audit logs"])

@router.get("", response_model=List[schemas.AuditLogOut])
def list_audit_logs(
    company_id: Optional[int] = Query(None),
    organisation_id: Optional[int] = Query(None),
    action: Optional[str] = Query(None),
    entity_type: Optional[str] = Query(None),
    limit: int = Query(100, le=500),
    offset: int = Query(0),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Retrieves system audit logs with optional filtering by entity, company, or action."""
    is_super = bool(
        (getattr(current_user, "is_global_admin", False) and current_user.role in ("SuperAdmin", "Admin")) or
        (current_user.role == "SuperAdmin" and getattr(current_user, "id", None) in (1, 16))
    )

    query = reg_db.query(models.AuditLog)

    if not is_super:
        user_org = current_user.organization_id or getattr(current_user, 'organisation_id', None)
        active_urs = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == current_user.id,
            models.UserRole.is_active == True
        ).all()
        is_org_admin = current_user.role in ("OrgAdmin", "Admin") or any(bool(ur.is_org_admin) for ur in active_urs)

        if is_org_admin and user_org:
            org_comp_ids = [c.id for c in reg_db.query(models.Company.id).filter(models.Company.organisation_id == user_org).all()]
            query = query.filter(
                (models.AuditLog.organisation_id == user_org) |
                (models.AuditLog.company_id.in_(org_comp_ids))
            )
        else:
            permitted_comp_ids = set()
            if current_user.company_id:
                permitted_comp_ids.add(current_user.company_id)
            for ur in active_urs:
                if ur.company_id:
                    permitted_comp_ids.add(ur.company_id)
            if permitted_comp_ids:
                query = query.filter(models.AuditLog.company_id.in_(list(permitted_comp_ids)))
            else:
                return []

    if company_id:
        query = query.filter(models.AuditLog.company_id == company_id)
    if organisation_id:
        query = query.filter(models.AuditLog.organisation_id == organisation_id)
    if action:
        query = query.filter(models.AuditLog.action == action)
    if entity_type:
        query = query.filter(models.AuditLog.entity_type == entity_type)

    logs = query.order_by(models.AuditLog.id.desc()).offset(offset).limit(limit).all()
    return logs
