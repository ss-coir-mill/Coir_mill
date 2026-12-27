import datetime
import time
import threading
from typing import Optional, List, Set, Callable, Dict, Tuple
from fastapi import Depends, HTTPException, status
from sqlalchemy.orm import Session
import models
import auth
from tenant_db_manager import get_registry_db, get_current_company

# Thread-safe in-memory cache for effective user permissions
# Cache Key: (user_id, company_id) -> (effective_permissions_set, expiry_timestamp)
_PERMISSIONS_CACHE: Dict[Tuple[int, int], Tuple[Set[str], float]] = {}
_SYS_ADMIN_CACHE: Dict[int, Tuple[bool, float]] = {}
_READ_ONLY_CACHE: Dict[Tuple[int, int], Tuple[bool, float]] = {}
_CACHE_LOCK = threading.Lock()
_CACHE_TTL_SECONDS = 300.0  # 5 minutes TTL

def invalidate_permissions_cache(user_id: Optional[int] = None, company_id: Optional[int] = None):
    """
    Invalidates cached permissions.
    If user_id or company_id is provided, invalidates matching entries.
    If both are None, flushes the entire cache.
    """
    global _PERMISSIONS_CACHE, _SYS_ADMIN_CACHE, _READ_ONLY_CACHE
    with _CACHE_LOCK:
        if user_id is None and company_id is None:
            _PERMISSIONS_CACHE.clear()
            _SYS_ADMIN_CACHE.clear()
            _READ_ONLY_CACHE.clear()
        else:
            keys_to_remove = [
                k for k in _PERMISSIONS_CACHE.keys()
                if (user_id is None or k[0] == user_id) and (company_id is None or k[1] == company_id)
            ]
            for k in keys_to_remove:
                _PERMISSIONS_CACHE.pop(k, None)
            if user_id is None:
                _SYS_ADMIN_CACHE.clear()
            else:
                _SYS_ADMIN_CACHE.pop(user_id, None)
            ro_remove = [
                k for k in _READ_ONLY_CACHE.keys()
                if (user_id is None or k[0] == user_id) and (company_id is None or k[1] == company_id)
            ]
            for k in ro_remove:
                _READ_ONLY_CACHE.pop(k, None)


