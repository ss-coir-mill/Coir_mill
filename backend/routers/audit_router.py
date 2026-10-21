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
    query = reg_db.query(models.AuditLog)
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
