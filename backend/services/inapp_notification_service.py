"""Centralized In-App Notification Service for Trakly.

Generates deduplicated, human-readable notifications across:
- Record activity (create/update/pay/approve across HR, Billing, Inventory, Production, Assets, Org/Company/Users)
- Asset expiry reminders (configurable intervals such as 30, 15, 7, 1 days before expiry + expiry day + expired)
- Application updates (Web/Windows/Android releases without duplicate per version)
"""
from __future__ import annotations

import datetime
import json
import os
import threading
import time
from typing import Any, Optional

from sqlalchemy import and_, or_, text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

import models
from models_assets import (
    AssetFieldDefinition,
    AssetFieldValue,
    AssetMaintenanceRecord,
    AssetType,
    UniversalAsset,
    UniversalAssetDocument,
)

DEFAULT_EXPIRY_INTERVALS = [30, 15, 7, 1]
_SYNC_COOLDOWN_SECONDS = 900  # 15 minutes per company to avoid repeated MariaDB scans
_EXPIRY_SYNC_LAST_RUN: dict[int, float] = {}
_SYNC_LOCK = threading.Lock()
_TABLES_ENSURED = False

_IGNORED_DIFF_FIELDS = {
    "id",
    "company_id",
    "organization_id",
    "organisation_id",
    "created_at",
    "updated_at",
    "hashed_password",
    "password_hash",
    "password",
    "api_key_encrypted",
    "db_password_encrypted",
    "db_password",
    "token",
    "offline_id",
    "entry_hash",
    "previous_hash",
    "chain_index",
    "diff_hash",
    "payload_hash",
}

_FIELD_LABELS = {
    "name": "Name",
    "username": "Username",
    "role": "Role",
    "status": "Status",
    "wage_type": "Employee Category",
    "wage_rate": "Wage Rate",
    "employee_type": "Employee Type",
    "designation": "Designation",
    "daily_working_hours": "Daily Working Hours",
    "permission_hours": "Permission Hours",
    "permission_reason": "Permission Reason",
    "hours_worked": "Worked Hours",
    "net_salary": "Net Salary",
    "gross_salary": "Gross Salary",
    "paid_amount": "Paid Amount",
    "balance": "Balance Due",
    "advance_deduction": "Advance Deduction",
    "advance_received": "Advance Received",
    "total_amount": "Total Amount",
    "grand_total": "Grand Total",
    "subtotal": "Subtotal",
    "tax_amount": "Tax / GST",
    "payment_account": "Payment Account",
    "payment_date": "Payment Date",
    "payment_mode": "Payment Mode",
    "invoice_number": "Invoice Number",
    "invoice_date": "Invoice Date",
    "quantity": "Quantity",
    "primary_quantity": "Primary Quantity",
    "secondary_quantity": "Secondary Quantity",
    "primary_stock": "Primary Stock",
    "secondary_stock": "Secondary Stock",
    "purchase_cost": "Purchase Cost",
    "total_cost": "Total Cost",
    "maintenance_date": "Maintenance Date",
    "next_service_date": "Next Service Date",
    "location": "Location",
    "assigned_to_id": "Assigned Employee",
    "is_active": "Active Status",
    "remarks": "Remarks",
    "notes": "Notes",
    "txn_date": "Transaction Date",
    "amount": "Amount",
    "txn_type": "Transaction Type",
    "category": "Category",
}


def ensure_inapp_notification_tables(db: Session) -> None:
    """Safely creates the in-app notification tables only if missing (non-destructive)."""
    global _TABLES_ENSURED
    if _TABLES_ENSURED:
        return
    try:
        bind = db.get_bind()
        models.Base.metadata.create_all(
            bind=bind,
            tables=[
                models.InAppNotification.__table__,
                models.InAppNotificationUserState.__table__,
                models.InAppNotificationWatermark.__table__,
            ],
            checkfirst=True,
        )
        _TABLES_ENSURED = True
    except Exception:
        # Ignore benign race/table creation checks on read-only startup replicas
        pass


