import datetime
from typing import Optional, List, Set, Callable
from fastapi import Depends, HTTPException, status
from sqlalchemy.orm import Session
import models
import auth
from tenant_db_manager import get_registry_db, get_current_company

class RBACService:
    @staticmethod
    def get_user_effective_permissions(
        registry_db: Session,
        user_id: int,
        company_id: int
    ) -> Set[str]:
        """
        Calculates the complete set of effective 'module:action' permissions
        for a user within a specific company.
        Resolves via: Authenticated User -> Active Assignment -> Assigned Role -> Role Permissions.
        Deny-by-default: missing role, revoked assignment, or empty permissions return empty set.
        """
        user = registry_db.query(models.User).filter(models.User.id == user_id).first()
        if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
            return set()

        # 1. System SuperAdmin check: If user has explicitly verified SuperAdmin role/privilege
        is_super_admin_user = bool(
            (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin")) or
            (user.role == "SuperAdmin" and (getattr(user, "is_global_admin", False) or user.id in (1, 16)))
        )
        if is_super_admin_user:
            all_perms = registry_db.query(models.Permission).all()
            if all_perms:
                effective_set = set()
                for p in all_perms:
                    effective_set.add(f"{p.module.lower()}:{p.action.lower()}")
                    if p.permission_code:
                        code = p.permission_code.lower()
                        effective_set.add(code)
                        effective_set.add(code.replace('.', ':'))
                    if p.page_name:
                        clean_page = p.page_name.lower().replace(' ', '_')
                        effective_set.add(f"{p.module.lower()}.{clean_page}:{p.action.lower()}")
                        effective_set.add(f"{p.module.lower()}.{clean_page}.{p.action.lower()}")
                return effective_set
            return {"*:*"}

        target_company = registry_db.query(models.Company).filter(models.Company.id == company_id).first()
        if not target_company or not getattr(target_company, "is_active", True) or getattr(target_company, "status", "Active") not in ("Active", None):
            return set()

        now = datetime.datetime.now(datetime.timezone.utc)
        # Add 1-day timezone tolerance between server UTC and client local time (e.g. IST +05:30)
        time_buffer = datetime.timedelta(days=1)
        active_cond = (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")

        # 2. Check canonical UserRole assignment for this company
        ur = registry_db.query(models.UserRole).filter(
            models.UserRole.company_id == company_id,
            models.UserRole.user_id == user_id,
            active_cond,
            (models.UserRole.start_date.is_(None) | (models.UserRole.start_date <= now + time_buffer)),
            (models.UserRole.end_date.is_(None) | (models.UserRole.end_date >= now - time_buffer))
        ).first()

        assigned_role_id = ur.role_id if (ur and ur.role_id) else None

        # 3. Check organisation-scoped assignment if no direct company role
        if not assigned_role_id:
            target_org = (target_company.organization_id or getattr(target_company, "organisation_id", None)) if target_company else None
            if target_org:
                org_ur = registry_db.query(models.UserRole).filter(
                    models.UserRole.user_id == user_id,
                    active_cond,
                    (models.UserRole.start_date.is_(None) | (models.UserRole.start_date <= now + time_buffer)),
                    (models.UserRole.end_date.is_(None) | (models.UserRole.end_date >= now - time_buffer))
                ).all()
                for our in org_ur:
                    if our.role_id:
                        r_candidate = registry_db.query(models.Role).filter(models.Role.id == our.role_id).first()
                        if r_candidate and r_candidate.scope in ("organisation", "organization"):
                            cand_org = r_candidate.organization_id or getattr(r_candidate, "organisation_id", None) or our.organization_id
                            if cand_org and cand_org == target_org:
                                assigned_role_id = r_candidate.id
                                break
                        elif r_candidate and r_candidate.scope == "system":
                            assigned_role_id = r_candidate.id
                            break

        # Deny-by-default: If no valid role assignment exists, grant zero permissions
        if not assigned_role_id:
            return set()

        role_obj = registry_db.query(models.Role).filter(models.Role.id == assigned_role_id).first()
        if not role_obj or not getattr(role_obj, "is_active", True) or getattr(role_obj, "status", "Active") != "Active":
            return set()

        # Enforce Company-Level and Organisation-Level Scope Boundaries
        assigned_role_scope = getattr(role_obj, "scope", "company")
        if assigned_role_scope == "company":
            # Strict Company-Level Isolation: Role must be assigned directly to this company
            if ur and ur.company_id and ur.company_id != company_id:
                return set()
        elif assigned_role_scope in ("organisation", "organization"):
            target_org = (target_company.organization_id or getattr(target_company, "organisation_id", None)) if target_company else None
            role_org = role_obj.organization_id or getattr(role_obj, "organisation_id", None)
            if not target_org:
                return set()
            # If the role is specifically bound to an organization, it must match target_org
            if role_org and role_org != target_org:
                return set()
            # If role has no explicit org binding, verify assignment was scoped to target_org
            if not role_org:
                user_has_org = registry_db.query(models.UserRole).filter(
                    models.UserRole.user_id == user_id,
                    models.UserRole.organization_id == target_org,
                    models.UserRole.role_id == role_obj.id,
                    active_cond
                ).first()
                if not user_has_org:
                    return set()

        # Retrieve permissions configured in database for this role
        role_perms = registry_db.query(models.Permission).join(
            models.RolePermission, models.RolePermission.permission_id == models.Permission.id
        ).filter(
            models.RolePermission.role_id == role_obj.id
        ).all()

        if not role_perms:
            return set()

        effective_set = set()
        for p in role_perms:
            effective_set.add(f"{p.module.lower()}:{p.action.lower()}")
            if p.permission_code:
                code = p.permission_code.lower()
                effective_set.add(code)
                effective_set.add(code.replace('.', ':'))
            if p.page_name:
                clean_page = p.page_name.lower().replace(' ', '_')
                effective_set.add(f"{p.module.lower()}.{clean_page}:{p.action.lower()}")
                effective_set.add(f"{p.module.lower()}.{clean_page}.{p.action.lower()}")
        return effective_set

    @classmethod
    def is_read_only_user(
        cls,
        registry_db: Session,
        user: models.User,
        company_id: Optional[int] = None
    ) -> bool:
        """Determines if the user's role designation is strictly Read Only."""
        if not user:
            return False
        user_role_str = (getattr(user, "role", "") or "").lower().replace("_", "").replace(" ", "")
        if user_role_str in ("readonly", "viewer"):
            return True

        query = registry_db.query(models.Role).join(
            models.UserRole, models.UserRole.role_id == models.Role.id
        ).filter(
            models.UserRole.user_id == user.id,
            models.UserRole.is_active == True
        )
        if company_id:
            query = query.filter(
                (models.UserRole.company_id == company_id) | (models.UserRole.company_id.is_(None))
            )
        assigned_roles = query.all()
        for r in assigned_roles:
            r_scope = (getattr(r, "scope", "") or "").lower().replace("_", "").replace(" ", "")
            r_code = (getattr(r, "code", "") or "").lower().replace("_", "").replace(" ", "")
            if r_scope == "readonly" or r_code in ("readonly", "viewer"):
                return True
        return False

    @classmethod
    def has_permission(
        cls,
        registry_db: Session,
        user: models.User,
        company_id: int,
        module: str,
        action: Optional[str] = None,
        fallback: Optional[str] = None
    ) -> bool:
        """Deny-by-default permission verification for granular process actions."""
        if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
            return False

        if action is None:
            full_code = module.lower().strip()
            parts = full_code.replace(':', '.').split('.')
            mod = parts[0]
            act = parts[-1] if len(parts) > 1 else ""
        else:
            mod = module.lower().strip()
            act = action.lower().strip()

        # Enforce Read Only strict prohibition: No state-changing mutations permitted under any circumstance
        READ_ONLY_ALLOWED_ACTIONS = {"read", "view", "list", "export", "print", "download", "details_view", "preview"}
        if cls.is_read_only_user(registry_db, user, company_id):
            if act not in READ_ONLY_ALLOWED_ACTIONS:
                return False

        effective = cls.get_user_effective_permissions(registry_db, user.id, company_id)
        if not effective:
            return False

        if "*:*" in effective or "*" in effective:
            # Even with universal wildcard, Read Only users cannot execute mutations
            if cls.is_read_only_user(registry_db, user, company_id) and act not in READ_ONLY_ALLOWED_ACTIONS:
                return False
            return True

        key_colon = f"{mod}:{act}"
        key_dot = f"{mod}.{act}"

        if key_colon in effective or key_dot in effective:
            return True
        if key_dot.replace('.', ':') in effective or key_colon.replace(':', '.') in effective:
            return True
        if f"{mod}:*" in effective or f"{mod}.*" in effective:
            return True

        # Check fallback permission if specified
        if fallback:
            fb = fallback.lower().strip()
            if fb in effective or fb.replace('.', ':') in effective or fb.replace(':', '.') in effective:
                return True

        # Semantic mappings between legacy CRUD and granular operations
        # Read/View compatibility
        if act in ("read", "view", "list"):
            if f"{mod}:read" in effective or f"{mod}:view" in effective or f"{mod}.view" in effective:
                return True
            for perm in effective:
                if perm.startswith(f"{mod}.") and (perm.endswith(".view") or perm.endswith(".read") or perm.endswith(":view")):
                    return True

        # Create compatibility
        if act in ("create", "add"):
            if f"{mod}:create" in effective or f"{mod}.create" in effective:
                return True

        # Update/Edit compatibility
        if act in ("update", "edit", "change"):
            if f"{mod}:update" in effective or f"{mod}.edit" in effective or f"{mod}:edit" in effective:
                return True

        # Delete compatibility
        if act in ("delete", "remove"):
            if f"{mod}:delete" in effective or f"{mod}.delete" in effective:
                return True

        return False


def require_permission(module: str, action: str, fallback: Optional[str] = None) -> Callable:
    """FastAPI dependency factory enforcing granular RBAC per endpoint."""
    def permission_checker(
        current_user: models.User = Depends(auth.get_current_user),
        company: models.Company = Depends(get_current_company),
        reg_db: Session = Depends(get_registry_db)
    ) -> models.User:
        is_allowed = RBACService.has_permission(
            registry_db=reg_db,
            user=current_user,
            company_id=company.id,
            module=module,
            action=action,
            fallback=fallback
        )
        if not is_allowed:
            req_name = f"'{module}.{action}'" if '.' not in module else f"'{module}' action '{action}'"
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Access Denied: Requires {req_name} permission on company '{company.name}'."
            )
        return current_user

    return permission_checker
