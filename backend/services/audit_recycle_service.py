"""
Human-readable Audit Trail formatter, full parent+child snapshot archiver,
and Safe Recycle Bin / Compensating Reversal engine for SSMS.
"""

from __future__ import annotations

import datetime
import json
import uuid
from decimal import Decimal
from typing import Any, Dict, Iterable, List, Optional, Tuple

from fastapi import HTTPException
from sqlalchemy.orm import Session

import models
from models_assets import (
    AssetFieldValue,
    AssetMaintenanceParticular,
    AssetMaintenanceRecord,
    UniversalAsset,
    UniversalAssetDocument,
)

MAX_BULK_ITEMS = 50
MAX_BULK_REVERSE = 25

SENSITIVE_KEY_TERMS = ("password", "secret", "token", "hash", "auth", "otp", "jwt", "key", "credential")
IGNORED_DIFF_KEYS = {
    "hashed_password",
    "password_hash",
    "offline_id",
    "updated_at",
    "created_at",
    "calculation_breakdown",
    "custom_fields_json",
    "blob_data",
}

ENTITY_METADATA: Dict[str, Tuple[str, str]] = {
    # entity_type_lower -> (Human Label, Module Name)
    "employee": ("Employee", "HR & Payroll"),
    "employees": ("Employee", "HR & Payroll"),
    "attendance": ("Attendance", "HR & Payroll"),
    "attendances": ("Attendance", "HR & Payroll"),
    "wage_record": ("Employee Advance / Wage", "HR & Payroll"),
    "wage_records": ("Employee Advance / Wage", "HR & Payroll"),
    "payroll": ("Payroll", "HR & Payroll"),
    "payrolls": ("Payroll", "HR & Payroll"),
    "holiday": ("Holiday", "HR & Payroll"),
    "holidays": ("Holiday", "HR & Payroll"),
    "job_work": ("Job Work", "HR & Payroll"),
    "job_work_entries": ("Job Work Entry", "HR & Payroll"),
    "vendor": ("Vendor", "Billing & Operations"),
    "vendors": ("Vendor", "Billing & Operations"),
    "client": ("Client", "Billing & Operations"),
    "clients": ("Client", "Billing & Operations"),
    "other_party": ("Other Party", "Party Management"),
    "other_parties": ("Other Party", "Party Management"),
    "product": ("Product", "Inventory"),
    "products": ("Product", "Inventory"),
    "product_entry": ("Production Entry", "Billing & Operations"),
    "product_entries": ("Production Entry", "Billing & Operations"),
    "raw_material_purchase": ("Raw Material Purchase", "Billing & Operations"),
    "raw_material_purchases": ("Raw Material Purchase", "Billing & Operations"),
    "purchase_invoice": ("Purchase Invoice", "Billing & Operations"),
    "purchase_invoices": ("Purchase Invoice", "Billing & Operations"),
    "invoice": ("Sales Order", "Billing & Operations"),
    "invoices": ("Sales Order", "Billing & Operations"),
    "gst_invoice": ("Sales GST Invoice", "Billing & Operations"),
    "gst_invoices": ("Sales GST Invoice", "Billing & Operations"),
    "invoice_payment": ("Invoice Payment", "Billing & Operations"),
    "invoice_payments": ("Invoice Payment", "Billing & Operations"),
    "stock_adjustment": ("Stock Adjustment", "Inventory"),
    "stock_adjustments": ("Stock Adjustment", "Inventory"),
    "transaction": ("Ledger Transaction", "Financial Ledger"),
    "transactions": ("Ledger Transaction", "Financial Ledger"),
    "account": ("Payment Account", "Financial Ledger"),
    "accounts": ("Payment Account", "Financial Ledger"),
    "financial_period": ("Financial Period", "Financial Ledger"),
    "financial_periods": ("Financial Period", "Financial Ledger"),
    "period_opening_balance": ("Opening Balance", "Financial Ledger"),
    "period_opening_balances": ("Opening Balance", "Financial Ledger"),
    "universal_asset": ("Asset", "Asset Management"),
    "universal_assets": ("Asset", "Asset Management"),
    "universal_asset_document": ("Asset Document", "Asset Management"),
    "universal_asset_documents": ("Asset Document", "Asset Management"),
    "asset_maintenance": ("Asset Maintenance", "Asset Management"),
    "asset_maintenance_record": ("Asset Maintenance", "Asset Management"),
    "asset_maintenance_records": ("Asset Maintenance", "Asset Management"),
    "asset_maintenance_payment": ("Maintenance Payment", "Asset Management"),
    "asset_maintenance_payments": ("Maintenance Payment", "Asset Management"),
    "asset_type": ("Asset Category", "Asset Configuration"),
    "asset_types": ("Asset Category", "Asset Configuration"),
    "vehicle": ("Vehicle", "Asset Management"),
    "vehicles": ("Vehicle", "Asset Management"),
    "spare_part": ("Spare Part", "Asset Management"),
    "spare_parts": ("Spare Part", "Asset Management"),
    "user": ("User Profile", "Organization & Security"),
    "users": ("User Profile", "Organization & Security"),
    "role": ("Role", "Organization & Security"),
    "roles": ("Role", "Organization & Security"),
    "role_permissions": ("Role Permissions", "Organization & Security"),
    "user_role": ("Role Assignment", "Organization & Security"),
    "user_roles": ("Role Assignment", "Organization & Security"),
    "organisation": ("Organization", "Organization & Security"),
    "organization": ("Organization", "Organization & Security"),
    "organizations": ("Organization", "Organization & Security"),
    "company": ("Company", "Organization & Security"),
    "companies": ("Company", "Organization & Security"),
    "app_configuration": ("Configuration Setting", "Settings & Config"),
    "app_configurations": ("Configuration Setting", "Settings & Config"),
    "vpsdeployment": ("VPS Deployment", "System Administration"),
}

