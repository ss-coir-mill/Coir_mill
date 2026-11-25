"""
Verification Access Control Service (SSMS)
===========================================
Authoritative Centralized Access Control Resolver for:
1. Verification Management (Settings & Config -> System -> Verification Management)
2. Governance & Verification (Dashboard / Daily Operations)

Access Control Model (Section 5):
---------------------------------
| User Category                                         | Verification Management | Governance & Verification |
|-------------------------------------------------------|-------------------------|---------------------------|
| System-level user                                     | Default access          | Default access            |
| Organisation-level user with System-granted Role Perm | Allowed                 | Allowed                   |
| Organisation-level user without permission            | Denied                  | Denied (unless verifier)  |
| Company-level user without assignment                 | Denied                  | Denied                    |
| Company-level user assigned as verifier               | Denied                  | Assigned-scope access     |
| Other user assigned as verifier                       | Denied                  | Assigned-scope access     |
| User with expired/revoked assignments and no other    | Denied                  | Denied                    |
"""

import json
import datetime
from typing import Dict, Any, List, Optional, Set, Tuple
from fastapi import HTTPException, status, Depends
from sqlalchemy.orm import Session
from sqlalchemy import text

import models
from rbac import RBACService
from services.policy_resolver import VerificationPolicyResolver, TABLE_MAPPINGS, TABLE_ALIASES_MAP, get_table_aliases


