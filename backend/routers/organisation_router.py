import os
import json
import datetime
from typing import List, Optional, Dict, Any

from fastapi import APIRouter, Depends, HTTPException, Header, Query, status, Body, UploadFile, File, Response

from sqlalchemy import text, inspect, or_

from sqlalchemy.orm import Session

import models

import auth

import registry_schemas as schemas

from tenant_db_manager import get_registry_db, TenantDatabaseManager

from provisioning_service import DatabaseProvisioningService

from rbac import RBACService, invalidate_permissions_cache

from audit_service import AuditService

import permission_registry
from services.media_storage_service import get_media_blob, upsert_media_blob



router = APIRouter(prefix="", tags=["organisations & companies"])


ALLOWED_DATE_FORMATS = {
    "dd/MM/yyyy",
    "MM/dd/yyyy",
    "yyyy-MM-dd",
    "yyyy/MM/dd",
    "dd-MM-yyyy",
    "dd MMM yyyy",
}
GLOBAL_FORMAT_CONFIG_CATEGORY = "GLOBAL_FORMAT_APPEARANCE"
GLOBAL_FORMAT_CONFIG_NAME = "Global Data & Appearance"

DEFAULT_FORMAT_PREFERENCES: Dict[str, Any] = {
    "date_format": "dd/MM/yyyy",
    "time_format": "12h",
    "currency_symbol": "₹",
    "currency_code": "INR",
    "currency_position": "before",
    "number_format": "indian",
    "decimal_precision": 2,
    "thousand_separator": "",
    "negative_number_format": "-1,000",
    "weight_unit": "kg",
    "quantity_unit": "Nos",
    "quantity_decimal_precision": 2,
    "use_default_theme": True,
    "font_family": "Roboto",
    "font_size": "Medium",
    "font_weight": "Regular",
    "font_style": "Normal",
    "font_color": "#111827",
    "background_color": "#FEF7FF",
    "primary_color": "#009688",
    "secondary_color": "#26A69A",
    "accent_color": "#009688",
    "button_color": "#009688",
    "border_color": "#D1D5DB",
    "input_field_background": "#FFFFFF",
    "table_header_background": "#E0F2F1",
    "table_row_background": "#FFFFFF",
    "selected_row_color": "#B2DFDB",
    "hover_color": "#F1F5F9",
    "sidebar_width": 260,
    "table_density": "Comfortable",
    "table_row_height": 48,
    "button_size": "Medium",
    "input_field_size": "Medium",
    "border_radius": 10,
    "content_spacing": 16,
    "table_alternating_rows": True,
    "sticky_table_headers": True,
    "theme_mode": "Light Mode",
    "high_contrast_mode": False,
    "tooltip_enabled": True,
    "reduced_motion": False,
    "larger_text_mode": False,
    "round_off_conversion_rate": "normal",
    "round_off_permission_deduction": "none",
    "round_off_final_net_salary": "editable",
    "round_off_purchase_total": "normal",
    "round_off_sales_total": "normal",
    "monthly_salary_days_basis": "30_31_days",
    "round_off_rules": {
        "round_off_conversion_rate": {"mode": "round_off", "precision": "1", "method": "normal"},
        "round_off_permission_deduction": {"mode": "none", "precision": "5_10", "method": "down"},
        "round_off_final_net_salary": {"mode": "editable", "precision": "10", "method": "up"},
        "round_off_purchase_total": {"mode": "round_off", "precision": "1", "method": "normal"},
        "round_off_sales_total": {"mode": "round_off", "precision": "1", "method": "normal"},
    },
}


def _parse_json_dict(raw: Any) -> Dict[str, Any]:
    if isinstance(raw, dict):
        return dict(raw)
    if isinstance(raw, str) and raw.strip():
        try:
            parsed = json.loads(raw)
            if isinstance(parsed, dict):
                return parsed
        except Exception:
            pass
    return {}


def _clamp_int(val: Any, default_val: int, min_val: int, max_val: int) -> int:
    try:
        v = int(round(float(val)))
        return max(min_val, min(max_val, v))
    except Exception:
        return default_val


def _as_bool(val: Any, default_val: bool) -> bool:
    if isinstance(val, bool):
        return val
    if isinstance(val, str):
        v = val.strip().lower()
        if v in ("true", "1", "yes", "on"):
            return True
        if v in ("false", "0", "no", "off"):
            return False
    if isinstance(val, (int, float)):
        return bool(val)
    return default_val


def _merge_incoming_round_off_prefs(existing: Dict[str, Any], incoming: Dict[str, Any]) -> Dict[str, Any]:
    """Merges incoming preferences while letting either round_off_rules or flat round_off_* keys update rules cleanly."""
    merged = dict(existing)
    incoming_copy = dict(incoming)
    in_rules = incoming_copy.pop("round_off_rules", None)
    merged.update(incoming_copy)

    from services.rounding_service import (
        ROUND_OFF_KEYS,
        ROUND_OFF_RULE_DEFAULTS,
        normalize_monthly_salary_days_basis,
        normalize_round_off_rule,
        rule_to_legacy_mode,
    )
    existing_rules = dict(existing.get("round_off_rules") or {})
    new_rules: Dict[str, Dict[str, str]] = {}
    for rk in ROUND_OFF_KEYS:
        if isinstance(in_rules, dict) and isinstance(in_rules.get(rk), dict):
            rule = normalize_round_off_rule(in_rules[rk], key=rk, fallback=ROUND_OFF_RULE_DEFAULTS[rk])
        elif rk in incoming_copy and incoming_copy[rk] is not None:
            rule = normalize_round_off_rule(incoming_copy[rk], key=rk, fallback=ROUND_OFF_RULE_DEFAULTS[rk])
        elif isinstance(existing_rules.get(rk), dict):
            rule = normalize_round_off_rule(existing_rules[rk], key=rk, fallback=ROUND_OFF_RULE_DEFAULTS[rk])
        elif rk in existing:
            rule = normalize_round_off_rule(existing[rk], key=rk, fallback=ROUND_OFF_RULE_DEFAULTS[rk])
        else:
            rule = dict(ROUND_OFF_RULE_DEFAULTS[rk])
        new_rules[rk] = rule
        merged[rk] = rule_to_legacy_mode(rule)
    merged["round_off_rules"] = new_rules
    merged["monthly_salary_days_basis"] = normalize_monthly_salary_days_basis(
        merged.get("monthly_salary_days_basis")
    )
    return merged


def _normalize_format_preferences(
    raw_prefs: Any = None,
    date_format: Optional[str] = None,
    currency_symbol: Optional[str] = None,
    currency_code: Optional[str] = None,
    strict_validate: bool = False,
) -> Dict[str, Any]:
    merged: Dict[str, Any] = dict(DEFAULT_FORMAT_PREFERENCES)
    incoming = _parse_json_dict(raw_prefs)
    for k, v in incoming.items():
        if k in DEFAULT_FORMAT_PREFERENCES and v is not None:
            merged[k] = v

    if date_format is not None:
        merged["date_format"] = str(date_format).strip()
    fmt = str(merged.get("date_format") or "dd/MM/yyyy").strip()
    if fmt not in ALLOWED_DATE_FORMATS:
        if strict_validate:
            raise HTTPException(
                status_code=400,
                detail=f"Unsupported date format '{fmt}'. Supported: {', '.join(sorted(ALLOWED_DATE_FORMATS))}",
            )
        fmt = "dd/MM/yyyy"
    merged["date_format"] = fmt

    if currency_symbol is not None:
        merged["currency_symbol"] = str(currency_symbol).strip()
    sym = str(merged.get("currency_symbol") or "").strip()
    if not sym:
        if strict_validate:
            raise HTTPException(status_code=400, detail="Currency symbol cannot be empty.")
        sym = "₹"
    merged["currency_symbol"] = sym

    if currency_code is not None:
        merged["currency_code"] = str(currency_code).strip().upper()
    code = str(merged.get("currency_code") or "INR").strip().upper() or "INR"
    merged["currency_code"] = code

    merged["decimal_precision"] = _clamp_int(merged.get("decimal_precision"), 2, 0, 6)
    merged["quantity_decimal_precision"] = _clamp_int(merged.get("quantity_decimal_precision"), 2, 0, 4)
    merged["sidebar_width"] = _clamp_int(merged.get("sidebar_width"), 260, 180, 400)
    merged["table_row_height"] = _clamp_int(merged.get("table_row_height"), 48, 32, 72)
    merged["border_radius"] = _clamp_int(merged.get("border_radius"), 10, 0, 24)
    merged["content_spacing"] = _clamp_int(merged.get("content_spacing"), 16, 4, 32)
    merged["table_alternating_rows"] = _as_bool(merged.get("table_alternating_rows"), True)
    merged["sticky_table_headers"] = _as_bool(merged.get("sticky_table_headers"), True)
    merged["high_contrast_mode"] = _as_bool(merged.get("high_contrast_mode"), False)
    merged["tooltip_enabled"] = _as_bool(merged.get("tooltip_enabled"), True)
    merged["reduced_motion"] = _as_bool(merged.get("reduced_motion"), False)
    merged["larger_text_mode"] = _as_bool(merged.get("larger_text_mode"), False)
    from services.rounding_service import (
        normalize_monthly_salary_days_basis,
        ROUND_OFF_DEFAULTS,
        ROUND_OFF_KEYS,
        ROUND_OFF_RULE_DEFAULTS,
        normalize_round_off_rule,
        rule_to_legacy_mode,
    )
    raw_rules = merged.get("round_off_rules") if isinstance(merged.get("round_off_rules"), dict) else {}
    normalized_rules: Dict[str, Dict[str, str]] = {}
    for rk in ROUND_OFF_KEYS:
        if rk in raw_rules and isinstance(raw_rules[rk], dict):
            rule = normalize_round_off_rule(raw_rules[rk], key=rk, fallback=ROUND_OFF_RULE_DEFAULTS[rk])
        elif rk in merged:
            rule = normalize_round_off_rule(merged.get(rk), key=rk, fallback=ROUND_OFF_RULE_DEFAULTS[rk])
        else:
            rule = dict(ROUND_OFF_RULE_DEFAULTS[rk])
        normalized_rules[rk] = rule
        merged[rk] = rule_to_legacy_mode(rule)
    merged["round_off_rules"] = normalized_rules
    merged["monthly_salary_days_basis"] = normalize_monthly_salary_days_basis(
        merged.get("monthly_salary_days_basis")
    )
    return merged


def _get_global_format_config(reg_db: Session) -> Optional[Dict[str, Any]]:
    row = (
        reg_db.query(models.AppConfiguration)
        .filter(
            models.AppConfiguration.scope == "global",
            models.AppConfiguration.category == GLOBAL_FORMAT_CONFIG_CATEGORY,
            models.AppConfiguration.name == GLOBAL_FORMAT_CONFIG_NAME,
            models.AppConfiguration.status == "Active",
        )
        .order_by(models.AppConfiguration.id.desc())
        .first()
    )
    if not row:
        return None
    raw = _parse_json_dict(getattr(row, "extra_data", None))
    if not raw or raw.get("global_enforced") is False:
        return None
    normalized = _normalize_format_preferences(raw)
    normalized["global_enforced"] = True
    return normalized


def _save_global_format_config(
    reg_db: Session,
    normalized: Dict[str, Any],
    current_user: models.User,
) -> int:
    payload_to_store = dict(normalized)
    payload_to_store["global_enforced"] = True
    now = datetime.datetime.now(datetime.timezone.utc)

    row = (
        reg_db.query(models.AppConfiguration)
        .filter(
            models.AppConfiguration.scope == "global",
            models.AppConfiguration.category == GLOBAL_FORMAT_CONFIG_CATEGORY,
            models.AppConfiguration.name == GLOBAL_FORMAT_CONFIG_NAME,
        )
        .order_by(models.AppConfiguration.id.desc())
        .first()
    )
    if not row:
        row = models.AppConfiguration(
            scope="global",
            category=GLOBAL_FORMAT_CONFIG_CATEGORY,
            name=GLOBAL_FORMAT_CONFIG_NAME,
            status="Active",
            description="Global Data, Currency Format and Application Appearance settings",
            created_at=now,
        )
        reg_db.add(row)
    row.status = "Active"
    row.extra_data = json.dumps(payload_to_store)
    row.updated_at = now

    prefs_json = json.dumps(normalized)
    orgs = reg_db.query(models.Organisation).all()
    for org in orgs:
        org.date_format = normalized["date_format"]
        org.currency_symbol = normalized["currency_symbol"]
        org.currency_code = normalized["currency_code"]
        org.format_preferences_json = prefs_json
        org.updated_at = now

    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="UPDATE_GLOBAL_FORMAT_SETTINGS",
        entity_type="app_configuration",
        entity_id=str(getattr(row, "id", "")),
        user_id=current_user.id,
        username=current_user.username,
        details={
            "date_format": normalized["date_format"],
            "currency_symbol": normalized["currency_symbol"],
            "currency_code": normalized["currency_code"],
            "updated_organisations_count": len(orgs),
        },
    )
    return len(orgs)


def _serialize_org_out(
    org: models.Organisation,
    global_cfg: Optional[Dict[str, Any]] = None,
) -> schemas.OrganisationOut:
    org_prefs = _normalize_format_preferences(
        getattr(org, "format_preferences_json", None),
        date_format=getattr(org, "date_format", None) or "dd/MM/yyyy",
        currency_symbol=getattr(org, "currency_symbol", None) or "₹",
        currency_code=getattr(org, "currency_code", None) or "INR",
    )
    global_enforced = global_cfg is not None
    effective = dict(global_cfg) if global_cfg is not None else org_prefs
    effective.pop("global_enforced", None)
    return schemas.OrganisationOut(
        id=org.id,
        name=org.name,
        code=org.code,
        founder_name=org.founder_name,
        logo_filename=org.logo_filename,
        description=org.description,
        phone=org.phone,
        email=org.email,
        address=org.address,
        status=org.status or "Active",
        date_format=effective["date_format"],
        currency_symbol=effective["currency_symbol"],
        currency_code=effective["currency_code"],
        format_preferences=effective,
        global_format_enforced=global_enforced,
        created_at=org.created_at,
        updated_at=org.updated_at,
    )