ACTION_LABELS: Dict[str, str] = {
    "CREATE": "Created",
    "CREATED": "Created",
    "UPDATE": "Updated",
    "UPDATED": "Updated",
    "DELETE": "Deleted",
    "DELETED": "Deleted",
    "SOFT_DELETE_ORGANISATION": "Deactivated",
    "DELETE_COMPANY": "Deleted Company",
    "DELETE_ROLE": "Deleted Role",
    "EMPLOYEE_DELETED": "Deleted Employee",
    "EMPLOYEE_ADVANCE_CREATED": "Advance Paid",
    "EMPLOYEE_ADVANCE_DELETED": "Advance Deleted",
    "PAYROLL_CALCULATED": "Payroll Calculated",
    "PAYROLL_SETTLED": "Payroll Paid",
    "LEDGER_TRANSACTION_DELETED": "Transaction Deleted",
    "INTERCOMPANY_TRANSFER_OUT": "Inter-Company Transfer Out",
    "INTERCOMPANY_TRANSFER_IN": "Inter-Company Transfer In",
    "ASSET_DOCUMENT_DELETE": "Deleted Document",
    "ASSET_MAINTENANCE_DELETED": "Deleted Maintenance",
    "ASSET_MAINTENANCE_PAID": "Maintenance Paid",
    "STATUS_CHANGE": "Status Changed",
    "ASSIGN_ROLE": "Role Assigned",
    "REVOKE_ROLE": "Role Revoked",
    "PERMISSION_OVERRIDE": "Permissions Updated",
    "CONFIG_UPDATE": "Settings Updated",
    "RESTORE_FROM_RECYCLE_BIN": "Restored",
    "COMPENSATING_REVERSAL": "Reversed",
    "PURGE_RECYCLE_BIN": "Purged Snapshot",
}


def sanitize_payload(data: Any) -> Any:
    if isinstance(data, dict):
        return {
            k: "[REDACTED]" if any(t in str(k).lower() for t in SENSITIVE_KEY_TERMS) else sanitize_payload(v)
            for k, v in data.items()
        }
    if isinstance(data, (list, tuple)):
        return [sanitize_payload(item) for item in data]
    if isinstance(data, Decimal):
        return float(data)
    if isinstance(data, (datetime.datetime, datetime.date)):
        return data.isoformat()
    return data


def model_to_snapshot_dict(obj: Any) -> Dict[str, Any]:
    if obj is None:
        return {}
    if isinstance(obj, dict):
        return sanitize_payload(obj)
    mapper = getattr(type(obj), "__table__", None)
    out: Dict[str, Any] = {}
    if mapper is not None:
        for col in mapper.columns:
            out[col.name] = getattr(obj, col.name, None)
    else:
        for k, v in vars(obj).items():
            if not k.startswith("_"):
                out[k] = v
    return sanitize_payload(out)


def humanize_entity_and_module(entity_type: Optional[str]) -> Tuple[str, str]:
    raw = (entity_type or "").strip()
    if not raw:
        return ("Record", "General")
    key = raw.lower()
    if key in ENTITY_METADATA:
        return ENTITY_METADATA[key]
    pretty = key.replace("_", " ").title()
    if pretty.endswith("ies"):
        pretty = pretty[:-3] + "y"
    elif pretty.endswith("s") and len(pretty) > 4:
        pretty = pretty[:-1]
    return (pretty, "General")


def humanize_action(action: Optional[str]) -> str:
    raw = (action or "").strip()
    if not raw:
        return "Updated"
    up = raw.upper()
    if up in ACTION_LABELS:
        return ACTION_LABELS[up]
    return raw.replace("_", " ").title()


def _format_value(val: Any) -> str:
    if val is None:
        return "None"
    if isinstance(val, bool):
        return "Yes" if val else "No"
    if isinstance(val, float):
        if val.is_integer():
            return str(int(val))
        return f"{val:.2f}"
    text_val = str(val).strip()
    if len(text_val) > 120:
        return text_val[:117] + "..."
    return text_val or "Empty"


def _field_label(key: str) -> str:
    return key.replace("_", " ").strip().title()


def extract_entity_label(entity_type: Optional[str], data: Optional[Dict[str, Any]], entity_id: Any = None) -> str:
    if isinstance(data, dict):
        for candidate in (
            "name",
            "company_name",
            "org_name",
            "username",
            "invoice_no",
            "maintenance_code",
            "asset_code",
            "title",
            "description",
            "category",
            "payment_account",
            "party_name",
            "job_type",
        ):
            val = data.get(candidate)
            if val is not None and str(val).strip():
                return str(val).strip()[:200]
        if data.get("amount") is not None:
            return f"Amount {_format_value(data.get('amount'))}"
        if data.get("grand_total") is not None:
            return f"Total {_format_value(data.get('grand_total'))}"
    ent_name, _ = humanize_entity_and_module(entity_type)
    if entity_id is not None and str(entity_id).strip():
        return f"{ent_name} #{entity_id}"
    return ent_name


