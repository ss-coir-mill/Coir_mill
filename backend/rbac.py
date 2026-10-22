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
        """
        user = registry_db.query(models.User).filter(models.User.id == user_id).first()
        if user and (user.is_global_admin or user.role == "SuperAdmin"):
            all_perms = registry_db.query(models.Permission).all()
            if all_perms:
                return {f"{p.module}:{p.action}" for p in all_perms}
            # Fallback if permissions table is unseeded in a test bed
            return {"*:*"}

        # 1. Global / SuperAdmin / OrgAdmin Status
        if user and (user.is_global_admin or user.role in ("SuperAdmin", "OrgAdmin")):
            all_perms = registry_db.query(models.Permission).all()
            if all_perms:
                return {f"{p.module}:{p.action}" for p in all_perms}
            # Fallback if permissions table is unseeded in a test bed
            return {"*:*"}

        # 2. Check Company Membership & Assigned Role
        ucp = registry_db.query(models.UserCompanyPermission).filter(
            models.UserCompanyPermission.company_id == company_id,
            models.UserCompanyPermission.user_id == user_id
        ).first()

        assigned_role_name = None
        assigned_role_id = None

        if ucp and ucp.role_id:
            assigned_role_id = ucp.role_id
            role_obj = registry_db.query(models.Role).filter(models.Role.id == ucp.role_id).first()
            if role_obj:
                assigned_role_name = role_obj.name

        if not assigned_role_name:
            if user and (user.company_id == company_id or user.company_id is None):
                assigned_role_name = user.role

        if not assigned_role_name:
            return set()

        if assigned_role_name in ("CompanyAdmin", "Admin", "Manager"):
            perms = registry_db.query(models.Permission).filter(models.Permission.module != "organisation").all()
            if perms:
                return {f"{p.module}:{p.action}" for p in perms}
            return {"*:*"}

        # 3. Retrieve Base Permissions from Assigned Role
        role_perms_query = registry_db.query(models.Permission).join(
            models.RolePermission, models.RolePermission.permission_id == models.Permission.id
        )
        if assigned_role_id:
            role_perms = role_perms_query.filter(
                (models.RolePermission.role_id == assigned_role_id) |
                (models.RolePermission.role_name == assigned_role_name)
            ).all()
        else:
            role_perms = role_perms_query.filter(
                models.RolePermission.role_name == assigned_role_name
            ).all()

        return {f"{p.module}:{p.action}" for p in role_perms}

    @classmethod
    def has_permission(
        cls,
        registry_db: Session,
        user: models.User,
        company_id: int,
        module: str,
        action: str
    ) -> bool:
        """Deny-by-default permission verification for a single action."""
        # 1. Global / Super Admin / Org Admin
        if user.is_global_admin or user.role in ("SuperAdmin", "OrgAdmin"):
            return True

        # Check effective permissions for this user and company
        effective = cls.get_user_effective_permissions(registry_db, user.id, company_id)
        key = f"{module.lower()}:{action.lower()}"
        return key in effective or "*:*" in effective


def require_permission(module: str, action: str) -> Callable:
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
            action=action
        )
        if not is_allowed:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Access Denied: Requires '{action}' permission on module '{module}' for company '{company.name}'."
            )
        return current_user

    return permission_checker
