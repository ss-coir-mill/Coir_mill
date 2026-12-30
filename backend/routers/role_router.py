import datetime
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, status, Query
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_, func
import models
import auth
import registry_schemas as schemas
from tenant_db_manager import get_registry_db
from audit_service import AuditService

router = APIRouter(prefix="/roles", tags=["roles & permissions"])
import permission_registry
from rbac import invalidate_permissions_cache, RBACService

@router.post("/permissions/sync")
def sync_permissions_registry(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    is_admin = (
        getattr(current_user, "is_global_admin", False)
        or current_user.role in ("SuperAdmin", "Admin", "Owner", "OrgAdmin")
        or (current_user.username and current_user.username.lower() == "admin")
    )
    if not is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only administrators can sync the permission registry."
        )

    res = permission_registry.sync_permissions(reg_db)
    invalidate_permissions_cache()
    return {
        "status": "success",
        "message": "Permission registry synchronized successfully.",
        "details": res
    }

@router.get("/permissions/validate")
def validate_permissions_registry(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    report = permission_registry.validate_permissions(reg_db)
    return {
        "status": "success" if report["is_valid"] else "warning",
        "report": report
    }

from sqlalchemy import func

def _is_system_admin(user: models.User) -> bool:
    if not user:
        return False
    if getattr(user, "is_global_admin", False):
        return True
    if user.role in ("SuperAdmin", "Owner"):
        return True
    if user.username and user.username.lower() == "admin":
        return True
    if user.role == "Admin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16, 101)):
        return True
    return False

def _get_user_role_permission_tier(current_user: models.User, reg_db: Session) -> tuple[str, set[int]]:
    """
    Classifies authenticated user into one of 4 Access Levels:
    - 'system': System Level — Global / Platform-wide
    - 'organisation': Organization Level — Organization-wide
    - 'company': Company Level — Company-specific
    - 'read_only': Read Only — View-only access
    Returns (tier_name, authorized_org_ids).
    """
    if _is_system_admin(current_user):
        return ("system", set())

    user_role_str = (getattr(current_user, "role", "") or "").lower().replace("_", "").replace(" ", "")
    if user_role_str in ("readonly", "viewer"):
        return ("read_only", set())

    from rbac import RBACService
    if RBACService.is_read_only_user(reg_db, current_user):
        return ("read_only", set())

    # Resolve authorized organizations
    user_org_ids = set()
    if current_user.organization_id:
        user_org_ids.add(current_user.organization_id)
    if current_user.company_id:
        comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
        if comp:
            c_org = comp.organization_id or getattr(comp, "organisation_id", None)
            if c_org:
                user_org_ids.add(c_org)

    active_ur = reg_db.query(models.UserRole).filter(
        models.UserRole.user_id == current_user.id,
        models.UserRole.is_active == True
    ).all()

    is_org_admin = (
        user_role_str in ("orgadmin", "owner", "ceo", "director", "managingdirector", "organizationadmin", "organisationadmin") or
        (current_user.role and any(t in current_user.role.lower() for t in ("org", "ceo", "director", "owner"))) or
        bool(current_user.organization_id and not current_user.company_id)
    )
    for ur in active_ur:
        if ur.organization_id:
            user_org_ids.add(ur.organization_id)
        if getattr(ur, "is_org_admin", False):
            is_org_admin = True
            if ur.organization_id:
                user_org_ids.add(ur.organization_id)
        if ur.role_id:
            r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
            if r and r.scope in ("organisation", "organization", "system"):
                is_org_admin = True
                r_org = r.organization_id or getattr(r, "organisation_id", None)
                if r_org:
                    user_org_ids.add(r_org)

    if is_org_admin:
        return ("organisation", user_org_ids)

    # Check RBAC authority for roles management
    effective_perms = RBACService.get_user_effective_permissions(reg_db, current_user.id, current_user.company_id or 0)
    has_role_permission = any(p in effective_perms for p in ("settings.roles.manage", "settings.roles.view", "roles.manage", "roles:manage", "*:*", "*"))
    if has_role_permission and current_user.organization_id and not current_user.company_id:
        return ("organisation", user_org_ids)

    return ("company", user_org_ids)

def _require_role_admin_access(current_user: models.User, reg_db: Session) -> tuple[str, set[int]]:
    """
    Enforces access hierarchy for Role Permissions:
    - System Level & Organization Level have administrative access (within authorized scope).
    - Company Admins with role management permission have access.
    - Read Only users have view-only access.
    """
    tier, org_ids = _get_user_role_permission_tier(current_user, reg_db)
    if tier == "read_only":
        return tier, org_ids
    if tier == "company":
        effective_perms = RBACService.get_user_effective_permissions(reg_db, current_user.id, current_user.company_id or 0)
        has_role_permission = any(p in effective_perms for p in ("settings.roles.manage", "settings.roles.view", "roles.manage", "roles:manage", "*:*", "*"))
        if not has_role_permission:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: Role configuration requires Organization Administrator or role management permission."
            )
    return tier, org_ids

