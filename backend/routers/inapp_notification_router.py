"""In-App Notification Center API Router.

Provides hierarchy-aware, RBAC-scoped, paginated notifications with:
- Real-time unread counts & watermark-based Mark All as Read
- Multi-criteria filters (company, module, type, actor user, date range, search)
- Asset expiry reminder interval configuration and safe sync
"""
from __future__ import annotations

import datetime
import json
from typing import Any, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from pydantic import BaseModel
from sqlalchemy import and_, case, func, or_
from sqlalchemy.orm import Session, joinedload

import auth
import database
import models
from rbac import RBACService
from services.inapp_notification_service import (
    InAppNotificationService,
    ensure_inapp_notification_tables,
    get_notification_action_configs,
    save_notification_action_configs,
)
from tenant_db_manager import get_registry_db

router = APIRouter(prefix="/api/v1/inapp-notifications", tags=["In-App Notifications"])


class ExpiryIntervalsUpdate(BaseModel):
    intervals: list[int]


class NotificationActionToggleItem(BaseModel):
    action_key: str
    enabled: bool


class NotificationActionConfigUpdate(BaseModel):
    scope: str = "company"
    organisation_id: Optional[int] = None
    company_id: Optional[int] = None
    items: list[NotificationActionToggleItem]


def _resolve_user_scope_and_companies(
    reg_db: Session,
    current_user: models.User,
) -> dict[str, Any]:
    is_super = RBACService.is_system_admin_user(reg_db, current_user)
    active_roles = (
        reg_db.query(models.UserRole)
        .options(joinedload(models.UserRole.role))
        .filter(
            models.UserRole.user_id == current_user.id,
            or_(
                models.UserRole.is_active == True,
                models.UserRole.is_active.is_(None),
                models.UserRole.status == "Active",
            ),
        )
        .all()
    )

    org_ids: set[int] = set()
    if getattr(current_user, "organization_id", None):
        org_ids.add(int(current_user.organization_id))
    for ur in active_roles:
        if ur.organization_id:
            org_ids.add(int(ur.organization_id))

    comp_ids: set[int] = set()
    if getattr(current_user, "company_id", None):
        comp_ids.add(int(current_user.company_id))
    for ur in active_roles:
        if ur.company_id:
            comp_ids.add(int(ur.company_id))

    is_org_level = False
    if not is_super:
        role_norm = (getattr(current_user, "role", "") or "").lower().replace(" ", "").replace("_", "")
        if role_norm in ("orgadmin", "organizationadmin", "organisationadmin", "owner", "director", "ceo", "managingdirector"):
            is_org_level = True
        for ur in active_roles:
            r = getattr(ur, "role", None)
            r_scope = (getattr(r, "scope", "") or "").lower().strip()
            if ur.is_org_admin or r_scope in ("organisation", "organization") or (ur.organization_id and not ur.company_id):
                is_org_level = True
                break

    if is_super:
        all_orgs = reg_db.query(models.Organization).all()
        all_comps = reg_db.query(models.Company).all()
        org_ids = {o.id for o in all_orgs}
        comp_ids = {c.id for c in all_comps}
    elif is_org_level and org_ids:
        org_comps = reg_db.query(models.Company).filter(
            or_(
                models.Company.organization_id.in_(org_ids),
                models.Company.organisation_id.in_(org_ids),
            ),
            or_(models.Company.is_active == True, models.Company.is_active.is_(None)),
        ).all()
        for c in org_comps:
            comp_ids.add(int(c.id))
    elif not org_ids and comp_ids:
        comps = reg_db.query(models.Company).filter(models.Company.id.in_(comp_ids)).all()
        for c in comps:
            oid = getattr(c, "organisation_id", None) or getattr(c, "organization_id", None)
            if oid:
                org_ids.add(int(oid))

    return {
        "is_super": is_super,
        "is_org_level": is_org_level,
        "org_ids": org_ids,
        "comp_ids": comp_ids,
    }


