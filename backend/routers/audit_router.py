import csv
import datetime
import io
import json
from typing import Any, Dict, List, Optional, Set, Tuple

from fastapi import APIRouter, Body, Depends, HTTPException, Query
from fastapi.responses import StreamingResponse
from sqlalchemy import case, or_
from sqlalchemy.orm import Session

import auth
import models
import registry_schemas as schemas
from rbac import RBACService
from services.audit_recycle_service import (
    MAX_BULK_ITEMS,
    _extract_before_after_from_details,
    build_live_status_lookup,
    evaluate_audit_reversibility,
    evaluate_recycle_item_restorable,
    format_audit_entry_for_ui,
    humanize_action,
    humanize_entity_and_module,
    perform_compensating_reversal,
    restore_recycle_bin_items,
    sync_existing_deleted_to_recycle_bin,
)
from tenant_db_manager import get_registry_db, get_tenant_db

router = APIRouter(prefix="/audit-logs", tags=["audit logs"])


def _is_super_admin(user: models.User) -> bool:
    return bool(
        (getattr(user, "is_global_admin", False) and user.role in ("SuperAdmin", "Admin"))
        or (user.role == "SuperAdmin" and getattr(user, "id", None) in (1, 16))
        or (getattr(user, "username", "") or "").lower() in ("admin", "scope_super_admin")
    )


def _resolve_scope(reg_db: Session, current_user: models.User) -> Tuple[bool, Optional[int], Optional[Set[int]]]:
    """
    Returns (is_super, org_id_if_org_admin, permitted_company_ids_or_None_for_all).
    """
    if _is_super_admin(current_user):
        return (True, None, None)

    user_org = current_user.organization_id or getattr(current_user, "organisation_id", None)
    active_urs = (
        reg_db.query(models.UserRole)
        .filter(
            models.UserRole.user_id == current_user.id,
            models.UserRole.is_active == True,
        )
        .all()
    )
    is_org_admin = current_user.role in ("OrgAdmin", "Admin") or any(bool(ur.is_org_admin) for ur in active_urs)

    if is_org_admin and user_org:
        org_comp_ids = {
            c.id for c in reg_db.query(models.Company.id).filter(
                or_(models.Company.organization_id == user_org, models.Company.organisation_id == user_org)
            ).all()
        }
        return (False, int(user_org), org_comp_ids)

    permitted: Set[int] = set()
    if current_user.company_id:
        permitted.add(int(current_user.company_id))
    for ur in active_urs:
        if ur.company_id:
            permitted.add(int(ur.company_id))
    return (False, None, permitted)


def _require_audit_perm(
    reg_db: Session,
    current_user: models.User,
    company_id: Optional[int],
    code: str,
    fallback_codes: Tuple[str, ...] = (),
):
    if _is_super_admin(current_user):
        return
    eff_cid = company_id or getattr(current_user, "company_id", None) or 0
    if RBACService.has_permission(reg_db, current_user, eff_cid, code):
        return
    for fb in fallback_codes:
        if RBACService.has_permission(reg_db, current_user, eff_cid, fb):
            return
    # Also check across user's active companies if viewing cross-company org logs
    if not company_id:
        eff_perms = RBACService.get_user_effective_permissions(reg_db, current_user.id, eff_cid)
        if code in eff_perms or any(fb in eff_perms for fb in fallback_codes):
            return
    raise HTTPException(status_code=403, detail=f"Permission required: {code}")


def _parse_date_start(s: Optional[str]) -> Optional[datetime.datetime]:
    if not s or not s.strip():
        return None
    try:
        return datetime.datetime.strptime(s.strip()[:10], "%Y-%m-%d")
    except Exception:
        return None


def _parse_date_end(s: Optional[str]) -> Optional[datetime.datetime]:
    d = _parse_date_start(s)
    if not d:
        return None
    return d.replace(hour=23, minute=59, second=59, microsecond=999999)


