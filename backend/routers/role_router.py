import datetime
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, status, Query
from sqlalchemy.orm import Session
import models
import auth
import registry_schemas as schemas
from tenant_db_manager import get_registry_db
from audit_service import AuditService

router = APIRouter(prefix="/roles", tags=["roles & permissions"])

@router.get("", response_model=List[schemas.RoleOut])
def list_roles(
    scope: Optional[str] = Query(None, description="Filter by scope: system, organisation, company"),
    company_id: Optional[int] = Query(None, description="Filter roles available to specific company"),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Lists roles with optional scope or company filtering."""
    query = reg_db.query(models.Role)
    if scope:
        query = query.filter(models.Role.scope == scope)
    if company_id:
        query = query.filter(
            (models.Role.scope == "system") |
            (models.Role.company_id == company_id) |
            (models.Role.company_id.is_(None))
        )
    
    roles = query.order_by(models.Role.id.asc()).all()
    
    # Preload permissions and companies for each role
    out = []
    for r in roles:
        r_perms = (
            reg_db.query(models.Permission)
            .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)
            .filter(models.RolePermission.role_id == r.id)
            .all()
        )
        r_comp_ids = [rc.company_id for rc in reg_db.query(models.RoleCompany).filter(models.RoleCompany.role_id == r.id).all()]
        if not r_comp_ids and r.company_id:
            r_comp_ids = [r.company_id]

        ro = schemas.RoleOut(
            id=r.id,
            name=r.name,
            code=r.code,
            scope=r.scope,
            organisation_id=r.organisation_id,
            company_id=r.company_id,
            description=r.description,
            status=r.status,
            is_system_role=bool(r.is_system_role),
            created_at=r.created_at,
            updated_at=r.updated_at,
            permissions=[schemas.PermissionOut.from_orm(p) for p in r_perms],
            company_ids=r_comp_ids
        )
        out.append(ro)
    return out

@router.post("", response_model=schemas.RoleOut, status_code=status.HTTP_201_CREATED)
def create_role(
    role_in: schemas.RoleCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Creates a custom role and assigns its initial permissions."""
    # Check uniqueness of code
    clean_code = role_in.code.strip().lower().replace(" ", "_")
    existing = reg_db.query(models.Role).filter(
        (models.Role.code == clean_code) | (models.Role.name == role_in.name.strip())
    ).first()
    if existing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"A role with code '{clean_code}' or name '{role_in.name}' already exists."
        )

    # Validate scope-specific requirements
    target_company_ids = role_in.company_ids or ([role_in.company_id] if role_in.company_id else [])
    clean_scope = role_in.scope or "company"
    target_org_id = role_in.organisation_id

    if clean_scope == "company":
        if role_in.company_ids is not None and len(role_in.company_ids) == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="At least one company must be selected for a Company-Level Role."
            )
        if not target_company_ids and current_user.company_id:
            target_company_ids = [current_user.company_id]
        if not target_org_id:
            comp_id_to_check = (target_company_ids[0] if target_company_ids else None) or current_user.company_id
            if comp_id_to_check:
                c_obj = reg_db.query(models.Company).filter(models.Company.id == comp_id_to_check).first()
                if c_obj:
                    target_org_id = c_obj.organisation_id

        if not target_org_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="An Organisation must be selected for a Company-Level Role."
            )
        if not target_company_ids:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="At least one company must be selected for a Company-Level Role."
            )
        invalid_comp = reg_db.query(models.Company).filter(
            models.Company.id.in_(target_company_ids),
            models.Company.organisation_id != target_org_id
        ).first()
        if invalid_comp:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot select company '{invalid_comp.name}' (ID {invalid_comp.id}) because it does not belong to the selected organisation."
            )
    elif clean_scope == "organisation":
        if not target_org_id and current_user.company_id:
            c_obj = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            if c_obj:
                target_org_id = c_obj.organisation_id
        if not target_org_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="An Organisation must be selected for an Organisation-Level Role."
            )
        target_company_ids = []
    elif clean_scope == "system":
        target_org_id = None
        target_company_ids = []

    now = datetime.datetime.now(datetime.timezone.utc)
    primary_company_id = target_company_ids[0] if target_company_ids else None

    new_role = models.Role(
        name=role_in.name.strip(),
        code=clean_code,
        scope=clean_scope,
        organisation_id=target_org_id,
        company_id=primary_company_id if clean_scope == "company" else None,
        description=role_in.description,
        status=role_in.status or "Active",
        is_system_role=False,
        created_at=now,
        updated_at=now
    )
    reg_db.add(new_role)
    reg_db.commit()
    reg_db.refresh(new_role)

    # Link companies in role_companies if company-scoped
    assigned_company_ids = []
    if new_role.scope == "company" and target_company_ids:
        for cid in target_company_ids:
            rc = models.RoleCompany(role_id=new_role.id, company_id=cid)
            reg_db.add(rc)
            assigned_company_ids.append(cid)
        reg_db.commit()

    # Assign permissions
    assigned_perms = []
    if role_in.permission_ids:
        valid_perms = reg_db.query(models.Permission).filter(models.Permission.id.in_(role_in.permission_ids)).all()
        for p in valid_perms:
            rp = models.RolePermission(
                role_name=new_role.name,
                role_id=new_role.id,
                permission_id=p.id
            )
            reg_db.add(rp)
            assigned_perms.append(p)
        reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="CREATE_ROLE",
        entity_type="role",
        entity_id=str(new_role.id),
        company_id=new_role.company_id,
        organisation_id=new_role.organisation_id,
        user_id=current_user.id,
        username=current_user.username,
        details={
            "name": new_role.name,
            "code": new_role.code,
            "scope": new_role.scope,
            "company_ids": assigned_company_ids,
            "permissions_count": len(assigned_perms)
        }
    )

    return schemas.RoleOut(
        id=new_role.id,
        name=new_role.name,
        code=new_role.code,
        scope=new_role.scope,
        organisation_id=new_role.organisation_id,
        company_id=new_role.company_id,
        description=new_role.description,
        status=new_role.status,
        is_system_role=bool(new_role.is_system_role),
        created_at=new_role.created_at,
        updated_at=new_role.updated_at,
        permissions=[schemas.PermissionOut.from_orm(p) for p in assigned_perms],
        company_ids=assigned_company_ids
    )