# =========================================================================

# User Context & Accessible Entities

# =========================================================================



@router.get("/auth/me", response_model=schemas.UserProfileOut)

def get_current_user_profile(

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """

    Returns current user profile, authorized organisations, and accessible companies

    with effective roles and permissions.

    """

    # Determine if user is verified super admin

    is_verified_super = bool(

        (getattr(current_user, "is_global_admin", False) and current_user.role in ("SuperAdmin", "Admin")) or

        (current_user.role == "SuperAdmin" and getattr(current_user, "id", None) in (1, 16))

    )



    # 1. Retrieve user's organisations (eagerly load role objects to avoid per-role lookups)
    from sqlalchemy.orm import joinedload

    active_user_roles = reg_db.query(models.UserRole).options(joinedload(models.UserRole.role)).filter(

        models.UserRole.user_id == current_user.id,

        (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")

    ).all()



    if is_verified_super:

        organisations = reg_db.query(models.Organisation).all()

    else:

        org_ids = set()

        if getattr(current_user, "organization_id", None):

            org_ids.add(current_user.organization_id)

        for ur in active_user_roles:

            if ur.organization_id:

                org_ids.add(ur.organization_id)

        # Only fallback to current_user.company_id if user has NO explicit org assignment
        if not org_ids and current_user.company_id:

            user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()

            if user_comp and user_comp.organisation_id:

                org_ids.add(user_comp.organisation_id)

        organisations = reg_db.query(models.Organisation).filter(models.Organisation.id.in_(org_ids)).all() if org_ids else []



    # 2. Retrieve accessible companies

    company_details: List[schemas.CompanyDetailOut] = []

    seen_comp_ids = set()

    

    # Check direct user company assignment (do not fallback to 1 if user has no company)

    target_comp_id = current_user.company_id

    comp = reg_db.query(models.Company).filter(models.Company.id == target_comp_id).first() if target_comp_id else None

    user_allowed_orgs = {o.id for o in organisations}
    if comp and (is_verified_super or ((getattr(comp, 'organisation_id', None) or getattr(comp, 'organization_id', None)) in user_allowed_orgs)):

        seen_comp_ids.add(comp.id)

        perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, comp.id))

        

        eff_role = current_user.role

        for ur in active_user_roles:
            if ur.company_id == comp.id and ur.is_active and ur.role:
                eff_role = ur.role.name
                break



        company_details.append(schemas.CompanyDetailOut(

            id=comp.id,

            organisation_id=comp.organisation_id,

            name=comp.name,

            code=comp.code,

            logo_filename=comp.logo_filename,

            db_name=comp.db_name,

            status=comp.status,

            schema_version=comp.schema_version,

            provisioning_error=comp.provisioning_error,

            created_at=comp.created_at,

            updated_at=comp.updated_at,

            role=eff_role,

            permissions=perms

        ))



    # Also retrieve all companies assigned via user_roles (both direct company and org-level)

    for ur in active_user_roles:

        if ur.company_id and ur.company_id not in seen_comp_ids:

            c = reg_db.query(models.Company).filter(models.Company.id == ur.company_id).first()

            if c and (is_verified_super or ((getattr(c, 'organisation_id', None) or getattr(c, 'organization_id', None)) in user_allowed_orgs)):

                seen_comp_ids.add(c.id)

                perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, c.id))

                r_name = current_user.role

                if ur.role_id:

                    role_obj = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()

                    if role_obj:

                        r_name = role_obj.name

                company_details.append(schemas.CompanyDetailOut(

                    id=c.id,

                    organisation_id=c.organisation_id,

                    name=c.name,

                    code=c.code,

                    logo_filename=c.logo_filename,

                    db_name=c.db_name,

                    status=c.status,

                    schema_version=c.schema_version,

                    provisioning_error=c.provisioning_error,

                    created_at=c.created_at,

                    updated_at=c.updated_at,

                    role=r_name,

                    permissions=perms

                ))

        elif not ur.company_id and ur.role_id:

            # Organization-Level role: grants access across all companies of the organization

            role_obj = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()

            if role_obj and role_obj.scope in ("organisation", "organization", "system"):

                target_org_id = ur.organization_id or role_obj.organization_id

                if target_org_id:

                    org_comps = reg_db.query(models.Company).filter(

                        or_(models.Company.organization_id == target_org_id, models.Company.organisation_id == target_org_id),

                        models.Company.is_active == True

                    ).all()

                    for oc in org_comps:

                        if oc.id not in seen_comp_ids:

                            seen_comp_ids.add(oc.id)

                            perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, oc.id))

                            company_details.append(schemas.CompanyDetailOut(

                                id=oc.id,

                                organisation_id=oc.organisation_id,

                                name=oc.name,

                                code=oc.code,

                                logo_filename=oc.logo_filename,

                                db_name=oc.db_name,

                                status=oc.status,

                                schema_version=oc.schema_version,

                                provisioning_error=oc.provisioning_error,

                                created_at=oc.created_at,

                                updated_at=oc.updated_at,

                                role=role_obj.name,

                                permissions=perms

                            ))



    # If verified SuperAdmin, include all companies

    is_verified_super = bool(

        (getattr(current_user, "is_global_admin", False) and current_user.role in ("SuperAdmin", "Admin")) or

        (current_user.role == "SuperAdmin" and getattr(current_user, "id", None) in (1, 16))

    )

    if is_verified_super:

        all_comps = reg_db.query(models.Company).filter(

            ~models.Company.id.in_(seen_comp_ids) if seen_comp_ids else True

        ).all()

        super_perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, 0)) if all_comps else []

        for c in all_comps:

            seen_comp_ids.add(c.id)

            perms = super_perms

            company_details.append(schemas.CompanyDetailOut(

                id=c.id,

                organisation_id=c.organisation_id,

                name=c.name,

                code=c.code,

                logo_filename=c.logo_filename,

                db_name=c.db_name,

                status=c.status,

                schema_version=c.schema_version,

                provisioning_error=c.provisioning_error,

                created_at=c.created_at,

                updated_at=c.updated_at,

                role=current_user.role,

                permissions=perms

            ))

    else:

        # If user is OrgAdmin or has an org-level role, include all active companies of their org

        user_org_ids = {o.id for o in organisations}

        is_org_admin = current_user.role in ("OrgAdmin", "Admin", "Owner", "CEO", "Managing Director", "Director") or any(

            bool(ur.is_org_admin or (ur.organization_id and not ur.company_id)) for ur in active_user_roles

        )

        if is_org_admin and user_org_ids:

            org_comps = reg_db.query(models.Company).filter(

                models.Company.organisation_id.in_(user_org_ids),

                ~models.Company.id.in_(seen_comp_ids) if seen_comp_ids else True

            ).all()

            for c in org_comps:

                seen_comp_ids.add(c.id)

                perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, c.id))

                company_details.append(schemas.CompanyDetailOut(

                    id=c.id,

                    organisation_id=c.organisation_id,

                    name=c.name,

                    code=c.code,

                    logo_filename=c.logo_filename,

                    db_name=c.db_name,

                    status=c.status,

                    schema_version=c.schema_version,

                    provisioning_error=c.provisioning_error,

                    created_at=c.created_at,

                    updated_at=c.updated_at,

                    role=current_user.role,

                    permissions=perms

                ))



    # For SuperAdmin only, ensure organisations list includes any organisations from accessible companies
    if is_verified_super:

        seen_org_ids = {o.id for o in organisations}

        for cd in company_details:

            if cd.organisation_id and cd.organisation_id not in seen_org_ids:

                org = reg_db.query(models.Organisation).filter(models.Organisation.id == cd.organisation_id).first()

                if org:

                    seen_org_ids.add(org.id)

                    organisations.append(org)



    # Determine effective profile role & aggregated permissions
    effective_profile_role = current_user.role or "User"
    user_perms_set = set()

    for ur in active_user_roles:
        if ur.role_id:
            role_obj = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
            if role_obj:
                r_scope = (role_obj.scope or "").lower().strip()
                r_name = role_obj.name or ""
                if effective_profile_role in ("User", None, "") and (r_scope in ("organisation", "organization", "system") or "admin" in r_name.lower() or "org" in r_name.lower()):
                    effective_profile_role = r_name
                role_perm_ids = {
                    row[0] for row in reg_db.query(models.RolePermission.permission_id).filter(
                        models.RolePermission.role_id == role_obj.id
                    ).all()
                }
                eff_perm_ids = RBACService._apply_user_permission_overrides(
                    reg_db, current_user.id, ur.company_id or 0, role_perm_ids
                )
                rps = (
                    reg_db.query(models.Permission).filter(
                        models.Permission.id.in_(eff_perm_ids),
                        models.Permission.is_active == True,
                    ).all()
                    if eff_perm_ids else []
                )
                for p in rps:
                    p_scope = (getattr(p, "scope", "") or "").lower().strip()
                    if not is_verified_super:
                        if p_scope == "system":
                            continue
                        if r_scope in ("company", "read_only", "readonly") and p_scope in ("organisation", "organization"):
                            continue
                    if p.permission_code:
                        user_perms_set.add(p.permission_code.lower())
                    user_perms_set.add(f"{p.module.lower()}:{p.action.lower()}")
                    user_perms_set.add(f"{p.module.lower()}.{p.action.lower()}")

    if is_verified_super:
        user_perms_set.add("*:*")
        user_perms_set.add("*")

    global_cfg = _get_global_format_config(reg_db)
    global_payload = None
    if global_cfg is not None:
        global_payload = {
            "global_enforced": True,
            "date_format": global_cfg["date_format"],
            "currency_symbol": global_cfg["currency_symbol"],
            "currency_code": global_cfg["currency_code"],
            "preferences": {k: v for k, v in global_cfg.items() if k != "global_enforced"},
        }

    return schemas.UserProfileOut(
        id=current_user.id,
        username=current_user.username,
        name=getattr(current_user, 'name', None),
        email=getattr(current_user, 'email', None),
        designation=current_user.designation,
        phone=current_user.phone,
        profile_pic=getattr(current_user, 'profile_pic', None),
        role=effective_profile_role,
        is_global_admin=is_verified_super,
        organisations=[_serialize_org_out(o, global_cfg) for o in organisations],
        companies=company_details,
        permissions=list(user_perms_set),
        global_format_settings=global_payload,
    )





# =========================================================================

# Organisation Management

# =========================================================================



@router.get("/organisations", response_model=List[schemas.OrganisationOut])

@router.get("/organizations", response_model=List[schemas.OrganisationOut])

