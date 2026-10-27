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

from sqlalchemy import func

def _is_system_admin(user: models.User) -> bool:
    if not user:
        return False
    if getattr(user, "is_global_admin", False):
        return True
    if user.role in ("SuperAdmin", "Owner"):
        return True
    if user.username and user.username.lower() in ("admin", "saravanan"):
        return True
    if user.role == "Admin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16, 101)):
        return True
    return False

def _check_role_admin_authority(current_user: models.User, role: models.Role, reg_db: Session, action_name: str = "modify"):
    """Enforces delegation boundaries: non-system admins cannot modify system or foreign roles."""
    if role.code in ("super_admin", "superadmin") or role.name == "SuperAdmin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Cannot {action_name} the system-level Super Admin role. SuperAdmin permissions are managed by system authorization rules."
        )

    if _is_system_admin(current_user):
        return  # Full administrative authority across scopes

    if role.is_system_role or role.scope == "system":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Cannot {action_name} built-in or system-level roles without system administrator privileges."
        )

    # Check organisation admin authority
    active_ur = reg_db.query(models.UserRole).filter(
        models.UserRole.user_id == current_user.id,
        models.UserRole.is_active == True
    ).all()
    user_org_ids = set()
    user_comp_ids = set()
    is_org_admin = False

    if current_user.company_id:
        user_comp_ids.add(current_user.company_id)
        comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
        if comp and comp.organisation_id:
            user_org_ids.add(comp.organisation_id)

    for ur in active_ur:
        if ur.company_id:
            user_comp_ids.add(ur.company_id)
        if ur.organization_id:
            user_org_ids.add(ur.organization_id)
        if getattr(ur, "is_org_admin", False):
            is_org_admin = True
            if ur.organization_id:
                user_org_ids.add(ur.organization_id)

    if is_org_admin or (current_user.role and "org" in current_user.role.lower()):
        role_org = role.organisation_id or getattr(role, "organization_id", None)
        if role_org and role_org not in user_org_ids:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Cannot {action_name} a role belonging to another organisation."
            )
        return

    # Company-level user / admin
    if role.scope != "company" or (role.company_id and role.company_id not in user_comp_ids):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Cannot {action_name} roles outside your assigned company scope."
        )