def _perm_matches(effective_perms: set[str], required_perm: Optional[str]) -> bool:
    if not required_perm:
        return True
    if "*" in effective_perms or "*:*" in effective_perms:
        return True
    req = required_perm.strip().lower()
    if req in effective_perms:
        return True
    mod = req.replace(":", ".").split(".")[0]
    if f"{mod}.*" in effective_perms or f"{mod}:*" in effective_perms:
        return True
    if f"{mod}:read" in effective_perms or f"{mod}.view" in effective_perms:
        return True
    # Normalize dotted vs colon permissions
    alt_colon = req.replace(".", ":")
    alt_dot = req.replace(":", ".")
    if alt_colon in effective_perms or alt_dot in effective_perms:
        return True
    if mod == "hr" and any(p.startswith("hr.") or p.startswith("hr:") for p in effective_perms):
        return True
    if mod == "assets" and any(p.startswith("assets") or p.startswith("universal_assets") for p in effective_perms):
        return True
    return False


def _filter_by_rbac(
    reg_db: Session,
    current_user: models.User,
    scope_info: dict[str, Any],
    rows: list[Any],
) -> list[Any]:
    if scope_info["is_super"]:
        return rows
    perm_cache: dict[int, set[str]] = {}
    visible: list[Any] = []
    for item in rows:
        n = item[0] if isinstance(item, tuple) else item
        req_perm = getattr(n, "required_permission", None)
        if not req_perm or getattr(n, "notification_type", "") == "app_update":
            visible.append(item)
            continue
        cid = getattr(n, "company_id", None) or 0
        if cid not in perm_cache:
            perm_cache[cid] = {
                p.strip().lower()
                for p in RBACService.get_user_effective_permissions(reg_db, current_user.id, cid)
            }
        if _perm_matches(perm_cache[cid], req_perm):
            visible.append(item)
    return visible


def _build_base_scope_filter(
    scope_info: dict[str, Any],
    filter_company_id: Optional[int],
    header_company_id: Optional[int],
):
    is_super = scope_info["is_super"]
    is_org_level = scope_info["is_org_level"]
    org_ids = scope_info["org_ids"]
    comp_ids = scope_info["comp_ids"]

    N = models.InAppNotification

    if filter_company_id is not None:
        if not is_super and filter_company_id not in comp_ids:
            raise HTTPException(
                status_code=403,
                detail="Access denied: requested company is outside your authorized scope.",
            )
        return or_(N.company_id == filter_company_id, N.notification_type == "app_update")

    if is_super:
        if header_company_id is not None and header_company_id > 0:
            # System admin inside a company context sees that company + system/app_update notifications
            return or_(
                N.company_id == header_company_id,
                N.company_id.is_(None),
                N.notification_type == "app_update",
            )
        return True

    if is_org_level:
        allowed_clauses = [N.notification_type == "app_update"]
        if comp_ids:
            allowed_clauses.append(N.company_id.in_(comp_ids))
        if org_ids:
            allowed_clauses.append(and_(N.organisation_id.in_(org_ids), N.company_id.is_(None)))
        return and_(N.min_scope != "system", or_(*allowed_clauses))

    # Strict Company-Level isolation: never expose other companies or org-wide non-company records
    if not comp_ids:
        return N.notification_type == "app_update"
    scoped_cids = {header_company_id} if (header_company_id and header_company_id in comp_ids) else comp_ids
    return and_(
        N.min_scope == "company",
        or_(N.company_id.in_(scoped_cids), N.notification_type == "app_update"),
    )