def list_organisations(

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    is_verified_super = bool(

        (getattr(current_user, "is_global_admin", False) and current_user.role in ("SuperAdmin", "Admin")) or

        (current_user.role == "SuperAdmin" and getattr(current_user, "id", None) in (1, 16))

    )

    global_cfg = _get_global_format_config(reg_db)
    if is_verified_super:
        return [_serialize_org_out(o, global_cfg) for o in reg_db.query(models.Organisation).all()]

    target_org_id = getattr(current_user, "organization_id", None)
    if not target_org_id and current_user.company_id:
        user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
        if user_comp:
            target_org_id = user_comp.organisation_id

    if target_org_id:
        orgs = reg_db.query(models.Organisation).filter(models.Organisation.id == target_org_id).all()
        return [_serialize_org_out(o, global_cfg) for o in orgs]

    return []



@router.post("/organisations/upload-logo")
@router.post("/organizations/upload-logo")
async def upload_organisation_logo(
    file: UploadFile = File(...),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Dedicated endpoint for uploading Organisation Profile Picture / Logo.
    Stores the image under static 'uploads/logos/' and returns a direct static URL.
    Does not depend on tenant company context.
    """
    if not (getattr(current_user, "is_global_admin", False) or current_user.role in ("SuperAdmin", "Admin", "Owner", "OrgAdmin") or (current_user.username and current_user.username.lower() == "admin")):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only Administrators can upload organisation logos."
        )

    if not file.filename:
        raise HTTPException(status_code=400, detail="Filename cannot be empty")

    ext = os.path.splitext(file.filename)[1].lower()
    allowed_exts = {".png", ".jpg", ".jpeg", ".webp", ".svg", ".bmp", ".ico", ".gif"}
    if ext not in allowed_exts:
        raise HTTPException(
            status_code=400,
            detail=f"File extension '{ext}' is not permitted for organisation logo. Allowed: {', '.join(sorted(allowed_exts))}"
        )

    import uuid, time
    safe_name = os.path.basename(file.filename)
    unique_name = f"org_{int(time.time())}_{uuid.uuid4().hex[:8]}{ext}"

    raw_chunks = bytearray()
    max_size = 10 * 1024 * 1024  # 10 MB limit
    while chunk := await file.read(1024 * 64):
        raw_chunks.extend(chunk)
        if len(raw_chunks) > max_size:
            raise HTTPException(status_code=413, detail="Logo file size exceeds 10 MB limit.")

    if not raw_chunks:
        raise HTTPException(status_code=400, detail="Logo file cannot be empty.")

    raw_bytes = bytes(raw_chunks)
    upsert_media_blob(
        reg_db,
        media_category="org_logo",
        storage_key=unique_name,
        original_filename=safe_name,
        content_type=file.content_type,
        blob_data=raw_bytes,
        user_id=current_user.id,
    )
    reg_db.commit()

    target_dir = os.path.join("uploads", "logos")
    target_path = os.path.join(target_dir, unique_name)
    try:
        os.makedirs(target_dir, exist_ok=True)
        with open(target_path, "wb") as out_file:
            out_file.write(raw_bytes)
    except Exception:
        pass

    static_url = f"/uploads/logos/{unique_name}"
    return {
        "status": "success",
        "file_name": safe_name,
        "unique_name": unique_name,
        "file_url": static_url,
        "logo_filename": static_url,
        "storage_path": target_path.replace("\\", "/"),
        "file_size": len(raw_bytes),
    }


@router.get("/uploads/logos/{filename}")
@router.get("/organisations/logo/{filename}")
@router.get("/organizations/logo/{filename}")
def get_organisation_logo(
    filename: str,
    download: int = Query(0),
    reg_db: Session = Depends(get_registry_db),
):
    """Streams persisted organisation logo binary from the registry DB (with non-destructive disk backfill)."""
    safe_name = os.path.basename(filename)
    found = get_media_blob(reg_db, storage_key=safe_name, media_category="org_logo")
    if not found:
        found = get_media_blob(reg_db, storage_key=safe_name)
    if found:
        data_bytes, media_type, orig_name = found
        dl_name = orig_name or safe_name
        disp = "attachment" if download else "inline"
        return Response(
            content=data_bytes,
            media_type=media_type,
            headers={
                "Content-Disposition": f'{disp}; filename="{dl_name}"',
                "Cache-Control": "public, max-age=3600",
            },
        )
    disk_path = os.path.join("uploads", "logos", safe_name)
    if os.path.isfile(disk_path):
        try:
            with open(disk_path, "rb") as fh:
                raw_bytes = fh.read()
            if raw_bytes:
                upsert_media_blob(
                    reg_db,
                    media_category="org_logo",
                    storage_key=safe_name,
                    original_filename=safe_name,
                    content_type=None,
                    blob_data=raw_bytes,
                )
                reg_db.commit()
        except Exception:
            pass
        from fastapi.responses import FileResponse
        return FileResponse(disk_path, filename=safe_name if download else None)
    raise HTTPException(status_code=404, detail="Organisation logo not found")



@router.post("/organisations", response_model=schemas.OrganisationOut, status_code=status.HTTP_201_CREATED)

@router.post("/organizations", response_model=schemas.OrganisationOut, status_code=status.HTTP_201_CREATED)

def create_organisation(

    org_in: schemas.OrganisationCreate,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System SuperAdmins can create an organisation."
        )



    import re, time

    clean_code = org_in.code or re.sub(r'[^A-Z0-9]', '', org_in.name.upper())[:20] or f"ORG_{int(time.time())}"

    existing = reg_db.query(models.Organisation).filter(

        (models.Organisation.name == org_in.name) | (models.Organisation.code == clean_code)

    ).first()

    if existing:

        raise HTTPException(

            status_code=status.HTTP_400_BAD_REQUEST,

            detail="Organisation with this name or code already exists."

        )



    now = datetime.datetime.now(datetime.timezone.utc)
    global_cfg = _get_global_format_config(reg_db)
    initial_prefs = (
        {k: v for k, v in global_cfg.items() if k != "global_enforced"}
        if global_cfg is not None
        else _normalize_format_preferences(
            getattr(org_in, "format_preferences", None),
            date_format=getattr(org_in, "date_format", None) or "dd/MM/yyyy",
            currency_symbol=getattr(org_in, "currency_symbol", None) or "₹",
            currency_code=getattr(org_in, "currency_code", None) or "INR",
        )
    )

    org = models.Organisation(
        name=org_in.name,
        code=clean_code,
        founder_name=org_in.founder_name,
        logo_filename=org_in.logo_filename,
        description=org_in.description,
        phone=org_in.phone,
        email=org_in.email,
        address=org_in.address,
        date_format=initial_prefs["date_format"],
        currency_symbol=initial_prefs["currency_symbol"],
        currency_code=initial_prefs["currency_code"],
        format_preferences_json=json.dumps(initial_prefs),
        status="Active",
        created_at=now,
        updated_at=now,
    )

    reg_db.add(org)
    reg_db.commit()
    reg_db.refresh(org)

    AuditService.log(
        db=reg_db,
        action="CREATE_ORGANISATION",
        entity_type="organisation",
        entity_id=str(org.id),
        organisation_id=org.id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": org.name, "code": org.code, "founder_name": org.founder_name}
    )

    return _serialize_org_out(org, global_cfg)





@router.get("/organisations/{org_id}", response_model=schemas.OrganisationOut)

@router.get("/organizations/{org_id}", response_model=schemas.OrganisationOut)

def get_organisation(

    org_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    if not RBACService.is_system_admin_user(reg_db, current_user):
        caller_org = getattr(current_user, "organization_id", None)
        if not caller_org and current_user.company_id:
            u_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            caller_org = u_comp.organisation_id if u_comp else None
        if caller_org != org_id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Access denied: Cannot access another organisation."
            )

    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()

    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")

    return _serialize_org_out(org, _get_global_format_config(reg_db))





@router.put("/organisations/{org_id}", response_model=schemas.OrganisationOut)
@router.put("/organizations/{org_id}", response_model=schemas.OrganisationOut)
def update_organisation(
    org_id: int,
    data: schemas.OrganisationUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")

    is_sys = RBACService.is_system_admin_user(reg_db, current_user)
    caller_org = current_user.organization_id or getattr(current_user, "organisation_id", None)
    can_manage_org = is_sys or (caller_org == org_id and (
        RBACService.has_permission(reg_db, current_user, 0, "settings.organisation", "manage") or
        RBACService.has_permission(reg_db, current_user, 0, "organisation", "manage") or
        (current_user.role or "").lower() in ("orgadmin", "admin", "owner")
    ))
    if not can_manage_org:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: You do not have permission to manage this organisation."
        )

    

    if data.name is not None:

        org.name = data.name.strip()

    if data.code is not None:

        org.code = data.code.strip()

    if data.founder_name is not None:

        org.founder_name = data.founder_name.strip() if data.founder_name else None

    if data.logo_filename is not None:

        org.logo_filename = data.logo_filename

    if data.description is not None:

        org.description = data.description.strip() if data.description else None

    if data.phone is not None:

        org.phone = data.phone.strip() if data.phone else None

    if data.email is not None:

        org.email = data.email.strip() if data.email else None

    if data.address is not None:

        org.address = data.address.strip() if data.address else None

    if data.date_format is not None and data.date_format.strip():
        org.date_format = data.date_format.strip()

    if data.currency_symbol is not None and data.currency_symbol.strip():
        org.currency_symbol = data.currency_symbol.strip()

    if data.currency_code is not None and data.currency_code.strip():
        org.currency_code = data.currency_code.strip().upper()

    if data.status is not None:

        org.status = data.status



    org.updated_at = datetime.datetime.now(datetime.timezone.utc)

    reg_db.commit()

    reg_db.refresh(org)



    AuditService.log(

        db=reg_db,

        action="UPDATE_ORGANISATION",

        entity_type="organisation",

        entity_id=str(org.id),

        organisation_id=org.id,

        user_id=current_user.id,

        username=current_user.username,

        details={"name": org.name, "status": org.status, "founder_name": org.founder_name}
    )

    return _serialize_org_out(org, _get_global_format_config(reg_db))


@router.get("/global-format-settings")
def get_global_format_settings(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    global_cfg = _get_global_format_config(reg_db)
    if global_cfg is not None:
        prefs = {k: v for k, v in global_cfg.items() if k != "global_enforced"}
        return {
            "global_enforced": True,
            "date_format": prefs["date_format"],
            "currency_symbol": prefs["currency_symbol"],
            "currency_code": prefs["currency_code"],
            "preferences": prefs,
        }
    return {
        "global_enforced": False,
        "date_format": DEFAULT_FORMAT_PREFERENCES["date_format"],
        "currency_symbol": DEFAULT_FORMAT_PREFERENCES["currency_symbol"],
        "currency_code": DEFAULT_FORMAT_PREFERENCES["currency_code"],
        "preferences": dict(DEFAULT_FORMAT_PREFERENCES),
    }


@router.put("/global-format-settings")
def update_global_format_settings(
    payload: schemas.GlobalFormatSettingsUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    is_sys = RBACService.is_system_admin_user(reg_db, current_user) or bool(
        getattr(current_user, "is_global_admin", False)
        and (getattr(current_user, "role", "") in ("SuperAdmin", "Admin"))
    )
    if not is_sys:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System Administrators can update Global Format & Appearance settings.",
        )

    if getattr(payload, "reset_to_default", False):
        normalized = dict(DEFAULT_FORMAT_PREFERENCES)
    else:
        existing_global = _get_global_format_config(reg_db) or dict(DEFAULT_FORMAT_PREFERENCES)
        merged_input = dict(existing_global)
        if isinstance(getattr(payload, "preferences", None), dict):
            incoming_prefs = dict(payload.preferences)
            merged_input = _merge_incoming_round_off_prefs(merged_input, incoming_prefs)
        normalized = _normalize_format_preferences(
            merged_input,
            date_format=payload.date_format,
            currency_symbol=payload.currency_symbol,
            currency_code=payload.currency_code,
            strict_validate=True,
        )

    updated_count = _save_global_format_config(reg_db, normalized, current_user)
    return {
        "status": "success",
        "global_enforced": True,
        "updated_organisations_count": updated_count,
        "date_format": normalized["date_format"],
        "currency_symbol": normalized["currency_symbol"],
        "currency_code": normalized["currency_code"],
        "preferences": normalized,
    }


@router.get("/organisations/{org_id}/format-settings")
@router.get("/organizations/{org_id}/format-settings")
def get_organisation_format_settings(
    org_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    if not RBACService.is_system_admin_user(reg_db, current_user):
        caller_org = getattr(current_user, "organization_id", None)
        if not caller_org and current_user.company_id:
            u_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
            caller_org = (u_comp.organization_id or getattr(u_comp, "organisation_id", None)) if u_comp else None
        if caller_org != org_id:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Access denied: Cannot access another organisation.")

    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")

    global_cfg = _get_global_format_config(reg_db)
    if global_cfg is not None:
        prefs = {k: v for k, v in global_cfg.items() if k != "global_enforced"}
        return {
            "organisation_id": org.id,
            "organisation_name": org.name,
            "date_format": prefs["date_format"],
            "currency_symbol": prefs["currency_symbol"],
            "currency_code": prefs["currency_code"],
            "global_enforced": True,
            "preferences": prefs,
        }

    org_prefs = _normalize_format_preferences(
        getattr(org, "format_preferences_json", None),
        date_format=getattr(org, "date_format", None) or "dd/MM/yyyy",
        currency_symbol=getattr(org, "currency_symbol", None) or "₹",
        currency_code=getattr(org, "currency_code", None) or "INR",
    )
    return {
        "organisation_id": org.id,
        "organisation_name": org.name,
        "date_format": org_prefs["date_format"],
        "currency_symbol": org_prefs["currency_symbol"],
        "currency_code": org_prefs["currency_code"],
        "global_enforced": False,
        "preferences": org_prefs,
    }


@router.put("/organisations/{org_id}/format-settings")
@router.put("/organizations/{org_id}/format-settings")
def update_organisation_format_settings(
    org_id: int,
    payload: schemas.OrganizationFormatSettingsUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")

    is_sys = RBACService.is_system_admin_user(reg_db, current_user) or bool(
        getattr(current_user, "is_global_admin", False)
        and (getattr(current_user, "role", "") in ("SuperAdmin", "Admin"))
    )
    caller_org = current_user.organization_id or getattr(current_user, "organisation_id", None)
    if not caller_org and current_user.company_id:
        u_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
        caller_org = (u_comp.organization_id or getattr(u_comp, "organisation_id", None)) if u_comp else None

    role_l = (getattr(current_user, "role", "") or "").lower().replace("_", "").replace(" ", "")
    can_manage = is_sys or (caller_org == org_id and (
        role_l in ("orgadmin", "owner", "ceo", "director", "organizationadmin", "organisationadmin", "admin", "companyadmin") or
        RBACService.has_permission(reg_db, current_user, current_user.company_id or 0, "settings.organisation", "manage") or
        RBACService.has_permission(reg_db, current_user, current_user.company_id or 0, "settings.preferences", "manage") or
        RBACService.has_permission(reg_db, current_user, current_user.company_id or 0, "organisation", "manage")
    ))
    if not can_manage:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Permission denied: You cannot modify organisation format settings.")

    apply_globally = bool(getattr(payload, "apply_globally", False))
    if apply_globally and not is_sys:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System Administrators can apply settings globally.",
        )

    global_cfg = _get_global_format_config(reg_db)
    if global_cfg is not None and not is_sys:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Global Format & Appearance settings are enforced by System Administrator across all organizations.",
        )

    existing_org_prefs = _normalize_format_preferences(
        getattr(org, "format_preferences_json", None),
        date_format=getattr(org, "date_format", None) or "dd/MM/yyyy",
        currency_symbol=getattr(org, "currency_symbol", None) or "₹",
        currency_code=getattr(org, "currency_code", None) or "INR",
    )
    if isinstance(getattr(payload, "preferences", None), dict):
        incoming_prefs = dict(payload.preferences)
        # Check if non-system admin tries to modify Round-Off settings without settings.round_off.manage
        from services.rounding_service import ROUND_OFF_KEYS, extract_rules_from_prefs
        if not is_sys:
            incoming_rules = extract_rules_from_prefs(_merge_incoming_round_off_prefs(dict(existing_org_prefs), incoming_prefs))
            existing_rules = extract_rules_from_prefs(existing_org_prefs)
            if incoming_rules != existing_rules:
                can_manage_ro = RBACService.has_permission(reg_db, current_user, current_user.company_id or 0, "settings.round_off", "manage")
                if not can_manage_ro:
                    raise HTTPException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        detail="Permission denied: You do not have permission to modify Round-Off Settings.",
                    )
        existing_org_prefs = _merge_incoming_round_off_prefs(existing_org_prefs, incoming_prefs)

    normalized = _normalize_format_preferences(
        existing_org_prefs,
        date_format=payload.date_format,
        currency_symbol=payload.currency_symbol,
        currency_code=payload.currency_code,
        strict_validate=True,
    )

    if apply_globally:
        updated_count = _save_global_format_config(reg_db, normalized, current_user)
        return {
            "status": "success",
            "organisation_id": org.id,
            "organisation_name": org.name,
            "global_enforced": True,
            "updated_organisations_count": updated_count,
            "date_format": normalized["date_format"],
            "currency_symbol": normalized["currency_symbol"],
            "currency_code": normalized["currency_code"],
            "preferences": normalized,
        }

    org.date_format = normalized["date_format"]
    org.currency_symbol = normalized["currency_symbol"]
    org.currency_code = normalized["currency_code"]
    org.format_preferences_json = json.dumps(normalized)
    org.updated_at = datetime.datetime.now(datetime.timezone.utc)
    reg_db.commit()
    reg_db.refresh(org)

    AuditService.log(
        db=reg_db,
        action="UPDATE_ORGANISATION_FORMAT_SETTINGS",
        entity_type="organisation",
        entity_id=str(org.id),
        organisation_id=org.id,
        user_id=current_user.id,
        username=current_user.username,
        details={
            "date_format": normalized["date_format"],
            "currency_symbol": normalized["currency_symbol"],
            "currency_code": normalized["currency_code"],
        },
    )
    return {
        "status": "success",
        "organisation_id": org.id,
        "organisation_name": org.name,
        "global_enforced": global_cfg is not None,
        "date_format": org.date_format,
        "currency_symbol": org.currency_symbol,
        "currency_code": org.currency_code,
        "preferences": normalized,
    }






def _execute_company_cascade_deletion(reg_db: Session, company_id: int):
    """
    Safely cascades deletion of all company-scoped records across all platform modules.
    Executes in strict child-to-parent dependency order without disabling foreign key checks,
    preserving referential database integrity.
    """
    try:
        insp = inspect(reg_db.bind)
        existing_tables = set(insp.get_table_names())
    except Exception:
        existing_tables = set()

    def _safe_delete(table_name: str, where_clause: str, params: dict):
        if not existing_tables or table_name in existing_tables:
            try:
                reg_db.execute(text(f"DELETE FROM `{table_name}` WHERE {where_clause}"), params)
            except Exception:
                pass

    # 1. Clean up user roles & permissions for users assigned to this company
    _safe_delete("user_roles", "company_id = :cid", {"cid": company_id})
    try:
        reg_db.execute(text("""
            DELETE FROM user_roles 
            WHERE user_id IN (
                SELECT id FROM (
                    SELECT id FROM users 
                    WHERE company_id = :cid 
                      AND (is_global_admin IS NULL OR is_global_admin = 0)
                      AND role NOT IN ('SuperAdmin', 'SystemAdmin')
                ) AS tmp_u
            )
        """), {"cid": company_id})
    except Exception:
        pass

    # 2. Delete non-system users belonging exclusively to this company
    try:
        reg_db.execute(text("""
            DELETE FROM users 
            WHERE company_id = :cid 
              AND (is_global_admin IS NULL OR is_global_admin = 0)
              AND role NOT IN ('SuperAdmin', 'SystemAdmin')
        """), {"cid": company_id})
    except Exception:
        pass

    # 3. Detach any remaining system/global admins who had this company set
    try:
        reg_db.execute(text("UPDATE users SET company_id = NULL WHERE company_id = :cid"), {"cid": company_id})
    except Exception:
        pass

    # 4. Universal Asset child tables before universal assets (exact child-to-parent order)
    _safe_delete("asset_document_blobs", "document_id IN (SELECT id FROM universal_asset_documents WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("asset_document_notifications", "company_id = :cid", {"cid": company_id})
    _safe_delete("universal_asset_documents", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_field_values", "asset_id IN (SELECT id FROM universal_assets WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("asset_maintenance_particulars", "maintenance_id IN (SELECT id FROM asset_maintenance_records WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("asset_maintenance_payments", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_maintenance_records", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_legacy_mappings", "universal_asset_id IN (SELECT id FROM universal_assets WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("universal_assets", "company_id = :cid", {"cid": company_id})

    # Asset definitions, sections, document requirements & versions for custom company asset types
    _safe_delete("asset_field_definitions", "asset_type_id IN (SELECT id FROM asset_types WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("asset_sections", "asset_type_id IN (SELECT id FROM asset_types WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("asset_document_requirements", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_field_definitions", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_sections", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_type_versions", "asset_type_id IN (SELECT id FROM asset_types WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("asset_types", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_lookup_fields", "company_id = :cid", {"cid": company_id})

    # 5. Legacy Asset & Maintenance tables (ordered child-to-parent)
    _safe_delete("asset_maintenance_parts", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_expense_parts", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_maintenance", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_expenses", "company_id = :cid", {"cid": company_id})
    _safe_delete("asset_documents", "company_id = :cid", {"cid": company_id})
    _safe_delete("assets", "company_id = :cid", {"cid": company_id})

    _safe_delete("vehicle_maintenance_documents", "company_id = :cid", {"cid": company_id})
    _safe_delete("vehicle_maintenance_particulars", "company_id = :cid", {"cid": company_id})
    _safe_delete("vehicle_maintenance_records", "company_id = :cid", {"cid": company_id})
    _safe_delete("vehicle_documents", "company_id = :cid", {"cid": company_id})
    _safe_delete("vehicles", "company_id = :cid", {"cid": company_id})

    _safe_delete("factory_maintenance_particulars", "company_id = :cid", {"cid": company_id})
    _safe_delete("factory_maintenance_records", "company_id = :cid", {"cid": company_id})
    _safe_delete("factory_assets", "company_id = :cid", {"cid": company_id})

    # 6. HR & Payroll (children before employees)
    _safe_delete("holidays", "company_id = :cid", {"cid": company_id})
    _safe_delete("attendances", "company_id = :cid", {"cid": company_id})
    _safe_delete("wage_records", "company_id = :cid", {"cid": company_id})
    _safe_delete("payrolls", "company_id = :cid", {"cid": company_id})
    _safe_delete("employees", "company_id = :cid", {"cid": company_id})

    # 7. Invoices, Sales, Parties & Vendors
    _safe_delete("invoice_payments", "company_id = :cid", {"cid": company_id})
    _safe_delete("gst_invoice_items", "company_id = :cid", {"cid": company_id})
    _safe_delete("gst_invoices", "company_id = :cid", {"cid": company_id})
    _safe_delete("gst_customers", "company_id = :cid", {"cid": company_id})
    _safe_delete("invoice_items", "company_id = :cid", {"cid": company_id})
    _safe_delete("invoices", "company_id = :cid", {"cid": company_id})
    _safe_delete("clients", "company_id = :cid", {"cid": company_id})
    _safe_delete("other_parties", "company_id = :cid", {"cid": company_id})

    # 8. Inventory & Production (before vendors/employees FK)
    _safe_delete("purchase_invoice_items", "company_id = :cid", {"cid": company_id})
    _safe_delete("purchase_invoices", "company_id = :cid", {"cid": company_id})
    _safe_delete("stock_adjustments", "company_id = :cid", {"cid": company_id})
    _safe_delete("product_entries", "company_id = :cid", {"cid": company_id})
    _safe_delete("raw_material_purchases", "company_id = :cid", {"cid": company_id})
    _safe_delete("vendors", "company_id = :cid", {"cid": company_id})
    _safe_delete("inventory_ledger", "company_id = :cid", {"cid": company_id})
    _safe_delete("ratio_configs", "company_id = :cid", {"cid": company_id})
    _safe_delete("products", "company_id = :cid", {"cid": company_id})
    _safe_delete("product_sub_types", "company_id = :cid", {"cid": company_id})
    _safe_delete("product_types", "company_id = :cid", {"cid": company_id})
    _safe_delete("spare_parts", "company_id = :cid", {"cid": company_id})
    _safe_delete("spare_part_categories", "company_id = :cid", {"cid": company_id})
    _safe_delete("job_work_entries", "company_id = :cid", {"cid": company_id})
    _safe_delete("job_types", "company_id = :cid", {"cid": company_id})

    # 9. Expenses
    _safe_delete("expense_attachments", "company_id = :cid", {"cid": company_id})
    _safe_delete("expense_cost_items", "company_id = :cid", {"cid": company_id})
    _safe_delete("expense_cost_fields", "company_id = :cid", {"cid": company_id})
    _safe_delete("expenses", "company_id = :cid", {"cid": company_id})
    _safe_delete("expense_types", "company_id = :cid", {"cid": company_id})

    # 10. Finance, Periods, Notifications, Media & Governance
    _safe_delete("period_opening_balance_audits", "company_id = :cid", {"cid": company_id})
    _safe_delete("period_opening_balances", "company_id = :cid", {"cid": company_id})
    _safe_delete("period_closing_snapshots", "company_id = :cid", {"cid": company_id})
    _safe_delete("financial_periods", "company_id = :cid", {"cid": company_id})
    _safe_delete("daily_ledger_balances", "company_id = :cid", {"cid": company_id})
    _safe_delete("transactions", "company_id = :cid", {"cid": company_id})
    _safe_delete("accounts", "company_id = :cid", {"cid": company_id})
    _safe_delete("unit_configs", "company_id = :cid", {"cid": company_id})
    _safe_delete("app_configurations", "company_id = :cid", {"cid": company_id})
    _safe_delete("company_profile", "company_id = :cid", {"cid": company_id})
    _safe_delete("in_app_notification_user_states", "notification_id IN (SELECT id FROM in_app_notifications WHERE company_id = :cid)", {"cid": company_id})
    _safe_delete("in_app_notifications", "company_id = :cid", {"cid": company_id})
    _safe_delete("notification_action_configs", "company_id = :cid", {"cid": company_id})
    _safe_delete("stored_media_blobs", "company_id = :cid", {"cid": company_id})
    _safe_delete("recycle_bin_items", "company_id = :cid", {"cid": company_id})
    _safe_delete("audit_chain_heads", "company_id = :cid", {"cid": company_id})
    _safe_delete("idempotency_keys", "company_id = :cid", {"cid": company_id})
    _safe_delete("user_permission_overrides", "company_id = :cid", {"cid": company_id})
    _safe_delete("audit_logs", "company_id = :cid", {"cid": company_id})
    _safe_delete("user_company_permissions", "company_id = :cid", {"cid": company_id})

    # 11. Custom roles and their permissions created specifically for this company
    try:
        reg_db.execute(text("""
            DELETE FROM role_permissions 
            WHERE role_id IN (SELECT id FROM roles WHERE company_id = :cid)
        """), {"cid": company_id})
        reg_db.execute(text("DELETE FROM roles WHERE company_id = :cid"), {"cid": company_id})
    except Exception:
        pass

    # 12. Delete company record
    reg_db.execute(text("DELETE FROM companies WHERE id = :cid"), {"cid": company_id})


@router.delete("/organisations/{org_id}")
@router.delete("/organizations/{org_id}")
def delete_organisation(
    org_id: int,
    hard_delete: bool = False,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Deletes or deactivates an organisation.
    - Default (hard_delete=False): Soft-deletes (is_active = False) the organisation and its companies,
      deactivating user-role assignments while retaining all operational and financial history for audits.
    - Permanent Purge (hard_delete=True): Restricted exclusively to SuperAdmins and empty organisations
      (zero financial transactions or accounts). Cascades cleanly in child-to-parent order without
      disabling foreign key checks.
    """
    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System SuperAdmins can delete or deactivate an organisation."
        )

    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")

    org_name = org.name

    companies = reg_db.query(models.Company).filter(
        (models.Company.organisation_id == org_id) | (models.Company.organization_id == org_id)
    ).all()

    # --- SOFT DELETION (DEFAULT) ---
    if not hard_delete:
        org.is_active = False
        org.status = "Inactive"
        for comp in companies:
            comp.is_active = False
            comp.status = "Inactive"
        
        # Deactivate user roles assigned at the organisation level
        reg_db.execute(
            text("UPDATE user_roles SET is_active = 0 WHERE organization_id = :oid"),
            {"oid": org_id}
        )
        reg_db.commit()

        AuditService.log(
            db=reg_db,
            action="SOFT_DELETE_ORGANISATION",
            entity_type="organisation",
            entity_id=str(org_id),
            organisation_id=org_id,
            user_id=current_user.id,
            username=current_user.username,
            details={"name": org_name, "cascaded_companies": len(companies), "mode": "soft_delete"}
        )

        return {
            "status": "success",
            "message": f"Organisation '{org_name}' deactivated successfully (soft-delete). Operational and financial history preserved.",
            "soft_deleted": True
        }

    # --- HARD PURGE (RESTRICTED TO SUPERADMIN & ZERO TRANSACTIONS) ---
    is_super_admin = getattr(current_user, "is_global_admin", False) or current_user.role == "SuperAdmin" or (current_user.username and current_user.username.lower() == "admin")
    if not is_super_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Hard purge of an organisation is restricted exclusively to SuperAdmins."
        )

    # Financial safety check: Verify zero transactions and accounts exist
    comp_ids = [c.id for c in companies]
    if comp_ids:
        tx_count = reg_db.execute(text("""
            SELECT COUNT(*) FROM transactions 
            WHERE company_id IN :cids
        """), {"cids": tuple(comp_ids)}).scalar() or 0
        if tx_count > 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot permanently delete organisation '{org_name}': {tx_count} financial ledger transactions exist. Financial history must be preserved; please use soft deletion."
            )

        acct_count = reg_db.execute(text("""
            SELECT COUNT(*) FROM accounts 
            WHERE company_id IN :cids
        """), {"cids": tuple(comp_ids)}).scalar() or 0
        if acct_count > 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cannot permanently delete organisation '{org_name}': {acct_count} financial accounts exist. Please use soft deletion."
            )

    try:
        # 1. Cascade delete all linked companies in child-to-parent order
        for comp in companies:
            _execute_company_cascade_deletion(reg_db, comp.id)

        # 2. Delete org-level asset data in child-to-parent order
        reg_db.execute(text("DELETE FROM universal_assets WHERE organization_id = :oid"), {"oid": org_id})
        reg_db.execute(text("DELETE FROM asset_lookup_fields WHERE organization_id = :oid"), {"oid": org_id})
        reg_db.execute(text("""
            DELETE FROM asset_field_definitions 
            WHERE asset_type_id IN (SELECT id FROM asset_types WHERE organization_id = :oid)
        """), {"oid": org_id})
        reg_db.execute(text("""
            DELETE FROM asset_sections 
            WHERE asset_type_id IN (SELECT id FROM asset_types WHERE organization_id = :oid)
        """), {"oid": org_id})
        reg_db.execute(text("DELETE FROM asset_types WHERE organization_id = :oid"), {"oid": org_id})

        # 3. Revoke org-level user roles
        reg_db.execute(text("DELETE FROM user_roles WHERE organization_id = :oid"), {"oid": org_id})

        # 4. Clean user roles for non-global users of this organisation
        reg_db.execute(text("""
            DELETE FROM user_roles 
            WHERE user_id IN (
                SELECT id FROM (
                    SELECT id FROM users 
                    WHERE organization_id = :oid 
                      AND (is_global_admin IS NULL OR is_global_admin = 0)
                      AND role NOT IN ('SuperAdmin', 'SystemAdmin')
                ) AS tmp_u
            )
        """), {"oid": org_id})

        # 5. Delete org-level roles & permissions
        reg_db.execute(text("""
            DELETE FROM role_permissions 
            WHERE role_id IN (SELECT id FROM roles WHERE organization_id = :oid)
        """), {"oid": org_id})
        reg_db.execute(text("DELETE FROM roles WHERE organization_id = :oid"), {"oid": org_id})

        # 6. Delete org-level configurations
        try:
            reg_db.execute(text("DELETE FROM holidays WHERE organization_id = :oid"), {"oid": org_id})
            reg_db.execute(text("DELETE FROM app_configurations WHERE organisation_id = :oid"), {"oid": org_id})
        except Exception:
            pass

        # 7. Detach system/global admins from this organisation
        reg_db.execute(text("""
            UPDATE users SET organization_id = NULL 
            WHERE organization_id = :oid AND (is_global_admin = 1 OR role IN ('SuperAdmin', 'SystemAdmin'))
        """), {"oid": org_id})

        # 8. Delete non-system users belonging exclusively to this organisation
        reg_db.execute(text("""
            DELETE FROM users 
            WHERE organization_id = :oid 
              AND (is_global_admin IS NULL OR is_global_admin = 0)
              AND role NOT IN ('SuperAdmin', 'SystemAdmin')
        """), {"oid": org_id})

        # 9. Clean up any orphaned user_roles referencing non-existent roles or users
        reg_db.execute(text("DELETE FROM user_roles WHERE role_id NOT IN (SELECT id FROM roles)"))
        reg_db.execute(text("DELETE FROM user_roles WHERE user_id NOT IN (SELECT id FROM users)"))

        # 10. Delete remaining companies and the organisation record (base table)
        reg_db.execute(text("DELETE FROM companies WHERE organisation_id = :oid OR organization_id = :oid"), {"oid": org_id})
        reg_db.execute(text("DELETE FROM organizations WHERE organization_id = :oid"), {"oid": org_id})

        reg_db.commit()

        AuditService.log(
            db=reg_db,
            action="HARD_DELETE_ORGANISATION",
            entity_type="organisation",
            entity_id=str(org_id),
            organisation_id=org_id,
            user_id=current_user.id,
            username=current_user.username,
            details={"name": org_name, "cascaded_companies": len(companies), "mode": "hard_purge"}
        )

        return {
            "status": "success",
            "message": f"Organisation '{org_name}' and all associated companies, users, roles, and data permanently deleted successfully.",
            "soft_deleted": False
        }
    except Exception as e:
        reg_db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to delete organisation: {str(e)}"
        )

