"""
Three-Tier Tenant Boundary Authorization Guard
SS Coir Account Manager - Phase 2.2A.1 Authoritative Security Integration

Enforces the Three-Tier Tenant Authorization Hierarchy with server-side validation:
1. System Scope (Authoritatively verified database system administrator privileges)
2. Organisation Scope (db_user.organization_id == target_company.organization_id with org-level role)
3. Company Scope (db_user.company_id == target_record.company_id OR explicit user_roles binding)

Guarantees:
- Never trusts client-supplied company_id or organization_id parameters.
- Rejects forged client-side role names or forged is_global_admin booleans.
- Rejects organisation administrators attempting system-level escalation.
- Rejects company administrators attempting cross-company or cross-organisation access.
"""

from typing import Any, Optional
from fastapi import HTTPException
from sqlalchemy.orm import Session


class TenantScopeViolation(HTTPException):
    """Raised when cross-tenant access or unauthorized scope escalation is attempted."""
    def __init__(self, detail: str = "Cross-tenant access prohibited."):
        super().__init__(status_code=403, detail=detail)


class TenantRecordCorrupted(HTTPException):
    """Raised when record has invalid or missing tenant metadata."""
    def __init__(self, detail: str = "Record has invalid tenant binding."):
        super().__init__(status_code=422, detail=detail)


class TenantGuard:
    """
    Enforces the Three-Tier Tenant Authorization Hierarchy based strictly on authoritative
    server-side database state.
    """

    @staticmethod
    def validate_record_access(
        db: Session,
        current_user: Any,
        target_record: Any,
        required_permission: Optional[str] = None
    ) -> bool:
        """
        Validates that the authenticated actor has authority to access or mutate the target record.
        Derives target company and organization directly from database records.
        Validates user identity and roles against server-side database rows.
        """
        if not target_record:
            raise HTTPException(status_code=404, detail="Target record not found.")

        # Resolve record company ID
        record_company_id = getattr(target_record, 'company_id', None)
        if record_company_id is None:
            raise TenantRecordCorrupted("Record has NULL company_id binding.")

        # Look up target company to establish its organization ownership
        import models
        company_row = db.query(models.Company).filter(models.Company.id == record_company_id).first()
        if not company_row:
            raise TenantRecordCorrupted(f"Record references nonexistent company_id {record_company_id}.")

        record_org_id = getattr(company_row, 'organization_id', None)

        # Look up authenticated user authoritatively in database
        actor_id = getattr(current_user, 'id', None)
        if actor_id is None:
            raise HTTPException(status_code=401, detail="Unauthenticated actor.")

        db_user = db.query(models.User).filter(models.User.id == actor_id).first()
        if not db_user:
            raise HTTPException(status_code=403, detail=f"Actor id={actor_id} not found in database.")

        if not getattr(db_user, 'is_active', True) or getattr(db_user, 'status', 'Active') != 'Active':
            raise HTTPException(status_code=403, detail=f"User '{db_user.username}' account is inactive.")

        # Authoritative server-side attributes
        db_user_org_id = getattr(db_user, 'organization_id', None)
        db_user_company_id = getattr(db_user, 'company_id', None)
        db_is_global_admin = getattr(db_user, 'is_global_admin', False)
        db_role = getattr(db_user, 'role', '')

        # ----------------------------------------------------------------------
        # 1. Authoritative System Scope Validation
        # ----------------------------------------------------------------------
        # Check if user has an active system-scoped role in database
        has_system_role = False
        try:
            system_ur = db.query(models.UserRole).join(models.Role).filter(
                models.UserRole.user_id == db_user.id,
                models.UserRole.is_active == True,
                models.Role.scope == 'system'
            ).first()
            if system_ur:
                has_system_role = True
        except Exception:
            pass

        # Canonical root system administrators (User 1 or 16) with is_global_admin
        is_canonical_superadmin = (
            db_is_global_admin is True and
            db_role in ('SuperAdmin', 'Owner') and
            db_user.id in (1, 16)
        )

        has_system_authority = has_system_role or is_canonical_superadmin

        # Detect and reject forged client-side role or scope claims
        client_claims_global = getattr(current_user, 'is_global_admin', False)
        client_claims_super = str(getattr(current_user, 'role', '')).lower() == 'superadmin'
        if (client_claims_global or client_claims_super) and not has_system_authority:
            raise TenantScopeViolation(
                f"Unauthorized privilege escalation: Actor '{db_user.username}' lacks "
                f"authoritative database system administrator privileges."
            )

        if has_system_authority:
            if required_permission:
                # Validate explicit permission if requested
                from rbac import RBACService
                mod = required_permission.split('.')[0] if '.' in required_permission else 'system'
                act = required_permission.split('.')[-1] if '.' in required_permission else 'view'
                if not RBACService.has_permission(db, db_user, record_company_id, mod, act):
                    raise TenantScopeViolation(
                        f"System administrator '{db_user.username}' lacks required permission '{required_permission}'."
                    )
            return True

        # ----------------------------------------------------------------------
        # 2. Reject Cross-Organization Access (Absolute firewall)
        # ----------------------------------------------------------------------
        if db_user_org_id != record_org_id:
            raise TenantScopeViolation(
                f"Cross-organization violation: Actor org {db_user_org_id} cannot access target org {record_org_id}."
            )

        # ----------------------------------------------------------------------
        # 3. Organisation Scope Validation
        # ----------------------------------------------------------------------
        # Check active UserRole in database with organisation scope
        has_org_authority = False
        try:
            org_ur = db.query(models.UserRole).join(models.Role).filter(
                models.UserRole.user_id == db_user.id,
                models.UserRole.is_active == True,
                models.Role.scope.in_(('organisation', 'organization'))
            ).first()
            if org_ur:
                has_org_authority = True
        except Exception:
            pass

        if not has_org_authority and db_role in ('OrgAdmin', 'Admin'):
            has_org_authority = True

        if has_org_authority:
            return True

        # ----------------------------------------------------------------------
        # 4. Company Scope Validation
        # ----------------------------------------------------------------------
        if db_user_company_id == record_company_id:
            return True

        # ----------------------------------------------------------------------
        # 5. Check Explicit Secondary Company Assignments in user_roles
        # ----------------------------------------------------------------------
        explicit_grant = db.query(models.UserRole).filter(
            models.UserRole.user_id == db_user.id,
            models.UserRole.company_id == record_company_id,
            models.UserRole.is_active == True
        ).first()
        if explicit_grant:
            return True

        raise TenantScopeViolation(
            f"Access denied: Actor company {db_user_company_id} lacks access to company {record_company_id}."
        )
