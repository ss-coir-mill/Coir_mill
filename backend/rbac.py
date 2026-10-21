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

        # 1. Check Organisation Admin Status
        company = registry_db.query(models.Company).filter(models.Company.id == company_id).first()
        if company and company.organisation_id:
            org_member = registry_db.query(models.OrganisationUser).filter(
                models.OrganisationUser.organisation_id == company.organisation_id,
                models.OrganisationUser.user_id == user_id,
                models.OrganisationUser.role == "OrgAdmin"
            ).first()
            if org_member:
                all_perms = registry_db.query(models.Permission).all()
                if all_perms:
                    return {f"{p.module}:{p.action}" for p in all_perms}
                return {"*:*"}

        # 2. Check Company Membership
        cu = registry_db.query(models.CompanyUser).filter(
            models.CompanyUser.company_id == company_id,
            models.CompanyUser.user_id == user_id
        ).first()

        if not cu:
            return set()

        role_name = cu.role
        if role_name in ("CompanyAdmin", "Admin", "Manager"):
            perms = registry_db.query(models.Permission).filter(models.Permission.module != "organisation").all()
            if perms:
                return {f"{p.module}:{p.action}" for p in perms}
            return {"*:*"}

        # 3. Retrieve Base Permissions from Role (by role_id with fallback to role_name)
        if cu.role_id:
            role_perms = registry_db.query(models.Permission).join(
                models.RolePermission, models.RolePermission.permission_id == models.Permission.id
            ).filter(models.RolePermission.role_id == cu.role_id).all()
        else:
            role_perms = registry_db.query(models.Permission).join(
                models.RolePermission, models.RolePermission.permission_id == models.Permission.id
            ).filter(models.RolePermission.role_name == role_name).all()

        effective: Set[str] = {f"{p.module}:{p.action}" for p in role_perms}

        # 4. Apply User-Specific Overrides
        overrides = registry_db.query(models.UserCompanyPermission, models.Permission).join(
            models.Permission, models.UserCompanyPermission.permission_id == models.Permission.id
        ).filter(
            models.UserCompanyPermission.company_id == company_id,
            models.UserCompanyPermission.user_id == user_id
        ).all()

        for ucp, perm in overrides:
            key = f"{perm.module}:{perm.action}"
            if ucp.is_granted:
                effective.add(key)
            else:
                effective.discard(key)

        return effective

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
        # 1. Global / Super Admin
        if user.is_global_admin or user.role == "SuperAdmin":
            return True

        # 2. Check Company Membership
        cu = registry_db.query(models.CompanyUser).filter(
            models.CompanyUser.company_id == company_id,
            models.CompanyUser.user_id == user.id
        ).first()

        # 3. Check Org Admin if not direct member
        if not cu:
            company = registry_db.query(models.Company).filter(models.Company.id == company_id).first()
            if company and company.organisation_id:
                org_member = registry_db.query(models.OrganisationUser).filter(
                    models.OrganisationUser.organisation_id == company.organisation_id,
                    models.OrganisationUser.user_id == user.id,
                    models.OrganisationUser.role == "OrgAdmin"
                ).first()
                if org_member:
                    return True
            return False

        # 4. Administrative Company Roles have full company module access
        if cu.role in ("CompanyAdmin", "Admin", "Manager"):
            if module != "organisation":
                return True

        # 5. Check Explicit User Overrides
        override = registry_db.query(models.UserCompanyPermission).join(
            models.Permission, models.UserCompanyPermission.permission_id == models.Permission.id
        ).filter(
            models.UserCompanyPermission.company_id == company_id,
            models.UserCompanyPermission.user_id == user.id,
            models.Permission.module == module,
            models.Permission.action == action
        ).first()
        if override:
            return override.is_granted

        # 6. Check Role Permission Mappings
        rp = registry_db.query(models.RolePermission).join(
            models.Permission, models.RolePermission.permission_id == models.Permission.id
        ).filter(
            models.RolePermission.role_name == cu.role,
            models.Permission.module == module,
            models.Permission.action == action
        ).first()
        if rp:
            return True

        # Check in effective set as fallback
        key = f"{module.lower()}:{action.lower()}"
        effective = cls.get_user_effective_permissions(registry_db, user.id, company_id)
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