def _check_role_admin_authority(current_user: models.User, role: models.Role, reg_db: Session, action_name: str = "modify"):
    """Enforces delegation boundaries: non-system admins cannot modify system or foreign roles."""
    tier, org_ids = _require_role_admin_access(current_user, reg_db)

    # 1. Self-Modification Protection (Issue 2)
    # A user cannot modify their own assigned role permissions!
    if "view" not in action_name.lower():
        is_assigned_to_user = False
        if current_user.role and current_user.role == role.name:
            is_assigned_to_user = True
        else:
            ur = reg_db.query(models.UserRole).filter(
                models.UserRole.user_id == current_user.id,
                models.UserRole.role_id == role.id,
                (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None))
            ).first()
            if ur:
                is_assigned_to_user = True
        if is_assigned_to_user:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Users cannot modify their own role permissions. Changes must be made by an administrator of higher authority."
            )

    # 2. System-level SuperAdmin Role protection
    role_name_l = (role.name or "").strip().lower()
    role_code_l = (role.code or "").strip().lower()
    role_scope_l = (getattr(role, "scope", "") or "").strip().lower()
    is_immutable_super = (
        role.id == 1 or
        role_code_l in ("super_admin", "superadmin", "system_admin") or
        role_name_l in ("superadmin", "super admin", "system admin") or
        role_scope_l == "system"
    )
    if is_immutable_super:
        if tier != "system":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: System Level Admin roles and permissions are restricted to System SuperAdmin."
            )
        if "view" not in action_name.lower():
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Cannot {action_name} the system-level Super Admin role. SuperAdmin permissions are managed by system authorization rules."
            )
        return
    # Non-system admins cannot view/modify legacy flag-protected system roles either
    if bool(getattr(role, "is_system_role", False)) and tier != "system":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access Denied: System Level Admin roles and permissions are restricted to System SuperAdmin."
        )

    if tier == "system":
        return  # Full administrative authority across scopes

    # 3. Hierarchy & Scope Boundaries (Issue 3 / Scenarios 6, 9, 17, 18)
    role_scope = (getattr(role, "scope", "") or "").lower().strip()
    role_org = role.organisation_id or getattr(role, "organization_id", None)

    # Company Level user cannot view or modify Organization Level roles
    if tier == "company" and role_scope in ("organisation", "organization"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access Denied: Company Level users cannot view or modify Organization Level roles."
        )

    # System-level roles and platform template roles (where role_org is None) cannot be modified by non-system admins
    if "view" not in action_name.lower():
        if role_scope == "system" or role_org is None:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Cannot {action_name} System-level or platform template roles."
            )

    if tier == "organisation":
        if role_org and org_ids and role_org not in org_ids:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Cannot {action_name} a role belonging to another organisation."
            )
        return

    if tier == "company":
        if role_scope in ("organisation", "organization", "system") and "view" not in action_name.lower():
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Company-level users cannot {action_name} Organisation-level or System-level roles."
            )
        if role_org and org_ids and role_org not in org_ids:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Cannot {action_name} a role belonging to another organisation."
            )
        return

    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail=f"Access Denied: Not authorized to {action_name} roles."
    )