@router.get("/{role_id}", response_model=schemas.RoleOut)
def get_role(
    role_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    role = reg_db.query(models.Role).filter(models.Role.id == role_id).first()
    if not role:
        raise HTTPException(status_code=404, detail="Role not found.")
    
    r_perms = (
        reg_db.query(models.Permission)
        .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)
        .filter(models.RolePermission.role_id == role.id)
        .all()
    )
    r_comp_ids = [rc.company_id for rc in reg_db.query(models.RoleCompany).filter(models.RoleCompany.role_id == role.id).all()]
    if not r_comp_ids and role.company_id:
        r_comp_ids = [role.company_id]

    return schemas.RoleOut(
        id=role.id,
        name=role.name,
        code=role.code,
        scope=role.scope,
        organisation_id=role.organisation_id,
        company_id=role.company_id,
        description=role.description,
        status=role.status,
        is_system_role=bool(role.is_system_role),
        created_at=role.created_at,
        updated_at=role.updated_at,
        permissions=[schemas.PermissionOut.from_orm(p) for p in r_perms],
        company_ids=r_comp_ids
    )

@router.put("/{role_id}", response_model=schemas.RoleOut)
def update_role(
    role_id: int,
    role_update: schemas.RoleUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    role = reg_db.query(models.Role).filter(models.Role.id == role_id).first()
    if not role:
        raise HTTPException(status_code=404, detail="Role not found.")

    if role.is_system_role and role_update.status == "Inactive":
        raise HTTPException(status_code=400, detail="Built-in system roles cannot be deactivated.")

    old_name = role.name
    if role_update.name is not None and not role.is_system_role:
        role.name = role_update.name.strip()
    if role_update.description is not None:
        role.description = role_update.description.strip()
    if role_update.status is not None:
        role.status = role_update.status
    if role_update.scope is not None and not role.is_system_role:
        role.scope = role_update.scope
        if role.scope == "system":
            role.organisation_id = None
            role.company_id = None
            reg_db.query(models.RoleCompany).filter(models.RoleCompany.role_id == role.id).delete()
        elif role.scope == "organisation":
            role.company_id = None
            reg_db.query(models.RoleCompany).filter(models.RoleCompany.role_id == role.id).delete()

    if role_update.company_ids is not None and not role.is_system_role and role.scope == "company":
        if not role_update.company_ids:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="At least one company must be selected for a Company-Level Role."
            )
        if role.organisation_id:
            invalid_comp = reg_db.query(models.Company).filter(
                models.Company.id.in_(role_update.company_ids),
                models.Company.organisation_id != role.organisation_id
            ).first()
            if invalid_comp:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=f"Cannot select company '{invalid_comp.name}' (ID {invalid_comp.id}) because it does not belong to the selected organisation."
                )
        reg_db.query(models.RoleCompany).filter(models.RoleCompany.role_id == role.id).delete()
        for cid in role_update.company_ids:
            reg_db.add(models.RoleCompany(role_id=role.id, company_id=cid))
        role.company_id = role_update.company_ids[0]

    role.updated_at = datetime.datetime.now(datetime.timezone.utc)

    # Update permissions if explicitly supplied
    if role_update.permission_ids is not None:
        # Delete existing permissions for this role
        reg_db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).delete()
        valid_perms = reg_db.query(models.Permission).filter(models.Permission.id.in_(role_update.permission_ids)).all()
        for p in valid_perms:
            rp = models.RolePermission(
                role_name=role.name,
                role_id=role.id,
                permission_id=p.id
            )
            reg_db.add(rp)

    reg_db.commit()
    reg_db.refresh(role)

    r_perms = (
        reg_db.query(models.Permission)
        .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)
        .filter(models.RolePermission.role_id == role.id)
        .all()
    )
    r_comp_ids = [rc.company_id for rc in reg_db.query(models.RoleCompany).filter(models.RoleCompany.role_id == role.id).all()]
    if not r_comp_ids and role.company_id:
        r_comp_ids = [role.company_id]

    AuditService.log(
        db=reg_db,
        action="UPDATE_ROLE",
        entity_type="role",
        entity_id=str(role.id),
        company_id=role.company_id,
        organisation_id=role.organisation_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": role.name, "status": role.status, "company_ids": r_comp_ids, "permissions_count": len(r_perms)}
    )

    return schemas.RoleOut(
        id=role.id,
        name=role.name,
        code=role.code,
        scope=role.scope,
        organisation_id=role.organisation_id,
        company_id=role.company_id,
        description=role.description,
        status=role.status,
        is_system_role=bool(role.is_system_role),
        created_at=role.created_at,
        updated_at=role.updated_at,
        permissions=[schemas.PermissionOut.from_orm(p) for p in r_perms],
        company_ids=r_comp_ids
    )