def extract_diff_changes(
    before_data: Optional[Dict[str, Any]],
    after_data: Optional[Dict[str, Any]],
) -> List[Dict[str, Any]]:
    changes: List[Dict[str, Any]] = []
    b = before_data if isinstance(before_data, dict) else {}
    a = after_data if isinstance(after_data, dict) else {}
    if b and a:
        all_keys = sorted(set(b.keys()) | set(a.keys()))
        for k in all_keys:
            if k in IGNORED_DIFF_KEYS or any(t in k.lower() for t in SENSITIVE_KEY_TERMS):
                continue
            bv = b.get(k)
            av = a.get(k)
            if isinstance(bv, (dict, list)) or isinstance(av, (dict, list)):
                if json.dumps(bv, sort_keys=True, default=str) == json.dumps(av, sort_keys=True, default=str):
                    continue
            elif bv == av:
                continue
            changes.append(
                {
                    "field_key": k,
                    "field": _field_label(k),
                    "before": _format_value(bv),
                    "after": _format_value(av),
                }
            )
    elif a and not b:
        for k in sorted(a.keys()):
            if k in IGNORED_DIFF_KEYS or a[k] in (None, "", []):
                continue
            if any(t in k.lower() for t in SENSITIVE_KEY_TERMS):
                continue
            changes.append(
                {
                    "field_key": k,
                    "field": _field_label(k),
                    "before": None,
                    "after": _format_value(a[k]),
                }
            )
    elif b and not a:
        for k in sorted(b.keys()):
            if k in IGNORED_DIFF_KEYS or b[k] in (None, "", []):
                continue
            if any(t in k.lower() for t in SENSITIVE_KEY_TERMS):
                continue
            changes.append(
                {
                    "field_key": k,
                    "field": _field_label(k),
                    "before": _format_value(b[k]),
                    "after": None,
                }
            )
    return changes[:30]


def build_human_summary(
    action: Optional[str],
    entity_type: Optional[str],
    entity_id: Any,
    before_data: Optional[Dict[str, Any]],
    after_data: Optional[Dict[str, Any]],
    metadata: Optional[Dict[str, Any]] = None,
    explicit_summary: Optional[str] = None,
) -> Tuple[str, str, str]:
    """Returns (module, entity_label, summary)."""
    ent_name, module = humanize_entity_and_module(entity_type)
    action_label = humanize_action(action)
    label_src = after_data if isinstance(after_data, dict) and after_data else before_data
    entity_label = extract_entity_label(entity_type, label_src, entity_id=entity_id)

    if explicit_summary and explicit_summary.strip():
        return module, entity_label, explicit_summary.strip()[:480]

    if isinstance(metadata, dict) and metadata.get("summary"):
        return module, entity_label, str(metadata["summary"]).strip()[:480]

    changes = extract_diff_changes(before_data, after_data)
    if before_data and after_data and changes:
        highlights = ", ".join(f"{c['field']}: {c['before']} -> {c['after']}" for c in changes[:3])
        if len(changes) > 3:
            highlights += f" (+{len(changes) - 3} more)"
        summary = f"{action_label} {ent_name} ({entity_label}): {highlights}"
    elif isinstance(metadata, dict) and metadata.get("reason"):
        summary = f"{action_label} {ent_name} ({entity_label}) — {metadata.get('reason')}"
    else:
        summary = f"{action_label} {ent_name}: {entity_label}"
    return module, entity_label[:250], summary[:490]