@router.get("", response_model=List[schemas.RoleOut])
def list_roles(
    scope: Optional[str] = Query(None, description="Filter by scope: system, organisation, company"),
    company_id: Optional[int] = Query(None, description="Filter roles available to specific company"),
    organisation_id: Optional[int] = Query(None, description="Filter roles by organisation"),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Lists roles across authorized scopes.
    System-level administrators have Global Role Visibility across all scopes and tenants.
    Organisation and Company administrators are restricted to their authorized boundaries.
    """
    is_sys_admin = _is_system_admin(current_user)
    query = reg_db.query(models.Role)

    if not is_sys_admin:
        # Determine user's authorized scopes
        user_orgs = set()
        user_comps = set()
        if current_user.company_id:
            user_comps.add(current_user.company_id)
            user_c = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            if user_c and (user_c.organization_id or user_c.organisation_id):
                user_orgs.add(user_c.organization_id or user_c.organisation_id)
        if getattr(current_user, "organization_id", None):
            user_orgs.add(current_user.organization_id)

        user_roles = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == current_user.id,
            models.UserRole.is_active == True
        ).all()
        is_org_admin = False
        for ur in user_roles:
            if ur.company_id:
                user_comps.add(ur.company_id)
            if ur.organization_id:
                user_orgs.add(ur.organization_id)
            if getattr(ur, "is_org_admin", False):
                is_org_admin = True
                if ur.organization_id:
                    user_orgs.add(ur.organization_id)

        if is_org_admin or (current_user.role and "org" in current_user.role.lower()):
            query = query.filter(
                (models.Role.scope == "system") |
                (models.Role.organization_id.in_(user_orgs))
            )
        else:
            query = query.filter(
                (models.Role.scope == "system") |
                (models.Role.organization_id.in_(user_orgs))
            )

    if scope:
        query = query.filter(models.Role.scope == scope)
    if organisation_id:
        query = query.filter(
            (models.Role.organization_id == organisation_id) |
            (models.Role.scope == "system")
        )
    if company_id:
        c_obj = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
        comp_org = (c_obj.organization_id or getattr(c_obj, "organisation_id", None)) if c_obj else None
        query = query.filter(
            (models.Role.scope == "system") |
            (models.Role.organization_id == comp_org)
        )
    
    roles = query.order_by(models.Role.id.asc()).all()

    # Preload organisations and companies for quick name lookup
    org_map = {o.id: o.name for o in reg_db.query(models.Organisation).all()}
    comp_map = {c.id: c.name for c in reg_db.query(models.Company).all()}

    # Count assigned users per role
    user_role_counts = dict(
        reg_db.query(models.UserRole.role_id, func.count(models.UserRole.user_role_id))
        .filter(models.UserRole.is_active == True)
        .group_by(models.UserRole.role_id)
        .all()
    )
    user_name_counts = dict(
        reg_db.query(models.User.role, func.count(models.User.id))
        .filter(models.User.is_active == True)
        .group_by(models.User.role)
        .all()
    )
    
    out = []
    for r in roles:
        r_perms = (
            reg_db.query(models.Permission)
            .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)
            .filter(models.RolePermission.role_id == r.id)
            .all()
        )
        r_comp_ids = [r.company_id] if r.company_id else []

        assigned_count = user_role_counts.get(r.id, 0)
        if assigned_count == 0 and r.name in user_name_counts:
            assigned_count = user_name_counts.get(r.name, 0)

        r_org_id = r.organisation_id or getattr(r, "organization_id", None)
        org_name = org_map.get(r_org_id)
        comp_name = comp_map.get(r.company_id)

        ro = schemas.RoleOut(
            id=r.id,
            name=r.name,
            code=r.code,
            scope=r.scope,
            organisation_id=r_org_id,
            company_id=r.company_id,
            description=r.description,
            status=r.status,
            is_system_role=bool(r.is_system_role),
            created_at=r.created_at,
            updated_at=r.updated_at,
            permissions=[schemas.PermissionOut.model_validate(p) for p in r_perms],
            company_ids=r_comp_ids,
            assigned_users_count=assigned_count,
            permissions_count=len(r_perms),
            organisation_name=org_name,
            company_name=comp_name
        )
        out.append(ro)
    return out

@router.post("", response_model=schemas.RoleOut, status_code=status.HTTP_201_CREATED)
def create_role(
    role_in: schemas.RoleCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    import re, time
    base_clean_code = (role_in.code or re.sub(r'[^A-Z0-9]', '', role_in.name.upper())[:20] or f"ROLE_{int(time.time())}").strip().lower().replace(" ", "_")
    clean_code = base_clean_code

    # Check for duplicate role name in the target scope/org
    clean_scope = (role_in.scope or "organisation").lower().strip()
    target_org_id = role_in.organisation_id

    name_query = reg_db.query(models.Role).filter(models.Role.name == role_in.name.strip())
    if clean_scope == "system":
        name_query = name_query.filter(models.Role.scope == "system")
    elif target_org_id:
        name_query = name_query.filter(
            (models.Role.scope == clean_scope) &
            (models.Role.organization_id == target_org_id)
        )
    existing_name = name_query.first()
    if existing_name:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"A role named '{role_in.name}' already exists in this scope/organization."
        )

    # Ensure code is unique in the system (unique constraint on roles.code)
    code_counter = 1
    while reg_db.query(models.Role).filter(models.Role.code == clean_code).first():
        clean_code = f"{base_code_prefix if 'base_code_prefix' in locals() else base_clean_code[:35]}_{int(time.time()) % 1000}_{code_counter}"
        code_counter += 1

    # Validate scope-specific requirements
    target_company_ids = role_in.company_ids or ([role_in.company_id] if role_in.company_id else [])

    is_sys_admin = _is_system_admin(current_user)
    if clean_scope == "system" and not is_sys_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only system administrators can create system-level roles."
        )

    if not is_sys_admin:
        user_org_ids = set()
        user_comp_ids = set()
        if current_user.company_id:
            user_comp_ids.add(current_user.company_id)
            user_c = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            if user_c:
                user_c_org = user_c.organization_id or user_c.organisation_id
                if user_c_org:
                    user_org_ids.add(user_c_org)
        if getattr(current_user, "organization_id", None):
            user_org_ids.add(current_user.organization_id)

        user_roles = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == current_user.id,
            models.UserRole.is_active == True
        ).all()
        is_org_admin = (current_user.role == "OrgAdmin")
        for ur in user_roles:
            if ur.company_id:
                user_comp_ids.add(ur.company_id)
            if ur.organization_id:
                user_org_ids.add(ur.organization_id)
            if getattr(ur, "is_org_admin", False):
                is_org_admin = True
                if ur.organization_id:
                    user_org_ids.add(ur.organization_id)

        if is_org_admin:
            if clean_scope == "system":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Organization administrators cannot create system-level roles."
                )
            if target_org_id and target_org_id not in user_org_ids:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Cannot create role outside your authorized organization."
                )
        else:
            if clean_scope in ("system", "organisation"):
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Company administrators can only create company-level roles."
                )
            if target_company_ids:
                for tcid in target_company_ids:
                    if tcid not in user_comp_ids:
                        raise HTTPException(
                            status_code=status.HTTP_403_FORBIDDEN,
                            detail="Cannot create role outside your authorized company scope."
                        )

    if clean_scope == "company":
        if not target_org_id:
            comp_id_to_check = (target_company_ids[0] if target_company_ids else None) or current_user.company_id
            if comp_id_to_check:
                c_obj = reg_db.query(models.Company).filter(models.Company.id == comp_id_to_check).first()
                if c_obj:
                    target_org_id = c_obj.organization_id or c_obj.organisation_id

        if not target_org_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="An Organisation must be selected for a Company-Level Role."
            )

        # If explicitly passed empty company_ids list, reject
        if role_in.company_ids is not None and len(role_in.company_ids) == 0 and not role_in.company_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="At least one company must be selected for a Company-Level Role."
            )

        # If no explicit company_ids/company_id provided, attempt to auto-default
        if role_in.company_ids is None and role_in.company_id is None:
            if current_user.company_id:
                user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
                if user_comp:
                    user_c_org = user_comp.organization_id or getattr(user_comp, "organisation_id", None)
                    if user_c_org == target_org_id:
                        target_company_ids = [current_user.company_id]
            if not target_company_ids:
                first_comp = reg_db.query(models.Company).filter(
                    (models.Company.organization_id == target_org_id) |
                    (models.Company.organisation_id == target_org_id)
                ).first()
                if first_comp:
                    target_company_ids = [first_comp.id]

        # If company_ids were provided (or defaulted), validate all belong to target_org_id
        if target_company_ids:
            target_comps = reg_db.query(models.Company).filter(models.Company.id.in_(target_company_ids)).all()
            for tc in target_comps:
                tc_org = tc.organization_id or getattr(tc, "organisation_id", None)
                if tc_org != target_org_id:
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail=f"Cannot select company '{tc.name}' (ID {tc.id}) because it does not belong to the selected organisation."
                    )
    elif clean_scope == "organisation":
        if not target_org_id and current_user.company_id:
            c_obj = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            if c_obj:
                target_org_id = c_obj.organization_id or c_obj.organisation_id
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
        role_name=role_in.name.strip(),
        code=clean_code,
        scope=clean_scope,
        organization_id=target_org_id,
        description=role_in.description,
        status=role_in.status or "Active",
        is_active=role_in.is_active if role_in.is_active is not None else True,
        is_system_role=False,
        created_at=now,
        updated_at=now
    )
    reg_db.add(new_role)
    reg_db.commit()
    reg_db.refresh(new_role)
    assigned_company_ids = target_company_ids if new_role.scope == "company" and target_company_ids else []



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

    org_obj = reg_db.query(models.Organisation).filter(models.Organisation.id == (new_role.organisation_id or getattr(new_role, "organization_id", None))).first()
    comp_obj = reg_db.query(models.Company).filter(models.Company.id == new_role.company_id).first()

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
        permissions=[schemas.PermissionOut.model_validate(p) for p in assigned_perms],
        company_ids=assigned_company_ids,
        assigned_users_count=0,
        permissions_count=len(assigned_perms),
        organisation_name=org_obj.name if org_obj else None,
        company_name=comp_obj.name if comp_obj else None
    )

@router.get("/{role_id}/permissions", response_model=List[schemas.PermissionOut])
def get_role_permissions(
    role_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Retrieves all permissions granted to a specific role."""
    role = reg_db.query(models.Role).filter(models.Role.id == role_id).first()
    if not role:
        raise HTTPException(status_code=404, detail="Role not found.")
    
    r_perms = (
        reg_db.query(models.Permission)
        .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)
        .filter(models.RolePermission.role_id == role.id)
        .all()
    )
    return [schemas.PermissionOut.model_validate(p) for p in r_perms]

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
    r_comp_ids = []

    assigned_count = (
        reg_db.query(models.UserRole)
        .filter(models.UserRole.role_id == role.id, models.UserRole.is_active == True)
        .count()
    )
    if assigned_count == 0 and role.name:
        assigned_count = reg_db.query(models.User).filter(models.User.role == role.name, models.User.is_active == True).count()

    org_id = role.organisation_id or getattr(role, "organization_id", None)
    org_obj = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first() if org_id else None
    comp_obj = reg_db.query(models.Company).filter(models.Company.id == role.company_id).first() if role.company_id else None

    return schemas.RoleOut(
        id=role.id,
        name=role.name,
        code=role.code,
        scope=role.scope,
        organisation_id=org_id,
        company_id=role.company_id,
        description=role.description,
        status=role.status,
        is_system_role=bool(role.is_system_role),
        created_at=role.created_at,
        updated_at=role.updated_at,
        permissions=[schemas.PermissionOut.model_validate(p) for p in r_perms],
        company_ids=r_comp_ids,
        assigned_users_count=assigned_count,
        permissions_count=len(r_perms),
        organisation_name=org_obj.name if org_obj else None,
        company_name=comp_obj.name if comp_obj else None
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

    _check_role_admin_authority(current_user, role, reg_db, "update")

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
        elif role.scope == "organisation":
            role.company_id = None

    if role_update.organisation_id is not None and not role.is_system_role:
        if role.scope != "system":
            role.organisation_id = role_update.organisation_id

    effective_company_ids = role_update.company_ids or ([role_update.company_id] if role_update.company_id is not None else None)
    if effective_company_ids is not None and not role.is_system_role and role.scope == "company":
        if not effective_company_ids:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="At least one company must be selected for a Company-Level Role."
            )
        if role.organisation_id:
            invalid_comp = reg_db.query(models.Company).filter(
                models.Company.id.in_(effective_company_ids),
                models.Company.organisation_id != role.organisation_id
            ).first()
            if invalid_comp:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=f"Cannot select company '{invalid_comp.name}' (ID {invalid_comp.id}) because it does not belong to the selected organisation."
                )
        role.company_id = effective_company_ids[0] if effective_company_ids else None

    role.updated_at = datetime.datetime.now(datetime.timezone.utc)

    # Update permissions if explicitly supplied
    if role_update.permission_ids is not None:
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
    r_comp_ids = effective_company_ids if effective_company_ids is not None else []

    assigned_count = (
        reg_db.query(models.UserRole)
        .filter(models.UserRole.role_id == role.id, models.UserRole.is_active == True)
        .count()
    )
    if assigned_count == 0 and role.name:
        assigned_count = reg_db.query(models.User).filter(models.User.role == role.name, models.User.is_active == True).count()

    org_id = role.organisation_id or getattr(role, "organization_id", None)
    org_obj = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first() if org_id else None
    comp_obj = reg_db.query(models.Company).filter(models.Company.id == r_comp_ids[0]).first() if r_comp_ids else None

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
        organisation_id=org_id,
        company_id=role.company_id,
        description=role.description,
        status=role.status,
        is_system_role=bool(role.is_system_role),
        created_at=role.created_at,
        updated_at=role.updated_at,
        permissions=[schemas.PermissionOut.model_validate(p) for p in r_perms],
        company_ids=r_comp_ids,
        assigned_users_count=assigned_count,
        permissions_count=len(r_perms),
        organisation_name=org_obj.name if org_obj else None,
        company_name=comp_obj.name if comp_obj else None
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

    _check_role_admin_authority(current_user, role, reg_db, "delete")

    # Check if assigned to any company users
    assigned_count = (
        reg_db.query(models.UserRole)
        .filter(models.UserRole.role_id == role.id, models.UserRole.is_active == True)
        .count()
    )
    if assigned_count == 0 and role.name:
        assigned_count = reg_db.query(models.User).filter(models.User.role == role.name, models.User.is_active == True).count()

    if assigned_count > 0:
        raise HTTPException(
            status_code=400,
            detail=f"Cannot delete role '{role.name}' because it is assigned to {assigned_count} active user memberships."
        )

    role_name = role.name
    reg_db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).delete(synchronize_session=False)
    reg_db.query(models.UserRole).filter(models.UserRole.role_id == role.id).delete(synchronize_session=False)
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
@router.post("/{role_id}/permissions")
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

    _check_role_admin_authority(current_user, role, reg_db, "modify permissions for")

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