@router.get("/defaults")
def get_role_permission_defaults(
    level: str = Query(..., description="Access level: system, organisation, company, read_only"),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Returns baseline permission codes and IDs automatically mapped for the selected User Access Level.
    Allows administrators to reset or auto-populate permissions on demand.
    """
    tier, org_ids = _require_role_admin_access(current_user, reg_db)
    clean_level = (level or "").lower().strip()
    if clean_level in ("organization", "organisation"):
        clean_level = "organisation"
    elif clean_level in ("readonly", "read_only"):
        clean_level = "read_only"

    if tier == "organisation" and clean_level not in ("company", "read_only"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Organization administrators can only view defaults for Company Level or Read Only roles."
        )

    codes = permission_registry.get_default_permission_codes_for_level(clean_level)
    ids = permission_registry.get_default_permission_ids_for_level(reg_db, clean_level)
    return {
        "level": clean_level,
        "permission_codes": codes,
        "permission_ids": ids,
        "total_count": len(codes)
    }

@router.get("", response_model=List[schemas.RoleOut])
def list_roles(
    scope: Optional[str] = Query(None, description="Filter by scope: system, organisation, company, read_only"),
    company_id: Optional[int] = Query(None, description="Filter roles available to specific company"),
    organisation_id: Optional[int] = Query(None, description="Filter roles by organisation"),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Lists roles across authorized scopes:
    - System Level: Global Role Visibility across all scopes and tenants.
    - Organization Level: Restricted strictly to Company Level and Read Only roles belonging to their authorized organization.
    - Company Level and Read Only: Rejected with 403 Forbidden.
    """
    tier, org_ids = _require_role_admin_access(current_user, reg_db)
    query = reg_db.query(models.Role)

    if tier != "system":
        # Strictly hide system-level roles and SuperAdmin from all non-system users
        query = query.filter(
            models.Role.scope != "system",
            func.lower(models.Role.name) != "superadmin",
            func.lower(models.Role.name) != "super admin",
            func.lower(models.Role.name) != "system admin",
            func.lower(models.Role.code) != "superadmin",
            func.lower(models.Role.code) != "super_admin",
            models.Role.id != 1,
            models.Role.is_system_role == False
        )
        if tier in ("organisation", "company"):
            if org_ids:
                query = query.filter(
                    or_(
                        models.Role.organization_id.in_(org_ids),
                        and_(models.Role.organization_id.is_(None), models.Role.scope != "system")
                    )
                )
        if tier == "company":
            query = query.filter(
                models.Role.scope != "organisation",
                models.Role.scope != "organization"
            )

    if scope:
        clean_scope = "read_only" if scope.lower() in ("readonly", "read_only") else scope.lower()
        query = query.filter(models.Role.scope == clean_scope)
    if organisation_id:
        if tier == "system":
            query = query.filter(
                (models.Role.organization_id == organisation_id) |
                (models.Role.scope == "system")
            )
        elif tier == "organisation":
            if organisation_id in org_ids:
                query = query.filter(models.Role.organization_id == organisation_id)
            else:
                return []
    if company_id:
        c_obj = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
        comp_org = (c_obj.organization_id or getattr(c_obj, "organisation_id", None)) if c_obj else None
        if tier == "system":
            query = query.filter(
                (models.Role.scope == "system") |
                (models.Role.organization_id == comp_org)
            )
        elif tier == "organisation":
            query = query.filter(models.Role.organization_id == comp_org)
    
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
    
    role_ids = [r.id for r in roles]
    perms_by_role: Dict[int, list] = {}
    if role_ids:
        for rp_role_id, perm_obj in (
            reg_db.query(models.RolePermission.role_id, models.Permission)
            .join(models.Permission, models.RolePermission.permission_id == models.Permission.id)
            .filter(models.RolePermission.role_id.in_(role_ids))
            .all()
        ):
            perms_by_role.setdefault(rp_role_id, []).append(perm_obj)

    out = []
    for r in roles:
        r_perms = perms_by_role.get(r.id, [])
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

    tier, org_ids = _require_role_admin_access(current_user, reg_db)
    if clean_scope in ("readonly", "read_only"):
        clean_scope = "read_only"
    elif clean_scope in ("organization", "organisation"):
        clean_scope = "organisation"

    if tier == "organisation":
        if clean_scope not in ("company", "read_only"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Organization administrators can only create Company Level or Read Only roles."
            )
        if target_org_id and target_org_id not in org_ids:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Cannot create role outside your authorized organization."
            )
        if not target_org_id and org_ids:
            target_org_id = next(iter(org_ids))
    elif tier == "system":
        pass  # Universal authority to create all 4 levels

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
    elif clean_scope == "read_only":
        if not target_org_id and current_user.company_id:
            c_obj = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            if c_obj:
                target_org_id = c_obj.organization_id or c_obj.organisation_id
        if not target_org_id and tier == "organisation" and org_ids:
            target_org_id = next(iter(org_ids))
    elif clean_scope == "read_only":
        if not target_org_id and current_user.company_id:
            c_obj = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            if c_obj:
                target_org_id = c_obj.organization_id or c_obj.organisation_id
        if not target_org_id and tier == "organisation" and org_ids:
            target_org_id = next(iter(org_ids))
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



    # Automatic permission defaults if not provided or empty
    effective_permission_ids = role_in.permission_ids
    if not effective_permission_ids:
        effective_permission_ids = permission_registry.get_default_permission_ids_for_level(reg_db, clean_scope)

    assigned_perms = []
    if effective_permission_ids:
        valid_perms = reg_db.query(models.Permission).filter(models.Permission.id.in_(effective_permission_ids)).all()
        # Org Admins cannot grant system-level permissions
        if tier == "organisation":
            valid_perms = [p for p in valid_perms if p.scope != "system"]

        # Company-level roles: Verification Management and Governance & Verification are default OFF
        if clean_scope == "company":
            valid_perms = [
                p for p in valid_perms
                if not (
                    (p.permission_code or "").lower() in ("system.verification.manage", "verification_management.view") or
                    (p.permission_code or "").lower().startswith("governance.verification") or
                    (p.permission_code or "").lower().startswith("governance.requests")
                )
            ]

        rp_list = []
        for p in valid_perms:
            rp = models.RolePermission(
                role_name=new_role.name,
                role_id=new_role.id,
                permission_id=p.id
            )
            rp_list.append(rp)
            assigned_perms.append(p)
        if rp_list:
            reg_db.bulk_save_objects(rp_list)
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

