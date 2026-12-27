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
    "job_type": ("Job Work Type", "HR & Payroll"),
    "job_types": ("Job Work Type", "HR & Payroll"),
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
    "asset_maintenance_particular": ("Maintenance Particular", "Asset Management"),
    "asset_maintenance_particulars": ("Maintenance Particular", "Asset Management"),
    "asset_maintenance_payment": ("Maintenance Payment", "Asset Management"),
    "asset_maintenance_payments": ("Maintenance Payment", "Asset Management"),
    "role": ("Role & Permissions", "Administration"),
    "roles": ("Role & Permissions", "Administration"),
    "user": ("User Account", "Administration"),
    "users": ("User Account", "Administration"),
    "company": ("Company", "Administration"),
    "companies": ("Company", "Administration"),
    "organisation": ("Organisation", "Administration"),
    "organization": ("Organisation", "Administration"),
    "app_configuration": ("Format & System Settings", "Administration"),
    "payroll_settlement": ("Payroll Settlement", "HR & Payroll"),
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


def _format_human_splits_or_list(val: Any) -> Optional[str]:
    if isinstance(val, list) and val and all(isinstance(x, dict) for x in val):
        if any("payment_account" in x or "amount" in x for x in val):
            parts = []
            for x in val:
                acc = x.get("payment_account") or x.get("account_name") or "Account"
                mode = x.get("payment_mode") or x.get("mode")
                amt = x.get("amount")
                amt_str = f"Rs.{float(amt):,.2f}" if isinstance(amt, (int, float)) else str(amt or "0")
                label = f"{acc} ({mode}): {amt_str}" if mode else f"{acc}: {amt_str}"
                parts.append(label)
            return "; ".join(parts)
    return None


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
            b_human = _format_human_splits_or_list(bv)
            a_human = _format_human_splits_or_list(av)
            changes.append(
                {
                    "field_key": k,
                    "field": _field_label(k),
                    "before": b_human if b_human is not None else _format_value(bv),
                    "after": a_human if a_human is not None else _format_value(av),
                }
            )
    elif a and not b:
        for k in sorted(a.keys()):
            if k in IGNORED_DIFF_KEYS or a[k] in (None, "", []):
                continue
            if any(t in k.lower() for t in SENSITIVE_KEY_TERMS):
                continue
            a_human = _format_human_splits_or_list(a[k])
            changes.append(
                {
                    "field_key": k,
                    "field": _field_label(k),
                    "before": None,
                    "after": a_human if a_human is not None else _format_value(a[k]),
                }
            )
    elif b and not a:
        for k in sorted(b.keys()):
            if k in IGNORED_DIFF_KEYS or b[k] in (None, "", []):
                continue
            if any(t in k.lower() for t in SENSITIVE_KEY_TERMS):
                continue
            b_human = _format_human_splits_or_list(b[k])
            changes.append(
                {
                    "field_key": k,
                    "field": _field_label(k),
                    "before": b_human if b_human is not None else _format_value(b[k]),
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


def _extract_before_after_from_details(details_raw: Any) -> Tuple[Optional[Dict[str, Any]], Optional[Dict[str, Any]]]:
    if not details_raw:
        return None, None
    parsed = details_raw
    if isinstance(details_raw, str):
        try:
            parsed = json.loads(details_raw)
        except Exception:
            return None, None
    if not isinstance(parsed, dict):
        return None, None
    src = parsed.get("state_diff") if isinstance(parsed.get("state_diff"), dict) else parsed
    before = src.get("before") if isinstance(src.get("before"), dict) else None
    after = src.get("after") if isinstance(src.get("after"), dict) else None
    if before is None and after is None:
        # Legacy single-dict audit details (skip outer governance audit envelope)
        if not ("state_diff" in parsed or ("actor" in parsed and "entity" in parsed)):
            after = parsed
    return before, after


def build_live_status_lookup(db: Session, logs: Iterable[models.AuditLog]) -> Dict[str, Any]:
    tx_ids: set[int] = set()
    stock_ids: set[int] = set()
    wage_ids: set[int] = set()
    payroll_ids: set[int] = set()
    gst_inv_ids: set[int] = set()
    purch_inv_ids: set[int] = set()
    pay_ids: set[int] = set()

    for log in logs:
        et = (getattr(log, "entity_type", None) or "").strip().lower()
        try:
            eid = int(str(getattr(log, "entity_id", "")).strip())
        except Exception:
            eid = None
        if eid is None:
            continue
        if et in ("transaction", "transactions"):
            tx_ids.add(eid)
        elif et in ("stock_adjustment", "stock_adjustments"):
            stock_ids.add(eid)
        elif et in ("wage_record", "wage_records"):
            wage_ids.add(eid)
        elif et in ("payroll", "payrolls"):
            payroll_ids.add(eid)
        elif et in ("gst_invoice", "gst_invoices"):
            gst_inv_ids.add(eid)
            _b, after = _extract_before_after_from_details(getattr(log, "details", None))
            if isinstance(after, dict) and after.get("payment_id") is not None:
                try:
                    pay_ids.add(int(after["payment_id"]))
                except Exception:
                    pass
        elif et in ("purchase_invoice", "purchase_invoices"):
            purch_inv_ids.add(eid)
            _b, after = _extract_before_after_from_details(getattr(log, "details", None))
            if isinstance(after, dict) and after.get("payment_id") is not None:
                try:
                    pay_ids.add(int(after["payment_id"]))
                except Exception:
                    pass

    lookup: Dict[str, Any] = {
        "tx_exists": set(),
        "tx_is_reversal": set(),
        "tx_reversed": set(),
        "stock_exists": set(),
        "stock_reversed": set(),
        "wage_map": {},
        "wage_reversed": set(),
        "payroll_map": {},
        "payroll_reversed": set(),
        "gst_inv_map": {},
        "purch_inv_map": {},
        "inv_pay_map": {},
        "inv_pay_reversed_ids": set(),
    }

    if tx_ids:
        for tid, stt in db.query(models.Transaction.id, models.Transaction.source_transaction_type).filter(
            models.Transaction.id.in_(tx_ids)
        ).all():
            lookup["tx_exists"].add(int(tid))
            if stt == "COMPENSATING_REVERSAL":
                lookup["tx_is_reversal"].add(int(tid))
        for (src_id,) in db.query(models.Transaction.source_record_id).filter(
            models.Transaction.source_record_id.in_(tx_ids),
            models.Transaction.source_transaction_type == "COMPENSATING_REVERSAL",
        ).all():
            if src_id is not None:
                lookup["tx_reversed"].add(int(src_id))

    if stock_ids:
        for sid, is_rev in db.query(models.StockAdjustment.id, models.StockAdjustment.is_reversed).filter(
            models.StockAdjustment.id.in_(stock_ids)
        ).all():
            lookup["stock_exists"].add(int(sid))
            if is_rev:
                lookup["stock_reversed"].add(int(sid))

    if wage_ids:
        for wid, desc, is_paid, pid in db.query(
            models.WageRecord.id,
            models.WageRecord.description,
            models.WageRecord.is_paid,
            models.WageRecord.payroll_id,
        ).filter(models.WageRecord.id.in_(wage_ids)).all():
            lookup["wage_map"][int(wid)] = (desc or "", bool(is_paid), pid)
        for (src_id,) in db.query(models.Transaction.source_record_id).filter(
            models.Transaction.source_record_id.in_(wage_ids),
            models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE_REVERSAL",
        ).all():
            if src_id is not None:
                lookup["wage_reversed"].add(int(src_id))
        for wid in wage_ids:
            rev_hit = db.query(models.WageRecord.id).filter(
                models.WageRecord.description == "Advance Deduction",
                models.WageRecord.remarks.like(f"%REV-ADV-{wid}%"),
            ).first()
            if rev_hit:
                lookup["wage_reversed"].add(int(wid))

    if payroll_ids:
        for pid, paid_amt, st in db.query(
            models.Payroll.id, models.Payroll.paid_amount, models.Payroll.status
        ).filter(models.Payroll.id.in_(payroll_ids)).all():
            lookup["payroll_map"][int(pid)] = (float(paid_amt or 0.0), st or "Unpaid")
        for (src_id,) in db.query(models.Transaction.source_record_id).filter(
            models.Transaction.source_record_id.in_(payroll_ids),
            models.Transaction.source_transaction_type == "PAYROLL_PAYMENT_REVERSAL",
        ).all():
            if src_id is not None:
                lookup["payroll_reversed"].add(int(src_id))

    if gst_inv_ids:
        for gid, paid_amt, st in db.query(
            models.GstInvoice.id, models.GstInvoice.paid_amount, models.GstInvoice.status
        ).filter(models.GstInvoice.id.in_(gst_inv_ids)).all():
            lookup["gst_inv_map"][int(gid)] = (float(paid_amt or 0.0), st or "Unpaid")

    if purch_inv_ids:
        for pid, paid_amt, st in db.query(
            models.PurchaseInvoice.id, models.PurchaseInvoice.paid_amount, models.PurchaseInvoice.status
        ).filter(models.PurchaseInvoice.id.in_(purch_inv_ids)).all():
            lookup["purch_inv_map"][int(pid)] = (float(paid_amt or 0.0), st or "Unpaid")

    if pay_ids:
        for pid, amt, disc, itype, iid in db.query(
            models.InvoicePayment.id,
            models.InvoicePayment.amount,
            models.InvoicePayment.discount_amount,
            models.InvoicePayment.invoice_type,
            models.InvoicePayment.invoice_id,
        ).filter(models.InvoicePayment.id.in_(pay_ids)).all():
            lookup["inv_pay_map"][int(pid)] = (float(amt or 0.0), float(disc or 0.0), itype, int(iid))
        rev_refs = [f"REV-INVPAY-{pid}" for pid in pay_ids]
        for (ref_no,) in db.query(models.InvoicePayment.reference_no).filter(
            models.InvoicePayment.reference_no.in_(rev_refs)
        ).all():
            if ref_no and ref_no.startswith("REV-INVPAY-"):
                try:
                    lookup["inv_pay_reversed_ids"].add(int(ref_no.replace("REV-INVPAY-", "").strip()))
                except Exception:
                    pass

    return lookup


def evaluate_audit_reversibility(
    entity_type: Optional[str],
    action: Optional[str],
    entity_id: Any,
    after_data: Optional[Dict[str, Any]] = None,
    live_lookup: Optional[Dict[str, Any]] = None,
) -> Tuple[bool, str]:
    etype = (entity_type or "").strip().lower()
    act = (action or "").strip().upper()
    try:
        int_id: Optional[int] = int(str(entity_id).strip()) if entity_id is not None and str(entity_id).strip() != "" else None
    except Exception:
        int_id = None

    if act == "COMPENSATING_REVERSAL":
        return False, "Audit record of an already completed compensating reversal."
    if act == "RESTORE_FROM_RECYCLE_BIN":
        return False, "Audit record of a completed Safe Recycle Bin restore."

    if etype in ("transaction", "transactions"):
        if "DEL" in act:
            return False, "Deleted transactions cannot use compensating reversal; inspect or restore from Safe Recycle Bin."
        if live_lookup is not None:
            if int_id in live_lookup["tx_is_reversal"]:
                return False, "This ledger entry is itself a compensating reversal and cannot be reversed again."
            if int_id in live_lookup["tx_reversed"]:
                return False, "A compensating reversal has already been posted for this transaction."
            if int_id is not None and int_id not in live_lookup["tx_exists"]:
                return False, "This transaction no longer exists in Daily Ledger (it was deleted); check Safe Recycle Bin."
        return True, "Posts an opposing Debit/Credit entry in Daily Ledger and recalculates account balance without deleting history."

    if etype in ("stock_adjustment", "stock_adjustments"):
        if "DEL" in act or act == "DELETE":
            return False, "Deleted stock adjustments cannot use compensating reversal."
        if act == "STOCK_ADJUSTMENT_REVERSED":
            return False, "This stock adjustment has already been reversed."
        if live_lookup is not None:
            if int_id in live_lookup["stock_reversed"]:
                return False, "This stock adjustment has already been reversed."
            if int_id is not None and int_id not in live_lookup["stock_exists"]:
                return False, "The stock adjustment record no longer exists."
        return True, "Creates an opposing stock adjustment entry and recalculates product stock without erasing audit history."

    if etype in ("wage_record", "wage_records"):
        if "DEL" in act:
            return False, "Deleted advance records cannot be reversed; check Safe Recycle Bin to inspect or restore."
        if act in ("EMPLOYEE_ADVANCE_CREATED", "EMPLOYEE_ADVANCE_UPDATED", "CREATE"):
            if live_lookup is not None and int_id is not None:
                row = live_lookup["wage_map"].get(int_id)
                if not row:
                    return False, "This employee advance no longer exists (deleted); check Safe Recycle Bin."
                desc, is_paid, pid = row
                if "deduction" in desc.lower() or "advance" not in desc.lower():
                    return False, "Only active Employee Advance issuances support compensating advance reversal."
                if int_id in live_lookup["wage_reversed"]:
                    return False, "This employee advance has already been reversed."
                if is_paid or (pid or 0) > 0:
                    return False, f"Advance already linked to Payroll #{pid}; reverse or adjust the payroll settlement instead."
            return True, "Posts an offsetting Advance Deduction & Credit ledger entry, restoring the employee advance balance and payment account."
        return False, "Only Employee Advance issuance records support compensating reversal."

    if etype in ("payroll", "payrolls"):
        if act == "PAYROLL_PAYMENT_RECORDED":
            if live_lookup is not None and int_id is not None:
                row = live_lookup["payroll_map"].get(int_id)
                if not row:
                    return False, "This payroll record no longer exists (deleted); check Safe Recycle Bin."
                paid_amt, _st = row
                if int_id in live_lookup["payroll_reversed"] or paid_amt <= 0:
                    return False, "Payroll payment has already been reversed or currently has zero paid amount."
            return True, "Credits back the paid salary to payment account(s), posts a Payment Reversal entry, and reopens payroll balance as Unpaid."
        if "DEL" in act:
            return False, "Deleted payrolls are inspected or restored in Safe Recycle Bin; calculations can be regenerated in HR & Payroll."
        return False, "Calculated unpaid payrolls can be edited or deleted directly under HR & Payroll -> Payroll."

    if etype in ("gst_invoice", "gst_invoices", "purchase_invoice", "purchase_invoices"):
        if act == "PAYMENT":
            pay_id: Optional[int] = None
            if isinstance(after_data, dict) and after_data.get("payment_id") is not None:
                try:
                    pay_id = int(after_data["payment_id"])
                except Exception:
                    pay_id = None
            if live_lookup is not None and int_id is not None:
                inv_map = live_lookup["purch_inv_map"] if "purchase" in etype else live_lookup["gst_inv_map"]
                inv_row = inv_map.get(int_id)
                if not inv_row:
                    return False, "This invoice no longer exists (deleted); check Safe Recycle Bin."
                if pay_id is not None:
                    if pay_id in live_lookup["inv_pay_reversed_ids"]:
                        return False, f"Invoice payment #{pay_id} has already been reversed."
                    if pay_id not in live_lookup["inv_pay_map"]:
                        return False, f"Invoice payment #{pay_id} is no longer present."
                elif float(inv_row[0] or 0) <= 0:
                    return False, "Invoice currently has zero paid amount to reverse."
            return True, "Posts an offsetting reversal payment & opposing Daily Ledger entry and restores the invoice due balance."
        if "DEL" in act:
            return False, "Deleted invoices are reviewed or restored from Safe Recycle Bin rather than compensating reversal."
        return False, "Edit the invoice directly or reverse individual invoice payment events instead of the full invoice."

    if "DEL" in act:
        return False, "Deleted records are recovered through Safe Recycle Bin rather than compensating reversal."
    if etype in ("period_opening_balances", "period_opening_balance", "financial_periods", "financial_period"):
        return False, "Opening balances and financial periods are edited directly under Setting & Config -> Finance -> Financial Periods & Balances."
    if etype in ("attendances", "attendance"):
        return False, "Attendance and permission records can be corrected directly on the Attendance screen before payroll is finalised."
    if etype in ("role", "roles", "user", "users", "company", "companies", "organisation", "organization", "app_configuration"):
        return False, "Settings, company, and permission changes must be updated directly under Settings & Configuration."
    if etype in ("employee", "employees", "vendor", "vendors", "client", "clients", "other_party", "other_parties", "job_types", "job_type"):
        return False, "Master profile and compensation edits are changed directly in Party Management, Job Work Types, or HR & Employees."
    return False, "Compensating reversal applies to financial ledger entries, employee advances, payments, and stock adjustments only."


def evaluate_recycle_item_restorable(item: models.RecycleBinItem) -> Tuple[bool, Optional[str]]:
    if item.status != "BINNED":
        return False, f"This record was already {item.status.lower()}."
    if item.restore_strategy == "unsupported_partial_snapshot":
        return (
            False,
            "Recorded before Safe Recycle Bin was enabled — only summary fields exist in historical audit logs, so auto-restore is blocked to prevent incomplete data.",
        )
    if item.restore_strategy == "compensating_reversal":
        return False, "Financial and stock reversals preserve history through compensating entries rather than Recycle Bin restore."
    try:
        payload = json.loads(item.snapshot_json or "{}")
    except Exception:
        return False, "Saved snapshot is malformed JSON and cannot be restored automatically."
    parent = payload.get("parent") if isinstance(payload, dict) else None
    if not isinstance(parent, dict) or not parent:
        return False, "Full parent record fields were not captured in this snapshot."
    return True, None


def sync_existing_deleted_to_recycle_bin(
    db: Session,
    *,
    company_id: Optional[int] = None,
    organisation_id: Optional[int] = None,
) -> Dict[str, int]:
    """
    Idempotently indexes real existing soft-decommissioned UniversalAssets and genuine
    historical deletions from audit_logs whose target record no longer exists.
    Never fabricates data; marks incomplete pre-Recycle-Bin summary snapshots honestly.
    """
    added_soft = 0
    added_restorable = 0
    added_snapshot_only = 0

    existing_bin_rows = db.query(
        models.RecycleBinItem.entity_type,
        models.RecycleBinItem.entity_id,
        models.RecycleBinItem.audit_log_id,
    ).all()
    existing_pairs = {(str(et or "").lower(), str(eid or "")) for et, eid, _aid in existing_bin_rows}
    existing_audit_ids = {int(aid) for _et, _eid, aid in existing_bin_rows if aid is not None}

    # 1. Soft-decommissioned UniversalAssets (is_active == False)
    asset_q = db.query(UniversalAsset).filter(UniversalAsset.is_active == False)  # noqa: E712
    if company_id is not None:
        asset_q = asset_q.filter(UniversalAsset.company_id == company_id)
    if organisation_id is not None:
        asset_q = asset_q.filter(UniversalAsset.organization_id == organisation_id)
    for asset in asset_q.all():
        if ("universal_assets", str(asset.id)) in existing_pairs or ("universal_asset", str(asset.id)) in existing_pairs:
            continue
        p_dict = model_to_snapshot_dict(asset)
        item = models.RecycleBinItem(
            organisation_id=asset.organization_id or organisation_id,
            company_id=asset.company_id,
            module="Asset Management",
            entity_type="universal_assets",
            entity_id=str(asset.id),
            entity_label=f"{asset.name} ({asset.asset_code})" if asset.asset_code else asset.name,
            action="DECOMMISSION",
            record_kind="soft_deleted",
            restore_strategy="reactivate",
            status="BINNED",
            summary=f"Decommissioned asset '{asset.name}' ({asset.asset_code or asset.id}) — reactivating restores it to Active Assets.",
            snapshot_json=json.dumps(sanitize_payload({"parent": p_dict, "children": {}}), default=str),
            deleted_by_username="system",
            deleted_at=asset.updated_at or asset.created_at or datetime.datetime.now(datetime.timezone.utc),
        )
        db.add(item)
        existing_pairs.add(("universal_assets", str(asset.id)))
        added_soft += 1

    # 2. Genuine historical AuditLog deletions whose record is missing from its live table
    model_specs: Dict[str, Tuple[str, Any, set[str]]] = {
        "transaction": ("transactions", models.Transaction, {"txn_date", "txn_type", "amount"}),
        "transactions": ("transactions", models.Transaction, {"txn_date", "txn_type", "amount"}),
        "wage_record": ("wage_records", models.WageRecord, {"employee_id", "amount", "description"}),
        "wage_records": ("wage_records", models.WageRecord, {"employee_id", "amount", "description"}),
        "employee": ("employees", models.Employee, {"name"}),
        "employees": ("employees", models.Employee, {"name"}),
        "role": ("roles", models.Role, {"name", "scope"}),
        "roles": ("roles", models.Role, {"name", "scope"}),
        "holiday": ("holidays", models.Holiday, {"holiday_date", "name"}),
        "holidays": ("holidays", models.Holiday, {"holiday_date", "name"}),
        "job_work_entries": ("job_work_entries", models.JobWorkEntrie, {"job_type", "total_amount", "date"}),
        "job_work": ("job_work_entries", models.JobWorkEntrie, {"job_type", "total_amount", "date"}),
        "payroll": ("payrolls", models.Payroll, {"wage_type", "gross_salary", "net_salary"}),
        "payrolls": ("payrolls", models.Payroll, {"wage_type", "gross_salary", "net_salary"}),
        "purchase_invoice": ("purchase_invoices", models.PurchaseInvoice, {"invoice_no", "invoice_date", "grand_total", "subtotal"}),
        "purchase_invoices": ("purchase_invoices", models.PurchaseInvoice, {"invoice_no", "invoice_date", "grand_total", "subtotal"}),
        "gst_invoice": ("gst_invoices", models.GstInvoice, {"invoice_no", "date", "grand_total", "subtotal"}),
        "gst_invoices": ("gst_invoices", models.GstInvoice, {"invoice_no", "date", "grand_total", "subtotal"}),
        "raw_material_purchase": ("raw_material_purchases", models.RawMaterialPurchase, {"product_id", "purchase_date", "cost"}),
        "raw_material_purchases": ("raw_material_purchases", models.RawMaterialPurchase, {"product_id", "purchase_date", "cost"}),
        "asset_maintenance_record": ("asset_maintenance_records", AssetMaintenanceRecord, {"asset_id", "maintenance_code", "maintenance_date", "total_cost"}),
        "asset_maintenance_records": ("asset_maintenance_records", AssetMaintenanceRecord, {"asset_id", "maintenance_code", "maintenance_date", "total_cost"}),
        "universal_asset": ("universal_assets", UniversalAsset, {"asset_code", "name", "asset_type_id"}),
        "universal_assets": ("universal_assets", UniversalAsset, {"asset_code", "name", "asset_type_id"}),
        "universal_asset_document": ("universal_asset_documents", UniversalAssetDocument, {"asset_id", "document_type", "file_name"}),
        "universal_asset_documents": ("universal_asset_documents", UniversalAssetDocument, {"asset_id", "document_type", "file_name"}),
        "vendor": ("vendors", models.Vendor, {"name"}),
        "vendors": ("vendors", models.Vendor, {"name"}),
        "client": ("clients", models.Client, {"name"}),
        "clients": ("clients", models.Client, {"name"}),
        "other_party": ("other_parties", models.OtherParty, {"name"}),
        "other_parties": ("other_parties", models.OtherParty, {"name"}),
    }

    del_q = db.query(models.AuditLog).filter(
        (models.AuditLog.action == "DELETE") | (models.AuditLog.action.like("%_DELETED"))
    )
    if company_id is not None:
        del_q = del_q.filter(models.AuditLog.company_id == company_id)
    if organisation_id is not None:
        del_q = del_q.filter(models.AuditLog.organisation_id == organisation_id)

    for log in del_q.order_by(models.AuditLog.created_at.desc(), models.AuditLog.id.desc()).all():
        if log.id in existing_audit_ids:
            continue
        raw_et = (log.entity_type or "").strip().lower()
        spec = model_specs.get(raw_et)
        if not spec:
            continue
        canon_et, model_cls, req_keys = spec
        try:
            eid_int = int(str(log.entity_id or "").strip())
        except Exception:
            continue
        if (canon_et, str(eid_int)) in existing_pairs or (raw_et, str(eid_int)) in existing_pairs:
            continue
        # Verify record is truly deleted (not live in DB)
        try:
            live = db.query(model_cls).filter(model_cls.id == eid_int).first()
            if live is not None:
                continue
        except Exception:
            continue

        before_data, after_data = _extract_before_after_from_details(log.details)
        snap_src = before_data or after_data or {}
        if not isinstance(snap_src, dict):
            snap_src = {}
        has_full = bool(snap_src) and req_keys.issubset(set(snap_src.keys()))
        if "id" not in snap_src:
            snap_src = {"id": eid_int, **snap_src}

        ent_name, mod_name = humanize_entity_and_module(canon_et)
        lbl = log.entity_label or extract_entity_label(canon_et, snap_src, entity_id=eid_int)
        if has_full:
            strategy = "restore_record"
            rkind = "hard_deleted_archived"
            summary = log.summary or f"Deleted {ent_name} '{lbl}'"
            added_restorable += 1
        else:
            strategy = "unsupported_partial_snapshot"
            rkind = "historical_summary_snapshot"
            summary = (
                f"{log.summary or f'Deleted {ent_name} {lbl}'} "
                f"(Historical audit log captured summary fields only)"
            ).strip()
            added_snapshot_only += 1

        db.add(
            models.RecycleBinItem(
                organisation_id=log.organisation_id,
                company_id=log.company_id,
                module=log.module or mod_name,
                entity_type=canon_et,
                entity_id=str(eid_int),
                entity_label=lbl,
                action=log.action or "DELETE",
                record_kind=rkind,
                restore_strategy=strategy,
                status="BINNED",
                summary=summary[:495],
                snapshot_json=json.dumps(sanitize_payload({"parent": snap_src, "children": {}}), default=str),
                deleted_by_user_id=log.user_id,
                deleted_by_username=log.username or "system",
                deleted_by_profile_pic=log.actor_profile_pic,
                deleted_at=log.created_at or datetime.datetime.now(datetime.timezone.utc),
                audit_log_id=log.id,
            )
        )
        existing_pairs.add((canon_et, str(eid_int)))
        existing_audit_ids.add(log.id)

    # 3. Self-heal any previously indexed historical rows whose label/snapshot captured an outer envelope
    malformed_rows = db.query(models.RecycleBinItem).filter(
        models.RecycleBinItem.audit_log_id.isnot(None),
        (
            models.RecycleBinItem.entity_label.like("%#{%")
            | models.RecycleBinItem.snapshot_json.like('%"state_diff"%')
        ),
    ).all()
    if malformed_rows:
        m_aids = {r.audit_log_id for r in malformed_rows if r.audit_log_id}
        log_map = (
            {lg.id: lg for lg in db.query(models.AuditLog).filter(models.AuditLog.id.in_(list(m_aids))).all()}
            if m_aids
            else {}
        )
        for r in malformed_rows:
            lg = log_map.get(r.audit_log_id)
            if not lg:
                continue
            b_data, a_data = _extract_before_after_from_details(lg.details)
            s_src = b_data or a_data or {}
            if not isinstance(s_src, dict):
                s_src = {}
            try:
                eid_val: Any = int(str(r.entity_id).strip())
            except Exception:
                eid_val = r.entity_id
            if "id" not in s_src:
                s_src = {"id": eid_val, **s_src}
            ent_name, _ = humanize_entity_and_module(r.entity_type)
            clean_lbl = lg.entity_label or extract_entity_label(r.entity_type, s_src, entity_id=eid_val)
            spec = model_specs.get((r.entity_type or "").strip().lower())
            req_k = spec[2] if spec else set()
            has_full = bool(s_src) and req_k.issubset(set(s_src.keys()))
            r.entity_label = clean_lbl[:250]
            if has_full:
                r.restore_strategy = "restore_record"
                r.record_kind = "hard_deleted_archived"
                r.summary = (lg.summary or f"Deleted {ent_name} '{clean_lbl}'")[:495]
            else:
                r.restore_strategy = "unsupported_partial_snapshot"
                r.record_kind = "historical_summary_snapshot"
                r.summary = (
                    f"{lg.summary or f'Deleted {ent_name} {clean_lbl}'} "
                    f"(Historical audit log captured summary fields only)"
                ).strip()[:495]
            r.snapshot_json = json.dumps(sanitize_payload({"parent": s_src, "children": {}}), default=str)

    db.flush()
    return {
        "soft_deleted_assets_indexed": added_soft,
        "historical_restorable_indexed": added_restorable,
        "historical_snapshot_only_indexed": added_snapshot_only,
    }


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
    col_types = {c.name: str(c.type).upper() for c in model_cls.__table__.columns}
    kwargs: Dict[str, Any] = {}
    for k, v in data.items():
        if k not in valid_cols:
            continue
        if exclude_pk and k in ("id", "user_role_id"):
            continue
        ctype = col_types.get(k, "")
        if "DATETIME" in ctype or "TIMESTAMP" in ctype:
            kwargs[k] = _parse_dt(v) if isinstance(v, str) else v
        elif ("FLOAT" in ctype or "NUMERIC" in ctype or "DECIMAL" in ctype or "DOUBLE" in ctype or "REAL" in ctype) and isinstance(v, str):
            try:
                kwargs[k] = float(v) if v.strip() != "" else None
            except Exception:
                kwargs[k] = v
        elif ("INT" in ctype) and isinstance(v, str):
            try:
                kwargs[k] = int(float(v)) if v.strip() != "" else None
            except Exception:
                kwargs[k] = v
        elif ("BOOL" in ctype) and isinstance(v, str):
            kwargs[k] = v.strip().lower() in ("1", "true", "yes", "y")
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
    if item.restore_strategy == "unsupported_partial_snapshot":
        raise HTTPException(
            status_code=400,
            detail="This historical audit snapshot only recorded summary fields before Safe Recycle Bin was enabled, so automatic restore is blocked.",
        )

    snapshot = json.loads(item.snapshot_json or "{}")
    parent = dict(snapshot.get("parent") or {})
    children = dict(snapshot.get("children") or {})
    etype = (item.entity_type or "").strip().lower()
    comp_id = item.company_id or parent.get("company_id")
    if comp_id is not None and not parent.get("company_id"):
        parent["company_id"] = comp_id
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
            if not parent.get("wage_type"):
                parent["wage_type"] = "Daily"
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
        if comp_id is not None and not new_tx_data.get("company_id"):
            new_tx_data["company_id"] = comp_id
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

    elif etype in ("job_work", "job_work_entries"):
        from services.financial_period_service import ensure_period_open_for_date
        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("date")), action_label="restore job work entry")
        orig_id = parent.get("id")
        exists_by_id = db.query(models.JobWorkEntrie).filter(models.JobWorkEntrie.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.JobWorkEntrie, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        for wr in children.get("wage_records", []):
            wr_copy = dict(wr)
            orig_w_id = wr_copy.get("id")
            w_exists = db.query(models.WageRecord).filter(models.WageRecord.id == orig_w_id).first() if orig_w_id else None
            db.add(_recreate_model_instance(models.WageRecord, wr_copy, exclude_pk=bool(w_exists)))
        restored_id = obj.id

    elif etype in ("holiday", "holidays"):
        target_reg = reg_db or db
        orig_id = parent.get("id")
        exists_by_id = target_reg.query(models.Holiday).filter(models.Holiday.id == orig_id).first() if orig_id else None
        parent["is_active"] = True
        obj = _recreate_model_instance(models.Holiday, parent, exclude_pk=bool(exists_by_id))
        target_reg.add(obj)
        target_reg.flush()
        restored_id = obj.id

    elif etype in ("wage_record", "wage_records"):
        from services.financial_period_service import ensure_period_open_for_date
        from services.common_account_service import recalculate_account_balance_common_aware
        ensure_period_open_for_date(db, comp_id, _next_day_str(parent.get("date")), action_label="restore employee advance")
        orig_id = parent.get("id")
        exists_by_id = db.query(models.WageRecord).filter(models.WageRecord.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(models.WageRecord, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        affected_accs: set[str] = set()
        for tx_data in children.get("transactions", []):
            t_copy = dict(tx_data)
            t_copy["related_record_id"] = obj.id
            t_copy["source_record_id"] = obj.id
            orig_t_id = t_copy.get("id")
            t_exists = db.query(models.Transaction).filter(models.Transaction.id == orig_t_id).first() if orig_t_id else None
            t_obj = _recreate_model_instance(models.Transaction, t_copy, exclude_pk=bool(t_exists))
            db.add(t_obj)
            if getattr(t_obj, "payment_account", None):
                affected_accs.add(t_obj.payment_account)
        db.flush()
        for acc_nm in affected_accs:
            recalculate_account_balance_common_aware(db, comp_id, account_name=acc_nm, reg_db=reg_db)
        restored_id = obj.id

    elif etype in ("asset_maintenance", "asset_maintenance_record", "asset_maintenance_records"):
        orig_id = parent.get("id")
        exists_by_id = db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.id == orig_id).first() if orig_id else None
        obj = _recreate_model_instance(AssetMaintenanceRecord, parent, exclude_pk=bool(exists_by_id))
        db.add(obj)
        db.flush()
        for part in children.get("particulars", []):
            p_copy = dict(part)
            p_copy["maintenance_id"] = obj.id
            db.add(_recreate_model_instance(AssetMaintenanceParticular, p_copy, exclude_pk=True))
        for pay in children.get("payments", []):
            pay_copy = dict(pay)
            pay_copy["maintenance_id"] = obj.id
            db.add(_recreate_model_instance(AssetMaintenancePayment, pay_copy, exclude_pk=True))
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
        audit_log_id = req.get("audit_log_id")
        if eid is None:
            raise HTTPException(status_code=400, detail="entity_id is required for reversal.")

        if etype in ("wage_record", "wage_records"):
            adv = db.query(models.WageRecord).filter(models.WageRecord.id == int(eid)).first()
            if not adv:
                raise HTTPException(status_code=404, detail=f"Employee advance #{eid} not found.")
            if allowed_set is not None and adv.company_id is not None and adv.company_id not in allowed_set:
                raise HTTPException(status_code=403, detail="Unauthorized for this company.")
            desc_low = (adv.description or "").strip().lower()
            if "deduction" in desc_low or "advance" not in desc_low or float(adv.amount or 0) <= 0:
                raise HTTPException(status_code=400, detail="Only active positive Employee Advance entries support compensating reversal.")
            if adv.is_paid or (adv.payroll_id or 0) > 0:
                raise HTTPException(status_code=400, detail=f"Advance #{adv.id} is already recovered in Payroll #{adv.payroll_id}; reverse or adjust payroll first.")
            already_wr = db.query(models.WageRecord).filter(
                models.WageRecord.company_id == adv.company_id,
                models.WageRecord.description == "Advance Deduction",
                models.WageRecord.remarks.like(f"%REV-ADV-{adv.id}%"),
            ).first()
            already_tx = db.query(models.Transaction).filter(
                models.Transaction.company_id == adv.company_id,
                models.Transaction.source_record_id == adv.id,
                models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE_REVERSAL",
            ).first()
            if already_wr or already_tx:
                raise HTTPException(status_code=400, detail=f"Employee advance #{adv.id} has already been reversed.")

            adv_date_str = _next_day_str(adv.date)
            ensure_period_open_for_date(db, adv.company_id, adv_date_str, action_label="reverse employee advance")

            emp = db.query(models.Employee).filter(models.Employee.id == adv.employee_id).first()
            emp_name = emp.name if emp else f"Emp #{adv.employee_id}"
            contra_wr = models.WageRecord(
                company_id=adv.company_id,
                employee_id=adv.employee_id,
                date=now.replace(tzinfo=None),
                description="Advance Deduction",
                amount=round(float(adv.amount or 0.0), 2),
                is_paid=False,
                payroll_id=None,
                remarks=f"Compensating Reversal [REV-ADV-{adv.id}] for {emp_name}: {reason}",
            )
            db.add(contra_wr)
            db.flush()

            orig_txns = db.query(models.Transaction).filter(
                models.Transaction.company_id == adv.company_id,
                models.Transaction.source_module == "HR_PAYROLL",
                models.Transaction.source_record_id == adv.id,
                models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
            ).all()
            if not orig_txns:
                orig_txns = db.query(models.Transaction).filter(
                    models.Transaction.company_id == adv.company_id,
                    models.Transaction.module == "HR",
                    models.Transaction.category == "Advance",
                    models.Transaction.related_record_id == adv.id,
                ).all()

            rev_txn_ids: List[int] = []
            affected_acc: set[str] = set()
            for otx in orig_txns:
                otx_low = (otx.txn_type or "").strip().lower()
                rev_tx_type = "Credit" if otx_low == "debit" else "Debit"
                rev_tx = models.Transaction(
                    company_id=adv.company_id,
                    offline_id=f"rev-adv-{adv.id}-{otx.id}-{uuid.uuid4().hex[:6]}",
                    txn_date=today_iso,
                    txn_type=rev_tx_type,
                    module="HR",
                    category="Advance",
                    subcategory=otx.subcategory,
                    detail=f"Reversal of Advance #{adv.id} - {emp_name}",
                    amount=round(float(otx.amount or 0.0), 2),
                    payment_account=otx.payment_account,
                    related_record_id=adv.id,
                    reference=f"REV-ADV-{adv.id}",
                    description=f"Employee Advance Reversal - {emp_name} (Adv #{adv.id})",
                    remarks=f"Reason: {reason} | Original Adv #{adv.id} ({adv_date_str})",
                    source_module="HR_PAYROLL",
                    source_section="EMPLOYEE_ACCOUNT_LEDGER",
                    source_record_id=adv.id,
                    source_transaction_type="EMPLOYEE_ADVANCE_REVERSAL",
                    party_type="employee",
                    party_id=adv.employee_id,
                    party_name=emp_name,
                    created_at=now.strftime("%Y-%m-%d %H:%M:%S"),
                    updated_at=now.strftime("%Y-%m-%d %H:%M:%S"),
                )
                db.add(rev_tx)
                db.flush()
                rev_txn_ids.append(rev_tx.id)
                if otx.payment_account:
                    affected_acc.add(otx.payment_account)

            for acc_nm in affected_acc:
                recalculate_account_balance_common_aware(db, adv.company_id, account_name=acc_nm, reg_db=reg_db)

            ref_label = f"REV-ADV-{contra_wr.id}"
            bin_row = archive_to_recycle_bin(
                db,
                entity_type="wage_records",
                entity_id=adv.id,
                parent_record=adv,
                actor=actor,
                company_id=adv.company_id,
                organisation_id=getattr(actor, "organization_id", None),
                action="COMPENSATING_REVERSAL",
                record_kind="financial_reversal",
                restore_strategy="compensating_reversal",
                summary=f"Reversed Employee Advance #{adv.id} ({emp_name}, Rs.{float(adv.amount or 0):.2f}) via {ref_label}",
            )
            bin_row.status = "REVERSED"
            bin_row.restored_by_user_id = getattr(actor, "id", None)
            bin_row.restored_by_username = getattr(actor, "username", None)
            bin_row.restored_at = now
            bin_row.reversal_ref = ref_label
            db.add(
                models.AuditLog(
                    organisation_id=getattr(actor, "organization_id", None),
                    company_id=adv.company_id,
                    user_id=getattr(actor, "id", None),
                    username=getattr(actor, "username", None) or "system",
                    actor_profile_pic=getattr(actor, "profile_pic", None),
                    action="COMPENSATING_REVERSAL",
                    entity_type="wage_records",
                    entity_id=str(adv.id),
                    module="HR & Payroll",
                    entity_label=f"Advance #{adv.id} ({emp_name})",
                    summary=f"Reversed Employee Advance #{adv.id} ({emp_name}, Rs.{float(adv.amount or 0):.2f}): {reason}",
                    details=json.dumps({"reversal_ref": ref_label, "reversal_txn_ids": rev_txn_ids, "reason": reason}),
                )
            )
            results.append({"entity_type": "wage_records", "entity_id": adv.id, "reversal_ref": ref_label})
            continue

        if etype in ("payroll", "payrolls"):
            p = db.query(models.Payroll).filter(models.Payroll.id == int(eid)).first()
            if not p:
                raise HTTPException(status_code=404, detail=f"Payroll #{eid} not found.")
            if allowed_set is not None and p.company_id is not None and p.company_id not in allowed_set:
                raise HTTPException(status_code=403, detail="Unauthorized for this company.")
            paid_amt = round(float(p.paid_amount or 0.0), 2)
            if paid_amt <= 0:
                raise HTTPException(status_code=400, detail=f"Payroll #{p.id} has no paid amount to reverse.")
            already_rev = db.query(models.Transaction).filter(
                models.Transaction.company_id == p.company_id,
                models.Transaction.source_module == "HR_PAYROLL",
                models.Transaction.source_record_id == p.id,
                models.Transaction.source_transaction_type == "PAYROLL_PAYMENT_REVERSAL",
            ).first()
            if already_rev:
                raise HTTPException(status_code=400, detail=f"Payroll payment for #{p.id} has already been reversed.")

            pay_date_str = _next_day_str(p.payment_date or p.to_date)
            ensure_period_open_for_date(db, p.company_id, pay_date_str, action_label="reverse payroll payment")

            emp = db.query(models.Employee).filter(models.Employee.id == p.employee_id).first()
            emp_name = emp.name if emp else f"Emp #{p.employee_id}"

            orig_txns = db.query(models.Transaction).filter(
                models.Transaction.company_id == p.company_id,
                models.Transaction.source_module == "HR_PAYROLL",
                models.Transaction.source_record_id == p.id,
                models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
                models.Transaction.amount > 0,
            ).all()

            rev_legs: List[Tuple[str, float, Optional[str]]] = []
            for otx in orig_txns:
                if otx.payment_account and float(otx.amount or 0) > 0:
                    rev_legs.append((otx.payment_account, float(otx.amount or 0), otx.subcategory))
            if not rev_legs and p.payment_account:
                rev_legs.append((p.payment_account, paid_amt, None))

            rev_txn_ids = []
            affected_acc: set[str] = set()
            for acc_nm, leg_amt, subcat in rev_legs:
                rev_tx = models.Transaction(
                    company_id=p.company_id,
                    offline_id=f"rev-pay-{p.id}-{uuid.uuid4().hex[:6]}",
                    txn_date=today_iso,
                    txn_type="Credit",
                    module="HR",
                    category="Salary",
                    subcategory=subcat,
                    detail=f"Payroll Payment Reversal - {emp_name} ({p.from_date} to {p.to_date})",
                    amount=round(leg_amt, 2),
                    payment_account=acc_nm,
                    related_record_id=p.id,
                    reference=f"REV-PAYROLL-{p.id}",
                    description=f"Payroll Payment Reversal - {emp_name} ({p.from_date} to {p.to_date})",
                    remarks=f"Reason: {reason} | Original Payroll #{p.id} ({pay_date_str})",
                    source_module="HR_PAYROLL",
                    source_section="PAYROLL",
                    source_record_id=p.id,
                    source_transaction_type="PAYROLL_PAYMENT_REVERSAL",
                    party_type="employee",
                    party_id=p.employee_id,
                    party_name=emp_name,
                    created_at=now.strftime("%Y-%m-%d %H:%M:%S"),
                    updated_at=now.strftime("%Y-%m-%d %H:%M:%S"),
                )
                db.add(rev_tx)
                db.flush()
                rev_txn_ids.append(rev_tx.id)
                affected_acc.add(acc_nm)

            db.add(models.WageRecord(
                company_id=p.company_id,
                employee_id=p.employee_id,
                date=now.replace(tzinfo=None),
                description="Payment Reversal",
                amount=-paid_amt,
                is_paid=False,
                payroll_id=p.id,
                remarks=f"REV-PAYROLL-{p.id}: {reason}",
            ))
            p.paid_amount = 0.0
            p.balance = round(float(p.net_salary or 0.0), 2)
            p.status = "Unpaid"
            p.remarks = f"{p.remarks} | Payment reversed: {reason}".strip(" |") if p.remarks else f"Payment reversed: {reason}"
            db.flush()

            for acc_nm in affected_acc:
                recalculate_account_balance_common_aware(db, p.company_id, account_name=acc_nm, reg_db=reg_db)

            ref_label = f"REV-PAYROLL-{p.id}"
            bin_row = archive_to_recycle_bin(
                db,
                entity_type="payrolls",
                entity_id=p.id,
                parent_record=p,
                actor=actor,
                company_id=p.company_id,
                organisation_id=getattr(actor, "organization_id", None),
                action="COMPENSATING_REVERSAL",
                record_kind="financial_reversal",
                restore_strategy="compensating_reversal",
                summary=f"Reversed payroll payment Rs.{paid_amt:.2f} for {emp_name} ({p.from_date} to {p.to_date}); reopened Unpaid balance",
            )
            bin_row.status = "REVERSED"
            bin_row.restored_by_user_id = getattr(actor, "id", None)
            bin_row.restored_by_username = getattr(actor, "username", None)
            bin_row.restored_at = now
            bin_row.reversal_ref = ref_label
            db.add(
                models.AuditLog(
                    organisation_id=getattr(actor, "organization_id", None),
                    company_id=p.company_id,
                    user_id=getattr(actor, "id", None),
                    username=getattr(actor, "username", None) or "system",
                    actor_profile_pic=getattr(actor, "profile_pic", None),
                    action="COMPENSATING_REVERSAL",
                    entity_type="payrolls",
                    entity_id=str(p.id),
                    module="HR & Payroll",
                    entity_label=f"Payroll #{p.id} ({emp_name})",
                    summary=f"Reversed Payroll #{p.id} payment (Rs.{paid_amt:.2f}) for {emp_name}: {reason}",
                    details=json.dumps({"reversal_ref": ref_label, "reversal_txn_ids": rev_txn_ids, "reason": reason}),
                )
            )
            results.append({"entity_type": "payrolls", "entity_id": p.id, "reversal_ref": ref_label})
            continue

        if etype in ("gst_invoice", "gst_invoices", "purchase_invoice", "purchase_invoices"):
            from services.invoice_payment_service import (
                compute_gst_invoice_financials,
                compute_purchase_invoice_financials,
                _sync_purchase_order_from_invoices,
                _sync_sale_order_from_gst_invoices,
            )

            is_purchase = etype in ("purchase_invoice", "purchase_invoices")
            inv_model = models.PurchaseInvoice if is_purchase else models.GstInvoice
            inv_type_str = "purchase_invoice" if is_purchase else "gst_invoice"
            canon_et = "purchase_invoices" if is_purchase else "gst_invoices"

            inv = db.query(inv_model).filter(inv_model.id == int(eid)).first()
            if not inv:
                raise HTTPException(status_code=404, detail=f"Invoice #{eid} not found.")
            if allowed_set is not None and inv.company_id is not None and inv.company_id not in allowed_set:
                raise HTTPException(status_code=403, detail="Unauthorized for this company.")

            target_pay_id: Optional[int] = None
            if audit_log_id is not None:
                alog = db.query(models.AuditLog).filter(models.AuditLog.id == int(audit_log_id)).first()
                if alog:
                    _b, after = _extract_before_after_from_details(alog.details)
                    if isinstance(after, dict) and after.get("payment_id") is not None:
                        target_pay_id = int(after["payment_id"])

            inv_pay = None
            if target_pay_id is not None:
                inv_pay = db.query(models.InvoicePayment).filter(models.InvoicePayment.id == target_pay_id).first()
            if inv_pay is None:
                inv_pay = (
                    db.query(models.InvoicePayment)
                    .filter(
                        models.InvoicePayment.invoice_type == inv_type_str,
                        models.InvoicePayment.invoice_id == inv.id,
                        models.InvoicePayment.amount > 0,
                    )
                    .order_by(models.InvoicePayment.id.desc())
                    .first()
                )
            if not inv_pay or (float(inv_pay.amount or 0) <= 0 and float(inv_pay.discount_amount or 0) <= 0):
                raise HTTPException(status_code=400, detail=f"No active invoice payment found to reverse on Invoice #{inv.id}.")

            already_rev = db.query(models.InvoicePayment).filter(
                models.InvoicePayment.reference_no == f"REV-INVPAY-{inv_pay.id}"
            ).first()
            if already_rev:
                raise HTTPException(status_code=400, detail=f"Invoice payment #{inv_pay.id} has already been reversed.")

            pay_date_str = _next_day_str(inv_pay.payment_date)
            ensure_period_open_for_date(db, inv.company_id, pay_date_str, action_label="reverse invoice payment")

            rev_amt = round(float(inv_pay.amount or 0.0), 2)
            rev_disc = round(float(inv_pay.discount_amount or 0.0), 2)
            ref_label = f"REV-INVPAY-{inv_pay.id}"

            contra_pay = models.InvoicePayment(
                company_id=inv.company_id,
                invoice_type=inv_type_str,
                invoice_id=inv.id,
                source_order_id=inv_pay.source_order_id,
                party_type=inv_pay.party_type,
                party_id=inv_pay.party_id,
                party_name=inv_pay.party_name,
                invoice_no=inv_pay.invoice_no,
                payment_date=today_iso,
                amount=-rev_amt,
                discount_amount=-rev_disc,
                payment_account_id=inv_pay.payment_account_id,
                payment_account=inv_pay.payment_account,
                payment_mode=inv_pay.payment_mode,
                reference_no=ref_label,
                remarks=f"Compensating Reversal of Payment #{inv_pay.id}: {reason}",
                created_by=getattr(actor, "id", None),
                created_at=now.isoformat(),
            )
            db.add(contra_pay)
            db.flush()

            inv.paid_amount = max(0.0, round(float(inv.paid_amount or 0.0) - rev_amt, 2))
            inv.discount = max(0.0, round(float(inv.discount or 0.0) - rev_disc, 2))
            new_fin = compute_purchase_invoice_financials(inv) if is_purchase else compute_gst_invoice_financials(inv)
            inv.balance_amount = new_fin["outstanding_balance"]
            inv.status = new_fin["status"]
            db.flush()

            if rev_amt > 0 and inv_pay.payment_account:
                contra_txn = models.Transaction(
                    company_id=inv.company_id,
                    offline_id=f"rev-invpay-{inv_pay.id}-{uuid.uuid4().hex[:6]}",
                    txn_date=today_iso,
                    txn_type="Credit" if is_purchase else "Debit",
                    module="Purchase" if is_purchase else "Sales",
                    category="Raw Material" if is_purchase else "Invoice Payment",
                    subcategory=inv_pay.payment_mode or "Payment Reversal",
                    payment_account=inv_pay.payment_account,
                    amount=rev_amt,
                    related_record_id=inv.id,
                    reference=ref_label,
                    description=f"Payment Reversal for {inv.invoice_no or f'Invoice #{inv.id}'} - {inv_pay.party_name or ''}".strip(),
                    detail=f"Account: {inv_pay.payment_account} | Reverses Payment #{inv_pay.id} | {reason}",
                    remarks=f"Reason: {reason} | Original Payment #{inv_pay.id} ({pay_date_str})",
                    source_module="PURCHASE_INVOICE" if is_purchase else "GST_INVOICE",
                    source_section="PURCHASE_INVOICE" if is_purchase else "GST_INVOICE",
                    source_record_id=inv.id,
                    source_transaction_type="INVOICE_PAYMENT_REVERSAL",
                    party_type="vendor" if is_purchase else "client",
                    party_id=inv_pay.party_id,
                    party_name=inv_pay.party_name,
                    created_at=now.strftime("%Y-%m-%d %H:%M:%S"),
                    updated_at=now.strftime("%Y-%m-%d %H:%M:%S"),
                )
                db.add(contra_txn)
                db.flush()
                contra_pay.ledger_transaction_id = contra_txn.id
                recalculate_account_balance_common_aware(db, inv.company_id, account_name=inv_pay.payment_account, reg_db=reg_db)

            if is_purchase:
                _sync_purchase_order_from_invoices(db, getattr(inv, "purchase_id", None), inv.company_id)
            else:
                _sync_sale_order_from_gst_invoices(db, getattr(inv, "sale_id", None), inv.company_id)

            bin_row = archive_to_recycle_bin(
                db,
                entity_type=canon_et,
                entity_id=inv.id,
                parent_record=inv,
                actor=actor,
                company_id=inv.company_id,
                organisation_id=getattr(actor, "organization_id", None),
                action="COMPENSATING_REVERSAL",
                record_kind="financial_reversal",
                restore_strategy="compensating_reversal",
                summary=f"Reversed payment #{inv_pay.id} (Rs.{rev_amt:.2f}) on {inv.invoice_no or inv.id}; reopened due Rs.{inv.balance_amount:.2f}",
            )
            bin_row.status = "REVERSED"
            bin_row.restored_by_user_id = getattr(actor, "id", None)
            bin_row.restored_by_username = getattr(actor, "username", None)
            bin_row.restored_at = now
            bin_row.reversal_ref = ref_label
            db.add(
                models.AuditLog(
                    organisation_id=getattr(actor, "organization_id", None),
                    company_id=inv.company_id,
                    user_id=getattr(actor, "id", None),
                    username=getattr(actor, "username", None) or "system",
                    actor_profile_pic=getattr(actor, "profile_pic", None),
                    action="COMPENSATING_REVERSAL",
                    entity_type=canon_et,
                    entity_id=str(inv.id),
                    module="Billing & Operations",
                    entity_label=inv.invoice_no or f"Invoice #{inv.id}",
                    summary=f"Reversed payment #{inv_pay.id} (Rs.{rev_amt:.2f}) on {inv.invoice_no or inv.id}: {reason}",
                    details=json.dumps({"reversal_ref": ref_label, "payment_id": inv_pay.id, "contra_payment_id": contra_pay.id, "reason": reason}),
                )
            )
            results.append({"entity_type": canon_et, "entity_id": inv.id, "reversal_ref": ref_label})
            continue

        if etype in ("stock_adjustment", "stock_adjustments"):
            chk_adj = db.query(models.StockAdjustment).filter(models.StockAdjustment.id == int(eid)).first()
            if chk_adj and chk_adj.is_reversed:
                raise HTTPException(status_code=400, detail=f"Stock adjustment #{chk_adj.id} has already been reversed.")

        if etype in ("transaction", "transactions"):
            tx = db.query(models.Transaction).filter(models.Transaction.id == int(eid)).first()
            if not tx:
                raise HTTPException(status_code=404, detail=f"Transaction #{eid} not found.")
            if tx.source_transaction_type == "COMPENSATING_REVERSAL":
                raise HTTPException(status_code=400, detail=f"Transaction #{tx.id} is already a compensating reversal.")
            already_tx_rev = db.query(models.Transaction).filter(
                models.Transaction.company_id == tx.company_id,
                models.Transaction.source_record_id == tx.id,
                models.Transaction.source_transaction_type == "COMPENSATING_REVERSAL",
            ).first()
            if already_tx_rev:
                raise HTTPException(status_code=400, detail=f"Transaction #{tx.id} has already been reversed by TXN #{already_tx_rev.id}.")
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