def reset_table_ensure_cache() -> None:
    global _TABLES_ENSURED
    _TABLES_ENSURED = False
    with _SYNC_LOCK:
        _EXPIRY_SYNC_LAST_RUN.clear()


def _human_field_label(key: str) -> str:
    if key in _FIELD_LABELS:
        return _FIELD_LABELS[key]
    return key.replace("_", " ").strip().title()


def _human_value(val: Any) -> str:
    if val is None or val == "":
        return "None"
    if isinstance(val, bool):
        return "Yes" if val else "No"
    if isinstance(val, float):
        if val.is_integer():
            return str(int(val))
        return f"{val:.2f}".rstrip("0").rstrip(".")
    if isinstance(val, (datetime.date, datetime.datetime)):
        return val.strftime("%Y-%m-%d")
    s = str(val).strip()
    if len(s) > 120:
        return s[:117] + "..."
    return s


def build_human_changes(
    before_state: Optional[dict[str, Any]],
    after_state: Optional[dict[str, Any]],
    max_items: int = 8,
) -> list[dict[str, str]]:
    """Produce concise, non-technical before/after items without exposing secrets or raw JSON."""
    if not isinstance(after_state, dict):
        return []
    before = before_state if isinstance(before_state, dict) else {}
    items: list[dict[str, str]] = []
    for k, after_val in after_state.items():
        if k in _IGNORED_DIFF_FIELDS:
            continue
        if isinstance(after_val, (dict, list)):
            continue
        before_val = before.get(k)
        if before_state is not None:
            if _human_value(before_val) == _human_value(after_val):
                continue
            items.append({
                "field": _human_field_label(k),
                "before": _human_value(before_val),
                "after": _human_value(after_val),
            })
        elif after_val is not None and str(after_val).strip() != "":
            items.append({
                "field": _human_field_label(k),
                "before": "",
                "after": _human_value(after_val),
            })
        if len(items) >= max_items:
            break
    return items


def _resolve_company_meta(
    db: Session,
    company_id: Optional[int],
    organisation_id: Optional[int] = None,
) -> tuple[Optional[int], Optional[str]]:
    if not company_id:
        return organisation_id, None
    try:
        comp = db.query(models.Company).filter(models.Company.id == company_id).first()
        if comp:
            org_id = organisation_id or comp.organisation_id or getattr(comp, "organization_id", None)
            return org_id, comp.name
    except Exception:
        pass
    return organisation_id, None


