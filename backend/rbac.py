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
        """
        user = registry_db.query(models.User).filter(models.User.id == user_id).first()
        target_company = registry_db.query(models.Company).filter(models.Company.id == company_id).first()

        # 1. System-Level Role / SuperAdmin / Global Admin: unrestricted cross-organization access
        if user and (user.is_global_admin or user.role == "SuperAdmin"):
            all_perms = registry_db.query(models.Permission).all()
            if all_perms:
                return {f"{p.module}:{p.action}" for p in all_perms}
            return {"*:*"}

        # 2. Organisation-Level Role / OrgAdmin: restricted strictly to companies within their organization
        if user and user.role == "OrgAdmin":
            if not target_company:
                return set()
            user_comp = registry_db.query(models.Company).filter(models.Company.id == user.company_id).first() if user.company_id else None
            user_org_id = user_comp.organisation_id if user_comp else None
            if not user_org_id:
                ucp_org = (
                    registry_db.query(models.Company.organisation_id)
                    .join(models.UserCompanyPermission, models.UserCompanyPermission.company_id == models.Company.id)
                    .filter(models.UserCompanyPermission.user_id == user.id)
                    .first()
                )
                if ucp_org:
                    user_org_id = ucp_org[0]

            if user_org_id and user_org_id == target_company.organisation_id:
                all_perms = registry_db.query(models.Permission).all()
                if all_perms:
                    return {f"{p.module}:{p.action}" for p in all_perms}
                return {"*:*"}
            # Cross-organization access denied for OrgAdmin
            return set()

        # 3. Check Company Membership & Assigned Role (evaluating canonical UserRole)
        now = datetime.datetime.now(datetime.timezone.utc)
        ur = registry_db.query(models.UserRole).filter(
            models.UserRole.company_id == company_id,
            models.UserRole.user_id == user_id,
            models.UserRole.is_active == True,
            models.UserRole.start_date <= now,
            (models.UserRole.end_date.is_(None) | (models.UserRole.end_date >= now))
        ).first()

        assigned_role_name = None
        assigned_role_id = ur.role_id if (ur and ur.role_id) else None
        assigned_role_scope = None

        if assigned_role_id:
            role_obj = registry_db.query(models.Role).filter(models.Role.id == assigned_role_id).first()
            if role_obj:
                assigned_role_name = role_obj.name
                assigned_role_scope = role_obj.scope

                # Enforce Company-Level and Organisation-Level Scope Boundaries
                if assigned_role_scope == "company":
                    if role_obj.company_id and role_obj.company_id != company_id:
                        # Role not authorized for this specific company
                        return set()
                elif assigned_role_scope == "organisation":
                    target_org = target_company.organization_id if target_company else getattr(target_company, "organisation_id", None)
                    role_org = role_obj.organization_id if role_obj.organization_id else getattr(role_obj, "organisation_id", None)
                    if target_org and role_org and target_org != role_org:
                        # Role belongs to a different organisation
                        return set()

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

        # 4. Retrieve Base Permissions from Assigned Role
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
        # 1. Global / Super Admin (System-Level)
        if user.is_global_admin or user.role == "SuperAdmin":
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