def _resolve_user_base_role(
    reg_db: Session,
    target_user: models.User,
    target_company_id: int = 0
) -> Optional[models.Role]:
    """Resolves the active Role for a user from UserRole (preferred) or User.role fallback."""
    active_cond = (
        (models.UserRole.is_active == True) |
        (models.UserRole.is_active.is_(None)) |
        (models.UserRole.status == "Active")
    )
    if target_company_id > 0:
        ur = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == target_user.id,
            models.UserRole.company_id == target_company_id,
            active_cond
        ).first()
        if ur and ur.role_id:
            r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
            if r:
                return r
        target_comp = reg_db.query(models.Company).filter(models.Company.id == target_company_id).first()
        target_org = (
            (target_comp.organization_id or getattr(target_comp, "organisation_id", None))
            if target_comp else None
        )
        org_urs = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == target_user.id,
            active_cond
        ).all()
        for our in org_urs:
            if our.role_id:
                cand = reg_db.query(models.Role).filter(models.Role.id == our.role_id).first()
                if cand and cand.scope in ("organisation", "organization"):
                    cand_org = cand.organization_id or getattr(cand, "organisation_id", None) or our.organization_id
                    if target_org and cand_org == target_org:
                        return cand
                elif cand and cand.scope == "system":
                    return cand

    # Fallback: prefer any active UserRole for this user (company match first, then any active)
    all_urs = reg_db.query(models.UserRole).filter(
        models.UserRole.user_id == target_user.id,
        active_cond
    ).all()
    if all_urs:
        preferred = next(
            (u for u in all_urs if target_user.company_id and u.company_id == target_user.company_id and u.role_id),
            None
        ) or next((u for u in all_urs if u.role_id), None)
        if preferred and preferred.role_id:
            r = reg_db.query(models.Role).filter(models.Role.id == preferred.role_id).first()
            if r:
                return r

    # Final fallback: match target_user.role string against roles table
    if target_user.role:
        r_exact = reg_db.query(models.Role).filter(
            (models.Role.name == target_user.role) | (models.Role.code == target_user.role)
        ).first()
        if r_exact:
            return r_exact
        norm = target_user.role.strip().lower().replace(" ", "").replace("_", "").replace("-", "")
        for cand in reg_db.query(models.Role).all():
            c_name = (cand.name or "").lower().replace(" ", "").replace("_", "").replace("-", "")
            c_code = (cand.code or "").lower().replace(" ", "").replace("_", "").replace("-", "")
            if c_name == norm or c_code == norm:
                return cand
    return None


def _check_user_override_authority(
    current_user: models.User,
    target_user: models.User,
    target_company_id: int,
    reg_db: Session,
    action_name: str = "modify"
) -> tuple[str, set[int]]:
    """Enforces hierarchy, tenant isolation, and self-modification protection for user-level overrides."""
    tier, org_ids = _require_role_admin_access(current_user, reg_db)
    is_view = "view" in action_name.lower()

    if tier == "read_only" and not is_view:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Read-Only users cannot modify user permissions."
        )

    is_target_sys = RBACService.is_system_admin_user(reg_db, target_user)
    if is_target_sys:
        if tier != "system":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: System-level users cannot be viewed or modified by non-System administrators."
            )
        if not is_view:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="System SuperAdmin users hold full system authority and cannot be restricted via overrides."
            )

    if not is_view and tier != "system" and current_user.id == target_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Self-Modification Prohibited: You cannot modify your own permissions."
        )

    if tier == "system":
        return tier, org_ids

    # Resolve target user's organization / company boundaries
    target_org_id = target_user.organization_id or getattr(target_user, "organisation_id", None)
    if not target_org_id and (target_company_id or target_user.company_id):
        comp = reg_db.query(models.Company).filter(
            models.Company.id == (target_company_id or target_user.company_id)
        ).first()
        if comp:
            target_org_id = comp.organization_id or getattr(comp, "organisation_id", None)

    if org_ids and target_org_id and target_org_id not in org_ids:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Cross-Organisation Isolation: Cannot {action_name} a user from another organisation."
        )

    if tier == "company":
        target_role_str = (getattr(target_user, "role", "") or "").lower()
        if any(tok in target_role_str for tok in ("org", "super", "owner", "ceo", "director")):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Company-level users cannot {action_name} Organisation-level or System-level users."
            )
        base_role = _resolve_user_base_role(reg_db, target_user, target_company_id)
        if base_role and (getattr(base_role, "scope", "") or "").lower() in ("organisation", "organization", "system"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Company-level users cannot {action_name} Organisation-level or System-level roles/users."
            )
        caller_comp = current_user.company_id
        target_comp = target_company_id or target_user.company_id
        if caller_comp and target_comp and caller_comp != target_comp:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Cross-Company Isolation: Cannot {action_name} a user in another company."
            )

    return tier, org_ids