class InAppNotificationService:
    @staticmethod
    def emit(
        db: Session,
        *,
        title: str,
        message: str,
        module: str,
        action: str = "Updated",
        notification_type: str = "activity",
        section: Optional[str] = None,
        entity_type: Optional[str] = None,
        entity_id: Optional[int] = None,
        entity_name: Optional[str] = None,
        company_id: Optional[int] = None,
        organisation_id: Optional[int] = None,
        company_name: Optional[str] = None,
        actor: Any = None,
        actor_user_id: Optional[int] = None,
        actor_name: Optional[str] = None,
        actor_profile_pic: Optional[str] = None,
        changes: Optional[list[dict[str, str]]] = None,
        media_url: Optional[str] = None,
        fallback_icon: Optional[str] = None,
        target_route: Optional[str] = None,
        target_params: Optional[dict[str, Any]] = None,
        required_permission: Optional[str] = None,
        min_scope: str = "company",
        event_key: Optional[str] = None,
        commit: bool = False,
    ) -> Optional[models.InAppNotification]:
        ensure_inapp_notification_tables(db)
        try:
            if event_key:
                existing = (
                    db.query(models.InAppNotification)
                    .filter(models.InAppNotification.event_key == event_key[:180])
                    .first()
                )
                if existing:
                    return existing

            resolved_org_id, resolved_comp_name = _resolve_company_meta(db, company_id, organisation_id)
            if company_name:
                resolved_comp_name = company_name

            u_id = actor_user_id if actor_user_id is not None else getattr(actor, "id", None)
            u_name = actor_name
            if not u_name and actor is not None:
                u_name = getattr(actor, "name", None) or getattr(actor, "username", None)
            u_pic = actor_profile_pic if actor_profile_pic is not None else getattr(actor, "profile_pic", None)

            row = models.InAppNotification(
                event_key=event_key[:180] if event_key else None,
                organisation_id=resolved_org_id,
                company_id=company_id,
                company_name=resolved_comp_name,
                actor_user_id=u_id,
                actor_name=u_name or "System",
                actor_profile_pic=u_pic,
                notification_type=notification_type,
                module=module,
                section=section,
                action=action,
                entity_type=entity_type,
                entity_id=entity_id,
                entity_name=entity_name,
                title=title[:255],
                message=message,
                changes_summary=json.dumps(changes) if changes else None,
                media_url=media_url,
                fallback_icon=fallback_icon,
                target_route=target_route,
                target_params_json=json.dumps(target_params) if target_params else None,
                required_permission=required_permission,
                min_scope=min_scope,
                created_at=datetime.datetime.utcnow(),
            )

            with db.begin_nested():
                db.add(row)
                db.flush()

            if commit:
                db.commit()
            return row
        except IntegrityError:
            return (
                db.query(models.InAppNotification)
                .filter(models.InAppNotification.event_key == (event_key[:180] if event_key else None))
                .first()
                if event_key
                else None
            )
        except Exception as e:
            print(f"[InAppNotificationService] emit warning: {e}")
            return None

    @staticmethod
    def emit_record_activity(
        db: Session,
        *,
        actor: Any,
        module: str,
        section: str,
        action: str,
        entity_type: str,
        entity_id: Optional[int],
        entity_name: str,
        company_id: Optional[int] = None,
        organisation_id: Optional[int] = None,
        before_state: Optional[dict[str, Any]] = None,
        after_state: Optional[dict[str, Any]] = None,
        summary_text: Optional[str] = None,
        media_url: Optional[str] = None,
        fallback_icon: Optional[str] = None,
        target_route: Optional[str] = None,
        target_params: Optional[dict[str, Any]] = None,
        required_permission: Optional[str] = None,
        min_scope: str = "company",
        event_key: Optional[str] = None,
        commit: bool = False,
    ) -> Optional[models.InAppNotification]:
        changes = build_human_changes(before_state, after_state)
        actor_label = (
            getattr(actor, "name", None)
            or getattr(actor, "username", None)
            or "User"
        )
        if not summary_text:
            if before_state is not None and changes:
                preview = "; ".join(
                    f"{c['field']}: {c['before']} -> {c['after']}"
                    for c in changes[:3]
                )
                summary_text = f"{actor_label} updated {entity_name} ({preview})."
            elif changes:
                preview = "; ".join(
                    f"{c['field']}: {c['after']}"
                    for c in changes[:3]
                )
                summary_text = f"{actor_label} {action.lower()} {entity_name} ({preview})."
            else:
                summary_text = f"{actor_label} {action.lower()} {entity_name}."

        return InAppNotificationService.emit(
            db,
            title=f"{action} {section}: {entity_name}",
            message=summary_text,
            module=module,
            section=section,
            action=action,
            notification_type="activity",
            entity_type=entity_type,
            entity_id=entity_id,
            entity_name=entity_name,
            company_id=company_id,
            organisation_id=organisation_id,
            actor=actor,
            changes=changes,
            media_url=media_url,
            fallback_icon=fallback_icon,
            target_route=target_route,
            target_params=target_params,
            required_permission=required_permission,
            min_scope=min_scope,
            event_key=event_key,
            commit=commit,
        )

    @staticmethod
    def emit_app_update_notification(
        db: Session,
        *,
        version: str,
        build_number: int,
        release_notes: str = "",
        actor: Any = None,
        platforms: Optional[list[str]] = None,
        commit: bool = True,
    ) -> Optional[models.InAppNotification]:
        ver = (version or "").strip()
        if not ver:
            return None
        plat_label = ", ".join(platforms or ["Web", "Windows", "Android"])
        notes_clean = (release_notes or "").strip() or f"Trakly v{ver} (Build {build_number}) is ready to install."
        return InAppNotificationService.emit(
            db,
            title=f"Trakly Update Available: v{ver} (Build {build_number})",
            message=f"{notes_clean} Supported platforms: {plat_label}.",
            module="System Updates",
            section="Application Updates",
            action="Update Available",
            notification_type="app_update",
            entity_type="app_release",
            entity_id=build_number,
            entity_name=f"v{ver} (Build {build_number})",
            company_id=None,
            organisation_id=None,
            actor=actor,
            actor_name=getattr(actor, "name", None) or "Trakly Release Manager",
            fallback_icon="system_update",
            target_route="app.update",
            target_params={
                "version": ver,
                "build_number": build_number,
                "release_notes": notes_clean,
                "platforms": platforms or ["web", "windows", "android"],
            },
            required_permission=None,
            min_scope="company",
            event_key=f"app_update:v{ver}:b{build_number}",
            commit=commit,
        )

    @staticmethod
    def get_configured_expiry_intervals(db: Session, company_id: Optional[int] = None) -> list[int]:
        """Reads configured Asset Expiry reminder days (defaults to [30, 15, 7, 1])."""
        try:
            q = db.query(models.AppConfiguration).filter(
                models.AppConfiguration.category == "Asset Expiry Reminder Intervals",
                models.AppConfiguration.status == "Active",
            )
            if company_id:
                row = q.filter(models.AppConfiguration.company_id == company_id).first()
                if not row:
                    row = q.filter(models.AppConfiguration.company_id.is_(None)).first()
            else:
                row = q.first()
            if row:
                raw = row.extra_data or row.name
                parsed = None
                try:
                    parsed = json.loads(raw) if raw and raw.strip().startswith("[") else None
                except Exception:
                    parsed = None
                if isinstance(parsed, list):
                    vals = sorted({int(x) for x in parsed if str(x).strip().lstrip("-").isdigit() and int(x) > 0}, reverse=True)
                    if vals:
                        return vals
                if raw:
                    vals = sorted(
                        {int(p.strip()) for p in str(raw).split(",") if p.strip().isdigit() and int(p.strip()) > 0},
                        reverse=True,
                    )
                    if vals:
                        return vals
        except Exception:
            pass
        return list(DEFAULT_EXPIRY_INTERVALS)

    @staticmethod
    def save_configured_expiry_intervals(db: Session, company_id: int, intervals: list[int]) -> list[int]:
        clean = sorted({int(x) for x in intervals if isinstance(x, (int, float)) or str(x).isdigit() and int(x) > 0}, reverse=True)
        if not clean:
            clean = list(DEFAULT_EXPIRY_INTERVALS)
        row = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.category == "Asset Expiry Reminder Intervals",
            models.AppConfiguration.company_id == company_id,
        ).first()
        serialized = json.dumps(clean)
        label = ", ".join(str(x) for x in clean)
        if row:
            row.name = label
            row.extra_data = serialized
            row.status = "Active"
        else:
            row = models.AppConfiguration(
                company_id=company_id,
                category="Asset Expiry Reminder Intervals",
                name=label,
                extra_data=serialized,
                status="Active",
                description="Days before expiry at which Asset Expiry reminders are generated",
            )
            db.add(row)
        db.commit()
        return clean

    @staticmethod
    def _match_interval_stage(diff_days: int, intervals: list[int]) -> Optional[tuple[str, str]]:
        """Maps days remaining into a non-overlapping reminder stage key and display label."""
        if diff_days < 0:
            overdue = abs(diff_days)
            return ("expired", f"Expired {overdue} day{'s' if overdue != 1 else ''} ago")
        if diff_days == 0:
            return ("0d", "Expires today")
        sorted_asc = sorted({int(x) for x in intervals if x > 0})
        for iv in sorted_asc:
            if diff_days <= iv:
                return (f"{iv}d", f"{diff_days} day{'s' if diff_days != 1 else ''} remaining ({iv}-day reminder)")
        return None

    @staticmethod
    def sync_asset_expiry_notifications(
        db: Session,
        company_id: int,
        reference_date: Optional[datetime.date] = None,
        force: bool = False,
    ) -> int:
        """Evaluates approaching/expired asset documents, date fields, and maintenance due dates and emits deduplicated notifications."""
        if not company_id:
            return 0
        now_mono = time.monotonic()
        if not force:
            with _SYNC_LOCK:
                last = _EXPIRY_SYNC_LAST_RUN.get(company_id, 0.0)
                if now_mono - last < _SYNC_COOLDOWN_SECONDS:
                    return 0
                _EXPIRY_SYNC_LAST_RUN[company_id] = now_mono

        ensure_inapp_notification_tables(db)
        today = reference_date or datetime.datetime.utcnow().date()
        intervals = InAppNotificationService.get_configured_expiry_intervals(db, company_id)
        max_interval = max(intervals) if intervals else 30

        org_id, comp_name = _resolve_company_meta(db, company_id)

        assets = db.query(UniversalAsset).filter(
            UniversalAsset.company_id == company_id,
            UniversalAsset.is_active == True,
        ).all()
        if not assets:
            return 0
        assets_map = {a.id: a for a in assets}
        type_ids = {a.asset_type_id for a in assets if a.asset_type_id}
        types_map = (
            {t.id: t for t in db.query(AssetType).filter(AssetType.id.in_(type_ids)).all()}
            if type_ids
            else {}
        )

        candidates: list[dict[str, Any]] = []

        # 1. Documents with expiry_date
        docs = db.query(UniversalAssetDocument).filter(
            UniversalAssetDocument.company_id == company_id,
            UniversalAssetDocument.is_active == True,
            UniversalAssetDocument.is_current_version == True,
            UniversalAssetDocument.expiry_date.isnot(None),
        ).all()
        for doc in docs:
            exp_d = doc.expiry_date.date() if isinstance(doc.expiry_date, datetime.datetime) else doc.expiry_date
            if exp_d:
                candidates.append({
                    "asset_id": doc.asset_id,
                    "source_kind": "doc",
                    "source_id": doc.id,
                    "expiry_type": doc.title or doc.document_category or "Document Expiry",
                    "expiry_date": exp_d,
                })

        # 2. Asset Field Values where validation_rules.is_expiry_date is True
        exp_field_defs = db.query(AssetFieldDefinition).filter(
            AssetFieldDefinition.is_active == True,
            AssetFieldDefinition.field_type == "date",
        ).all()
        exp_def_map: dict[int, AssetFieldDefinition] = {}
        for fdef in exp_field_defs:
            try:
                vr = json.loads(fdef.validation_rules or "{}")
                if isinstance(vr, dict) and vr.get("is_expiry_date"):
                    exp_def_map[fdef.id] = fdef
            except Exception:
                pass
        if exp_def_map:
            vals = db.query(AssetFieldValue).filter(
                AssetFieldValue.asset_id.in_(list(assets_map.keys())),
                AssetFieldValue.field_def_id.in_(list(exp_def_map.keys())),
                AssetFieldValue.value_date.isnot(None),
            ).all()
            for v in vals:
                exp_d = v.value_date.date() if isinstance(v.value_date, datetime.datetime) else v.value_date
                fdef = exp_def_map.get(v.field_def_id)
                if exp_d and fdef:
                    candidates.append({
                        "asset_id": v.asset_id,
                        "source_kind": "field",
                        "source_id": f"{v.asset_id}_{v.field_def_id}",
                        "expiry_type": fdef.field_name or "Expiry Date",
                        "expiry_date": exp_d,
                    })

        # 3. Maintenance next_service_date schedules
        maint_rows = db.query(AssetMaintenanceRecord).filter(
            AssetMaintenanceRecord.company_id == company_id,
            AssetMaintenanceRecord.next_service_date.isnot(None),
        ).all()
        for m in maint_rows:
            exp_d = (
                m.next_service_date.date()
                if isinstance(m.next_service_date, datetime.datetime)
                else m.next_service_date
            )
            if exp_d:
                candidates.append({
                    "asset_id": m.asset_id,
                    "source_kind": "maint",
                    "source_id": m.id,
                    "expiry_type": f"Maintenance Schedule ({m.maintenance_type or 'Service Due'})",
                    "expiry_date": exp_d,
                })

        created = 0
        for cand in candidates:
            asset = assets_map.get(cand["asset_id"])
            if not asset:
                continue
            exp_d: datetime.date = cand["expiry_date"]
            diff = (exp_d - today).days
            if diff > max_interval:
                continue
            matched = InAppNotificationService._match_interval_stage(diff, intervals)
            if not matched:
                continue
            stage_key, status_phrase = matched
            exp_iso = exp_d.isoformat()
            ev_key = f"asset_exp:{company_id}:{cand['source_kind']}:{cand['source_id']}:{exp_iso}:{stage_key}"
            atype = types_map.get(asset.asset_type_id)
            pic_url = (
                f"/api/v1/assets/{asset.id}/picture?v={asset.primary_image_id}"
                if asset.primary_image_id
                else None
            )
            action_label = "Expired" if diff < 0 else "Expiring Soon"
            entity_disp = f"{asset.name} ({asset.asset_code})"
            msg = (
                f"{cand['expiry_type']} for {entity_disp} expires on {exp_iso} ({status_phrase})."
                if diff >= 0
                else f"{cand['expiry_type']} for {entity_disp} expired on {exp_iso} ({status_phrase})."
            )
            existing = db.query(models.InAppNotification.id).filter(
                models.InAppNotification.event_key == ev_key[:180]
            ).first()
            if existing:
                continue

            notif = InAppNotificationService.emit(
                db,
                title=f"{action_label}: {entity_disp} — {cand['expiry_type']}",
                message=msg,
                module="Asset Management",
                section=cand["expiry_type"],
                action=action_label,
                notification_type="asset_expiry",
                entity_type="universal_assets",
                entity_id=asset.id,
                entity_name=entity_disp,
                company_id=company_id,
                organisation_id=org_id,
                company_name=comp_name,
                actor_name="Expiry Monitor",
                changes=[
                    {"field": "Asset", "before": "", "after": entity_disp},
                    {"field": "Reminder Type", "before": "", "after": cand["expiry_type"]},
                    {"field": "Expiry Date", "before": "", "after": exp_iso},
                    {"field": "Status", "before": "", "after": status_phrase},
                ],
                media_url=pic_url,
                fallback_icon=atype.icon if atype else "category",
                target_route="assets.detail",
                target_params={
                    "asset_id": asset.id,
                    "company_id": company_id,
                    "expiry_date": exp_iso,
                    "days_remaining": diff,
                    "expiry_type": cand["expiry_type"],
                },
                required_permission="assets.view",
                min_scope="company",
                event_key=ev_key,
                commit=False,
            )
            if notif is not None:
                created += 1

        if created > 0:
            db.commit()
        return created