@router.patch("/organisations/{org_id}/status")

@router.patch("/organizations/{org_id}/status")

def set_organisation_status(

    org_id: int,

    status_val: str = Body(..., embed=True),

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System SuperAdmins can change organisation status."
        )

    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()

    if not org:

        raise HTTPException(status_code=404, detail="Organisation not found.")

    

    org.status = status_val

    org.updated_at = datetime.datetime.now(datetime.timezone.utc)

    try:

        norm_org = reg_db.query(models.Organization).filter(models.Organization.organization_id == org_id).first()

        if norm_org:

            norm_org.is_active = (status_val == "Active")

            norm_org.updated_at = org.updated_at

    except Exception as e:

        print(f"[OrganisationRouter] Sync status to organizations table: {e}")

    reg_db.commit()



    AuditService.log(

        db=reg_db,

        action="SET_ORGANISATION_STATUS",

        entity_type="organisation",

        entity_id=str(org.id),

        organisation_id=org.id,

        user_id=current_user.id,

        username=current_user.username,

        details={"status": status_val}

    )

    return {"status": "success", "organisation_id": org.id, "new_status": status_val}





# =========================================================================

# Company Management & Automated Provisioning

# =========================================================================



@router.get("/companies", response_model=List[schemas.CompanyOut])
def list_all_companies(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """List all active companies accessible to the authenticated user."""
    if RBACService.is_system_admin_user(reg_db, current_user):
        return reg_db.query(models.Company).filter(models.Company.is_active == True).all()

    user_org_ids = set()
    if getattr(current_user, "organization_id", None):
        user_org_ids.add(current_user.organization_id)

    user_comp_ids = set()
    active_urs = reg_db.query(models.UserRole).filter(
        models.UserRole.user_id == current_user.id,
        (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")
    ).all()
    for ur in active_urs:
        if ur.organization_id:
            user_org_ids.add(ur.organization_id)
        if ur.company_id:
            user_comp_ids.add(ur.company_id)

    # Only fallback to company's org if user has no explicit org assigned
    if not user_org_ids and current_user.company_id:
        user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
        if user_comp and user_comp.organisation_id:
            user_org_ids.add(user_comp.organisation_id)

    if current_user.company_id:
        user_comp_ids.add(current_user.company_id)

    is_org_level = (
        current_user.role in ("Admin", "Owner", "OrgAdmin", "CEO", "Managing Director", "Director") or
        any(bool(ur.is_org_admin or (ur.organization_id and not ur.company_id)) for ur in active_urs)
    )

    if is_org_level and user_org_ids:
        return reg_db.query(models.Company).filter(
            or_(models.Company.organisation_id.in_(user_org_ids), models.Company.organization_id.in_(user_org_ids)),
            models.Company.is_active == True
        ).all()

    q = reg_db.query(models.Company).filter(
        models.Company.id.in_(user_comp_ids),
        models.Company.is_active == True
    )
    if user_org_ids:
        q = q.filter(or_(models.Company.organisation_id.in_(user_org_ids), models.Company.organization_id.in_(user_org_ids)))
    return q.all()



@router.get("/organisations/{org_id}/companies", response_model=List[schemas.CompanyOut])

@router.get("/organizations/{org_id}/companies", response_model=List[schemas.CompanyOut])

def list_companies_in_organisation(

    org_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    if RBACService.is_system_admin_user(reg_db, current_user):
        return reg_db.query(models.Company).filter(models.Company.organisation_id == org_id).all()



    # Check organization membership and access permissions

    user_org_ids = set()

    if getattr(current_user, "organization_id", None):

        user_org_ids.add(current_user.organization_id)

    user_comp_ids = set()

    if current_user.company_id:

        user_comp_ids.add(current_user.company_id)

    has_org_level_role = False

    active_urs = reg_db.query(models.UserRole).filter(

        models.UserRole.user_id == current_user.id,

        (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")

    ).all()

    for ur in active_urs:

        if ur.organization_id:

            user_org_ids.add(ur.organization_id)

        if ur.company_id:

            user_comp_ids.add(ur.company_id)

        if (ur.organization_id == org_id and not ur.company_id) or getattr(ur, "is_org_admin", False):

            has_org_level_role = True

        elif ur.role_id:

            r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()

            if r and r.scope in ("organisation", "organization") and (r.organization_id == org_id or ur.organization_id == org_id):

                has_org_level_role = True

    # Only fallback to company's org if user has no explicit org assignment
    if not user_org_ids and current_user.company_id:

        user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()

        if user_comp and user_comp.organisation_id:

            user_org_ids.add(user_comp.organisation_id)

    org_company_ids = [

        c.id for c in reg_db.query(models.Company).filter(

            or_(models.Company.organisation_id == org_id, models.Company.organization_id == org_id)

        ).all()

    ]

    if org_id not in user_org_ids and not any(cid in user_comp_ids for cid in org_company_ids):

        raise HTTPException(

            status_code=status.HTTP_403_FORBIDDEN,

            detail="Access denied: Cannot access companies outside your authorized organisation."

        )

    if has_org_level_role or current_user.role in ("Admin", "Owner", "OrgAdmin", "CEO", "Managing Director", "Director"):

        return reg_db.query(models.Company).filter(

            or_(models.Company.organisation_id == org_id, models.Company.organization_id == org_id),

            models.Company.is_active == True

        ).all()



    # Regular user: return authorized companies under this organisation

    return reg_db.query(models.Company).filter(

        or_(models.Company.organisation_id == org_id, models.Company.organization_id == org_id),

        models.Company.id.in_(user_comp_ids),

        models.Company.is_active == True

    ).all()





@router.post("/organisations/{org_id}/companies", response_model=schemas.CompanyOut, status_code=status.HTTP_201_CREATED)

@router.post("/organizations/{org_id}/companies", response_model=schemas.CompanyOut, status_code=status.HTTP_201_CREATED)

def create_and_provision_company(

    org_id: int,

    comp_in: schemas.CompanyCreate,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """

    Creates a new company record in Provisioning state and executes the

    12-step automated provisioning workflow.

    """

    user_role_norm = (current_user.role or "").strip().lower().replace("_", "").replace(" ", "")
    user_name_norm = (current_user.username or "").strip().lower()

    # 1. Platform Admin / SuperAdmin
    is_authorized = (
        getattr(current_user, "is_global_admin", False) is True or
        user_role_norm in ("superadmin", "admin", "owner", "orgadmin", "organizationadmin", "organisationadmin", "ceo", "director") or
        user_name_norm in ("admin", "superadmin", "scope_super_admin") or
        getattr(current_user, "id", None) in (1, 16)
    )

    # 2. Check if user is assigned to this organization directly
    user_org_id = getattr(current_user, "organization_id", None)
    if not is_authorized and user_org_id:
        if user_org_id == org_id:
            if user_role_norm not in ("readonly", "viewer"):
                is_authorized = True

    # 3. Check active user_roles and RolePermissions
    if not is_authorized:
        active_cond = (
            (models.UserRole.is_active == True) |
            (models.UserRole.is_active.is_(None)) |
            (models.UserRole.status == "Active") |
            (models.UserRole.status.is_(None))
        )
        user_roles = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == current_user.id,
            active_cond
        ).all()

        for ur in user_roles:
            matches_org = (
                ur.organization_id is None or
                ur.organization_id == org_id or
                (user_org_id and user_org_id == org_id)
            )

            if getattr(ur, "is_org_admin", False) and matches_org:
                is_authorized = True
                break

            if ur.role_id and matches_org:
                role_obj = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
                if role_obj:
                    r_scope = (role_obj.scope or "").lower().strip()
                    r_name = (role_obj.name or "").lower().strip().replace(" ", "").replace("_", "")
                    if r_scope in ("organisation", "organization", "system") or r_name in ("admin", "orgadmin", "owner", "superadmin", "ceo", "director", "manager"):
                        is_authorized = True
                        break

                    # Check permission in RolePermission table
                    perm_match = reg_db.query(models.RolePermission).join(
                        models.Permission, models.Permission.id == models.RolePermission.permission_id
                    ).filter(
                        models.RolePermission.role_id == role_obj.id,
                        or_(
                            models.Permission.permission_code.in_([
                                "settings.companies.create", "settings.companies.manage", "company.create", "company:create", "company.*", "company:*", "company.manage",
                                "settings.organisation.manage", "organisation.manage", "organization.manage", "*", "*:*"
                            ]),
                            (models.Permission.module.in_(["settings", "company", "organisation", "organization"])) &
                            (models.Permission.action.in_(["create", "manage", "*"]))
                        )
                    ).first()
                    if perm_match:
                        is_authorized = True
                        break

    if not is_authorized:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Organization Administrator or company create permission required to provision new companies."
        )



    # Validate uniqueness

    clean_name = comp_in.name.strip()

    existing = reg_db.query(models.Company).filter(

        models.Company.name == clean_name

    ).first()



    if existing:

        is_same_org = (existing.organisation_id == org_id or existing.organization_id == org_id)

        is_recent = False

        if existing.created_at:

            try:

                created_utc = existing.created_at.replace(tzinfo=datetime.timezone.utc) if existing.created_at.tzinfo is None else existing.created_at

                is_recent = (datetime.datetime.now(datetime.timezone.utc) - created_utc).total_seconds() < 300

            except Exception:

                pass



        # If it belongs to this organisation and is incomplete, failed, or was created within the last 5 minutes:

        if is_same_org and (existing.status in ("Provisioning", "Provisioning-Failed") or is_recent):

            success, msg = DatabaseProvisioningService.provision_company(

                registry_db=reg_db,

                company_id=existing.id,

                admin_user_id=current_user.id

            )

            existing.status = "Active"

            existing.provisioning_error = None

            reg_db.commit()

            reg_db.refresh(existing)

            return existing

        else:

            raise HTTPException(status_code=400, detail=f"Company with name '{clean_name}' already exists.")



    base_code = (comp_in.code or comp_in.name.lower().replace(" ", "_")).strip().upper()

    code = base_code

    code_match = reg_db.query(models.Company).filter(models.Company.code == code).first()

    if code_match:

        import time

        code = f"{base_code}_{int(time.time()) % 10000}"



    target_db_name = comp_in.db_name or os.getenv("DB_NAME", "u528000132_ssms_db")



    now = datetime.datetime.now(datetime.timezone.utc)

    new_company = models.Company(

        organisation_id=org_id,

        organization_id=org_id,

        name=clean_name,

        company_name=clean_name,

        code=code,

        address=comp_in.address,

        phone=comp_in.phone,

        gst=comp_in.gst,

        email=comp_in.email,

        owner=comp_in.owner or comp_in.managing_director_name,

        managing_director_name=comp_in.managing_director_name or comp_in.owner,

        description=comp_in.description,

        logo_filename=comp_in.logo_filename,

        db_name=target_db_name,

        db_host=comp_in.db_host or os.getenv("DB_HOST"),

        db_port=comp_in.db_port or (int(os.getenv("DB_PORT")) if os.getenv("DB_PORT") else None),

        db_user=comp_in.db_user or os.getenv("DB_USER"),

        db_password_encrypted=comp_in.db_password or os.getenv("DB_PASSWORD"),

        status="Provisioning",

        schema_version="1.0.0",

        created_at=now,

        updated_at=now

    )

    reg_db.add(new_company)

    reg_db.commit()

    reg_db.refresh(new_company)



    if not current_user.company_id:

        current_user.company_id = new_company.id

        reg_db.commit()



    # Trigger automated provisioning

    success, msg = DatabaseProvisioningService.provision_company(

        registry_db=reg_db,

        company_id=new_company.id,

        admin_user_id=current_user.id

    )



    reg_db.refresh(new_company)



    AuditService.log(

        db=reg_db,

        action="CREATE_COMPANY",

        entity_type="company",

        entity_id=str(new_company.id),

        company_id=new_company.id,

        organisation_id=org_id,

        user_id=current_user.id,

        username=current_user.username,

        details={"name": new_company.name, "code": new_company.code, "status": new_company.status}

    )



    return new_company





@router.get("/companies/{company_id}", response_model=schemas.CompanyOut)

def get_company_details(

    company_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()

    if not comp:

        raise HTTPException(status_code=404, detail="Company not found.")

    return comp





@router.put("/companies/{company_id}", response_model=schemas.CompanyOut)
def update_company(
    company_id: int,
    data: schemas.CompanyUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")

    is_sys = RBACService.is_system_admin_user(reg_db, current_user)
    comp_org = comp.organization_id or getattr(comp, "organisation_id", None)
    caller_org = current_user.organization_id or getattr(current_user, "organisation_id", None)
    can_manage_comp = is_sys or ((caller_org == comp_org or current_user.company_id == comp.id) and (
        RBACService.has_permission(reg_db, current_user, company_id, "settings.companies", "manage") or
        RBACService.has_permission(reg_db, current_user, company_id, "company", "manage") or
        (current_user.role or "").lower() in ("orgadmin", "admin", "owner", "companyadmin")
    ))
    if not can_manage_comp:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: You do not have permission to manage this company."
        )

    

    if data.name is not None:

        comp.name = data.name.strip()

    if data.code is not None:

        comp.code = data.code.strip()

    if data.organisation_id is not None:

        comp.organisation_id = data.organisation_id

    if data.address is not None:

        comp.address = data.address.strip() if data.address else None

    if data.phone is not None:

        comp.phone = data.phone.strip() if data.phone else None

    if data.gst is not None:

        comp.gst = data.gst.strip() if data.gst else None

    if data.email is not None:

        comp.email = data.email.strip() if data.email else None

    if data.owner is not None:

        comp.owner = data.owner.strip() if data.owner else None

    if data.managing_director_name is not None:

        comp.managing_director_name = data.managing_director_name.strip() if data.managing_director_name else None

        if not comp.owner:

            comp.owner = comp.managing_director_name

    if data.description is not None:

        comp.description = data.description.strip() if data.description else None

    if data.logo_filename is not None:

        comp.logo_filename = data.logo_filename

    if data.status is not None:

        comp.status = data.status



    comp.updated_at = datetime.datetime.now(datetime.timezone.utc)

    reg_db.commit()

    reg_db.refresh(comp)



    AuditService.log(

        db=reg_db,

        action="UPDATE_COMPANY",

        entity_type="company",

        entity_id=str(comp.id),

        company_id=comp.id,

        organisation_id=comp.organisation_id,

        user_id=current_user.id,

        username=current_user.username,

        details={"name": comp.name, "status": comp.status}

    )

    return comp





@router.delete("/companies/{company_id}")
def delete_company(
    company_id: int,
    force: bool = True,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Deletes a company, automatically cascading deletion to all related records,
    assets, transactions, invoices, inventory, users, and configurations.
    """
    is_authorized = bool(
        getattr(current_user, "is_global_admin", False) or 
        current_user.role in ("SuperAdmin", "Admin", "Owner", "OrgAdmin") or 
        (current_user.username and current_user.username.lower() == "admin")
    )
    if not is_authorized:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only system administrators or owners can delete a company."
        )

    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")

    comp_name = comp.name
    comp_org_id = comp.organisation_id or comp.organization_id

    # Execute complete cascade deletion across all platform tables
    _execute_company_cascade_deletion(reg_db, company_id)

    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="DELETE_COMPANY",
        entity_type="company",
        entity_id=str(company_id),
        company_id=None,
        organisation_id=comp_org_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": comp_name}
    )

    return {"status": "success", "message": f"Company '{comp_name}' and all associated records deleted successfully."}





@router.patch("/companies/{company_id}/status")

def set_company_status(

    company_id: int,

    status_val: str = Body(..., embed=True),

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()

    if not comp:

        raise HTTPException(status_code=404, detail="Company not found.")

    

    comp.status = status_val

    comp.updated_at = datetime.datetime.now(datetime.timezone.utc)

    reg_db.commit()



    AuditService.log(

        db=reg_db,

        action="SET_COMPANY_STATUS",

        entity_type="company",

        entity_id=str(comp.id),

        company_id=comp.id,

        organisation_id=comp.organisation_id,

        user_id=current_user.id,

        username=current_user.username,

        details={"status": status_val}

    )

    return {"status": "success", "company_id": comp.id, "new_status": status_val}





@router.post("/companies/{company_id}/retry-provision", response_model=schemas.CompanyOut)

def retry_company_provisioning(

    company_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Retries a failed provisioning attempt idempotently."""

    company = reg_db.query(models.Company).filter(models.Company.id == company_id).first()

    if not company:

        raise HTTPException(status_code=404, detail="Company not found.")



    success, msg = DatabaseProvisioningService.provision_company(

        registry_db=reg_db,

        company_id=company.id,

        admin_user_id=current_user.id

    )

    reg_db.refresh(company)



    AuditService.log(

        db=reg_db,

        action="RETRY_PROVISION_COMPANY",

        entity_type="company",

        entity_id=str(company.id),

        company_id=company.id,

        organisation_id=company.organisation_id,

        user_id=current_user.id,

        username=current_user.username,

        details={"success": success, "message": msg}

    )



    return company





@router.get("/companies/{company_id}/status")

def get_company_status(

    company_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    company = reg_db.query(models.Company).filter(models.Company.id == company_id).first()

    if not company:

        raise HTTPException(status_code=404, detail="Company not found.")

    

    return {

        "id": company.id,

        "name": company.name,

        "status": company.status,

        "db_name": company.db_name,

        "schema_version": company.schema_version,

        "provisioning_error": company.provisioning_error,

        "updated_at": company.updated_at

    }





# =========================================================================

# Company User & Permissions Management

# =========================================================================



@router.get("/companies/{company_id}/users", response_model=List[schemas.CompanyUserOut])

def get_company_users(

    company_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    # Fetch company-specific role assignments from canonical user_roles

    ur_list = reg_db.query(models.UserRole).filter(

        models.UserRole.company_id == company_id,

        (models.UserRole.is_active == True) | (models.UserRole.is_active.is_(None)) | (models.UserRole.status == "Active")

    ).all()

    ur_map = {ur.user_id: ur for ur in ur_list}



    assigned_user_ids = {ur.user_id for ur in ur_list}

    users = reg_db.query(models.User).filter(

        (models.User.company_id == company_id) |

        (models.User.is_global_admin == True) |

        (models.User.id.in_(assigned_user_ids) if assigned_user_ids else False)

    ).all()



    # Preload roles map for role_id lookup

    roles = reg_db.query(models.Role).all()

    role_map = {r.name.lower(): r.id for r in roles}

    role_id_to_name = {r.id: r.name for r in roles}



    out = []

    for u in users:

        assigned_role_id = None

        assigned_role_name = None

        if u.id in ur_map and ur_map[u.id].role_id:

            assigned_role_id = ur_map[u.id].role_id

            assigned_role_name = role_id_to_name.get(assigned_role_id, u.role or "User")

        else:

            assigned_role_name = u.role or "User"

            assigned_role_id = role_map.get(assigned_role_name.lower(), 12)



        out.append(

            schemas.CompanyUserOut(

                id=u.id,

                company_id=u.company_id or company_id,

                user_id=u.id,

                username=u.username,

                role=assigned_role_name,

                role_id=assigned_role_id,

                created_at=u.created_at

            )

        )

    return out





@router.post("/companies/{company_id}/users", response_model=schemas.CompanyUserOut)

def assign_user_to_company(

    company_id: int,

    data: schemas.CompanyUserCreate,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    # Resolve role_id and role name

    role_id = data.role_id

    role_name = data.role



    if role_id is not None:

        r = reg_db.query(models.Role).filter(models.Role.id == role_id).first()

        if r:

            role_name = r.name

        else:

            role_name = "OrgAdmin"

    elif role_name is not None:

        r = reg_db.query(models.Role).filter(models.Role.name == role_name).first()

        if r:

            role_id = r.id

        else:

            role_id = 2

    else:

        role_id = 2

        role_name = "OrgAdmin"



    u = reg_db.query(models.User).filter(models.User.id == data.user_id).first()

    if not u:

        raise HTTPException(status_code=404, detail="User not found.")



    u.company_id = company_id

    if role_name:

        u.role = role_name

    reg_db.commit()

    reg_db.refresh(u)



    # Persist in standardized user_roles

    # Derive is_org_admin from the role's scope (not from user input)

    role_obj = r if (r is not None) else reg_db.query(models.Role).filter(models.Role.id == role_id).first()

    is_org_admin = bool(role_obj and role_obj.scope in ("organisation", "organization"))

    ur = reg_db.query(models.UserRole).filter(

        models.UserRole.company_id == company_id,

        models.UserRole.user_id == data.user_id

    ).first()

    if ur:

        ur.role_id = role_id

        ur.is_org_admin = is_org_admin

        ur.is_active = True

    else:

        ur = models.UserRole(

            company_id=company_id,

            user_id=data.user_id,

            role_id=role_id,

            is_org_admin=is_org_admin,

            start_date=datetime.datetime.now(datetime.timezone.utc),

            is_active=True

        )

        reg_db.add(ur)



    reg_db.commit()



    AuditService.log(

        db=reg_db,

        action="UPDATE_COMPANY_USER_ROLE",

        entity_type="user",

        entity_id=str(u.id),

        company_id=company_id,

        user_id=current_user.id,

        username=current_user.username,

        details={"assigned_user_id": data.user_id, "role": role_name, "role_id": role_id}

    )



    return schemas.CompanyUserOut(

        id=u.id,

        company_id=company_id,

        user_id=u.id,

        username=u.username,

        role=u.role or "User",

        role_id=role_id,

        created_at=u.created_at

    )





@router.delete("/companies/{company_id}/users/{user_id}")

def remove_user_from_company(

    company_id: int,

    user_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    u = reg_db.query(models.User).filter(models.User.id == user_id).first()

    if u and u.company_id == company_id:

        u.company_id = None

        reg_db.commit()



    # Remove company role assignment

    reg_db.query(models.UserRole).filter(

        models.UserRole.company_id == company_id,

        models.UserRole.user_id == user_id

    ).delete()

    reg_db.commit()



    AuditService.log(

        db=reg_db,

        action="REVOKE_COMPANY_USER_ASSIGNMENT",

        entity_type="user",

        entity_id=str(user_id),

        company_id=company_id,

        user_id=current_user.id,

        username=current_user.username,

        details={"removed_user_id": user_id}

    )



    return {"status": "success", "message": "User removed from company."}





@router.get("/permissions", response_model=List[schemas.PermissionOut])
def list_system_permissions(
    include_inactive: bool = False,
    x_company_id: Optional[int] = Header(None, alias="X-Company-Id"),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    query = reg_db.query(models.Permission)
    if not include_inactive:
        query = query.filter(models.Permission.is_active == True)

    is_sys_admin = RBACService.is_system_admin_user(reg_db, current_user)
    if is_sys_admin:
        return query.order_by(
            models.Permission.module.asc(),
            models.Permission.screen.asc(),
            models.Permission.tab_name.asc(),
            models.Permission.name.asc()
        ).all()

    target_comp_id = x_company_id if (x_company_id is not None and x_company_id > 0) else current_user.company_id

    # Hierarchical Delegation Rule 1 & 5:
    # A user must have Role Permission permission to view or manage Role Permission for other users.
    if not RBACService.has_role_permission_access(reg_db, current_user, target_comp_id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access Denied: You do not possess permission to view or manage Role Permissions."
        )

    # Core Rule: Display ONLY the permissions that the logged-in user currently possesses.
    grantable_ids = RBACService.get_user_grantable_permission_ids(reg_db, current_user, target_comp_id)
    query = query.filter(models.Permission.id.in_(grantable_ids))

    return query.order_by(
        models.Permission.module.asc(),
        models.Permission.screen.asc(),
        models.Permission.tab_name.asc(),
        models.Permission.name.asc()
    ).all()





@router.post("/permissions/sync")
def sync_permissions_registry(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System Level Administrators can sync the permission registry."
        )



    res = permission_registry.sync_permissions(reg_db)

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





@router.post("/permissions", response_model=schemas.PermissionOut, status_code=status.HTTP_201_CREATED)
def create_permission(
    perm_in: schemas.PermissionCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System Level Administrators can create permissions."
        )

    mod = perm_in.module or perm_in.page_name.lower().replace(" ", "_")

    act = perm_in.action.lower().strip()

    perm_code = f"{mod}.{act}"

    

    existing = reg_db.query(models.Permission).filter(

        models.Permission.permission_code == perm_code

    ).first()

    if existing:

        raise HTTPException(status_code=400, detail="Permission with this code already exists.")

        

    p = models.Permission(

        page_name=perm_in.page_name.strip(),

        action=act,

        module=mod,

        description=perm_in.description or f"{act.capitalize()} operations on {perm_in.page_name}",

        permission_code=perm_code

    )

    reg_db.add(p)

    reg_db.commit()

    reg_db.refresh(p)

    return p





@router.put("/permissions/{permission_id}", response_model=schemas.PermissionOut)
def update_permission(
    permission_id: int,
    perm_in: schemas.PermissionUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System Level Administrators can modify permissions."
        )

    p = reg_db.query(models.Permission).filter(models.Permission.id == permission_id).first()

    if not p:

        raise HTTPException(status_code=404, detail="Permission not found.")

        

    if perm_in.page_name is not None:

        p.page_name = perm_in.page_name.strip()

    if perm_in.action is not None:

        p.action = perm_in.action.lower().strip()

    if perm_in.description is not None:

        p.description = perm_in.description.strip()

    if perm_in.module is not None:

        p.module = perm_in.module.strip()

    elif perm_in.page_name is not None:

        p.module = perm_in.page_name.lower().replace(" ", "_")

        

    if p.module and p.action:

        p.permission_code = f"{p.module}.{p.action}"

        

    reg_db.commit()

    reg_db.refresh(p)

    return p





@router.delete("/permissions/{permission_id}")
def delete_permission(
    permission_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only System Level Administrators can delete permissions."
        )



    p = reg_db.query(models.Permission).filter(models.Permission.id == permission_id).first()

    if not p:

        raise HTTPException(status_code=404, detail="Permission not found.")

        

    # Delete dependent role_permissions & user overrides first to prevent foreign key constraint failures
    reg_db.query(models.RolePermission).filter(models.RolePermission.permission_id == permission_id).delete(synchronize_session=False)
    reg_db.query(models.UserPermissionOverride).filter(models.UserPermissionOverride.permission_id == permission_id).delete(synchronize_session=False)

    reg_db.delete(p)

    reg_db.commit()

    return {"message": "Permission deleted successfully."}







@router.put("/companies/{company_id}/users/{user_id}/permissions")

def update_user_company_permissions(

    company_id: int,

    user_id: int,

    update_data: schemas.UserCompanyPermissionOverridesUpdate,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Saves granular user-company role assignment or permission overrides."""

    if update_data.role_id is not None:

        # Sync to canonical models.UserRole

        role_obj = reg_db.query(models.Role).filter(models.Role.id == update_data.role_id).first()

        is_oa = (role_obj and (role_obj.code == "org_admin" or role_obj.name == "OrgAdmin"))

        ur = reg_db.query(models.UserRole).filter(

            models.UserRole.company_id == company_id,

            models.UserRole.user_id == user_id

        ).first()

        if ur:

            ur.role_id = update_data.role_id

            ur.is_org_admin = is_oa

            ur.is_active = True

        else:

            ur = models.UserRole(

                company_id=company_id,

                user_id=user_id,

                role_id=update_data.role_id,

                is_org_admin=is_oa,

                start_date=datetime.datetime.now(datetime.timezone.utc),

                is_active=True

            )

            reg_db.add(ur)



        reg_db.commit()



    effective = list(RBACService.get_user_effective_permissions(reg_db, user_id, company_id))



    AuditService.log(

        db=reg_db,

        action="UPDATE_USER_COMPANY_ROLE",

        entity_type="user_company_permissions",

        entity_id=f"{company_id}_{user_id}",

        company_id=company_id,

        user_id=current_user.id,

        username=current_user.username,

        details={"target_user_id": user_id, "role_id": update_data.role_id}

    )



    return {"status": "success", "effective_permissions": effective}





@router.get("/companies/{company_id}/user-roles", response_model=List[schemas.UserRoleOut])

def list_company_user_roles(

    company_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Lists structured user role memberships for a company with temporal and active status."""

    query = (
        reg_db.query(models.UserRole)
        .filter(models.UserRole.company_id == company_id)
        .all()
    )
    uids = {ur.user_id for ur in query if ur.user_id}
    rids = {ur.role_id for ur in query if ur.role_id}
    cids = {ur.company_id for ur in query if ur.company_id}
    u_map = {u.id: u for u in reg_db.query(models.User).filter(models.User.id.in_(uids)).all()} if uids else {}
    r_map = {r.id: r for r in reg_db.query(models.Role).filter(models.Role.id.in_(rids)).all()} if rids else {}
    c_map = {c.id: c for c in reg_db.query(models.Company).filter(models.Company.id.in_(cids)).all()} if cids else {}
    result = []
    for ur in query:
        u = u_map.get(ur.user_id)
        r = r_map.get(ur.role_id) if ur.role_id else None
        c = c_map.get(ur.company_id) if ur.company_id else None

        result.append(schemas.UserRoleOut(

            user_role_id=ur.user_role_id,

            organization_id=ur.organization_id or (c.organization_id if c and c.organization_id else (c.organisation_id if c else None)),

            company_id=ur.company_id,

            user_id=ur.user_id,

            role_id=ur.role_id,

            is_org_admin=bool(ur.is_org_admin),

            start_date=ur.start_date,

            end_date=ur.end_date,

            status=ur.status or ("Active" if ur.is_active else "Inactive"),

            is_active=bool(ur.is_active),

            username=u.username if u else None,

            role_name=r.name if r else None,

            company_name=c.name if c else None,

            created_at=ur.created_at,

            updated_at=ur.updated_at

        ))

    return result





@router.post("/companies/{company_id}/user-roles", response_model=schemas.UserRoleOut, status_code=status.HTTP_201_CREATED)

def assign_user_role(

    company_id: int,

    ur_in: schemas.UserRoleCreate,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Assigns or updates a structured user role with temporal dates and cross-organization validation."""

    c = reg_db.query(models.Company).filter(models.Company.id == company_id).first()

    if not c:

        raise HTTPException(status_code=404, detail="Company not found.")

    target_user = reg_db.query(models.User).filter(models.User.id == ur_in.user_id).first()

    if not target_user:

        raise HTTPException(status_code=404, detail="User not found.")



    # Cross-organization validation & graceful organization synchronization

    u_org = target_user.organization_id or getattr(target_user, 'org_id', None)

    c_org = c.organization_id or getattr(c, 'organisation_id', None) or 1

    if u_org is None:

        target_user.organization_id = c_org

        u_org = c_org

    elif u_org != c_org:

        is_admin_assigner = bool(

            getattr(current_user, "is_global_admin", False) or 

            current_user.role in ("SuperAdmin", "Admin", "Owner") or 

            (current_user.username and current_user.username.lower() == "admin")

        )

        if is_admin_assigner or u_org == 1:

            target_user.organization_id = c_org

            u_org = c_org

        else:

            raise HTTPException(

                status_code=status.HTTP_400_BAD_REQUEST,

                detail=f"Cross-organization assignment rejected: User belongs to Organization #{u_org} while Company belongs to Organization #{c_org}."

            )



    role = None

    if ur_in.role_id is not None:

        role = reg_db.query(models.Role).filter(models.Role.id == ur_in.role_id).first()

        if not role:

            raise HTTPException(status_code=404, detail="Role not found.")

        # Reject assigning system SuperAdmin as an ordinary role

        if getattr(role, "is_system_role", False) or role.code in ("super_admin", "superadmin") or (role.name and role.name.lower() == "superadmin"):

            raise HTTPException(

                status_code=status.HTTP_400_BAD_REQUEST,

                detail="System-level SuperAdmin cannot be assigned as an ordinary role."

            )

        # Prevent company-level roles from being assigned to different companies

        if role.scope == "company" and role.company_id and role.company_id != company_id:

            raise HTTPException(

                status_code=status.HTTP_400_BAD_REQUEST,

                detail=f"Company-Level role '{role.name}' is scoped exclusively to Company #{role.company_id} and cannot be assigned to Company #{company_id}. For common organization roles, use an Organization-Level role."

            )

        r_org = role.organization_id or getattr(role, 'org_id', None)

        if r_org and c_org and r_org != c_org and role.scope not in ("system", "global"):

            raise HTTPException(

                status_code=status.HTTP_400_BAD_REQUEST,

                detail=f"Cross-organization assignment rejected: Role belongs to Organization #{r_org} while Company belongs to Organization #{c_org}."

            )



    # Derive is_org_admin automatically from the role's scope — not from user input

    is_oa = bool(role and role.scope in ("organisation", "organization"))

    st_date = ur_in.start_date or datetime.datetime.now(datetime.timezone.utc)

    org_id = ur_in.organization_id or c_org or u_org

    st_val = ur_in.status or ("Active" if ur_in.is_active else "Inactive")



    # Prevent duplicate active assignments for the same user and company

    existing = reg_db.query(models.UserRole).filter(

        models.UserRole.company_id == company_id,

        models.UserRole.user_id == ur_in.user_id

    ).first()



    if existing:

        existing.organization_id = org_id

        existing.role_id = ur_in.role_id

        existing.is_org_admin = is_oa

        existing.start_date = st_date

        existing.end_date = ur_in.end_date

        existing.status = st_val

        existing.is_active = ur_in.is_active

        ur_obj = existing

    else:

        ur_obj = models.UserRole(

            organization_id=org_id,

            company_id=company_id,

            user_id=ur_in.user_id,

            role_id=ur_in.role_id,

            is_org_admin=is_oa,

            start_date=st_date,

            end_date=ur_in.end_date,

            status=st_val,

            is_active=ur_in.is_active

        )

        reg_db.add(ur_obj)



    # Sync user company_id and role without demoting OrgAdmin / SuperAdmin

    if not target_user.company_id:

        target_user.company_id = company_id

    if role and target_user.role not in ("SuperAdmin", "OrgAdmin"):

        target_user.role = role.name



    # If the role is organization-scoped, sync across all companies in this organization

    if is_oa and org_id:

        other_comps = reg_db.query(models.Company).filter(

            or_(models.Company.organization_id == org_id, models.Company.organisation_id == org_id),

            models.Company.is_active == True,

            models.Company.id != company_id

        ).all()

        for oc in other_comps:

            other_ur = reg_db.query(models.UserRole).filter(

                models.UserRole.company_id == oc.id,

                models.UserRole.user_id == ur_in.user_id

            ).first()

            if other_ur:

                other_ur.organization_id = org_id

                other_ur.role_id = ur_in.role_id

                other_ur.is_org_admin = True

                other_ur.is_active = ur_in.is_active

                other_ur.status = st_val

            else:

                reg_db.add(models.UserRole(

                    organization_id=org_id,

                    company_id=oc.id,

                    user_id=ur_in.user_id,

                    role_id=ur_in.role_id,

                    is_org_admin=True,

                    start_date=st_date,

                    end_date=ur_in.end_date,

                    status=st_val,

                    is_active=ur_in.is_active

                ))



    reg_db.commit()
    invalidate_permissions_cache(user_id=ur_in.user_id)
    reg_db.refresh(ur_obj)



    return schemas.UserRoleOut(

        user_role_id=ur_obj.user_role_id,

        organization_id=ur_obj.organization_id,

        company_id=ur_obj.company_id,

        user_id=ur_obj.user_id,

        role_id=ur_obj.role_id,

        is_org_admin=bool(ur_obj.is_org_admin),

        start_date=ur_obj.start_date,

        end_date=ur_obj.end_date,

        status=ur_obj.status or ("Active" if ur_obj.is_active else "Inactive"),

        is_active=bool(ur_obj.is_active),

        username=target_user.username,

        role_name=role.name if role else None,

        company_name=c.name if c else None,

        created_at=ur_obj.created_at,

        updated_at=ur_obj.updated_at

    )





@router.get("/user-roles", response_model=List[schemas.UserRoleOut])

def list_all_user_roles(

    company_id: Optional[int] = None,

    user_id: Optional[int] = None,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Lists structured user role memberships across companies with optional filtering."""

    query = reg_db.query(models.UserRole)

    if company_id is not None:

        query = query.filter(models.UserRole.company_id == company_id)

    if user_id is not None:

        query = query.filter(models.UserRole.user_id == user_id)



    records = query.order_by(models.UserRole.user_role_id.desc()).all()
    uids = {ur.user_id for ur in records if ur.user_id}
    rids = {ur.role_id for ur in records if ur.role_id}
    cids = {ur.company_id for ur in records if ur.company_id}
    u_map = {u.id: u for u in reg_db.query(models.User).filter(models.User.id.in_(uids)).all()} if uids else {}
    r_map = {r.id: r for r in reg_db.query(models.Role).filter(models.Role.id.in_(rids)).all()} if rids else {}
    c_map = {c.id: c for c in reg_db.query(models.Company).filter(models.Company.id.in_(cids)).all()} if cids else {}
    result = []
    for ur in records:
        u = u_map.get(ur.user_id)
        r = r_map.get(ur.role_id) if ur.role_id else None
        c = c_map.get(ur.company_id) if ur.company_id else None

        

        comp_display = c.name if c else ("All Companies (Org-wide)" if (r and r.scope in ("organisation", "organization")) or ur.organization_id else "System")



        result.append(schemas.UserRoleOut(

            user_role_id=ur.user_role_id,

            organization_id=ur.organization_id or (c.organization_id if c and c.organization_id else (c.organisation_id if c else None)),

            company_id=ur.company_id,

            user_id=ur.user_id,

            role_id=ur.role_id,

            is_org_admin=bool(ur.is_org_admin),

            start_date=ur.start_date,

            end_date=ur.end_date,

            status=ur.status or ("Active" if ur.is_active else "Inactive"),

            is_active=bool(ur.is_active),

            username=u.username if u else None,

            role_name=r.name if r else None,

            company_name=comp_display,

            created_at=ur.created_at,

            updated_at=ur.updated_at

        ))

    return result





@router.post("/user-roles", response_model=schemas.UserRoleOut, status_code=status.HTTP_201_CREATED)

def create_or_update_user_role(

    ur_in: schemas.UserRoleCreate,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Assigns or updates a structured user role. Supports Org-Level roles without company_id."""

    target_user = reg_db.query(models.User).filter(models.User.id == ur_in.user_id).first()

    if not target_user:

        raise HTTPException(status_code=404, detail="User not found.")



    role = None

    if ur_in.role_id is not None:

        role = reg_db.query(models.Role).filter(models.Role.id == ur_in.role_id).first()

        if not role:

            raise HTTPException(status_code=404, detail="Role not found.")



    # If role is company-scoped, company_id is mandatory

    if role and role.scope == "company":

        if not ur_in.company_id:

            raise HTTPException(

                status_code=400,

                detail=f"Company selection is required for Company-Level role '{role.name}'."

            )

        return assign_user_role(company_id=ur_in.company_id, ur_in=ur_in, current_user=current_user, reg_db=reg_db)



    # For Org-Level or System roles: company_id is optional / None

    cid = ur_in.company_id

    if cid:

        return assign_user_role(company_id=cid, ur_in=ur_in, current_user=current_user, reg_db=reg_db)



    # Org-level role assignment across all companies in the organization

    u_org = target_user.organization_id or getattr(target_user, 'org_id', None)

    r_org = (role.organization_id or getattr(role, 'org_id', None)) if role else None

    org_id = ur_in.organization_id or r_org or u_org or 1031

    is_oa = bool(role and role.scope in ("organisation", "organization"))

    st_date = ur_in.start_date or datetime.datetime.now(datetime.timezone.utc)

    st_val = ur_in.status or ("Active" if ur_in.is_active else "Inactive")



    # Prevent duplicate active org-level assignment for same user and role

    existing = reg_db.query(models.UserRole).filter(

        models.UserRole.user_id == ur_in.user_id,

        models.UserRole.role_id == ur_in.role_id,

        models.UserRole.company_id.is_(None)

    ).first()



    if existing:

        existing.organization_id = org_id

        existing.is_org_admin = is_oa

        existing.start_date = st_date

        existing.end_date = ur_in.end_date

        existing.status = st_val

        existing.is_active = ur_in.is_active

        ur_obj = existing

    else:

        ur_obj = models.UserRole(

            organization_id=org_id,

            company_id=None,

            user_id=ur_in.user_id,

            role_id=ur_in.role_id,

            is_org_admin=is_oa,

            start_date=st_date,

            end_date=ur_in.end_date,

            status=st_val,

            is_active=ur_in.is_active

        )

        reg_db.add(ur_obj)



    if role and target_user.role not in ("SuperAdmin", "OrgAdmin"):

        target_user.role = role.name



    # Single-row Org-Level pattern: Clean up any redundant company-specific rows

    # so the single (org_id, company_id=None) row acts as the authoritative assignment.

    if org_id:

        reg_db.query(models.UserRole).filter(

            models.UserRole.user_id == ur_in.user_id,

            models.UserRole.organization_id == org_id,

            models.UserRole.company_id.isnot(None),

            models.UserRole.user_role_id != ur_obj.user_role_id

        ).delete(synchronize_session=False)



    reg_db.commit()
    invalidate_permissions_cache(user_id=ur_in.user_id)
    reg_db.refresh(ur_obj)



    return schemas.UserRoleOut(

        user_role_id=ur_obj.user_role_id,

        organization_id=ur_obj.organization_id,

        company_id=None,

        user_id=ur_obj.user_id,

        role_id=ur_obj.role_id,

        is_org_admin=bool(ur_obj.is_org_admin),

        start_date=ur_obj.start_date,

        end_date=ur_obj.end_date,

        status=ur_obj.status or ("Active" if ur_obj.is_active else "Inactive"),

        is_active=bool(ur_obj.is_active),

        username=target_user.username,

        role_name=role.name if role else None,

        company_name="All Companies (Org-wide)",

        created_at=ur_obj.created_at,

        updated_at=ur_obj.updated_at

    )





@router.patch("/user-roles/{user_role_id}", response_model=schemas.UserRoleOut)

def patch_user_role(

    user_role_id: int,

    patch_data: schemas.UserRoleUpdate,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Updates active status, role, or dates of a user role assignment."""

    ur = reg_db.query(models.UserRole).filter(models.UserRole.user_role_id == user_role_id).first()

    if not ur:

        raise HTTPException(status_code=404, detail="UserRole assignment not found.")



    if patch_data.role_id is not None:

        role = reg_db.query(models.Role).filter(models.Role.id == patch_data.role_id).first()

        if not role:

            raise HTTPException(status_code=404, detail="Role not found.")

        ur.role_id = patch_data.role_id

        # Auto-update is_org_admin based on the new role's scope

        is_org = role.scope in ("organisation", "organization")

        ur.is_org_admin = is_org

        if is_org:

            ur.company_id = None

            org_id = ur.organization_id or 1031

            # Clean up any redundant company-specific rows for this user under this org

            reg_db.query(models.UserRole).filter(

                models.UserRole.user_id == ur.user_id,

                models.UserRole.organization_id == org_id,

                models.UserRole.company_id.isnot(None),

                models.UserRole.user_role_id != ur.user_role_id

            ).delete(synchronize_session=False)

    if patch_data.start_date is not None:

        ur.start_date = patch_data.start_date

    if patch_data.end_date is not None:

        ur.end_date = patch_data.end_date

    if patch_data.is_active is not None:

        ur.is_active = patch_data.is_active



    reg_db.commit()
    invalidate_permissions_cache(user_id=ur.user_id)
    reg_db.refresh(ur)



    u = reg_db.query(models.User).filter(models.User.id == ur.user_id).first()

    r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()

    c = reg_db.query(models.Company).filter(models.Company.id == ur.company_id).first()



    return schemas.UserRoleOut(

        user_role_id=ur.user_role_id,

        organization_id=ur.organization_id,

        company_id=ur.company_id,

        user_id=ur.user_id,

        role_id=ur.role_id,

        is_org_admin=bool(ur.is_org_admin),

        start_date=ur.start_date,

        end_date=ur.end_date,

        status=ur.status or ("Active" if ur.is_active else "Inactive"),

        is_active=bool(ur.is_active),

        username=u.username if u else None,

        role_name=r.name if r else None,

        company_name=c.name if c else ("All Companies (Org-wide)" if (ur.is_org_admin or ur.company_id is None) else None),

        created_at=ur.created_at,

        updated_at=ur.updated_at

    )





@router.delete("/user-roles/{user_role_id}")

def delete_user_role(

    user_role_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Deletes / revokes a structured user role assignment."""

    ur = reg_db.query(models.UserRole).filter(models.UserRole.user_role_id == user_role_id).first()

    if not ur:

        raise HTTPException(status_code=404, detail="UserRole assignment not found.")



    u = reg_db.query(models.User).filter(models.User.id == ur.user_id).first()

    c = reg_db.query(models.Company).filter(models.Company.id == ur.company_id).first()

    r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()

    uname = u.username if u else str(ur.user_id)

    cname = c.name if c else str(ur.company_id)

    rname = r.name if r else str(ur.role_id)



    reg_db.delete(ur)

    reg_db.commit()
    invalidate_permissions_cache(user_id=ur.user_id)



    AuditService.log(

        db=reg_db,

        action="REVOKE_USER_ROLE_ASSIGNMENT",

        entity_type="user_role",

        entity_id=str(user_role_id),

        company_id=ur.company_id,

        organisation_id=ur.organization_id,

        user_id=current_user.id,

        username=current_user.username,

        details={

            "revoked_user": uname,

            "company": cname,

            "role": rname

        }

    )



    return {"status": "success", "message": f"Assignment of role '{rname}' in '{cname}' for user '{uname}' has been revoked."}





@router.get("/user-roles/{user_role_id}/permissions", response_model=List[schemas.PermissionOut])

def get_user_role_assignment_permissions(

    user_role_id: int,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """Returns the list of permissions granted by this user role assignment."""

    ur = reg_db.query(models.UserRole).filter(models.UserRole.user_role_id == user_role_id).first()

    if not ur:

        raise HTTPException(status_code=404, detail="UserRole assignment not found.")



    if not ur.role_id:

        return []



    perms = (

        reg_db.query(models.Permission)

        .join(models.RolePermission, models.RolePermission.permission_id == models.Permission.id)

        .filter(models.RolePermission.role_id == ur.role_id)

        .all()

    )

    return [schemas.PermissionOut.model_validate(p) for p in perms]





@router.get("/users/{user_id}/effective-permissions", response_model=schemas.UserEffectivePermissionsOut)

@router.get("/auth/user-effective-permissions", response_model=schemas.UserEffectivePermissionsOut)

def get_user_effective_permissions_endpoint(

    user_id: Optional[int] = None,

    company_id: Optional[int] = None,

    current_user: models.User = Depends(auth.get_current_user),

    reg_db: Session = Depends(get_registry_db)

):

    """

    Returns the calculated effective permissions for a user within a specific company context.

    Separates user effective permissions from the role catalog.

    """

    target_user_id = user_id or current_user.id

    target_user = reg_db.query(models.User).filter(models.User.id == target_user_id).first()

    if not target_user:

        raise HTTPException(status_code=404, detail="Target user not found.")



    target_company_id = company_id or target_user.company_id or current_user.company_id

    target_company = None

    if target_company_id:

        target_company = reg_db.query(models.Company).filter(models.Company.id == target_company_id).first()



    if not target_company:

        # Fallback to the user's organisation company or the first active company

        user_org_id = target_user.organization_id or getattr(target_user, "organisation_id", None)

        if user_org_id:

            target_company = reg_db.query(models.Company).filter(

                (models.Company.organization_id == user_org_id) |

                or_(models.Company.organization_id == user_org_id, models.Company.organisation_id == user_org_id),

                models.Company.is_active == True

            ).first()

        if not target_company:

            target_company = reg_db.query(models.Company).filter(models.Company.is_active == True).first()

        if not target_company:

            target_company = reg_db.query(models.Company).first()

        if target_company:

            target_company_id = target_company.id

        else:

            target_company_id = 1



    eff_perms = sorted(list(RBACService.get_user_effective_permissions(reg_db, target_user_id, target_company_id)))



    # Find the active role for this user in this company or system/org-wide

    ur = reg_db.query(models.UserRole).filter(

        models.UserRole.user_id == target_user_id,

        models.UserRole.company_id == target_company_id,

        models.UserRole.is_active == True

    ).first()



    if not ur:

        # Check system / org-wide role assignment (company_id is 0 or None)

        ur = reg_db.query(models.UserRole).filter(

            models.UserRole.user_id == target_user_id,

            models.UserRole.is_active == True,

            (models.UserRole.company_id == 0) | (models.UserRole.company_id.is_(None))

        ).first()



    # Collect all active role assignments for this user (company, org, system) with company/role names
    from sqlalchemy.orm import joinedload
    all_active_urs = (
        reg_db.query(models.UserRole)
        .options(joinedload(models.UserRole.role))
        .filter(
            models.UserRole.user_id == target_user_id,
            models.UserRole.is_active == True,
        )
        .all()
    )
    ur_comp_ids = {int(x.company_id) for x in all_active_urs if x.company_id}
    ur_comp_map = {
        int(c.id): c.name
        for c in reg_db.query(models.Company).filter(models.Company.id.in_(ur_comp_ids)).all()
    } if ur_comp_ids else {}

    assigned_roles: List[Dict[str, Any]] = []
    for x in all_active_urs:
        r_obj = x.role
        assigned_roles.append({
            "role_id": x.role_id,
            "role_name": r_obj.name if r_obj else target_user.role,
            "role_scope": r_obj.scope if r_obj else "company",
            "company_id": x.company_id,
            "company_name": ur_comp_map.get(int(x.company_id)) if x.company_id else (
                "Organization-Wide" if x.organization_id else "System / Global"
            ),
            "organization_id": x.organization_id,
        })

    role_id = ur.role_id if ur else None

    role_name = None

    role_scope = None

    if role_id:

        r = reg_db.query(models.Role).filter(models.Role.id == role_id).first()

        if r:

            role_name = r.name

            role_scope = r.scope

    if not role_name:

        role_name = target_user.role

        if role_name == 'SuperAdmin':

            role_scope = 'system'

        elif role_name == 'OrgAdmin':

            role_scope = 'organisation'

        else:

            role_scope = 'company'

    # Map permission codes to human-readable business capabilities
    perm_defs = {}
    if eff_perms:
        for p in reg_db.query(models.Permission).filter(models.Permission.permission_code.in_(eff_perms)).all():
            if p.permission_code:
                perm_defs[p.permission_code] = p

    capabilities = []
    for code in eff_perms:
        p = perm_defs.get(code)
        if p:
            capabilities.append({
                "code": p.permission_code,
                "name": p.name,
                "module": p.module,
                "screen": p.screen,
                "tab_name": getattr(p, "tab_name", None),
                "action": p.action,
                "description": p.description,
            })
        else:
            parts = str(code).split(":")
            mod = parts[0].replace("_", " ").replace(".", " / ").title() if parts else "General"
            act = parts[1].replace("_", " ").title() if len(parts) > 1 else "Access"
            capabilities.append({
                "code": code,
                "name": f"{act} {mod}".strip(),
                "module": mod,
                "screen": mod,
                "tab_name": None,
                "action": act.lower(),
                "description": f"Allows user to {act.lower()} in {mod}.",
            })

    return schemas.UserEffectivePermissionsOut(

        user_id=target_user.id,

        username=target_user.username,

        name=getattr(target_user, "name", None),

        company_id=target_company_id,

        company_name=target_company.name if target_company else None,

        role_id=role_id,

        role_name=role_name,

        assigned_role_name=role_name,

        role_scope=role_scope,

        is_system_admin=RBACService.is_system_admin_user(reg_db, target_user),

        is_read_only=RBACService.is_read_only_user(reg_db, target_user),

        assigned_roles=assigned_roles,

        effective_permissions=eff_perms,

        capabilities=capabilities,

    )