def _compute_user_permission_state(
    reg_db: Session,
    target_user: models.User,
    target_company_id: int
) -> tuple[Optional[models.Role], set[int], set[int], set[int], set[int]]:
    """Returns (base_role, base_perm_ids, effective_perm_ids, granted_override_ids, revoked_override_ids)."""
    base_role = _resolve_user_base_role(reg_db, target_user, target_company_id)
    is_sys_target = RBACService.is_system_admin_user(reg_db, target_user) or (
        base_role is not None and (
            (getattr(base_role, "scope", "") or "").lower() == "system" or
            getattr(base_role, "is_system_role", False) or
            base_role.id == 1
        )
    )
    if is_sys_target:
        all_ids = {p.id for p in reg_db.query(models.Permission).filter(models.Permission.is_active == True).all()}
        return base_role, all_ids, all_ids, set(), set()

    base_perm_ids: set[int] = set()
    if base_role:
        base_perm_ids = {
            row[0] for row in reg_db.query(models.RolePermission.permission_id).filter(
                models.RolePermission.role_id == base_role.id
            ).all()
        }

    # Layer company_id=0 (user-global) overrides first, then target_company_id overrides
    effective_ids = set(base_perm_ids)
    effective_overrides: dict[int, bool] = {}

    global_overrides = reg_db.query(models.UserPermissionOverride).filter(
        models.UserPermissionOverride.user_id == target_user.id,
        models.UserPermissionOverride.company_id == 0
    ).all()
    for ov in global_overrides:
        effective_overrides[ov.permission_id] = bool(ov.is_granted)

    if target_company_id > 0:
        comp_overrides = reg_db.query(models.UserPermissionOverride).filter(
            models.UserPermissionOverride.user_id == target_user.id,
            models.UserPermissionOverride.company_id == target_company_id
        ).all()
        for ov in comp_overrides:
            effective_overrides[ov.permission_id] = bool(ov.is_granted)

    granted_ids: set[int] = set()
    revoked_ids: set[int] = set()
    for pid, is_granted in effective_overrides.items():
        if is_granted:
            effective_ids.add(pid)
            if pid not in base_perm_ids:
                granted_ids.add(pid)
        else:
            effective_ids.discard(pid)
            if pid in base_perm_ids:
                revoked_ids.add(pid)

    return base_role, base_perm_ids, effective_ids, granted_ids, revoked_ids