_ENTITY_ROUTE_MAP: dict[str, tuple[str, Optional[str], str]] = {
    "employees": ("hr.employees", "hr.view", "company"),
    "attendances": ("hr.attendance", "hr.attendance.view", "company"),
    "holidays": ("hr.attendance", "hr.attendance.view", "company"),
    "payrolls": ("hr.payroll", "hr.payroll.view", "company"),
    "wage_records": ("hr.payroll", "hr.payroll.view", "company"),
    "job_work_entries": ("hr.job_work", "hr.view", "company"),
    "gst_invoices": ("sales.invoices", "sales.view", "company"),
    "invoices": ("sales.invoices", "sales.view", "company"),
    "clients": ("sales.invoices", "sales.view", "company"),
    "purchase_invoices": ("purchases.invoices", "purchases.view", "company"),
    "vendors": ("purchases.invoices", "purchases.view", "company"),
    "raw_material_purchases": ("purchases.invoices", "purchases.view", "company"),
    "products": ("inventory.products", "inventory.view", "company"),
    "product_entries": ("inventory.products", "inventory.view", "company"),
    "stock_adjustments": ("inventory.products", "inventory.view", "company"),
    "transactions": ("ledger.daily", "ledger.view", "company"),
    "accounts": ("ledger.daily", "ledger.view", "company"),
    "financial_periods": ("ledger.periods", "ledger.view", "company"),
    "period_opening_balances": ("ledger.periods", "ledger.view", "company"),
    "other_parties": ("ledger.daily", "ledger.view", "company"),
    "universal_assets": ("assets.detail", "assets.view", "company"),
    "universal_asset_documents": ("assets.home", "assets.view", "company"),
    "asset_maintenance_records": ("assets.maintenance", "assets.view", "company"),
    "organizations": ("org.management", "organisation.read", "organisation"),
    "organisations": ("org.management", "organisation.read", "organisation"),
    "companies": ("org.companies", "company.read", "organisation"),
    "users": ("org.users", "users.manage", "company"),
    "roles": ("org.roles", "roles.read", "company"),
}


