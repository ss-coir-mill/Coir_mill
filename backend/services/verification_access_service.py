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

        # If user is system level, they are not strictly organisation tier
        if cls.is_user_system_level(reg_db, user):
            return False, set()

        org_ids: Set[int] = set()
        user_org = getattr(user, "organization_id", None) or getattr(user, "organisation_id", None)
        if user_org:
            org_ids.add(user_org)

        # 1. Check if user's role name or code indicates Org Admin / Owner / CEO / OrgManager
        user_role_str = (getattr(user, "role", "") or "").lower().replace("_", "").replace(" ", "")
        if any(keyword in user_role_str for keyword in ("orgadmin", "organisationadmin", "organizationadmin", "owner", "ceo", "orgmanager")):
            return True, org_ids

        # 2. Check active UserRoles for an explicit organisation-scoped role
        try:
            active_urs = reg_db.query(models.UserRole).filter(
                models.UserRole.user_id == user.id,
                (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
            ).all()
            for ur in active_urs:
                if getattr(ur, "is_org_admin", False):
                    if ur.organization_id:
                        org_ids.add(ur.organization_id)
                    return True, org_ids
                if ur.role_id:
                    r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
                    if r and (getattr(r, "scope", "") or "").lower().strip() in ("organisation", "organization"):
                        cand_org = r.organization_id or getattr(r, "organisation_id", None) or ur.organization_id
                        if cand_org:
                            org_ids.add(cand_org)
                        return True, org_ids
        except Exception:
            pass

        # If user's role is company-scoped or User/Staff/Supervisor, they are NOT organisation level
        return False, org_ids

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

        # Query all active UserRoles for this user
        active_urs = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == user.id,
            (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
        ).all()

        role_ids = [ur.role_id for ur in active_urs if ur.role_id]
        if not role_ids:
            return False

        # Check RolePermission mappings + per-user overrides
        perms = reg_db.query(models.Permission).filter(
            models.Permission.permission_code.in_(permission_aliases)
        ).all()
        perm_ids = {p.id for p in perms}
        if not perm_ids:
            return False

        base_perm_ids = {
            row[0] for row in reg_db.query(models.RolePermission.permission_id).filter(
                models.RolePermission.role_id.in_(role_ids),
                models.RolePermission.permission_id.in_(perm_ids)
            ).all()
        }
        try:
            from rbac import RBACService
            eff_ids = RBACService._apply_user_permission_overrides(reg_db, user.id, 0, base_perm_ids)
            return bool(eff_ids & perm_ids)
        except Exception:
            return bool(base_perm_ids)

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
            query = query.filter(
                (models.VerificationPolicy.company_id == target_company_id) |
                (models.VerificationPolicy.company_id.is_(None))
            )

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

        # Retrieve active verification assignments in policies (Assignment-derived access)
        assignments = cls.get_user_active_verification_assignments(db, current_user, effective_company_id)
        has_active_assignments = len(assignments) > 0

        can_manage = False
        can_gov = False
        is_assignment_derived = False

        if is_org:
            # Organisation Level: independently controlled by System-granted Role Permission
            can_manage = (
                cls.has_system_granted_role_permission(reg_db, current_user, effective_company_id, cls.PERM_VERIFICATION_MANAGE_ALIASES) or
                RBACService.has_permission(reg_db, current_user, effective_company_id, "system.verification.manage", "manage") or
                RBACService.has_permission(reg_db, current_user, effective_company_id, "system.verification", "manage")
            )
            can_gov_role = (
                cls.has_system_granted_role_permission(reg_db, current_user, effective_company_id, cls.PERM_GOVERNANCE_VIEW_ALIASES) or
                RBACService.has_permission(reg_db, current_user, effective_company_id, "governance.verification.view", "view") or
                RBACService.has_permission(reg_db, current_user, effective_company_id, "governance.verification", "view")
            )
            can_gov = can_gov_role or has_active_assignments
            is_assignment_derived = not can_gov_role and has_active_assignments
        else:
            # Company Level:
            # Verification Management: OFF by default, unless explicitly granted in role_permissions by an authorized admin.
            can_manage = cls.has_system_granted_role_permission(
                reg_db, current_user, effective_company_id, cls.PERM_VERIFICATION_MANAGE_ALIASES
            )
            # Governance & Verification: OFF by default. If assigned in Verification Management, access is assignment-derived.
            # Can also be granted via explicit role_permission by an authorized admin.
            can_gov_role = cls.has_system_granted_role_permission(
                reg_db, current_user, effective_company_id, cls.PERM_GOVERNANCE_VIEW_ALIASES
            )
            can_gov = can_gov_role or has_active_assignments
            is_assignment_derived = not can_gov_role and has_active_assignments

        assigned_sections = set()
        assigned_processes = set()
        assigned_tables = set()

        for a in assignments:
            assigned_sections.update(a.get("target_sections", []))
            assigned_processes.update(a.get("target_processes", []))

        # Map sections and processes to database tables
        norm_sections = {str(s).lower().strip() for s in assigned_sections}
        norm_processes = {str(p).lower().strip() for p in assigned_processes}

        for tbl, info in TABLE_MAPPINGS.items():
            sec = str(info.get("section") or "").lower().strip()
            proc = str(info.get("default_process") or "").lower().strip()
            mod = str(info.get("module") or "").lower().strip()
            if sec in norm_sections or mod in norm_sections or proc in norm_processes or any(p in proc for p in norm_processes if p):
                assigned_tables.add(tbl)
                for alias in TABLE_ALIASES_MAP.get(tbl, []):
                    assigned_tables.add(alias)

        # If user has explicit role permission for governance (Org level with granted permission), grant all tables
        if can_gov and not is_assignment_derived:
            for tbl in TABLE_MAPPINGS.keys():
                assigned_tables.add(tbl)

        tier = "organisation" if is_org else ("company" if (can_manage or can_gov) else "none")

        return {
            "can_access_verification_management": can_manage,
            "can_access_governance_verification": can_gov,
            "access_tier": tier,
            "is_system_level": False,
            "is_organisation_level": is_org,
            "is_assignment_derived": is_assignment_derived,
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
        Invalidates the RBAC permissions cache so that all affected users'
        effective permissions immediately reflect their active verification assignments.
        Preserves role definitions cleanly without polluting role_permissions table with user-specific assignments.
        """
        try:
            from rbac import invalidate_permissions_cache
            invalidate_permissions_cache()
        except Exception:
            pass