def _serialize_notification(
    n: models.InAppNotification,
    state: Optional[models.InAppNotificationUserState],
    watermark_ts: Optional[datetime.datetime],
    actor_pic_override: Optional[str] = None,
) -> dict[str, Any]:
    if state is not None:
        is_read = bool(state.is_read)
    elif watermark_ts is not None and n.created_at is not None:
        is_read = n.created_at <= watermark_ts
    else:
        is_read = False

    changes: list[dict[str, Any]] = []
    if n.changes_summary:
        try:
            decoded = json.loads(n.changes_summary)
            if isinstance(decoded, list):
                changes = decoded
        except Exception:
            pass

    target_params: dict[str, Any] = {}
    if n.target_params_json:
        try:
            decoded_p = json.loads(n.target_params_json)
            if isinstance(decoded_p, dict):
                target_params = decoded_p
        except Exception:
            pass

    resolved_pic = (
        actor_pic_override.strip()
        if isinstance(actor_pic_override, str) and actor_pic_override.strip()
        else (n.actor_profile_pic.strip() if isinstance(n.actor_profile_pic, str) and n.actor_profile_pic.strip() else None)
    )

    return {
        "id": n.id,
        "event_key": n.event_key,
        "organisation_id": n.organisation_id,
        "company_id": n.company_id,
        "company_name": n.company_name,
        "actor_user_id": n.actor_user_id,
        "actor_name": n.actor_name or "System",
        "actor_profile_pic": resolved_pic,
        "notification_type": n.notification_type,
        "module": n.module,
        "section": n.section,
        "action": n.action,
        "entity_type": n.entity_type,
        "entity_id": n.entity_id,
        "entity_name": n.entity_name,
        "title": n.title,
        "message": n.message,
        "changes": changes,
        "media_url": n.media_url,
        "fallback_icon": n.fallback_icon,
        "target_route": n.target_route,
        "target_params": target_params,
        "required_permission": n.required_permission,
        "min_scope": n.min_scope,
        "is_read": is_read,
        "created_at": n.created_at.isoformat() if n.created_at else None,
    }