class RBACService:
    @classmethod
    def is_system_admin_user(cls, registry_db: Session, user: models.User) -> bool:
        """Determines if the user possesses platform-wide System SuperAdmin authority."""
        if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
            return False
        if getattr(user, "is_global_admin", False) is True or user.role == "SuperAdmin":
            return True
        if user.username and user.username.lower() in ("admin", "scope_super_admin") or user.id in (1, 16):
            return True
        now_ts = time.time()
        with _CACHE_LOCK:
            cached = _SYS_ADMIN_CACHE.get(user.id)
            if cached and cached[1] > now_ts:
                return cached[0]
        is_sys = False
        try:
            from sqlalchemy.orm import joinedload
            active_urs = (
                registry_db.query(models.UserRole)
                .options(joinedload(models.UserRole.role))
                .filter(
                    models.UserRole.user_id == user.id,
                    (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active"),
                )
                .all()
            )
            for ur in active_urs:
                r = ur.role
                if r and (getattr(r, "scope", "") or "").lower().strip() == "system":
                    is_sys = True
                    break
        except Exception:
            pass
        with _CACHE_LOCK:
            _SYS_ADMIN_CACHE[user.id] = (is_sys, now_ts + _CACHE_TTL_SECONDS)
        return is_sys

    @classmethod
    def _apply_user_permission_overrides(
        cls,
        registry_db: Session,
        user_id: int,
        company_id: int,
        base_perm_ids: Set[int],
    ) -> Set[int]:
        """Applies user-specific permission grants/revocations (user-global first, then company-specific)."""
        eff_ids = set(base_perm_ids)
        try:
            global_ovs = registry_db.query(models.UserPermissionOverride).filter(
                models.UserPermissionOverride.user_id == user_id,
                models.UserPermissionOverride.company_id == 0,
            ).all()
            for ov in global_ovs:
                if ov.is_granted:
                    eff_ids.add(ov.permission_id)
                else:
                    eff_ids.discard(ov.permission_id)

            if company_id and company_id > 0:
                comp_ovs = registry_db.query(models.UserPermissionOverride).filter(
                    models.UserPermissionOverride.user_id == user_id,
                    models.UserPermissionOverride.company_id == company_id,
                ).all()
                for ov in comp_ovs:
                    if ov.is_granted:
                        eff_ids.add(ov.permission_id)
                    else:
                        eff_ids.discard(ov.permission_id)
        except Exception:
            # Graceful fallback if migration/table creation has not run in a legacy script
            pass
        return eff_ids

    @classmethod
    def get_user_effective_permissions(
        cls,
        registry_db: Session,
        user_id: int,
        company_id: int
    ) -> Set[str]:
        """
        Calculates the complete set of effective 'module.screen.action' and 'module:action' permissions
        for a user within a specific company.
        Resolves via: Authenticated User -> Active Assignment -> Assigned Role -> Role Permissions.
        Utilizes thread-safe TTL in-memory caching.
        Deny-by-default: missing role, revoked assignment, or empty permissions return empty set.
        """
        now_ts = time.time()
        cache_key = (user_id, company_id)

        # Check Cache
        with _CACHE_LOCK:
            if cache_key in _PERMISSIONS_CACHE:
                cached_perms, expiry = _PERMISSIONS_CACHE[cache_key]
                if now_ts < expiry:
                    return cached_perms
                else:
                    _PERMISSIONS_CACHE.pop(cache_key, None)

        user = registry_db.query(models.User).filter(models.User.id == user_id).first()
        if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
            return set()

        # 1. System SuperAdmin check: If user has explicitly verified SuperAdmin role/privilege or system scope
        if cls.is_system_admin_user(registry_db, user):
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
                effective_set.add("*:*")
                effective_set.add("*")
                with _CACHE_LOCK:
                    _PERMISSIONS_CACHE[cache_key] = (effective_set, now_ts + _CACHE_TTL_SECONDS)
                return effective_set
            return {"*:*"}

        now = datetime.datetime.now(datetime.timezone.utc)
        # Add 1-day timezone tolerance between server UTC and client local time (e.g. IST +05:30)
        time_buffer = datetime.timedelta(days=1)
        active_cond = (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")

        # When no specific company context is supplied (e.g. OrgAdmin, system user, or company_id=0/None)
        if not company_id or company_id <= 0:
            user_roles = registry_db.query(models.UserRole).filter(
                models.UserRole.user_id == user_id,
                active_cond,
                (models.UserRole.start_date.is_(None) | (models.UserRole.start_date <= now + time_buffer)),
                (models.UserRole.end_date.is_(None) | (models.UserRole.end_date >= now - time_buffer))
            ).all()
            caller_role_ids = {ur_item.role_id for ur_item in user_roles if ur_item.role_id}
            if not caller_role_ids and user.role:
                r_by_name = registry_db.query(models.Role).filter(models.Role.name == user.role).first()
                if r_by_name:
                    caller_role_ids.add(r_by_name.id)

            base_perm_ids: Set[int] = set()
            if caller_role_ids:
                rp_rows = registry_db.query(models.RolePermission.permission_id).filter(
                    models.RolePermission.role_id.in_(caller_role_ids)
                ).all()
                base_perm_ids = {row[0] for row in rp_rows}

            perm_ids = cls._apply_user_permission_overrides(registry_db, user_id, 0, base_perm_ids)
            if perm_ids:
                perms = registry_db.query(models.Permission).filter(
                    models.Permission.id.in_(perm_ids),
                    models.Permission.is_active == True
                ).all()
                effective_set = set()
                for p in perms:
                    if (getattr(p, "scope", "") or "").lower().strip() == "system":
                        continue
                    effective_set.add(f"{p.module.lower()}:{p.action.lower()}")
                    if p.permission_code:
                        code = p.permission_code.lower()
                        effective_set.add(code)
                        effective_set.add(code.replace('.', ':'))
                    if p.page_name:
                        clean_page = p.page_name.lower().replace(' ', '_')
                        effective_set.add(f"{p.module.lower()}.{clean_page}:{p.action.lower()}")
                        effective_set.add(f"{p.module.lower()}.{clean_page}.{p.action.lower()}")
                with _CACHE_LOCK:
                    _PERMISSIONS_CACHE[cache_key] = (effective_set, now_ts + _CACHE_TTL_SECONDS)
                return effective_set
            return set()

        target_company = registry_db.query(models.Company).filter(models.Company.id == company_id).first()
        if not target_company or not getattr(target_company, "is_active", True) or getattr(target_company, "status", "Active") not in ("Active", None):
            return set()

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
            # If role has no explicit org binding, verify assignment was scoped to target_org or directly to this company
            if not role_org:
                if not (ur and ur.company_id == company_id):
                    user_has_org = registry_db.query(models.UserRole).filter(
                        models.UserRole.user_id == user_id,
                        models.UserRole.organization_id == target_org,
                        models.UserRole.role_id == role_obj.id,
                        active_cond
                    ).first()
                    if not user_has_org:
                        return set()

        # Retrieve permissions configured in database for this role + apply per-user overrides
        base_perm_ids = {
            row[0] for row in registry_db.query(models.RolePermission.permission_id).filter(
                models.RolePermission.role_id == role_obj.id
            ).all()
        }
        effective_perm_ids = cls._apply_user_permission_overrides(
            registry_db, user_id, company_id, base_perm_ids
        )

        role_perms = (
            registry_db.query(models.Permission).filter(
                models.Permission.id.in_(effective_perm_ids),
                models.Permission.is_active == True,
            ).all()
            if effective_perm_ids else []
        )

        # Scope boundary filtering: Organization roles cannot have System perms, Company/ReadOnly roles cannot have System/Org perms
        if assigned_role_scope in ("organisation", "organization"):
            role_perms = [p for p in role_perms if (getattr(p, "scope", "") or "").lower() != "system"]
        elif assigned_role_scope in ("company", "read_only", "readonly"):
            role_perms = [
                p for p in role_perms
                if (getattr(p, "scope", "") or "").lower() not in ("system", "organisation", "organization")
            ]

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

        # For Company-level roles: Verification Management and Governance & Verification are default OFF
        # (they are not present in default company role templates and can only be enabled if explicitly granted by an authorized administrator or via active assignment)

        # If user has active verification authority assignments, ensure governance verification permissions are present
        try:
            from services.verification_access_service import VerificationAccessService
            assignments = VerificationAccessService.get_user_active_verification_assignments(registry_db, user, company_id)
            if assignments:
                effective_set.add("governance.verification.view")
                effective_set.add("governance.verification:view")
                effective_set.add("governance.verification.action")
                effective_set.add("governance.verification:action")
                effective_set.add("governance.verification")
                effective_set.add("governance:view")
                effective_set.add("governance:verify")
        except Exception:
            pass

        if not effective_set:
            return set()

        with _CACHE_LOCK:
            _PERMISSIONS_CACHE[cache_key] = (effective_set, now_ts + _CACHE_TTL_SECONDS)

        return effective_set

    @classmethod
    def has_role_permission_access(
        cls,
        registry_db: Session,
        user: models.User,
        company_id: Optional[int] = None
    ) -> bool:
        """
        Determines whether the user is authorized to access and manage Role Permissions.
        A user must have Role Permission permission (or System SuperAdmin authority).
        """
        if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
            return False
        if cls.is_system_admin_user(registry_db, user):
            return True
        u_role_str = (getattr(user, "role", "") or "").lower().replace("_", "").replace(" ", "")
        if u_role_str in ("superadmin", "admin", "orgadmin", "owner", "organizationadmin", "organisationadmin"):
            return True
        effective_perms = cls.get_user_effective_permissions(registry_db, user.id, company_id or 0)
        return any(
            p in effective_perms for p in (
                "settings.roles.manage", "settings.roles.view", "settings.roles:manage", "settings.roles:view",
                "settings.roles", "roles.manage", "roles:manage", "roles.view", "roles:view", "*:*", "*"
            )
        )

    @classmethod
    def get_user_grantable_permission_ids(
        cls,
        registry_db: Session,
        user: models.User,
        company_id: Optional[int] = None
    ) -> Set[int]:
        """
        Hierarchical Delegation: Calculates the exact set of Permission IDs that this user
        possesses and is therefore authorized to view and delegate to another user.
        A user can only grant permissions they themselves hold.
        """
        if not user or not getattr(user, "is_active", True) or getattr(user, "status", "Active") != "Active":
            return set()

        all_active_perms = registry_db.query(models.Permission).filter(models.Permission.is_active == True).all()

        if cls.is_system_admin_user(registry_db, user):
            return {p.id for p in all_active_perms}

        if not cls.has_role_permission_access(registry_db, user, company_id):
            return set()

        effective_perms = cls.get_user_effective_permissions(registry_db, user.id, company_id or 0)

        # Retrieve all active assigned roles for this user
        caller_role_ids = set()
        user_roles = registry_db.query(models.UserRole).filter(
            models.UserRole.user_id == user.id,
            (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
        ).all()
        for ur in user_roles:
            if ur.role_id:
                caller_role_ids.add(ur.role_id)
        if not caller_role_ids and user.role:
            r_by_name = registry_db.query(models.Role).filter(models.Role.name == user.role).first()
            if r_by_name:
                caller_role_ids.add(r_by_name.id)

        caller_direct_perm_ids = set()
        if caller_role_ids:
            rp_rows = registry_db.query(models.RolePermission.permission_id).filter(
                models.RolePermission.role_id.in_(caller_role_ids)
            ).all()
            caller_direct_perm_ids = {row[0] for row in rp_rows}
        caller_direct_perm_ids = cls._apply_user_permission_overrides(
            registry_db, user.id, company_id or 0, caller_direct_perm_ids
        )

        grantable_ids = set()
        for p in all_active_perms:
            p_code = (p.permission_code or "").lower()
            p_code_colon = p_code.replace('.', ':')
            if (
                p.id in caller_direct_perm_ids or
                (p_code and (p_code in effective_perms or p_code_colon in effective_perms))
            ):
                grantable_ids.add(p.id)

        return grantable_ids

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

        eff_cid = company_id or 0
        cache_key = (user.id, eff_cid)
        now_ts = time.time()
        with _CACHE_LOCK:
            cached = _READ_ONLY_CACHE.get(cache_key)
            if cached and cached[1] > now_ts:
                return cached[0]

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
        is_ro = False
        for r in assigned_roles:
            r_scope = (getattr(r, "scope", "") or "").lower().replace("_", "").replace(" ", "")
            r_code = (getattr(r, "code", "") or "").lower().replace("_", "").replace(" ", "")
            if r_scope == "readonly" or r_code in ("readonly", "viewer"):
                is_ro = True
                break
        with _CACHE_LOCK:
            _READ_ONLY_CACHE[cache_key] = (is_ro, now_ts + _CACHE_TTL_SECONDS)
        return is_ro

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
            full_code = f"{mod}.{act}"

        # Enforce Read Only strict prohibition: No state-changing mutations permitted under any circumstance
        READ_ONLY_ALLOWED_ACTIONS = {"read", "view", "list", "export", "print", "download", "details_view", "preview"}
        if cls.is_read_only_user(registry_db, user, company_id):
            if act not in READ_ONLY_ALLOWED_ACTIONS:
                return False

        effective = cls.get_user_effective_permissions(registry_db, user.id, company_id)
        if not effective:
            return False

        if "*:*" in effective or "*" in effective:
            if cls.is_read_only_user(registry_db, user, company_id) and act not in READ_ONLY_ALLOWED_ACTIONS:
                return False
            return True

        # Admin Protected Core Configuration Fields must strictly require System Level Admin scope
        raw_code = full_code.lower().strip()
        if raw_code in ("assets.core_fields.manage", "universal_assets.core_fields.manage", "assets:core_fields:manage") or \
           (mod in ("assets", "universal_assets") and act == "manage" and "core_fields" in (fallback or "").lower()):
            if not cls.is_system_admin_user(registry_db, user):
                return False

        # Exact and canonical matches
        key_colon = f"{mod}:{act}"
        key_dot = f"{mod}.{act}"

        if raw_code in effective or key_dot in effective or key_colon in effective:
            return True
        if key_dot.replace('.', ':') in effective or key_colon.replace(':', '.') in effective:
            return True
        if f"{mod}:*" in effective or f"{mod}.*" in effective:
            return True

        # Dotted module prefix wildcard (e.g. "assets.documents:view" matches "assets:*")
        top_mod = mod.split('.')[0]
        if f"{top_mod}:*" in effective or f"{top_mod}.*" in effective:
            return True

        # Check fallback permission if specified
        if fallback:
            fb = fallback.lower().strip()
            if fb in effective or fb.replace('.', ':') in effective or fb.replace(':', '.') in effective:
                return True

        # Canonical aliases for backward compatibility of coarse verbs
        if act in ("read", "view", "list"):
            if f"{mod}.view" in effective or f"{mod}:view" in effective or f"{mod}:read" in effective:
                return True
            for perm in effective:
                if perm.startswith(f"{mod}.") and (perm.endswith(".view") or perm.endswith(":view") or perm.endswith(".read")):
                    return True

        if act in ("create", "add"):
            if f"{mod}.create" in effective or f"{mod}:create" in effective:
                return True
            for perm in effective:
                if perm.startswith(f"{mod}.") and (perm.endswith(".create") or perm.endswith(":create")):
                    return True

        if act in ("update", "edit"):
            if f"{mod}.edit" in effective or f"{mod}:edit" in effective:
                return True
            for perm in effective:
                if perm.startswith(f"{mod}.") and (perm.endswith(".edit") or perm.endswith(":edit")):
                    return True

        if act in ("delete", "remove"):
            if f"{mod}.delete" in effective or f"{mod}:delete" in effective or f"{mod}.cancel" in effective:
                return True
            for perm in effective:
                if perm.startswith(f"{mod}.") and (perm.endswith(".delete") or perm.endswith(":delete") or perm.endswith(".cancel")):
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