def _apply_audit_filters(
    query: Any,
    model_cls: Any,
    *,
    is_super: bool,
    org_admin_org_id: Optional[int],
    permitted_comp_ids: Optional[Set[int]],
    company_id: Optional[int],
    organisation_id: Optional[int],
    user_id: Optional[int],
    action: Optional[str],
    entity_type: Optional[str],
    module: Optional[str],
    entity_id: Optional[str],
    date_from: Optional[str],
    date_to: Optional[str],
    search: Optional[str],
) -> Optional[Any]:
    if not is_super:
        if org_admin_org_id is not None:
            comp_list = list(permitted_comp_ids or [])
            if comp_list:
                query = query.filter(
                    or_(
                        model_cls.organisation_id == org_admin_org_id,
                        model_cls.company_id.in_(comp_list),
                    )
                )
            else:
                query = query.filter(model_cls.organisation_id == org_admin_org_id)
        else:
            if not permitted_comp_ids:
                return None
            query = query.filter(model_cls.company_id.in_(list(permitted_comp_ids)))

    if company_id:
        query = query.filter(model_cls.company_id == company_id)
    if organisation_id:
        query = query.filter(model_cls.organisation_id == organisation_id)
    if user_id:
        query = query.filter(model_cls.user_id == user_id)
    if action and action.upper() != "ALL":
        query = query.filter(model_cls.action == action)
    if entity_type and entity_type.upper() != "ALL":
        query = query.filter(model_cls.entity_type == entity_type)
    if module and module.upper() != "ALL":
        # Match stored module OR entity types belonging to module
        matching_etypes = [k for k, (_, mod) in _ENTITY_MODULE_MAP_ITEMS() if mod == module]
        if matching_etypes:
            query = query.filter(or_(model_cls.module == module, model_cls.entity_type.in_(matching_etypes)))
        else:
            query = query.filter(model_cls.module == module)
    if entity_id and entity_id.strip():
        query = query.filter(model_cls.entity_id == entity_id.strip())

    dt_from = _parse_date_start(date_from)
    if dt_from:
        query = query.filter(model_cls.created_at >= dt_from)
    dt_to = _parse_date_end(date_to)
    if dt_to:
        query = query.filter(model_cls.created_at <= dt_to)

    if search and search.strip():
        pat = f"%{search.strip()}%"
        query = query.filter(
            or_(
                model_cls.username.ilike(pat),
                model_cls.entity_type.ilike(pat),
                model_cls.entity_id.ilike(pat),
                model_cls.entity_label.ilike(pat),
                model_cls.summary.ilike(pat),
                model_cls.action.ilike(pat),
                model_cls.details.ilike(pat),
            )
        )
    return query


def _ENTITY_MODULE_MAP_ITEMS():
    from services.audit_recycle_service import ENTITY_METADATA
    return ENTITY_METADATA.items()