@router.get("")
def list_notifications(
    page: int = Query(1, ge=1),
    page_size: int = Query(25, ge=1, le=100),
    company_id: Optional[int] = Query(None),
    module: Optional[str] = Query(None),
    notification_type: Optional[str] = Query(None),
    actor_user_id: Optional[int] = Query(None),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    is_read: Optional[bool] = Query(None),
    search: Optional[str] = Query(None),
    sync_expiries: bool = Query(False),
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    ensure_inapp_notification_tables(db)
    scope_info = _resolve_user_scope_and_companies(reg_db, current_user)

    if sync_expiries:
        sync_targets = (
            [company_id]
            if company_id and company_id in scope_info["comp_ids"]
            else (
                [x_company_id]
                if x_company_id and x_company_id in scope_info["comp_ids"]
                else list(scope_info["comp_ids"])[:5]
            )
        )
        for cid in sync_targets:
            InAppNotificationService.sync_asset_expiry_notifications(db, cid)

    N = models.InAppNotification
    S = models.InAppNotificationUserState

    scope_cond = _build_base_scope_filter(scope_info, company_id, x_company_id)

    wm_row = (
        db.query(models.InAppNotificationWatermark)
        .filter(models.InAppNotificationWatermark.user_id == current_user.id)
        .first()
    )
    watermark_ts = wm_row.mark_all_read_before if wm_row else None

    q = (
        db.query(N, S)
        .outerjoin(
            S,
            and_(S.notification_id == N.id, S.user_id == current_user.id),
        )
        .filter(
            scope_cond,
            or_(S.id.is_(None), S.is_deleted == False),
        )
    )

    if module and module.strip() and module.strip().lower() != "all":
        q = q.filter(N.module == module.strip())
    if notification_type and notification_type.strip() and notification_type.strip().lower() != "all":
        nt_clean = notification_type.strip().lower()
        if nt_clean in ("activity", "record_activity"):
            q = q.filter(N.notification_type.in_(["activity", "record_activity"]))
        else:
            q = q.filter(N.notification_type == notification_type.strip())
    if actor_user_id is not None:
        q = q.filter(N.actor_user_id == actor_user_id)
    if from_date and from_date.strip():
        try:
            d_from = datetime.datetime.fromisoformat(from_date.strip()[:10])
            q = q.filter(N.created_at >= d_from)
        except Exception:
            pass
    if to_date and to_date.strip():
        try:
            d_to = datetime.datetime.fromisoformat(to_date.strip()[:10]) + datetime.timedelta(days=1)
            q = q.filter(N.created_at < d_to)
        except Exception:
            pass
    if search and search.strip():
        term = f"%{search.strip()}%"
        q = q.filter(
            or_(
                N.title.ilike(term),
                N.message.ilike(term),
                N.entity_name.ilike(term),
                N.actor_name.ilike(term),
                N.company_name.ilike(term),
                N.module.ilike(term),
            )
        )
    if is_read is True:
        if watermark_ts:
            q = q.filter(
                or_(
                    S.is_read == True,
                    and_(S.id.is_(None), N.created_at <= watermark_ts),
                )
            )
        else:
            q = q.filter(S.is_read == True)
    elif is_read is False:
        if watermark_ts:
            q = q.filter(
                or_(
                    and_(S.id.isnot(None), S.is_read == False),
                    and_(S.id.is_(None), N.created_at > watermark_ts),
                )
            )
        else:
            q = q.filter(or_(S.id.is_(None), S.is_read == False))

    rows = q.order_by(N.created_at.desc(), N.id.desc()).limit(500).all()
    rows = _filter_by_rbac(reg_db, current_user, scope_info, rows)

    total = len(rows)
    start = (page - 1) * page_size
    end = start + page_size
    page_rows = rows[start:end]

    unread_count = 0
    for n, s in rows:
        if s is not None:
            if not s.is_read:
                unread_count += 1
        elif watermark_ts is None or (n.created_at and n.created_at > watermark_ts):
            unread_count += 1

    # Collect filter metadata from authorized visible rows (exclude app_update from user filter options)
    modules_set = sorted({n.module for n, _ in rows if n.module and n.notification_type != "app_update"})
    actors_map: dict[int, str] = {}
    for n, _ in rows:
        if n.notification_type != "app_update" and n.actor_user_id and n.actor_name:
            actors_map[int(n.actor_user_id)] = n.actor_name

    # Resolve latest profile_pic from registry Users for page actor IDs cleanly in one batch
    actor_ids = {int(n.actor_user_id) for n, _ in page_rows if getattr(n, "actor_user_id", None)}
    actor_pic_map: dict[int, Optional[str]] = {}
    if actor_ids:
        try:
            user_rows = (
                reg_db.query(models.User.id, models.User.profile_pic)
                .filter(models.User.id.in_(actor_ids))
                .all()
            )
            for uid, u_pic in user_rows:
                actor_pic_map[int(uid)] = u_pic
        except Exception:
            pass

    return {
        "items": [
            _serialize_notification(
                n,
                s,
                watermark_ts,
                actor_pic_override=actor_pic_map.get(int(n.actor_user_id)) if n.actor_user_id else None,
            )
            for n, s in page_rows
        ],
        "total": total,
        "page": page,
        "page_size": page_size,
        "has_more": end < total,
        "unread_count": unread_count,
        "available_modules": modules_set,
        "available_types": [
            {"value": "ALL", "label": "All Notifications"},
            {"value": "activity", "label": "Record Activity"},
            {"value": "asset_expiry", "label": "Asset Expiry"},
        ],
        "available_actors": [
            {"id": aid, "name": aname}
            for aid, aname in sorted(actors_map.items(), key=lambda x: x[1].lower())
        ],
    }


@router.get("/unread-count")
def get_unread_count(
    company_id: Optional[int] = Query(None),
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    ensure_inapp_notification_tables(db)
    scope_info = _resolve_user_scope_and_companies(reg_db, current_user)

    # Cooldown-guarded automatic expiry reminder check (runs at most once every 15 min per company)
    target_cid = company_id if (company_id and company_id in scope_info["comp_ids"]) else (
        x_company_id if (x_company_id and x_company_id in scope_info["comp_ids"]) else None
    )
    if target_cid:
        InAppNotificationService.sync_asset_expiry_notifications(db, target_cid)

    N = models.InAppNotification
    S = models.InAppNotificationUserState
    scope_cond = _build_base_scope_filter(scope_info, company_id, x_company_id)

    wm_row = (
        db.query(models.InAppNotificationWatermark)
        .filter(models.InAppNotificationWatermark.user_id == current_user.id)
        .first()
    )
    watermark_ts = wm_row.mark_all_read_before if wm_row else None

    unread_cond = (
        or_(
            and_(S.id.isnot(None), S.is_read == False),
            and_(S.id.is_(None), N.created_at > watermark_ts),
        )
        if watermark_ts
        else or_(S.id.is_(None), S.is_read == False)
    )

    unread_rows = (
        db.query(N)
        .outerjoin(S, and_(S.notification_id == N.id, S.user_id == current_user.id))
        .filter(
            scope_cond,
            or_(S.id.is_(None), S.is_deleted == False),
            unread_cond,
        )
        .order_by(N.created_at.desc(), N.id.desc())
        .limit(200)
        .all()
    )
    unread_rows = _filter_by_rbac(reg_db, current_user, scope_info, unread_rows)
    latest = unread_rows[0] if unread_rows else None
    latest_params: dict[str, Any] = {}
    if latest and getattr(latest, "target_params_json", None):
        try:
            decoded_lp = json.loads(latest.target_params_json)
            if isinstance(decoded_lp, dict):
                latest_params = decoded_lp
        except Exception:
            pass

    return {
        "unread_count": len(unread_rows),
        "latest_id": latest.id if latest else None,
        "latest_title": latest.title if latest else None,
        "latest_message": latest.message if latest else None,
        "latest_type": latest.notification_type if latest else None,
        "latest_module": latest.module if latest else None,
        "latest_target_route": latest.target_route if latest else None,
        "latest_entity_id": latest.entity_id if latest else None,
        "latest_entity_type": latest.entity_type if latest else None,
        "latest_company_id": latest.company_id if latest else None,
        "latest_required_permission": latest.required_permission if latest else None,
        "latest_target_params": latest_params,
        "latest_created_at": latest.created_at.isoformat() if latest and latest.created_at else None,
    }


@router.post("/{notif_id}/read")
def mark_notification_read(
    notif_id: int,
    read: bool = Query(True),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    ensure_inapp_notification_tables(db)
    notif = db.query(models.InAppNotification).filter(models.InAppNotification.id == notif_id).first()
    if not notif:
        raise HTTPException(status_code=404, detail="Notification not found.")

    scope_info = _resolve_user_scope_and_companies(reg_db, current_user)
    if not scope_info["is_super"] and notif.notification_type != "app_update":
        if notif.company_id and notif.company_id not in scope_info["comp_ids"]:
            raise HTTPException(status_code=403, detail="Access denied.")
        if notif.min_scope == "system":
            raise HTTPException(status_code=403, detail="Access denied.")

    now = datetime.datetime.utcnow()
    state = (
        db.query(models.InAppNotificationUserState)
        .filter(
            models.InAppNotificationUserState.notification_id == notif_id,
            models.InAppNotificationUserState.user_id == current_user.id,
        )
        .first()
    )
    if state:
        state.is_read = bool(read)
        state.read_at = now if read else None
    else:
        state = models.InAppNotificationUserState(
            notification_id=notif_id,
            user_id=current_user.id,
            is_read=bool(read),
            read_at=now if read else None,
            is_deleted=False,
        )
        db.add(state)
    db.commit()
    return {"status": "ok", "id": notif_id, "is_read": bool(read)}


@router.post("/read-all")
def mark_all_notifications_read(
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
):
    ensure_inapp_notification_tables(db)
    now = datetime.datetime.utcnow()
    db.query(models.InAppNotificationUserState).filter(
        models.InAppNotificationUserState.user_id == current_user.id,
        models.InAppNotificationUserState.is_read == False,
    ).update({"is_read": True, "read_at": now})

    wm = (
        db.query(models.InAppNotificationWatermark)
        .filter(models.InAppNotificationWatermark.user_id == current_user.id)
        .first()
    )
    if wm:
        wm.mark_all_read_before = now
        wm.updated_at = now
    else:
        wm = models.InAppNotificationWatermark(
            user_id=current_user.id,
            mark_all_read_before=now,
            updated_at=now,
        )
        db.add(wm)
    db.commit()
    return {"status": "ok", "marked_before": now.isoformat()}


@router.delete("/{notif_id}")
def delete_notification(
    notif_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    ensure_inapp_notification_tables(db)
    notif = db.query(models.InAppNotification).filter(models.InAppNotification.id == notif_id).first()
    if not notif:
        raise HTTPException(status_code=404, detail="Notification not found.")

    scope_info = _resolve_user_scope_and_companies(reg_db, current_user)
    if not scope_info["is_super"] and notif.notification_type != "app_update":
        if notif.company_id and notif.company_id not in scope_info["comp_ids"]:
            raise HTTPException(status_code=403, detail="Access denied.")

    now = datetime.datetime.utcnow()
    state = (
        db.query(models.InAppNotificationUserState)
        .filter(
            models.InAppNotificationUserState.notification_id == notif_id,
            models.InAppNotificationUserState.user_id == current_user.id,
        )
        .first()
    )
    if state:
        state.is_deleted = True
        state.deleted_at = now
        state.is_read = True
    else:
        state = models.InAppNotificationUserState(
            notification_id=notif_id,
            user_id=current_user.id,
            is_read=True,
            read_at=now,
            is_deleted=True,
            deleted_at=now,
        )
        db.add(state)
    db.commit()
    return {"status": "deleted", "id": notif_id}


@router.post("/sync-expiries")
def trigger_expiry_notification_sync(
    company_id: Optional[int] = Query(None),
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    ensure_inapp_notification_tables(db)
    scope_info = _resolve_user_scope_and_companies(reg_db, current_user)
    target_cid = company_id or x_company_id
    if target_cid:
        if not scope_info["is_super"] and target_cid not in scope_info["comp_ids"]:
            raise HTTPException(status_code=403, detail="Access denied for requested company.")
        cids = [target_cid]
    else:
        cids = list(scope_info["comp_ids"])[:10]

    total_created = 0
    for cid in cids:
        total_created += InAppNotificationService.sync_asset_expiry_notifications(db, cid, force=True)
    return {"status": "ok", "created_count": total_created, "checked_companies": len(cids)}


@router.get("/expiry-intervals")
def get_expiry_reminder_intervals(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
):
    intervals = InAppNotificationService.get_configured_expiry_intervals(db, company_id)
    return {"company_id": company_id, "intervals": intervals}


@router.put("/expiry-intervals")
def update_expiry_reminder_intervals(
    payload: ExpiryIntervalsUpdate,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    if not (
        RBACService.is_system_admin_user(reg_db, current_user)
        or RBACService.has_permission(reg_db, current_user, company_id, "settings.assets", "manage")
        or RBACService.has_permission(reg_db, current_user, company_id, "assets.config", "manage")
        or RBACService.has_permission(reg_db, current_user, company_id, "settings", "manage")
    ):
        raise HTTPException(status_code=403, detail="Permission denied to update expiry reminder intervals.")
    saved = InAppNotificationService.save_configured_expiry_intervals(db, company_id, payload.intervals)
    return {"status": "ok", "company_id": company_id, "intervals": saved}


def _authorize_notification_config_scope(
    reg_db: Session,
    current_user: models.User,
    *,
    scope: str,
    organisation_id: Optional[int],
    company_id: Optional[int],
    require_manage: bool = False,
) -> tuple[str, Optional[int], Optional[int]]:
    norm_scope = (scope or "company").strip().lower()
    if norm_scope == "organization":
        norm_scope = "organisation"
    if norm_scope not in ("system", "organisation", "company"):
        raise HTTPException(status_code=400, detail="scope must be system, organisation, or company")

    scope_info = _resolve_user_scope_and_companies(reg_db, current_user)
    is_super = scope_info["is_super"]
    if norm_scope == "system":
        if not is_super:
            raise HTTPException(
                status_code=403,
                detail="Only System SuperAdmin can view or modify system-level Notification Configuration.",
            )
        return "system", None, None

    if norm_scope == "organisation":
        target_org = organisation_id or (next(iter(scope_info["org_ids"]), None))
        if not target_org:
            raise HTTPException(status_code=400, detail="organisation_id is required for organisation scope.")
        if not is_super:
            if not scope_info["is_org_level"] or target_org not in scope_info["org_ids"]:
                raise HTTPException(status_code=403, detail="Access denied for organisation Notification Configuration.")
            eff_cid = next(iter(scope_info["comp_ids"]), 0)
            allowed = (
                RBACService.has_permission(reg_db, current_user, eff_cid, "settings.notification_config", "manage")
                or RBACService.has_permission(reg_db, current_user, eff_cid, "settings.preferences", "manage")
                or (
                    not require_manage
                    and (
                        RBACService.has_permission(reg_db, current_user, eff_cid, "settings.notification_config", "view")
                        or RBACService.has_permission(reg_db, current_user, eff_cid, "settings.preferences", "view")
                    )
                )
            )
            if not allowed:
                raise HTTPException(status_code=403, detail="Permission denied for Notification Configuration.")
        return "organisation", target_org, None

    # Company scope
    target_comp = company_id or (next(iter(scope_info["comp_ids"]), None))
    if not target_comp:
        raise HTTPException(status_code=400, detail="company_id is required for company scope.")
    comp = reg_db.query(models.Company).filter(models.Company.id == target_comp).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")
    comp_org = getattr(comp, "organisation_id", None) or getattr(comp, "organization_id", None)
    if not is_super:
        if target_comp not in scope_info["comp_ids"]:
            raise HTTPException(status_code=403, detail="Access denied for company Notification Configuration.")
        eff = RBACService.get_user_effective_permissions(reg_db, current_user.id, target_comp)
        has_explicit_cfg = any(p.startswith("settings.notification_config") for p in eff)
        if has_explicit_cfg:
            allowed = RBACService.has_permission(reg_db, current_user, target_comp, "settings.notification_config", "manage") or (
                not require_manage
                and RBACService.has_permission(reg_db, current_user, target_comp, "settings.notification_config", "view")
            )
        else:
            allowed = (
                RBACService.has_permission(reg_db, current_user, target_comp, "settings.preferences", "manage")
                or RBACService.has_permission(reg_db, current_user, target_comp, "settings", "manage")
                or (
                    not require_manage
                    and (
                        RBACService.has_permission(reg_db, current_user, target_comp, "settings.preferences", "view")
                        or RBACService.has_permission(reg_db, current_user, target_comp, "settings", "view")
                    )
                )
                or scope_info["is_org_level"]
            )
        if not allowed:
            raise HTTPException(status_code=403, detail="Permission denied for Notification Configuration.")
    return "company", comp_org, target_comp


@router.get("/action-config")
def api_get_notification_action_configs(
    scope: str = Query("company"),
    organisation_id: Optional[int] = Query(None),
    company_id: Optional[int] = Query(None),
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    eff_scope, resolved_org, resolved_comp = _authorize_notification_config_scope(
        reg_db,
        current_user,
        scope=scope,
        organisation_id=organisation_id,
        company_id=company_id or x_company_id,
        require_manage=False,
    )
    return get_notification_action_configs(
        db,
        scope=eff_scope,
        organisation_id=resolved_org,
        company_id=resolved_comp,
    )


@router.put("/action-config")
def api_save_notification_action_configs(
    payload: NotificationActionConfigUpdate,
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
    reg_db: Session = Depends(get_registry_db),
):
    eff_scope, resolved_org, resolved_comp = _authorize_notification_config_scope(
        reg_db,
        current_user,
        scope=payload.scope,
        organisation_id=payload.organisation_id,
        company_id=payload.company_id or x_company_id,
        require_manage=True,
    )
    return save_notification_action_configs(
        db,
        scope=eff_scope,
        organisation_id=resolved_org,
        company_id=resolved_comp,
        items=[it.model_dump() for it in payload.items],
        actor_user_id=getattr(current_user, "id", None),
    )