def format_audit_entry_for_ui(
    entry: models.AuditLog,
    users_by_id: Dict[int, models.User],
    users_by_name: Dict[str, models.User],
    company_names: Dict[int, str],
    org_names: Dict[int, str],
    binned_lookup: Optional[Dict[Tuple[str, str], int]] = None,
) -> Dict[str, Any]:
    raw_details: Any = None
    if entry.details:
        try:
            raw_details = json.loads(entry.details)
        except Exception:
            raw_details = {"note": entry.details}

    before_data: Optional[Dict[str, Any]] = None
    after_data: Optional[Dict[str, Any]] = None
    metadata: Optional[Dict[str, Any]] = None

    if isinstance(raw_details, dict):
        if "state_diff" in raw_details and isinstance(raw_details["state_diff"], dict):
            sd = raw_details["state_diff"]
            if isinstance(sd.get("before"), dict):
                before_data = sd["before"]
            if isinstance(sd.get("after"), dict):
                after_data = sd["after"]
            if isinstance(raw_details.get("metadata"), dict):
                metadata = raw_details["metadata"]
        else:
            if isinstance(raw_details.get("before"), dict):
                before_data = raw_details["before"]
            if isinstance(raw_details.get("after"), dict):
                after_data = raw_details["after"]
            if not before_data and not after_data:
                act_up = (entry.action or "").upper()
                cleaned = {k: v for k, v in raw_details.items() if k not in ("actor", "entity", "correlation_id", "diff_hash", "timestamp")}
                if "DELETE" in act_up:
                    before_data = cleaned
                else:
                    after_data = cleaned

    module, derived_label, summary = build_human_summary(
        entry.action,
        entry.entity_type,
        entry.entity_id,
        before_data,
        after_data,
        metadata=metadata,
        explicit_summary=getattr(entry, "summary", None),
    )
    if getattr(entry, "module", None):
        module = entry.module
    entity_label = getattr(entry, "entity_label", None) or derived_label

    actor_obj = None
    if entry.user_id and entry.user_id in users_by_id:
        actor_obj = users_by_id[entry.user_id]
    elif entry.username and entry.username.lower() in users_by_name:
        actor_obj = users_by_name[entry.username.lower()]

    actor_name = (
        getattr(actor_obj, "name", None)
        or getattr(actor_obj, "username", None)
        or entry.username
        or "System"
    )
    actor_pic = getattr(entry, "actor_profile_pic", None) or (getattr(actor_obj, "profile_pic", None) if actor_obj else None)

    changes = extract_diff_changes(before_data, after_data)
    ent_name, _ = humanize_entity_and_module(entry.entity_type)

    ent_key = ((entry.entity_type or "").lower(), str(entry.entity_id or ""))
    bin_id = binned_lookup.get(ent_key) if binned_lookup else None
    is_reversible = bool(
        (entry.entity_type or "").lower()
        in ("transaction", "transactions", "stock_adjustment", "stock_adjustments")
        and (entry.action or "").upper() not in ("COMPENSATING_REVERSAL", "DELETE", "LEDGER_TRANSACTION_DELETED")
        and bin_id is None
    )

    return {
        "id": entry.id,
        "organisation_id": entry.organisation_id,
        "company_id": entry.company_id,
        "company_name": company_names.get(entry.company_id) if entry.company_id else None,
        "organisation_name": org_names.get(entry.organisation_id) if entry.organisation_id else None,
        "user_id": entry.user_id,
        "username": entry.username,
        "actor_name": actor_name,
        "actor_profile_pic": actor_pic,
        "action": entry.action,
        "action_label": humanize_action(entry.action),
        "module": module,
        "entity_type": entry.entity_type,
        "entity_name": ent_name,
        "entity_id": entry.entity_id,
        "entity_label": entity_label,
        "summary": summary,
        "changes": changes,
        "before_data": before_data,
        "after_data": after_data,
        "metadata": metadata,
        "is_reversible": is_reversible,
        "recycle_bin_item_id": bin_id,
        "details": entry.details,
        "created_at": entry.created_at,
    }


def archive_to_recycle_bin(
    db: Session,
    *,
    entity_type: str,
    entity_id: Any,
    parent_record: Any,
    actor: Any,
    company_id: Optional[int],
    organisation_id: Optional[int] = None,
    action: str = "DELETE",
    record_kind: str = "hard_deleted_archived",
    restore_strategy: str = "restore_record",
    children: Optional[Dict[str, List[Any]]] = None,
    summary: Optional[str] = None,
    audit_log_id: Optional[int] = None,
) -> models.RecycleBinItem:
    """Captures a complete parent+children JSON snapshot into recycle_bin_items before deletion/decommission."""
    parent_dict = model_to_snapshot_dict(parent_record)
    child_dict: Dict[str, List[Dict[str, Any]]] = {}
    if children:
        for ck, clist in children.items():
            child_dict[ck] = [model_to_snapshot_dict(c) for c in (clist or [])]

    module, entity_label, auto_summary = build_human_summary(
        action=action,
        entity_type=entity_type,
        entity_id=entity_id,
        before_data=parent_dict,
        after_data=None,
        explicit_summary=summary,
    )

    payload = {
        "parent": parent_dict,
        "children": child_dict,
    }
    item = models.RecycleBinItem(
        organisation_id=organisation_id,
        company_id=company_id,
        module=module,
        entity_type=entity_type,
        entity_id=str(entity_id),
        entity_label=entity_label,
        action=action,
        record_kind=record_kind,
        restore_strategy=restore_strategy,
        status="BINNED",
        summary=auto_summary,
        snapshot_json=json.dumps(sanitize_payload(payload), default=str),
        deleted_by_user_id=getattr(actor, "id", None),
        deleted_by_username=getattr(actor, "username", None) or "system",
        deleted_by_profile_pic=getattr(actor, "profile_pic", None),
        deleted_at=datetime.datetime.now(datetime.timezone.utc),
        audit_log_id=audit_log_id,
    )
    db.add(item)
    db.flush()
    return item


def _next_day_str(val: Any) -> str:
    if isinstance(val, datetime.datetime):
        return val.strftime("%Y-%m-%d")
    if isinstance(val, datetime.date):
        return val.strftime("%Y-%m-%d")
    if val:
        return str(val).strip()[:10]
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")


def _parse_dt(val: Any) -> Optional[datetime.datetime]:
    if isinstance(val, datetime.datetime):
        return val
    if val is None:
        return None
    s = str(val).strip()
    if not s:
        return None
    try:
        return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).replace(tzinfo=None)
    except Exception:
        try:
            return datetime.datetime.strptime(s[:10], "%Y-%m-%d")
        except Exception:
            return None


def _recreate_model_instance(model_cls: Any, data: Dict[str, Any], exclude_pk: bool = False) -> Any:
    valid_cols = {c.name for c in model_cls.__table__.columns}
    dt_cols = {
        c.name
        for c in model_cls.__table__.columns
        if isinstance(c.type, datetime.datetime.__class__) or "DATETIME" in str(c.type).upper()
    }
    kwargs: Dict[str, Any] = {}
    for k, v in data.items():
        if k not in valid_cols:
            continue
        if exclude_pk and k in ("id", "user_role_id"):
            continue
        if k in dt_cols and isinstance(v, str):
            kwargs[k] = _parse_dt(v)
        else:
            kwargs[k] = v
    return model_cls(**kwargs)