@router.get("/users/{user_id}/permissions", response_model=schemas.UserEffectivePermissionConfigOut)
def get_user_permission_config(
    user_id: int,
    company_id: Optional[int] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Returns a user's base role permissions merged with their user-specific overrides."""
    target_user = reg_db.query(models.User).filter(models.User.id == user_id).first()
    if not target_user:
        raise HTTPException(status_code=404, detail="User not found.")

    target_company_id = company_id if (company_id is not None and company_id >= 0) else (target_user.company_id or 0)
    _check_user_override_authority(current_user, target_user, target_company_id, reg_db, action_name="view")

    base_role, base_ids, eff_ids, granted_ids, revoked_ids = _compute_user_permission_state(
        reg_db, target_user, target_company_id
    )

    if not RBACService.is_system_admin_user(reg_db, current_user):
        grantable_ids = RBACService.get_user_grantable_permission_ids(reg_db, current_user, current_user.company_id)
        base_ids = base_ids & grantable_ids
        eff_ids = eff_ids & grantable_ids
        granted_ids = granted_ids & grantable_ids
        revoked_ids = revoked_ids & grantable_ids

    return schemas.UserEffectivePermissionConfigOut(
        user_id=target_user.id,
        company_id=target_company_id,
        base_role_id=base_role.id if base_role else None,
        base_role_name=base_role.name if base_role else target_user.role,
        base_role_scope=getattr(base_role, "scope", None) if base_role else None,
        base_permission_ids=sorted(list(base_ids)),
        effective_permission_ids=sorted(list(eff_ids)),
        granted_override_ids=sorted(list(granted_ids)),
        revoked_override_ids=sorted(list(revoked_ids)),
        has_custom_overrides=bool(granted_ids or revoked_ids),
    )


@router.put("/users/{user_id}/permissions")
@router.post("/users/{user_id}/permissions")
def update_user_permissions(
    user_id: int,
    data: schemas.UserPermissionsUpdate,
    company_id: Optional[int] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Saves per-user permission overrides ONLY for this user, without modifying the shared Role."""
    target_user = reg_db.query(models.User).filter(models.User.id == user_id).first()
    if not target_user:
        raise HTTPException(status_code=404, detail="User not found.")

    raw_cid = data.company_id if data.company_id is not None else company_id
    target_company_id = raw_cid if (raw_cid is not None and raw_cid >= 0) else (target_user.company_id or 0)
    tier, _ = _check_user_override_authority(current_user, target_user, target_company_id, reg_db, action_name="modify")

    base_role, base_ids, _, _, _ = _compute_user_permission_state(
        reg_db, target_user, target_company_id
    )
    base_scope = (getattr(base_role, "scope", None) or ("company" if target_company_id > 0 else "organisation")).lower()

    valid_perms = reg_db.query(models.Permission).filter(
        models.Permission.id.in_(data.permission_ids),
        models.Permission.is_active == True
    ).all() if data.permission_ids else []

    if base_scope == "company" and tier not in ("system", "organisation"):
        valid_perms = [
            p for p in valid_perms
            if not (
                (p.permission_code or "").lower() in ("system.verification.manage", "verification_management.view") or
                (p.permission_code or "").lower().startswith("governance.verification") or
                (p.permission_code or "").lower().startswith("governance.requests")
            )
        ]

    if tier != "system":
        if not RBACService.has_role_permission_access(reg_db, current_user, current_user.company_id):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: You do not possess permission to manage User/Role Permissions."
            )
        sys_perms = [p for p in valid_perms if (getattr(p, "scope", "") or "").lower() == "system"]
        if sys_perms:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Organization administrators cannot assign System Level permissions."
            )
        if base_scope in ("company", "read_only", "readonly"):
            org_perms = [p for p in valid_perms if (getattr(p, "scope", "") or "").lower() in ("organisation", "organization")]
            if org_perms:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Cannot assign Organisation Level permissions to a Company Level user."
                )

        requested_ids = {p.id for p in valid_perms}
        grantable_ids = RBACService.get_user_grantable_permission_ids(reg_db, current_user, current_user.company_id)
        unauthorized_ids = requested_ids - grantable_ids
        if unauthorized_ids:
            offending = reg_db.query(models.Permission).filter(models.Permission.id.in_(unauthorized_ids)).all()
            offending_names = [p.permission_code or p.name for p in offending] or list(unauthorized_ids)
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Privilege escalation detected: You cannot grant permissions {offending_names} because you do not hold these permissions yourself."
            )
        # Only manage overrides within the caller's visible/grantable scope
        manageable_base_ids = base_ids & grantable_ids
    else:
        manageable_base_ids = base_ids

    desired_ids = {p.id for p in valid_perms}

    # Include any global (company_id == 0) baseline when saving company-specific overrides
    layered_base_ids = set(manageable_base_ids)
    if target_company_id > 0:
        global_ovs = reg_db.query(models.UserPermissionOverride).filter(
            models.UserPermissionOverride.user_id == target_user.id,
            models.UserPermissionOverride.company_id == 0
        ).all()
        for ov in global_ovs:
            if tier == "system" or ov.permission_id in manageable_base_ids or ov.permission_id in desired_ids:
                if ov.is_granted:
                    layered_base_ids.add(ov.permission_id)
                else:
                    layered_base_ids.discard(ov.permission_id)

    reg_db.query(models.UserPermissionOverride).filter(
        models.UserPermissionOverride.user_id == target_user.id,
        models.UserPermissionOverride.company_id == target_company_id
    ).delete(synchronize_session=False)

    to_grant = desired_ids - layered_base_ids
    to_revoke = layered_base_ids - desired_ids

    ov_rows = []
    for pid in sorted(to_grant):
        ov_rows.append(models.UserPermissionOverride(
            user_id=target_user.id,
            company_id=target_company_id,
            permission_id=pid,
            is_granted=True,
        ))
    for pid in sorted(to_revoke):
        ov_rows.append(models.UserPermissionOverride(
            user_id=target_user.id,
            company_id=target_company_id,
            permission_id=pid,
            is_granted=False,
        ))
    if ov_rows:
        reg_db.bulk_save_objects(ov_rows)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="UPDATE_USER_PERMISSIONS",
        entity_type="user",
        entity_id=str(target_user.id),
        company_id=target_company_id or target_user.company_id,
        organisation_id=target_user.organization_id,
        user_id=current_user.id,
        username=current_user.username,
        details={
            "target_username": target_user.username,
            "base_role": base_role.name if base_role else target_user.role,
            "company_id": target_company_id,
            "granted_overrides": sorted(list(to_grant)),
            "revoked_overrides": sorted(list(to_revoke)),
        }
    )

    invalidate_permissions_cache(user_id=target_user.id)

    return {
        "status": "success",
        "user_id": target_user.id,
        "company_id": target_company_id,
        "base_role_id": base_role.id if base_role else None,
        "base_role_name": base_role.name if base_role else target_user.role,
        "effective_permission_count": len(desired_ids),
        "granted_override_ids": sorted(list(to_grant)),
        "revoked_override_ids": sorted(list(to_revoke)),
    }


@router.delete("/users/{user_id}/permissions")
def reset_user_permissions_to_role_default(
    user_id: int,
    company_id: Optional[int] = Query(None),
    clear_all: bool = Query(False),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Removes per-user permission overrides so the user reverts to their Role defaults."""
    target_user = reg_db.query(models.User).filter(models.User.id == user_id).first()
    if not target_user:
        raise HTTPException(status_code=404, detail="User not found.")

    target_company_id = company_id if (company_id is not None and company_id >= 0) else (target_user.company_id or 0)
    _check_user_override_authority(current_user, target_user, target_company_id, reg_db, action_name="reset")

    q = reg_db.query(models.UserPermissionOverride).filter(
        models.UserPermissionOverride.user_id == target_user.id
    )
    if not clear_all:
        q = q.filter(models.UserPermissionOverride.company_id.in_([0, target_company_id]))
    deleted_count = q.delete(synchronize_session=False)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="RESET_USER_PERMISSIONS",
        entity_type="user",
        entity_id=str(target_user.id),
        company_id=target_company_id or target_user.company_id,
        organisation_id=target_user.organization_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"target_username": target_user.username, "company_id": target_company_id, "cleared": deleted_count}
    )

    invalidate_permissions_cache(user_id=target_user.id)
    return {"status": "success", "user_id": target_user.id, "cleared_overrides": deleted_count}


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
    _check_role_admin_authority(current_user, role, reg_db, "view permissions for")
    
    is_system_role = (
        (getattr(role, "scope", "") or "").lower() == "system" or
        getattr(role, "is_system_role", False) or
        (role.name or "").lower() in ("superadmin", "super_admin") or
        (role.code or "").lower() in ("superadmin", "super_admin") or
        role.id == 1
    )
    if is_system_role:
        r_perms = reg_db.query(models.Permission).all()
    else:
        r_perms = (
            reg_db.query(models.Permission)
            .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)
            .filter(models.RolePermission.role_id == role.id)
            .all()
        )
        # Default permissions for company roles exclude verification unless explicitly granted by authorized administrator
        pass

    # Hierarchical delegation: non-system users can view only permissions they themselves possess
    if not RBACService.is_system_admin_user(reg_db, current_user):
        grantable_ids = RBACService.get_user_grantable_permission_ids(reg_db, current_user, current_user.company_id)
        r_perms = [p for p in r_perms if p.id in grantable_ids]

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
    _check_role_admin_authority(current_user, role, reg_db, "view")
    
    is_system_role = (
        (getattr(role, "scope", "") or "").lower() == "system" or
        getattr(role, "is_system_role", False) or
        (role.name or "").lower() in ("superadmin", "super_admin") or
        (role.code or "").lower() in ("superadmin", "super_admin") or
        role.id == 1
    )
    if is_system_role:
        r_perms = reg_db.query(models.Permission).all()
    else:
        r_perms = (
            reg_db.query(models.Permission)
            .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)
            .filter(models.RolePermission.role_id == role.id)
            .all()
        )
        if (getattr(role, "scope", "") or "").lower() == "company":
            r_perms = [
                p for p in r_perms
                if not (
                    (p.permission_code or "").lower() in ("system.verification.manage", "verification_management.view") or
                    (p.permission_code or "").lower().startswith("governance.verification") or
                    (p.permission_code or "").lower().startswith("governance.requests")
                )
            ]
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
    tier, _ = _get_user_role_permission_tier(current_user, reg_db)
    if role_update.scope is not None and not role.is_system_role:
        new_scope = role_update.scope.lower()
        if new_scope in ("readonly", "read_only"):
            new_scope = "read_only"
        elif new_scope in ("organization", "organisation"):
            new_scope = "organisation"

        if tier == "organisation" and new_scope not in ("company", "read_only"):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Organization administrators cannot elevate roles to System Level or Organization Level."
            )
        role.scope = new_scope
        if role.scope == "system":
            role.organisation_id = None
            role.company_id = None
        elif role.scope == "organisation":
            role.company_id = None
        elif role.scope == "company":
            # Strip Verification Management and Governance & Verification for company roles
            reg_db.query(models.RolePermission).filter(
                models.RolePermission.role_id == role.id,
                models.RolePermission.permission_id.in_(
                    reg_db.query(models.Permission.id).filter(
                        (models.Permission.permission_code.like('%verification%')) |
                        (models.Permission.permission_code.like('%governance%'))
                    )
                )
            ).delete(synchronize_session=False)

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
            selected_comps = reg_db.query(models.Company).filter(
                models.Company.id.in_(effective_company_ids)
            ).all()
            invalid_comp = next(
                (
                    tc for tc in selected_comps
                    if (tc.organization_id or getattr(tc, "organisation_id", None)) != role.organisation_id
                ),
                None,
            )
            if invalid_comp:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=f"Cannot select company '{invalid_comp.name}' (ID {invalid_comp.id}) because it does not belong to the selected organisation."
                )
        role.company_id = effective_company_ids[0] if effective_company_ids else None

    role.updated_at = datetime.datetime.now(datetime.timezone.utc)

    # Update permissions if explicitly supplied
    if role_update.permission_ids is not None:
        reg_db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).delete(synchronize_session=False)
        valid_perms = reg_db.query(models.Permission).filter(models.Permission.id.in_(role_update.permission_ids)).all()
        rp_list = []
        for p in valid_perms:
            rp = models.RolePermission(
                role_name=role.name,
                role_id=role.id,
                permission_id=p.id
            )
            rp_list.append(rp)
        if rp_list:
            reg_db.bulk_save_objects(rp_list)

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

    invalidate_permissions_cache()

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

    _check_role_admin_authority(current_user, role, reg_db, "delete")

    if role.is_system_role:
        raise HTTPException(status_code=400, detail="Cannot delete built-in system role.")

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
    from services.audit_recycle_service import archive_to_recycle_bin
    role_perms = reg_db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).all()
    archive_to_recycle_bin(
        reg_db,
        entity_type="roles",
        entity_id=role_id,
        parent_record=role,
        children={"role_permissions": role_perms},
        actor=current_user,
        company_id=role.company_id,
        organisation_id=role.organization_id,
        action="DELETE_ROLE",
        summary=f"Deleted Role: {role_name}",
    )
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

    invalidate_permissions_cache()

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

    tier, _ = _get_user_role_permission_tier(current_user, reg_db)
    valid_perms = reg_db.query(models.Permission).filter(models.Permission.id.in_(data.permission_ids)).all()

    # Protected Verification & Governance Permissions
    # By default, Verification Management and Governance & Verification are OFF for Company Level roles until allowed by an authorized administrator
    if (role.scope or "").lower() == "company" and tier not in ("system", "organisation"):
        valid_perms = [
            p for p in valid_perms
            if not (
                (p.permission_code or "").lower() in ("system.verification.manage", "verification_management.view") or
                (p.permission_code or "").lower().startswith("governance.verification") or
                (p.permission_code or "").lower().startswith("governance.requests")
            )
        ]

    PROTECTED_VERIF_PERMS = {
        "system.verification.manage",
        "governance.verification.view",
        "governance.verification.action",
        "governance.requests.decide",
        "verification_management.view",
        "governance_verification.view"
    }

    if tier != "system":
        # Hierarchical Delegation Rule 5: User must have Role Permission management permission
        if not RBACService.has_role_permission_access(reg_db, current_user, current_user.company_id):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access Denied: You do not possess permission to manage Role Permissions."
            )

        sys_perms = [p for p in valid_perms if p.scope == "system"]
        if sys_perms:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Organization administrators cannot assign System Level permissions."
            )

        # Enforce Hierarchical Privilege Ceiling:
        # Caller can delegate permissions they hold, and preserve non-system permissions already assigned on the target role.
        requested_ids = {p.id for p in valid_perms}
        grantable_ids = RBACService.get_user_grantable_permission_ids(reg_db, current_user, current_user.company_id)
        existing_role_perm_ids = {
            row[0] for row in reg_db.query(models.RolePermission.permission_id).filter(
                models.RolePermission.role_id == role.id
            ).all()
        }
        allowed_ids = grantable_ids | existing_role_perm_ids
        unauthorized_ids = requested_ids - allowed_ids
        if unauthorized_ids:
            offending = reg_db.query(models.Permission).filter(models.Permission.id.in_(unauthorized_ids)).all()
            offending_names = [p.permission_code or p.name for p in offending] or list(unauthorized_ids)
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Privilege escalation detected: You cannot grant permissions {offending_names} because you do not hold these permissions yourself."
            )

    reg_db.query(models.RolePermission).filter(models.RolePermission.role_id == role.id).delete(synchronize_session=False)
    rp_list = []
    for p in valid_perms:
        rp = models.RolePermission(
            role_name=role.name,
            role_id=role.id,
            permission_id=p.id
        )
        rp_list.append(rp)
    if rp_list:
        reg_db.bulk_save_objects(rp_list)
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

    invalidate_permissions_cache()

    return {"status": "success", "role_id": role.id, "permission_count": len(valid_perms)}