class VerificationAccessService:
    # Canonical permission keys
    PERM_VERIFICATION_MANAGE = "system.verification.manage"
    PERM_GOVERNANCE_VIEW = "governance.verification.view"
    
    # Aliases
    PERM_VERIFICATION_MANAGE_ALIASES = {
        "system.verification.manage",
        "verification_management.view",
        "system.verification:manage",
        "system:manage"
    }
    PERM_GOVERNANCE_VIEW_ALIASES = {
        "governance.verification.view",
        "governance_verification.view",
        "governance.verification:view",
        "governance:view"
    }

    @classmethod
    def is_user_active(cls, user: Optional[models.User]) -> bool:
        if not user:
            return False
        if getattr(user, "is_active", True) is False:
            return False
        st = str(getattr(user, "status", "Active") or "Active").upper()
        return st in ("ACTIVE", "APPROVED")

    @classmethod
    def is_user_system_level(cls, reg_db: Session, user: models.User) -> bool:
        """Determines if the authenticated user possesses true backend System-level authority."""
        if not cls.is_user_active(user):
            return False
        
        # Check canonical RBAC system admin
        if RBACService.is_system_admin_user(reg_db, user):
            return True

        # Check explicit system-scoped UserRole in DB
        try:
            active_urs = reg_db.query(models.UserRole).filter(
                models.UserRole.user_id == user.id,
                (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
            ).all()
            for ur in active_urs:
                if ur.role_id:
                    role_obj = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
                    if role_obj and (getattr(role_obj, "scope", "") or "").lower().strip() == "system":
                        return True
        except Exception:
            pass

        return False

    @classmethod
    def is_user_organisation_level(cls, reg_db: Session, user: models.User) -> Tuple[bool, Set[int]]:
        """Determines if the user possesses Organisation-level role or authority and returns authorized org IDs."""
        if not cls.is_user_active(user):
            return False, set()

        org_ids: Set[int] = set()
        user_org = getattr(user, "organization_id", None) or getattr(user, "organisation_id", None)
        if user_org:
            org_ids.add(user_org)

        try:
            active_urs = reg_db.query(models.UserRole).filter(
                models.UserRole.user_id == user.id,
                (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
            ).all()
            for ur in active_urs:
                if ur.organization_id:
                    org_ids.add(ur.organization_id)
                if ur.role_id:
                    r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
                    if r and (getattr(r, "scope", "") or "").lower().strip() in ("organisation", "organization"):
                        cand_org = r.organization_id or getattr(r, "organisation_id", None) or ur.organization_id
                        if cand_org:
                            org_ids.add(cand_org)
                        return True, org_ids
        except Exception:
            pass

        return (len(org_ids) > 0, org_ids)

    @classmethod
    def has_system_granted_role_permission(
        cls,
        reg_db: Session,
        user: models.User,
        target_company_id: Optional[int],
        permission_aliases: Set[str]
    ) -> bool:
        """
        Checks if an Organisation-level role assigned to this user has been granted the specific permission.
        Must be granted by a System-level user onto the role.
        """
        if not cls.is_user_active(user):
            return False

        # If company_id is provided, check effective permissions through RBACService
        if target_company_id:
            effective = RBACService.get_user_effective_permissions(reg_db, user.id, target_company_id)
            for alias in permission_aliases:
                if alias.lower() in effective or alias.replace('.', ':').lower() in effective:
                    return True

        # Query all active UserRoles for this user
        active_urs = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == user.id,
            (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
        ).all()

        role_ids = [ur.role_id for ur in active_urs if ur.role_id]
        if not role_ids:
            return False

        # Check RolePermission mappings
        perms = reg_db.query(models.Permission).filter(
            models.Permission.permission_code.in_(permission_aliases)
        ).all()
        perm_ids = [p.id for p in perms]
        if not perm_ids:
            return False

        has_mapping = reg_db.query(models.RolePermission).filter(
            models.RolePermission.role_id.in_(role_ids),
            models.RolePermission.permission_id.in_(perm_ids)
        ).first()

        return has_mapping is not None

    @classmethod
    def get_user_active_verification_assignments(
        cls,
        db: Session,
        user: models.User,
        target_company_id: Optional[int] = None,
        now: Optional[datetime.datetime] = None
    ) -> List[Dict[str, Any]]:
        """
        Finds all active, valid verification assignments for the user under Verification Policies.
        Filters by:
        1. User must be active
        2. Policy status == 'active'
        3. Within valid period: start_date_time <= now, and (is_infinite or end_date_time >= now)
        4. policy.verification_required == True
        5. Company match if target_company_id specified
        """
        if not cls.is_user_active(user):
            return []

        cur_time = now or datetime.datetime.utcnow()

        # Query verifier links
        query = db.query(models.VerificationPolicy).join(
            models.VerificationPolicyVerifier,
            models.VerificationPolicyVerifier.policy_id == models.VerificationPolicy.id
        ).filter(
            models.VerificationPolicyVerifier.user_id == user.id,
            models.VerificationPolicy.status == "active",
            models.VerificationPolicy.verification_required == True
        )

        if target_company_id:
            query = query.filter(models.VerificationPolicy.company_id == target_company_id)

        policies = query.all()
        valid_assignments = []

        for pol in policies:
            is_valid, reason = VerificationPolicyResolver.evaluate_policy_status(pol, cur_time)
            if not is_valid:
                continue

            # Parse target sections
            sections = []
            if pol.target_sections:
                try:
                    sections = json.loads(pol.target_sections) if isinstance(pol.target_sections, str) else pol.target_sections
                except Exception:
                    sections = [pol.target_sections]
            elif pol.parent_section:
                sections = [pol.parent_section]

            # Parse target processes
            processes = []
            if pol.target_processes:
                try:
                    processes = json.loads(pol.target_processes) if isinstance(pol.target_processes, str) else pol.target_processes
                except Exception:
                    processes = [pol.target_processes]

            valid_assignments.append({
                "policy_id": pol.id,
                "company_id": pol.company_id,
                "organisation_id": pol.organisation_id,
                "scope_level": pol.scope_level,
                "target_module": pol.target_module,
                "target_sections": sections,
                "target_processes": processes,
                "is_infinite": pol.is_infinite,
                "start_date_time": pol.start_date_time.isoformat() if pol.start_date_time else None,
                "end_date_time": pol.end_date_time.isoformat() if pol.end_date_time else None,
            })

        return valid_assignments

    @classmethod
    def resolve_verification_module_access(
        cls,
        db: Session,
        reg_db: Session,
        current_user: models.User,
        company_id: Optional[int] = None
    ) -> Dict[str, Any]:
        """
        Authoritative Central Resolver (Section 7)
        Evaluates exact access matrix:
        - System-level: Default access to both modules.
        - Organisation-level: Access through System-granted Role Permissions (independent).
        - Company-level / Other: Denied Verification Management; Governance & Verification access derived from active assignments.
        """
        # 1. Active Account Status Check
        if not cls.is_user_active(current_user):
            return {
                "can_access_verification_management": False,
                "can_access_governance_verification": False,
                "access_tier": "none",
                "is_system_level": False,
                "is_organisation_level": False,
                "is_assignment_derived": False,
                "accessible_organization_ids": [],
                "accessible_company_ids": [],
                "assigned_sections": [],
                "assigned_processes": [],
                "assigned_tables": [],
                "available_actions": []
            }

        effective_company_id = company_id or getattr(current_user, "company_id", None)

        # 2. Check System-Level Authority
        if cls.is_user_system_level(reg_db, current_user):
            # All tables in TABLE_MAPPINGS
            all_tables = sorted(list(set(TABLE_MAPPINGS.keys())))
            return {
                "can_access_verification_management": True,
                "can_access_governance_verification": True,
                "access_tier": "system",
                "is_system_level": True,
                "is_organisation_level": False,
                "is_assignment_derived": False,
                "accessible_organization_ids": [],  # Empty signifies global access to all
                "accessible_company_ids": [],       # Empty signifies global access to all
                "assigned_sections": [],            # All sections permitted
                "assigned_processes": [],           # All processes permitted
                "assigned_tables": all_tables,
                "available_actions": ["configure_policy", "verify", "reject", "request_unlock", "approve_unlock", "seal_legacy"]
            }

        # 3. Check Role-Based and Organisation/Company Permissions
        is_org, org_ids = cls.is_user_organisation_level(reg_db, current_user)

        # Check role permission for Verification Management
        can_manage = (
            cls.has_system_granted_role_permission(reg_db, current_user, effective_company_id, cls.PERM_VERIFICATION_MANAGE_ALIASES) or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "system.verification.manage", "manage") or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "system.verification", "manage") or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "system", "manage") or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "settings", "manage")
        )

        # Check role permission for Governance & Verification
        can_gov = (
            cls.has_system_granted_role_permission(reg_db, current_user, effective_company_id, cls.PERM_GOVERNANCE_VIEW_ALIASES) or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "governance.verification.view", "view") or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "governance.verification", "view") or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "governance.verification.action", "verify") or
            RBACService.has_permission(reg_db, current_user, effective_company_id, "governance", "view")
        )

        # Check if user also has active verification assignments in policies
        assignments = cls.get_user_active_verification_assignments(db, current_user, effective_company_id)
        if assignments:
            # User is assigned to verification authority: automatically ensure Role Permissions are ON in DB
            cls.auto_enable_verifier_role_permissions(db, reg_db, [current_user.id], effective_company_id)
            can_gov = True

        assigned_sections = set()
        assigned_processes = set()
        assigned_tables = set()

        for a in assignments:
            assigned_sections.update(a.get("target_sections", []))
            assigned_processes.update(a.get("target_processes", []))

        # Map sections and processes to database tables
        for tbl, info in TABLE_MAPPINGS.items():
            if info.get("section") in assigned_sections or info.get("default_process") in assigned_processes:
                assigned_tables.add(tbl)
                for alias in TABLE_ALIASES_MAP.get(tbl, []):
                    assigned_tables.add(alias)

        # If user has role permission for governance, grant access to all tables in their scope
        if can_gov:
            for tbl in TABLE_MAPPINGS.keys():
                assigned_tables.add(tbl)
        elif len(assignments) > 0:
            # Derived via assignment
            can_gov = True

        tier = "organisation" if is_org else ("company" if (can_manage or can_gov) else "none")

        return {
            "can_access_verification_management": can_manage,
            "can_access_governance_verification": can_gov,
            "access_tier": tier,
            "is_system_level": False,
            "is_organisation_level": is_org,
            "is_assignment_derived": (not can_gov and len(assignments) > 0),
            "accessible_organization_ids": list(org_ids) if is_org else [],
            "accessible_company_ids": [effective_company_id] if effective_company_id else [],
            "assigned_sections": sorted(list(assigned_sections)),
            "assigned_processes": sorted(list(assigned_processes)),
            "assigned_tables": sorted(list(assigned_tables)),
            "available_actions": (["configure_policy"] if can_manage else []) + (["verify", "reject"] if can_gov else [])
        }

    @classmethod
    def require_verification_management_access(
        cls,
        db: Session,
        reg_db: Session,
        current_user: models.User,
        company_id: Optional[int] = None
    ) -> Dict[str, Any]:
        """
        FastAPI authorization guard:
        Ensures user has explicit authority to access Verification Management (Configuration).
        Raises HTTP 403 Forbidden on failure.
        """
        access = cls.resolve_verification_module_access(db, reg_db, current_user, company_id)
        if not access["can_access_verification_management"]:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access denied: Verification Management requires System-level authority or a System-granted Role Permission."
            )
        return access

    @classmethod
    def require_governance_verification_access(
        cls,
        db: Session,
        reg_db: Session,
        current_user: models.User,
        company_id: Optional[int] = None
    ) -> Dict[str, Any]:
        """
        FastAPI authorization guard:
        Ensures user has authority to access Governance & Verification.
        Raises HTTP 403 Forbidden on failure.
        """
        access = cls.resolve_verification_module_access(db, reg_db, current_user, company_id)
        if not access["can_access_governance_verification"]:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access denied: Governance & Verification requires an active verification assignment or authorized role permission."
            )
        return access

    @classmethod
    def filter_governance_data_by_assigned_scope(
        cls,
        items: List[Dict[str, Any]],
        access_info: Dict[str, Any],
        table_key: str = "target_table"
    ) -> List[Dict[str, Any]]:
        """
        Filters ledger, requests, grants, or metrics to only include items within the user's assigned scope.
        If system level or full organisation scope, returns all items.
        """
        if access_info.get("access_tier") in ("system", "organisation", "company") and not access_info.get("is_assignment_derived"):
            return items

        assigned_tables = set(access_info.get("assigned_tables", []))
        filtered = []
        for item in items:
            tbl = str(item.get(table_key) or "").lower().strip()
            aliases = get_table_aliases(tbl)
            if any(a in assigned_tables for a in aliases):
                filtered.append(item)
        return filtered

    @classmethod
    def can_user_act_on_table(
        cls,
        access_info: Dict[str, Any],
        target_table: str
    ) -> bool:
        """
        Validates whether user is authorized to perform verify/reject on the specified table.
        """
        if not access_info.get("can_access_governance_verification"):
            return False
        if access_info.get("access_tier") == "system":
            return True
        if access_info.get("access_tier") == "organisation" and not access_info.get("is_assignment_derived"):
            return True

        assigned_tables = set(access_info.get("assigned_tables", []))
        aliases = get_table_aliases(target_table)
        return any(a in assigned_tables for a in aliases)

    @classmethod
    def auto_enable_verifier_role_permissions(
        cls,
        db: Session,
        reg_db: Optional[Session],
        user_ids: List[int],
        company_id: Optional[int] = None
    ) -> None:
        """
        When a user is assigned to verification authority, automatically turn ON
        the Role Permission for that user in Governance & Verification:
        - governance.verification.view
        - governance.verification.action
        This persists into the database (role_permissions table) so that in RolePermissionScreen
        and everywhere else, the permissions are visibly and authoritatively active.
        """
        if not user_ids:
            return

        sessions = [db]
        if reg_db and reg_db is not db:
            sessions.append(reg_db)

        target_perm_codes = [
            "governance.verification.view",
            "governance.verification.action",
            "governance.verification"
        ]

        for s in sessions:
            try:
                # Find the permission objects
                perms = s.query(models.Permission).filter(
                    models.Permission.permission_code.in_(target_perm_codes)
                ).all()
                if not perms:
                    perms = s.query(models.Permission).filter(
                        models.Permission.module == "system",
                        models.Permission.action.in_(["view", "verify"]),
                        models.Permission.name.ilike("%verification%")
                    ).all()

                if not perms:
                    continue

                for uid in user_ids:
                    u = s.query(models.User).filter(models.User.id == uid).first()
                    if not u:
                        continue

                    # Collect roles for this user
                    role_ids = set()
                    user_roles = s.query(models.UserRole).filter(models.UserRole.user_id == uid).all()
                    for ur in user_roles:
                        if ur.role_id:
                            role_ids.add(ur.role_id)

                    # Also check by user.role name/code
                    if getattr(u, "role", None):
                        matching_roles = s.query(models.Role).filter(
                            (models.Role.name.ilike(u.role)) | (models.Role.code.ilike(u.role))
                        ).all()
                        for r in matching_roles:
                            role_ids.add(r.id)

                    # If still no roles found, try to map to standard role or default role
                    if not role_ids:
                        default_role = s.query(models.Role).filter(
                            models.Role.name.ilike(u.role or "User")
                        ).first()
                        if default_role:
                            role_ids.add(default_role.id)

                    # For each role, ensure role_permissions has the governance verification permissions
                    for rid in role_ids:
                        role_obj = s.query(models.Role).filter(models.Role.id == rid).first()
                        role_name_val = role_obj.name if role_obj else getattr(u, "role", "Custom")

                        for p in perms:
                            existing_rp = s.query(models.RolePermission).filter(
                                models.RolePermission.role_id == rid,
                                models.RolePermission.permission_id == p.id
                            ).first()
                            if not existing_rp:
                                new_rp = models.RolePermission(
                                    role_id=rid,
                                    role_name=role_name_val,
                                    permission_id=p.id
                                )
                                s.add(new_rp)

                s.commit()
            except Exception:
                try:
                    s.rollback()
                except Exception:
                    pass

        # Invalidate RBAC cache so effective permissions update instantly
        try:
            from rbac import _PERMISSIONS_CACHE, _CACHE_LOCK
            with _CACHE_LOCK:
                _PERMISSIONS_CACHE.clear()
        except Exception:
            pass