def _restore_single_item(
    db: Session,
    item: models.RecycleBinItem,
    actor: models.User,
    reg_db: Optional[Session] = None,
) -> Dict[str, Any]:
    if item.status != "BINNED":
        raise HTTPException(status_code=400, detail=f"Item #{item.id} is already '{item.status}'.")

    snapshot = json.loads(item.snapshot_json or "{}")
    parent = dict(snapshot.get("parent") or {})
    children = dict(snapshot.get("children") or {})
    etype = (item.entity_type or "").strip().lower()
    comp_id = item.company_id or parent.get("company_id")
    now = datetime.datetime.now(datetime.timezone.utc)
    restored_id: Any = None
    reversal_ref: Optional[str] = None

    if etype in ("vendor", "vendors"):
        orig_id = parent.get("id")
        exists_by_id = db.query(models.Vendor).filter(models.Vendor.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.Vendor, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        restored_id = obj.id

    elif etype in ("client", "clients"):
        orig_id = parent.get("id")
        exists_by_id = db.query(models.Client).filter(models.Client.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.Client, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        restored_id = obj.id

    elif etype in ("other_party", "other_parties"):
        orig_id = parent.get("id")
        existing = db.query(models.OtherParty).filter(models.OtherParty.id == orig_id).first() if orig_id else None
        if existing:
            existing.is_active = True
            restored_id = existing.id
        else:
            parent["is_active"] = True
            obj = _recreate_model_instance(models.OtherParty, parent, exclude_pk=False)
            db.add(obj)
            db.flush()
            restored_id = obj.id

    elif etype in ("employee", "employees"):
        orig_id = parent.get("id")
        existing = db.query(models.Employee).filter(models.Employee.id == orig_id).first() if orig_id else None
        if existing:
            existing.is_active = True
            restored_id = existing.id
        else:
            parent["is_active"] = True
            obj = _recreate_model_instance(models.Employee, parent, exclude_pk=False)
            db.add(obj)
            db.flush()
            restored_id = obj.id

    elif etype in ("product", "products"):
        orig_id = parent.get("id")
        dup = db.query(models.Product).filter(
            models.Product.company_id == comp_id,
            models.Product.name == parent.get("name"),
        ).first()
        if dup:
            raise HTTPException(status_code=409, detail=f"Product '{parent.get('name')}' already exists.")
        exists_by_id = db.query(models.Product).filter(models.Product.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.Product, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        restored_id = obj.id

    elif etype in ("app_configuration", "app_configurations"):
        orig_id = parent.get("id")
        exists_by_id = db.query(models.AppConfiguration).filter(models.AppConfiguration.id == orig_id).first() if orig_id else None
        parent["status"] = "Active"
        obj = _recreate_model_instance(models.AppConfiguration, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        restored_id = obj.id

    elif etype in ("universal_asset", "universal_assets"):
        orig_id = parent.get("id")
        existing = db.query(UniversalAsset).filter(UniversalAsset.id == orig_id).first() if orig_id else None
        if existing:
            existing.is_active = True
            existing.status = "Active"
            existing.updated_at = now.replace(tzinfo=None)
            restored_id = existing.id
        else:
            parent["is_active"] = True
            parent["status"] = "Active"
            obj = _recreate_model_instance(UniversalAsset, parent, exclude_pk=False)
            db.add(obj)
            db.flush()
            for fv in children.get("field_values", []):
                fv_copy = dict(fv)
                fv_copy["asset_id"] = obj.id
                db.add(_recreate_model_instance(AssetFieldValue, fv_copy, exclude_pk=True))
            restored_id = obj.id

    elif etype in ("universal_asset_document", "universal_asset_documents"):
        orig_id = parent.get("id")
        existing = db.query(UniversalAssetDocument).filter(UniversalAssetDocument.id == orig_id).first() if orig_id else None
        if existing:
            existing.is_active = True
            existing.updated_at = now.replace(tzinfo=None)
            restored_id = existing.id
        else:
            raise HTTPException(status_code=404, detail="Original document metadata row no longer exists.")

    elif etype in ("product_entry", "product_entries"):
        from services.financial_period_service import ensure_period_open_for_date
        from routers.inventory_router import sync_product_stock_from_sources

        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("date")), action_label="restore production entry")
        orig_id = parent.get("id")
        exists_by_id = db.query(models.ProductEntry).filter(models.ProductEntry.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.ProductEntry, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        if obj.product_id:
            prod_obj = db.query(models.Product).filter(models.Product.id == obj.product_id).first()
            if prod_obj:
                sync_product_stock_from_sources(db, comp_id or prod_obj.company_id or 0, prod_obj)
        restored_id = obj.id
        reversal_ref = f"RESTORE-PROD-{obj.id}"

    elif etype in ("transaction", "transactions"):
        from services.financial_period_service import ensure_period_open_for_date
        from services.common_account_service import recalculate_account_balance_common_aware

        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("txn_date")), action_label="restore transaction")
        new_tx_data = dict(parent)
        new_tx_data["reference"] = f"RESTORE-{parent.get('id') or item.entity_id}"
        orig_rem = (new_tx_data.get("remarks") or "").strip()
        note = f"Restored from Recycle Bin #{item.id} by {actor.username}"
        new_tx_data["remarks"] = f"{orig_rem} | {note}".strip(" |")
        new_tx_data["created_at"] = now.strftime("%Y-%m-%d %H:%M:%S")
        new_tx_data["updated_at"] = now.strftime("%Y-%m-%d %H:%M:%S")
        obj = _recreate_model_instance(models.Transaction, new_tx_data, exclude_pk=True)
        db.add(obj)
        db.flush()
        if obj.payment_account:
            recalculate_account_balance_common_aware(db, comp_id, account_name=obj.payment_account, reg_db=reg_db)
        restored_id = obj.id
        reversal_ref = f"TXN-{obj.id}"

    elif etype in ("invoice", "invoices"):
        from services.financial_period_service import ensure_period_open_for_date
        from routers.inventory_router import sync_product_stock_from_sources

        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("date")), action_label="restore sales order")
        orig_id = parent.get("id")
        exists_by_id = db.query(models.Invoice).filter(models.Invoice.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.Invoice, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        prod_ids = set()
        for ci in children.get("items", []):
            ci_copy = dict(ci)
            ci_copy["invoice_id"] = obj.id
            db.add(_recreate_model_instance(models.InvoiceItem, ci_copy, exclude_pk=True))
            if ci_copy.get("product_id"):
                prod_ids.add(int(ci_copy["product_id"]))
        db.flush()
        for pid in prod_ids:
            prod_obj = db.query(models.Product).filter(models.Product.id == pid).first()
            if prod_obj:
                sync_product_stock_from_sources(db, comp_id or prod_obj.company_id or 0, prod_obj)
        restored_id = obj.id
        reversal_ref = f"INV-{obj.id}"

    elif etype in ("raw_material_purchase", "raw_material_purchases"):
        from services.financial_period_service import ensure_period_open_for_date
        from routers.inventory_router import sync_product_stock_from_sources

        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("date")), action_label="restore purchase")
        orig_id = parent.get("id")
        exists_by_id = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.RawMaterialPurchase, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        if obj.product_id:
            prod_obj = db.query(models.Product).filter(models.Product.id == obj.product_id).first()
            if prod_obj:
                sync_product_stock_from_sources(db, comp_id or prod_obj.company_id or 0, prod_obj)
        restored_id = obj.id
        reversal_ref = f"PUR-{obj.id}"

    elif etype in ("gst_invoice", "gst_invoices"):
        from services.financial_period_service import ensure_period_open_for_date

        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("date")), action_label="restore GST invoice")
        orig_id = parent.get("id")
        exists_by_id = db.query(models.GstInvoice).filter(models.GstInvoice.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.GstInvoice, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        for ci in children.get("items", []):
            ci_copy = dict(ci)
            ci_copy["invoice_id"] = obj.id
            db.add(_recreate_model_instance(models.GstInvoiceItem, ci_copy, exclude_pk=True))
        db.flush()
        restored_id = obj.id
        reversal_ref = f"GSTINV-{obj.id}"

    elif etype in ("purchase_invoice", "purchase_invoices"):
        from services.financial_period_service import ensure_period_open_for_date

        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("invoice_date")), action_label="restore purchase invoice")
        orig_id = parent.get("id")
        exists_by_id = db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.PurchaseInvoice, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        for ci in children.get("items", []):
            ci_copy = dict(ci)
            ci_copy["purchase_invoice_id"] = obj.id
            db.add(_recreate_model_instance(models.PurchaseInvoiceItem, ci_copy, exclude_pk=True))
        db.flush()
        restored_id = obj.id
        reversal_ref = f"PINV-{obj.id}"

    elif etype in ("role", "roles"):
        orig_id = parent.get("id")
        exists_by_id = db.query(models.Role).filter(models.Role.id == orig_id).first() if orig_id else None
        parent["is_active"] = True
        parent["status"] = "Active"
        obj = _recreate_model_instance(models.Role, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        for rp in children.get("role_permissions", []):
            rp_copy = dict(rp)
            rp_copy["role_id"] = obj.id
            db.add(_recreate_model_instance(models.RolePermission, rp_copy, exclude_pk=True))
        restored_id = obj.id

    else:
        raise HTTPException(
            status_code=400,
            detail=f"Automatic restore is not supported for '{item.entity_type}'. Use manual re-entry or compensating adjustment.",
        )

    item.status = "RESTORED"
    item.restored_by_user_id = getattr(actor, "id", None)
    item.restored_by_username = getattr(actor, "username", None)
    item.restored_at = now
    item.reversal_ref = reversal_ref or str(restored_id)

    audit_entry = models.AuditLog(
        organisation_id=item.organisation_id,
        company_id=comp_id,
        user_id=getattr(actor, "id", None),
        username=getattr(actor, "username", None),
        actor_profile_pic=getattr(actor, "profile_pic", None),
        action="RESTORE_FROM_RECYCLE_BIN",
        entity_type=item.entity_type,
        entity_id=str(restored_id),
        module=item.module,
        entity_label=item.entity_label,
        summary=f"Restored {item.entity_label} from Recycle Bin (#{item.id})",
        details=json.dumps(
            {
                "recycle_bin_item_id": item.id,
                "original_entity_id": item.entity_id,
                "restored_entity_id": restored_id,
                "reversal_ref": item.reversal_ref,
                "after": parent,
            },
            default=str,
        ),
        created_at=now,
    )
    db.add(audit_entry)
    db.flush()
    return {
        "recycle_bin_item_id": item.id,
        "entity_type": item.entity_type,
        "entity_label": item.entity_label,
        "restored_id": restored_id,
        "reversal_ref": item.reversal_ref,
    }


def restore_recycle_bin_items(
    db: Session,
    item_ids: List[int],
    actor: models.User,
    allowed_company_ids: Optional[Iterable[int]] = None,
    reg_db: Optional[Session] = None,
) -> List[Dict[str, Any]]:
    clean_ids = list(dict.fromkeys(int(x) for x in item_ids if x is not None))
    if not clean_ids:
        raise HTTPException(status_code=400, detail="Select at least one Recycle Bin record to restore.")
    if len(clean_ids) > MAX_BULK_ITEMS:
        raise HTTPException(status_code=400, detail=f"Bulk restore is capped at {MAX_BULK_ITEMS} selected items per request.")

    items = db.query(models.RecycleBinItem).filter(models.RecycleBinItem.id.in_(clean_ids)).all()
    if len(items) != len(clean_ids):
        raise HTTPException(status_code=404, detail="One or more selected Recycle Bin records were not found.")

    allowed_set = set(allowed_company_ids) if allowed_company_ids is not None else None
    results: List[Dict[str, Any]] = []
    for item in items:
        if allowed_set is not None and item.company_id is not None and item.company_id not in allowed_set:
            raise HTTPException(status_code=403, detail=f"Unauthorized for company ID {item.company_id}.")
        results.append(_restore_single_item(db, item, actor, reg_db=reg_db))
    return results


def perform_compensating_reversal(
    db: Session,
    requests: List[Dict[str, Any]],
    actor: models.User,
    allowed_company_ids: Optional[Iterable[int]] = None,
    reg_db: Optional[Session] = None,
) -> List[Dict[str, Any]]:
    """
    Creates compensating contra transactions / stock reversals without deleting accounting history.
    Logs both an AuditLog entry and a RecycleBinItem ('REVERSED') record.
    """
    if not requests:
        raise HTTPException(status_code=400, detail="Select at least one record to reverse.")
    if len(requests) > MAX_BULK_REVERSE:
        raise HTTPException(status_code=400, detail=f"Bulk reversal is capped at {MAX_BULK_REVERSE} records per request.")

    from services.financial_period_service import ensure_period_open_for_date
    from services.common_account_service import recalculate_account_balance_common_aware
    from routers.inventory_router import sync_product_stock_from_sources

    allowed_set = set(allowed_company_ids) if allowed_company_ids is not None else None
    now = datetime.datetime.now(datetime.timezone.utc)
    today_iso = now.strftime("%Y-%m-%d")
    results: List[Dict[str, Any]] = []

    for req in requests:
        etype = (req.get("entity_type") or "").strip().lower()
        eid = req.get("entity_id")
        reason = (req.get("reason") or "Authorized reversal").strip()
        if eid is None:
            raise HTTPException(status_code=400, detail="entity_id is required for reversal.")

        if etype in ("transaction", "transactions"):
            tx = db.query(models.Transaction).filter(models.Transaction.id == int(eid)).first()
            if not tx:
                raise HTTPException(status_code=404, detail=f"Transaction #{eid} not found.")
            if allowed_set is not None and tx.company_id is not None and tx.company_id not in allowed_set:
                raise HTTPException(status_code=403, detail="Unauthorized for this company.")
            ensure_period_open_for_date(db, tx.company_id, tx.txn_date, action_label="reverse ledger transaction")

            orig_type = (tx.txn_type or "").strip()
            orig_low = orig_type.lower()
            if orig_low == "credit":
                rev_type = "Debit"
            elif orig_low == "debit":
                rev_type = "Credit"
            elif orig_low in ("income", "receipt"):
                rev_type = "Expense"
            else:
                rev_type = "Income"
            contra = models.Transaction(
                company_id=tx.company_id,
                offline_id=f"rev-{tx.id}-{uuid.uuid4().hex[:8]}",
                txn_date=today_iso,
                txn_type=rev_type,
                module=tx.module or "Daily Ledger",
                category=tx.category or "Reversal",
                subcategory=tx.subcategory,
                detail=f"Reversal of #{tx.id}: {tx.detail or ''}".strip(),
                amount=tx.amount,
                payment_account=tx.payment_account,
                related_record_id=tx.id,
                reference=f"REV-TXN-{tx.id}",
                description=f"Compensating Reversal of #{tx.id} ({tx.description or tx.category or ''})".strip(),
                remarks=f"Reason: {reason} | Original #{tx.id} ({tx.txn_date})",
                source_module=tx.source_module or "DAILY_LEDGER_REVERSAL",
                source_section=tx.source_section,
                source_record_id=tx.id,
                source_transaction_type="COMPENSATING_REVERSAL",
                party_type=tx.party_type,
                party_id=tx.party_id,
                party_name=tx.party_name,
                created_at=now.strftime("%Y-%m-%d %H:%M:%S"),
                updated_at=now.strftime("%Y-%m-%d %H:%M:%S"),
            )
            db.add(contra)
            db.flush()
            if contra.payment_account:
                recalculate_account_balance_common_aware(db, tx.company_id, account_name=contra.payment_account, reg_db=reg_db)

            bin_row = archive_to_recycle_bin(
                db,
                entity_type="transactions",
                entity_id=tx.id,
                parent_record=tx,
                actor=actor,
                company_id=tx.company_id,
                organisation_id=getattr(actor, "organization_id", None),
                action="COMPENSATING_REVERSAL",
                record_kind="financial_reversal",
                restore_strategy="compensating_reversal",
                summary=f"Created compensating {rev_type} contra TXN #{contra.id} reversing #{tx.id} ({reason})",
            )
            bin_row.status = "REVERSED"
            bin_row.restored_by_user_id = getattr(actor, "id", None)
            bin_row.restored_by_username = getattr(actor, "username", None)
            bin_row.restored_at = now
            bin_row.reversal_ref = f"TXN-{contra.id}"

            db.add(
                models.AuditLog(
                    organisation_id=getattr(actor, "organization_id", None),
                    company_id=tx.company_id,
                    user_id=getattr(actor, "id", None),
                    username=getattr(actor, "username", None),
                    actor_profile_pic=getattr(actor, "profile_pic", None),
                    action="COMPENSATING_REVERSAL",
                    entity_type="transactions",
                    entity_id=str(tx.id),
                    module="Financial Ledger",
                    entity_label=f"TXN #{tx.id} ({tx.description or tx.category or 'Transaction'})",
                    summary=f"Created compensating {rev_type} TXN #{contra.id} for #{tx.id} ({reason})",
                    details=json.dumps(
                        {
                            "before": model_to_snapshot_dict(tx),
                            "after": model_to_snapshot_dict(contra),
                            "reversal_ref": f"TXN-{contra.id}",
                            "reason": reason,
                        },
                        default=str,
                    ),
                    created_at=now,
                )
            )
            results.append({"entity_type": "transactions", "entity_id": tx.id, "reversal_ref": f"TXN-{contra.id}"})

        elif etype in ("stock_adjustment", "stock_adjustments"):
            adj = db.query(models.StockAdjustment).filter(models.StockAdjustment.id == int(eid)).first()
            if not adj:
                raise HTTPException(status_code=404, detail=f"Stock Adjustment #{eid} not found.")
            if allowed_set is not None and adj.company_id is not None and adj.company_id not in allowed_set:
                raise HTTPException(status_code=403, detail="Unauthorized for this company.")
            if adj.is_reversed:
                raise HTTPException(status_code=400, detail=f"Stock Adjustment #{eid} is already reversed.")

            rev_pri = -float(adj.adjustment_primary or 0.0)
            rev_sec = -float(adj.adjustment_secondary) if adj.adjustment_secondary is not None else None
            adj.is_reversed = True
            adj.status = "Reversed"
            adj.reversed_by = getattr(actor, "username", None) or "system"
            adj.reversed_at = now.isoformat()
            adj.reversal_reason = reason

            db.add(
                models.InventoryLedger(
                    company_id=adj.company_id,
                    date=today_iso,
                    item_id=adj.product_id,
                    item_type="Stock Adjustment (Reversal)",
                    transaction_type="Stock Adjustment (Reversal)",
                    quantity=rev_pri,
                    source_module="Stock Adjustment",
                    source_record_id=adj.id,
                    notes=f"Reversal #{adj.id}: {reason}"[:250],
                    created_at=now.isoformat(),
                )
            )
            db.flush()
            prod = db.query(models.Product).filter(models.Product.id == adj.product_id).first()
            if prod:
                sync_product_stock_from_sources(db, adj.company_id or prod.company_id or 0, prod)
                if rev_sec is not None and not bool(getattr(prod, "auto_convert", False)):
                    prod.stock_secondary = float(prod.stock_secondary or 0.0)

            bin_row = archive_to_recycle_bin(
                db,
                entity_type="stock_adjustments",
                entity_id=adj.id,
                parent_record=adj,
                actor=actor,
                company_id=adj.company_id,
                organisation_id=getattr(actor, "organization_id", None),
                action="COMPENSATING_REVERSAL",
                record_kind="stock_reversal",
                restore_strategy="compensating_reversal",
                summary=f"Reversed Stock Adjustment #{adj.id} ({reason})",
            )
            bin_row.status = "REVERSED"
            bin_row.restored_by_user_id = getattr(actor, "id", None)
            bin_row.restored_by_username = getattr(actor, "username", None)
            bin_row.restored_at = now
            bin_row.reversal_ref = f"ADJ-REV-{adj.id}"

            db.add(
                models.AuditLog(
                    organisation_id=getattr(actor, "organization_id", None),
                    company_id=adj.company_id,
                    user_id=getattr(actor, "id", None),
                    username=getattr(actor, "username", None),
                    actor_profile_pic=getattr(actor, "profile_pic", None),
                    action="COMPENSATING_REVERSAL",
                    entity_type="stock_adjustments",
                    entity_id=str(adj.id),
                    module="Inventory",
                    entity_label=f"Stock Adjustment #{adj.id}",
                    summary=f"Reversed Stock Adjustment #{adj.id} ({reason})",
                    details=json.dumps({"before": model_to_snapshot_dict(adj), "reason": reason}, default=str),
                    created_at=now,
                )
            )
            results.append({"entity_type": "stock_adjustments", "entity_id": adj.id, "reversal_ref": f"ADJ-REV-{adj.id}"})
        else:
            raise HTTPException(status_code=400, detail=f"Compensating reversal not supported for '{etype}'.")

    return results