def _fetch_enriched_logs(
    reg_db: Session,
    tenant_db: Optional[Session],
    *,
    current_user: models.User,
    company_id: Optional[int],
    organisation_id: Optional[int],
    user_id: Optional[int],
    action: Optional[str],
    entity_type: Optional[str],
    module: Optional[str],
    entity_id: Optional[str],
    date_from: Optional[str],
    date_to: Optional[str],
    search: Optional[str],
    reversible_only: bool = False,
    limit: int,
    offset: int,
) -> Tuple[List[Dict[str, Any]], int]:
    is_super, org_admin_org_id, permitted_comp_ids = _resolve_scope(reg_db, current_user)
    base_q = _apply_audit_filters(
        reg_db.query(models.AuditLog),
        models.AuditLog,
        is_super=is_super,
        org_admin_org_id=org_admin_org_id,
        permitted_comp_ids=permitted_comp_ids,
        company_id=company_id,
        organisation_id=organisation_id,
        user_id=user_id,
        action=action,
        entity_type=entity_type,
        module=module,
        entity_id=entity_id,
        date_from=date_from,
        date_to=date_to,
        search=search,
    )
    if base_q is None:
        return ([], 0)

    if reversible_only:
        cand_types = (
            "transaction",
            "transactions",
            "stock_adjustment",
            "stock_adjustments",
            "wage_record",
            "wage_records",
            "payroll",
            "payrolls",
            "gst_invoice",
            "gst_invoices",
            "purchase_invoice",
            "purchase_invoices",
        )
        base_q = base_q.filter(models.AuditLog.entity_type.in_(cand_types))
        logs = base_q.order_by(models.AuditLog.id.desc()).all()
        total = len(logs)
    else:
        total = base_q.count()
        logs = base_q.order_by(models.AuditLog.id.desc()).offset(offset).limit(limit).all()

    # Merge tenant DB logs if company uses a separate isolated DB
    if tenant_db is not None and tenant_db.bind is not reg_db.bind:
        t_q = _apply_audit_filters(
            tenant_db.query(models.AuditLog),
            models.AuditLog,
            is_super=is_super,
            org_admin_org_id=org_admin_org_id,
            permitted_comp_ids=permitted_comp_ids,
            company_id=company_id,
            organisation_id=organisation_id,
            user_id=user_id,
            action=action,
            entity_type=entity_type,
            module=module,
            entity_id=entity_id,
            date_from=date_from,
            date_to=date_to,
            search=search,
        )
        if t_q is not None:
            t_total = t_q.count()
            t_logs = t_q.order_by(models.AuditLog.id.desc()).offset(0).limit(offset + limit).all()
            seen = {(r.id, r.action, str(r.created_at)) for r in logs}
            for tr in t_logs:
                k = (tr.id, tr.action, str(tr.created_at))
                if k not in seen:
                    logs.append(tr)
            logs.sort(key=lambda r: (r.created_at or datetime.datetime.min, r.id or 0), reverse=True)
            logs = logs[offset : offset + limit]
            total = max(total, t_total)

    if not logs:
        return ([], total)

    user_ids = {int(r.user_id) for r in logs if r.user_id}
    usernames = {r.username.lower() for r in logs if r.username}
    comp_ids = {int(r.company_id) for r in logs if r.company_id}
    org_ids = {int(r.organisation_id) for r in logs if r.organisation_id}

    users_list = (
        reg_db.query(models.User)
        .filter(
            or_(
                models.User.id.in_(list(user_ids)) if user_ids else False,
                models.User.username.in_(list(usernames)) if usernames else False,
            )
        )
        .all()
        if (user_ids or usernames)
        else []
    )
    users_by_id = {u.id: u for u in users_list}
    users_by_name = {u.username.lower(): u for u in users_list if u.username}

    company_names = (
        {c.id: c.name for c in reg_db.query(models.Company).filter(models.Company.id.in_(list(comp_ids))).all()}
        if comp_ids
        else {}
    )
    org_names = (
        {o.organization_id: o.org_name for o in reg_db.query(models.Organization).filter(models.Organization.organization_id.in_(list(org_ids))).all()}
        if org_ids
        else {}
    )

    # Check matching open RecycleBinItem entries for quick Jump-to-Restore / Reverse markers
    eids = {str(r.entity_id) for r in logs if r.entity_id}
    binned_lookup: Dict[Tuple[str, str], int] = {}
    if eids:
        db_for_bin = tenant_db or reg_db
        try:
            bin_rows = (
                db_for_bin.query(models.RecycleBinItem.id, models.RecycleBinItem.entity_type, models.RecycleBinItem.entity_id)
                .filter(
                    models.RecycleBinItem.status == "BINNED",
                    models.RecycleBinItem.entity_id.in_(list(eids)),
                )
                .all()
            )
            for bid, bet, beid in bin_rows:
                binned_lookup[((bet or "").lower(), str(beid or ""))] = bid
        except Exception:
            pass

    live_lookup = build_live_status_lookup(tenant_db or reg_db, logs)
    formatted = []
    for r in logs:
        item = format_audit_entry_for_ui(
            entry=r,
            users_by_id=users_by_id,
            users_by_name=users_by_name,
            company_names=company_names,
            org_names=org_names,
            binned_lookup=binned_lookup,
        )
        _b, after_d = _extract_before_after_from_details(getattr(r, "details", None))
        is_rev, rev_reason = evaluate_audit_reversibility(
            getattr(r, "entity_type", None),
            getattr(r, "action", None),
            getattr(r, "entity_id", None),
            after_data=after_d,
            live_lookup=live_lookup,
        )
        item["is_reversible"] = is_rev
        item["reversibility_reason"] = rev_reason
        if reversible_only and not is_rev:
            continue
        formatted.append(item)
    if reversible_only:
        rev_total = len(formatted)
        return (formatted[offset : offset + limit], rev_total)
    return (formatted, total)