@router.delete("/{role_id}")
def delete_role(
    role_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    role = reg_db.query(models.Role).filter(models.Role.id == role_id).first()
    if not role:
        raise HTTPException(status_code=404, detail="Role not found.")
    if role.is_system_role:
        raise HTTPException(status_code=400, detail="Cannot delete built-in system role.")

    # Check if assigned to any company users
    assigned_count = reg_db.query(models.User).filter(models.User.role == role.name).count()
    if assigned_count > 0:
        raise HTTPException(
            status_code=400,
            detail=f"Cannot delete role '{role.name}' because it is assigned to {assigned_count} active user memberships."
        )

    # Deactivate or delete
    role_name = role.name
    reg_db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).delete()
    reg_db.delete(role)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="DELETE_ROLE",
        entity_type="role",
        entity_id=str(role_id),
        user_id=current_user.id,
        username=current_user.username,
        details={"deleted_role_name": role_name}
    )

    return {"status": "success", "message": f"Role '{role_name}' deleted."}

@router.put("/{role_id}/permissions")
def update_role_permissions(
    role_id: int,
    data: schemas.RolePermissionsUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Sets the explicit permission IDs for a role."""
    role = reg_db.query(models.Role).filter(models.Role.id == role_id).first()
    if not role:
        raise HTTPException(status_code=404, detail="Role not found.")

    reg_db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).delete()
    valid_perms = reg_db.query(models.Permission).filter(models.Permission.id.in_(data.permission_ids)).all()
    for p in valid_perms:
        rp = models.RolePermission(
            role_name=role.name,
            role_id=role.id,
            permission_id=p.id
        )
        reg_db.add(rp)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="UPDATE_ROLE_PERMISSIONS",
        entity_type="role",
        entity_id=str(role.id),
        company_id=role.company_id,
        organisation_id=role.organisation_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"role_name": role.name, "assigned_permissions": [p.id for p in valid_perms]}
    )

    return {"status": "success", "role_id": role.id, "permission_count": len(valid_perms)}