def emit_from_audit_hook(
    db: Session,
    *,
    action: str,
    entity_type: str,
    entity_id: Any,
    company_id: Optional[int],
    organisation_id: Optional[int],
    module_name: str,
    entity_label: str,
    summary_text: str,
    actor: Any = None,
    user_id: Optional[int] = None,
    username: Optional[str] = None,
    before_state: Optional[dict[str, Any]] = None,
    after_state: Optional[dict[str, Any]] = None,
) -> None:
    """Safely emits an activity notification from GovernanceAuditHook / AuditService."""
    act_upper = (action or "").upper()
    if any(skip in act_upper for skip in ("VIEW", "READ", "HEALTH", "ASSET_PICTURE")):
        return
    if "CREATE" in act_upper or "ADD" in act_upper or "UPLOAD" in act_upper or "PROVISIONED" in act_upper:
        pretty_action = "Created"
    elif "PAID" in act_upper or "PAYMENT" in act_upper or "SETTLE" in act_upper:
        pretty_action = "Paid"
    elif "APPROV" in act_upper or "VERIFY" in act_upper:
        pretty_action = "Approved"
    elif "DELETE" in act_upper or "REVOKE" in act_upper:
        pretty_action = "Deleted"
    elif "RESTORE" in act_upper:
        pretty_action = "Restored"
    elif "CLOSE" in act_upper:
        pretty_action = "Closed"
    elif "REOPEN" in act_upper:
        pretty_action = "Reopened"
    else:
        pretty_action = "Updated"

    etype_norm = (entity_type or "").strip().lower()
    route_info = _ENTITY_ROUTE_MAP.get(etype_norm)
    if not route_info:
        return
    target_route, req_perm, min_scope = route_info
    int_entity_id: Optional[int] = None
    try:
        int_entity_id = int(entity_id) if entity_id is not None and str(entity_id).isdigit() else None
    except Exception:
        int_entity_id = None

    target_params: dict[str, Any] = {}
    if company_id:
        target_params["company_id"] = company_id
    if int_entity_id is not None:
        if etype_norm == "universal_assets":
            target_params["asset_id"] = int_entity_id
        else:
            target_params["entity_id"] = int_entity_id

    InAppNotificationService.emit_record_activity(
        db,
        actor=actor,
        module=module_name or etype_norm.replace("_", " ").title(),
        section=etype_norm.replace("_", " ").title(),
        action=pretty_action,
        entity_type=etype_norm,
        entity_id=int_entity_id,
        entity_name=entity_label or f"{etype_norm} #{entity_id}",
        company_id=company_id,
        organisation_id=organisation_id,
        before_state=before_state,
        after_state=after_state,
        summary_text=summary_text,
        target_route=target_route,
        target_params=target_params,
        required_permission=req_perm,
        min_scope=min_scope if not company_id else "company",
        commit=False,
    )
    try:
        from routers.dashboard_router import invalidate_dashboard_cache
        invalidate_dashboard_cache(company_id)
    except Exception:
        pass