@router.get("", response_model=List[schemas.AuditLogOut])
def list_audit_logs(
    company_id: Optional[int] = Query(None),
    organisation_id: Optional[int] = Query(None),
    user_id: Optional[int] = Query(None),
    action: Optional[str] = Query(None),
    entity_type: Optional[str] = Query(None),
    module: Optional[str] = Query(None),
    entity_id: Optional[str] = Query(None),
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    limit: int = Query(100, ge=1, le=500),
    offset: int = Query(0, ge=0),
    skip: Optional[int] = Query(None, ge=0),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """Retrieves human-readable activity logs with server-side filters and RBAC enforcement."""
    _require_audit_perm(reg_db, current_user, company_id, "system.audit.view", ("audit.view", "audit.read"))
    eff_offset = skip if (skip is not None and offset == 0) else offset
    items, _ = _fetch_enriched_logs(
        reg_db,
        tenant_db,
        current_user=current_user,
        company_id=company_id,
        organisation_id=organisation_id,
        user_id=user_id,
        action=action,
        entity_type=entity_type,
        module=module,
        entity_id=entity_id,
        date_from=date_from,
        date_to=date_to,
        search=search,
        limit=limit,
        offset=eff_offset,
    )
    return items


@router.get("/paginated")
def list_audit_logs_paginated(
    company_id: Optional[int] = Query(None),
    organisation_id: Optional[int] = Query(None),
    user_id: Optional[int] = Query(None),
    action: Optional[str] = Query(None),
    entity_type: Optional[str] = Query(None),
    module: Optional[str] = Query(None),
    entity_id: Optional[str] = Query(None),
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    reversible_only: bool = Query(False),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """Paginated activity logs + distinct filter options (actors, actions, modules, entity types)."""
    _require_audit_perm(reg_db, current_user, company_id, "system.audit.view", ("audit.view", "audit.read"))
    items, total = _fetch_enriched_logs(
        reg_db,
        tenant_db,
        current_user=current_user,
        company_id=company_id,
        organisation_id=organisation_id,
        user_id=user_id,
        action=action,
        entity_type=entity_type,
        module=module,
        entity_id=entity_id,
        date_from=date_from,
        date_to=date_to,
        search=search,
        reversible_only=reversible_only,
        limit=limit,
        offset=offset,
    )

    is_super, org_admin_org_id, permitted_comp_ids = _resolve_scope(reg_db, current_user)
    opt_q = _apply_audit_filters(
        reg_db.query(models.AuditLog),
        models.AuditLog,
        is_super=is_super,
        org_admin_org_id=org_admin_org_id,
        permitted_comp_ids=permitted_comp_ids,
        company_id=company_id,
        organisation_id=organisation_id,
        user_id=None,
        action=None,
        entity_type=None,
        module=None,
        entity_id=None,
        date_from=None,
        date_to=None,
        search=None,
    )
    distinct_actions: List[Dict[str, str]] = []
    distinct_entities: List[Dict[str, str]] = []
    distinct_modules: List[str] = []
    distinct_actors: List[Dict[str, Any]] = []
    if opt_q is not None:
        raw_actions = [r[0] for r in opt_q.with_entities(models.AuditLog.action).distinct().limit(100).all() if r[0]]
        distinct_actions = sorted(
            [{"code": a, "label": humanize_action(a)} for a in raw_actions],
            key=lambda x: x["label"],
        )
        raw_entities = [r[0] for r in opt_q.with_entities(models.AuditLog.entity_type).distinct().limit(100).all() if r[0]]
        mod_set: Set[str] = set()
        for et in raw_entities:
            ename, mname = humanize_entity_and_module(et)
            mod_set.add(mname)
            distinct_entities.append({"code": et, "label": ename, "module": mname})
        distinct_entities.sort(key=lambda x: x["label"])
        distinct_modules = sorted(mod_set)
        raw_actors = opt_q.with_entities(models.AuditLog.user_id, models.AuditLog.username).distinct().limit(100).all()
        actor_ids = [uid for uid, _uname in raw_actors if uid]
        actor_user_map = (
            {u.id: u for u in reg_db.query(models.User).filter(models.User.id.in_(actor_ids)).all()}
            if actor_ids
            else {}
        )
        seen_uid: Set[int] = set()
        for uid, uname in raw_actors:
            if uid and uid not in seen_uid:
                seen_uid.add(uid)
                u_obj = actor_user_map.get(uid)
                full_name = (u_obj.name if u_obj and u_obj.name else None) or uname or f"User #{uid}"
                distinct_actors.append({
                    "id": uid,
                    "username": uname or (u_obj.username if u_obj else f"User #{uid}"),
                    "name": full_name,
                })
        distinct_actors.sort(key=lambda x: str(x["name"]).lower())

    return {
        "items": [schemas.AuditLogOut.model_validate(it).model_dump() for it in items],
        "total": total,
        "limit": limit,
        "offset": offset,
        "filter_options": {
            "actions": distinct_actions,
            "entity_types": distinct_entities,
            "modules": distinct_modules,
            "actors": distinct_actors,
        },
    }


@router.get("/export")
def export_audit_logs_csv(
    company_id: Optional[int] = Query(None),
    organisation_id: Optional[int] = Query(None),
    user_id: Optional[int] = Query(None),
    action: Optional[str] = Query(None),
    entity_type: Optional[str] = Query(None),
    module: Optional[str] = Query(None),
    entity_id: Optional[str] = Query(None),
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """Exports human-readable activity logs as CSV."""
    _require_audit_perm(reg_db, current_user, company_id, "system.audit.export", ("system.audit.view",))
    items, _ = _fetch_enriched_logs(
        reg_db,
        tenant_db,
        current_user=current_user,
        company_id=company_id,
        organisation_id=organisation_id,
        user_id=user_id,
        action=action,
        entity_type=entity_type,
        module=module,
        entity_id=entity_id,
        date_from=date_from,
        date_to=date_to,
        search=search,
        limit=500,
        offset=0,
    )
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(["ID", "Date & Time (UTC)", "User", "Module", "Action", "Record Type", "Record Name", "Record ID", "Company", "Summary", "Changes"])
    for it in items:
        ch_str = "; ".join(
            f"{c.get('field')}: {c.get('before') or '-'} -> {c.get('after') or '-'}"
            for c in (it.get("changes") or [])
        )
        writer.writerow([
            it.get("id"),
            it.get("created_at"),
            it.get("actor_name") or it.get("username") or "System",
            it.get("module") or "",
            it.get("action_label") or it.get("action"),
            it.get("entity_name") or it.get("entity_type") or "",
            it.get("entity_label") or "",
            it.get("entity_id") or "",
            it.get("company_name") or "",
            it.get("summary") or "",
            ch_str,
        ])
    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=ssms_activity_history.csv"},
    )


# ==============================================================================
# SAFE RECYCLE BIN & COMPENSATING REVERSAL ENDPOINTS
# ==============================================================================

@router.get("/recycle-bin")
def list_recycle_bin(
    company_id: Optional[int] = Query(None),
    status: str = Query("BINNED"),
    restorable_only: Optional[bool] = Query(None),
    module: Optional[str] = Query(None),
    entity_type: Optional[str] = Query(None),
    user_id: Optional[int] = Query(None),
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """Lists eligible deleted/reversed records stored in the safe Recycle Bin."""
    _require_audit_perm(reg_db, current_user, company_id, "system.recycle_bin.view", ("system.audit.view",))
    is_super, org_admin_org_id, permitted_comp_ids = _resolve_scope(reg_db, current_user)
    db = tenant_db or reg_db

    # On first view when Recycle Bin is empty, safely index any genuine existing
    # soft-decommissioned assets & unindexed historical AuditLog deletions.
    if db.query(models.RecycleBinItem.id).limit(1).first() is None:
        try:
            sync_stats = sync_existing_deleted_to_recycle_bin(
                db,
                company_id=company_id,
                organisation_id=None if is_super else org_admin_org_id,
            )
            if any(v > 0 for v in sync_stats.values()):
                db.commit()
        except Exception:
            db.rollback()

    q = db.query(models.RecycleBinItem)
    if not is_super:
        if org_admin_org_id is not None:
            comp_list = list(permitted_comp_ids or [])
            if comp_list:
                q = q.filter(or_(models.RecycleBinItem.organisation_id == org_admin_org_id, models.RecycleBinItem.company_id.in_(comp_list)))
            else:
                q = q.filter(models.RecycleBinItem.organisation_id == org_admin_org_id)
        else:
            if not permitted_comp_ids:
                return {"items": [], "total": 0, "limit": limit, "offset": offset}
            q = q.filter(models.RecycleBinItem.company_id.in_(list(permitted_comp_ids)))

    if company_id:
        q = q.filter(models.RecycleBinItem.company_id == company_id)

    binned_scope_q = q.filter(models.RecycleBinItem.status == "BINNED")
    restorable_count = binned_scope_q.filter(
        models.RecycleBinItem.restore_strategy.in_(["restore_record", "reactivate"])
    ).count()
    snapshot_only_count = binned_scope_q.filter(
        models.RecycleBinItem.restore_strategy == "unsupported_partial_snapshot"
    ).count()

    if status and status.upper() != "ALL":
        q = q.filter(models.RecycleBinItem.status == status.upper())
    if restorable_only is True:
        q = q.filter(models.RecycleBinItem.restore_strategy.in_(["restore_record", "reactivate"]))
    elif restorable_only is False:
        q = q.filter(models.RecycleBinItem.restore_strategy == "unsupported_partial_snapshot")
    if module and module.upper() != "ALL":
        q = q.filter(models.RecycleBinItem.module == module)
    if entity_type and entity_type.upper() != "ALL":
        q = q.filter(models.RecycleBinItem.entity_type == entity_type)
    if user_id:
        q = q.filter(models.RecycleBinItem.deleted_by_user_id == user_id)
    dt_from = _parse_date_start(date_from)
    if dt_from:
        q = q.filter(models.RecycleBinItem.deleted_at >= dt_from)
    dt_to = _parse_date_end(date_to)
    if dt_to:
        q = q.filter(models.RecycleBinItem.deleted_at <= dt_to)
    if search and search.strip():
        pat = f"%{search.strip()}%"
        q = q.filter(
            or_(
                models.RecycleBinItem.entity_label.ilike(pat),
                models.RecycleBinItem.summary.ilike(pat),
                models.RecycleBinItem.deleted_by_username.ilike(pat),
                models.RecycleBinItem.entity_id.ilike(pat),
            )
        )

    total = q.count()
    restorable_rank = case(
        (models.RecycleBinItem.restore_strategy.in_(["restore_record", "reactivate"]), 0),
        else_=1,
    )
    rows = (
        q.order_by(
            restorable_rank.asc(),
            models.RecycleBinItem.deleted_at.desc(),
            models.RecycleBinItem.id.desc(),
        )
        .offset(offset)
        .limit(limit)
        .all()
    )

    uids = {r.deleted_by_user_id for r in rows if r.deleted_by_user_id}
    cids = {r.company_id for r in rows if r.company_id}
    user_map = (
        {u.id: u for u in reg_db.query(models.User).filter(models.User.id.in_(list(uids))).all()}
        if uids
        else {}
    )
    comp_map = (
        {c.id: c.name for c in reg_db.query(models.Company).filter(models.Company.id.in_(list(cids))).all()}
        if cids
        else {}
    )

    items = []
    for r in rows:
        u = user_map.get(r.deleted_by_user_id) if r.deleted_by_user_id else None
        ename, _ = humanize_entity_and_module(r.entity_type)
        preview = None
        try:
            parsed = json.loads(r.snapshot_json or "{}")
            preview = parsed.get("parent") if isinstance(parsed, dict) else None
        except Exception:
            preview = None
        can_rest, non_rest_reason = evaluate_recycle_item_restorable(r)
        items.append(
            schemas.RecycleBinItemOut(
                id=r.id,
                organisation_id=r.organisation_id,
                company_id=r.company_id,
                company_name=comp_map.get(r.company_id) if r.company_id else None,
                module=r.module,
                entity_type=r.entity_type,
                entity_name=ename,
                entity_id=r.entity_id,
                entity_label=r.entity_label,
                action=r.action,
                record_kind=r.record_kind,
                restore_strategy=r.restore_strategy,
                status=r.status,
                summary=r.summary,
                snapshot_preview=preview,
                deleted_by_user_id=r.deleted_by_user_id,
                deleted_by_username=r.deleted_by_username,
                deleted_by_name=(u.name if u and u.name else r.deleted_by_username),
                deleted_by_profile_pic=r.deleted_by_profile_pic or (u.profile_pic if u else None),
                deleted_at=r.deleted_at,
                restored_by_user_id=r.restored_by_user_id,
                restored_by_username=r.restored_by_username,
                restored_at=r.restored_at,
                reversal_ref=r.reversal_ref,
                audit_log_id=r.audit_log_id,
                can_restore=can_rest,
                non_restorable_reason=non_rest_reason,
            ).model_dump()
        )
    return {
        "items": items,
        "total": total,
        "restorable_count": restorable_count,
        "snapshot_only_count": snapshot_only_count,
        "limit": limit,
        "offset": offset,
    }


@router.post("/recycle-bin/sync-historical")
def sync_historical_recycle_bin(
    company_id: Optional[int] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """Idempotently scans existing soft-decommissioned assets & unindexed historical deletion audit logs."""
    _require_audit_perm(reg_db, current_user, company_id, "system.recycle_bin.view", ("system.audit.view",))
    is_super, org_admin_org_id, _ = _resolve_scope(reg_db, current_user)
    db = tenant_db or reg_db
    stats = sync_existing_deleted_to_recycle_bin(
        db,
        company_id=company_id,
        organisation_id=None if is_super else org_admin_org_id,
    )
    db.commit()
    return {"status": "synced", **stats}


@router.post("/recycle-bin/{item_id}/restore")
def restore_single_recycle_bin_item(
    item_id: int,
    company_id: Optional[int] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """Safely restores one deleted/decommissioned record from Recycle Bin."""
    _require_audit_perm(reg_db, current_user, company_id, "system.recycle_bin.restore")
    is_super, _, permitted_comp_ids = _resolve_scope(reg_db, current_user)
    db = tenant_db or reg_db
    results = restore_recycle_bin_items(
        db,
        [item_id],
        current_user,
        allowed_company_ids=None if is_super else permitted_comp_ids,
        reg_db=reg_db,
    )
    db.commit()
    return {"status": "restored", "results": results}


@router.post("/recycle-bin/bulk-restore")
def bulk_restore_recycle_bin(
    payload: Dict[str, Any] = Body(...),
    company_id: Optional[int] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """
    Restores an explicit list of selected Recycle Bin item IDs (capped at MAX_BULK_ITEMS).
    Never exposes an unrestricted restore-all endpoint.
    """
    _require_audit_perm(reg_db, current_user, company_id, "system.recycle_bin.restore")
    raw_ids = payload.get("ids")
    if not isinstance(raw_ids, list) or not raw_ids:
        raise HTTPException(status_code=400, detail="Explicit 'ids' selection list is required.")
    is_super, _, permitted_comp_ids = _resolve_scope(reg_db, current_user)
    db = tenant_db or reg_db
    results = restore_recycle_bin_items(
        db,
        [int(x) for x in raw_ids],
        current_user,
        allowed_company_ids=None if is_super else permitted_comp_ids,
        reg_db=reg_db,
    )
    db.commit()
    return {"status": "restored", "restored_count": len(results), "results": results}


@router.post("/reverse")
def compensating_reverse_records(
    payload: Dict[str, Any] = Body(...),
    company_id: Optional[int] = Query(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """
    Creates proper compensating contra/reversal entries for selected financial/stock records
    without deleting accounting history.
    """
    _require_audit_perm(
        reg_db,
        current_user,
        company_id,
        "system.recycle_bin.reverse",
        ("ledger.vouchers.reverse", "system.recycle_bin.restore"),
    )
    items = payload.get("items")
    if not isinstance(items, list) or not items:
        raise HTTPException(status_code=400, detail="Explicit 'items' list is required.")
    is_super, _, permitted_comp_ids = _resolve_scope(reg_db, current_user)
    db = tenant_db or reg_db
    results = perform_compensating_reversal(
        db,
        items,
        current_user,
        allowed_company_ids=None if is_super else permitted_comp_ids,
        reg_db=reg_db,
    )
    db.commit()
    return {"status": "reversed", "reversed_count": len(results), "results": results}


@router.delete("/recycle-bin/purge")
def purge_recycle_bin_snapshots(
    payload: Dict[str, Any] = Body(...),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    tenant_db: Session = Depends(get_tenant_db),
):
    """Strictly SuperAdmin-only permanent removal of archived Recycle Bin snapshot rows (preserves accounting history & audit trail)."""
    if not _is_super_admin(current_user):
        raise HTTPException(status_code=403, detail="Only Global SuperAdmin can permanently purge Recycle Bin snapshots.")
    raw_ids = payload.get("ids")
    if not isinstance(raw_ids, list) or not raw_ids:
        raise HTTPException(status_code=400, detail="Explicit 'ids' list is required.")
    clean_ids = list(dict.fromkeys(int(x) for x in raw_ids))
    if len(clean_ids) > MAX_BULK_ITEMS:
        raise HTTPException(status_code=400, detail=f"Bulk purge is capped at {MAX_BULK_ITEMS} selected items.")

    db = tenant_db or reg_db
    rows = db.query(models.RecycleBinItem).filter(models.RecycleBinItem.id.in_(clean_ids)).all()
    if not rows:
        raise HTTPException(status_code=404, detail="No matching Recycle Bin snapshots found.")

    purged_labels = [f"{r.entity_type}#{r.entity_id}" for r in rows]
    for r in rows:
        db.delete(r)

    db.add(
        models.AuditLog(
            organisation_id=getattr(current_user, "organization_id", None),
            company_id=getattr(current_user, "company_id", None),
            user_id=current_user.id,
            username=current_user.username,
            actor_profile_pic=getattr(current_user, "profile_pic", None),
            action="PURGE_RECYCLE_BIN",
            entity_type="recycle_bin_items",
            entity_id=",".join(str(x) for x in clean_ids),
            module="System Administration",
            entity_label=f"{len(rows)} Snapshot(s)",
            summary=f"Purged {len(rows)} Recycle Bin snapshot(s): {', '.join(purged_labels[:5])}",
            details=json.dumps({"purged_ids": clean_ids, "records": purged_labels}, default=str),
            created_at=datetime.datetime.now(datetime.timezone.utc),
        )
    )
    db.commit()
    return {"status": "purged", "purged_count": len(rows)}
