import re
from contextlib import contextmanager
from datetime import datetime
from fastapi import APIRouter, Depends, HTTPException, Body, Header
from sqlalchemy.orm import Session
from sqlalchemy import text, inspect
from typing import Optional, List, Dict, Any
import models, auth, database
from tenant_db_manager import get_tenant_db, get_registry_db, get_current_company, TenantDatabaseManager
from rbac import require_permission, RBACService
from services.governance_guard import VerificationLockGuard

router = APIRouter(prefix="/sync", tags=["sync"])

# List of tables supported for bidirectional client-server synchronization
SYNC_TABLES = [
    'companies',
    'company_profile',
    'app_configurations',
    'product_types',
    'unit_configs',
    'clients',
    'vendors',
    'other_parties',
    'products',
    'ratio_configs',
    'employees',
    'job_types',
    'accounts',
    'assets',
    'vehicles',
    'spare_part_categories',
    'spare_parts',
    'expense_types',
    'expense_cost_fields',
    'product_entries',
    'raw_material_purchases',
    'purchase_invoices',
    'purchase_invoice_items',
    'invoices',
    'invoice_items',
    'gst_customers',
    'gst_invoices',
    'gst_invoice_items',
    'invoice_payments',
    'attendances',
    'wage_records',
    'payrolls',
    'job_work_entries',
    'transactions',
    'inventory_ledger',
    'stock_adjustments',
    'expenses',
    'expense_cost_items',
    'expense_attachments',
    'vehicle_documents',
    'vehicle_maintenance_records',
    'vehicle_maintenance_particulars',
    'vehicle_maintenance_documents',
    'factory_assets',
    'factory_maintenance_records',
    'factory_maintenance_particulars',
    'asset_expenses',
    'asset_expense_parts',
    'asset_maintenance',
    'asset_maintenance_parts',
    'asset_documents',
]

@router.get("/tables")
def get_supported_tables():
    return {"tables": SYNC_TABLES}

@router.get("/stats")
def get_sync_stats(
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(get_tenant_db)
):
    """Returns row counts for each syncable table for the current company."""
    inspector = inspect(db.bind)
    existing_tables = set(inspector.get_table_names())
    stats = {}
    for table_name in SYNC_TABLES:
        target_tbl = "companies" if table_name == "company_profile" else table_name
        if target_tbl not in existing_tables:
            continue
        valid_cols = {col["name"] for col in inspector.get_columns(target_tbl)}
        if target_tbl == "app_configurations":
            count = db.execute(
                text("SELECT COUNT(*) FROM `app_configurations` WHERE company_id = :comp OR (company_id IS NULL AND scope IN ('system', 'global'))"),
                {"comp": company_id},
            ).scalar()
        elif "company_id" in valid_cols:
            count = db.execute(text(f"SELECT COUNT(*) FROM `{target_tbl}` WHERE company_id = :comp"), {"comp": company_id}).scalar()
        else:
            count = db.execute(text(f"SELECT COUNT(*) FROM `{target_tbl}`")).scalar()
        stats[table_name] = count
    return stats

def _verify_sync_action_permission(
    table_name: str,
    action: str,
    data: dict,
    current_user: models.User,
    company_id: int,
    reg_db: Session
):
    """
    Enforces atomic RBAC verification on all sync-level database mutations.
    Blocks read-only users from any state change and verifies canonical business
    permission keys for all sensitive operations (advances, payments, vouchers, payroll).
    """
    if not current_user:
        raise HTTPException(status_code=401, detail="Authentication required")

    # 1. Read-Only Profile Enforcement: Reject any mutation unconditionally
    if RBACService.is_read_only_user(reg_db, current_user, company_id):
        raise HTTPException(
            status_code=403,
            detail="Access Denied: Read-only accounts cannot modify data."
        )

    # 2. System SuperAdmin bypass: full platform administration
    if RBACService.is_system_admin_user(reg_db, current_user):
        return

    tbl = table_name.lower().strip()
    act = action.lower().strip()

    req_perms = []

    if tbl == "wage_records":
        desc = str(data.get("description", "")).lower()
        wtype = str(data.get("wage_type", "")).lower()
        rtype = str(data.get("record_type", "")).lower()
        is_advance = ("advance" in desc) or ("advance" in wtype) or ("advance" in rtype)
        if is_advance:
            req_perms = [("hr.advances", "disburse")]
        else:
            if act in ("insert", "update"):
                req_perms = [("hr.payroll", "calculate"), ("hr.employees", "edit")]
            else:
                req_perms = [("hr.payroll", "delete"), ("hr.advances", "disburse")]

    elif tbl == "payrolls":
        if act in ("insert", "update"):
            req_perms = [("hr.payroll", "calculate")]
        else:
            req_perms = [("hr.payroll", "delete")]

    elif tbl == "employees":
        if act == "insert":
            req_perms = [("hr.employees", "create")]
            if str(data.get("permission_rate_mode", "")).strip().lower() == "manual":
                if not RBACService.has_permission(reg_db, current_user, company_id, "hr.employees", "override_conversion_rate"):
                    raise HTTPException(
                        status_code=403,
                        detail="Access Denied: Requires 'hr.employees.override_conversion_rate' permission to manually override Conversion Rate.",
                    )
        elif act == "update":
            req_perms = [("hr.employees", "edit")]
            if any(k in data for k in ("wage_type", "wage_rate", "daily_working_hours")):
                if not RBACService.has_permission(reg_db, current_user, company_id, "hr.employees", "configure_compensation"):
                    raise HTTPException(
                        status_code=403,
                        detail="Access Denied: Requires 'hr.employees.configure_compensation' permission to modify Working Hours or Salary settings.",
                    )
            if str(data.get("permission_rate_mode", "")).strip().lower() == "manual":
                if not RBACService.has_permission(reg_db, current_user, company_id, "hr.employees", "override_conversion_rate"):
                    raise HTTPException(
                        status_code=403,
                        detail="Access Denied: Requires 'hr.employees.override_conversion_rate' permission to manually override Conversion Rate.",
                    )
        elif act == "delete":
            req_perms = [("hr.employees", "delete")]

    elif tbl == "attendances":
        req_perms = [("hr.attendance", "mark"), ("hr.attendance", "edit"), ("hr", "edit"), ("hr", "manage")]
        if act in ("insert", "update"):
            try:
                p_hrs = float(data.get("permission_hours") or 0.0)
            except (TypeError, ValueError):
                p_hrs = 0.0
            if p_hrs > 0 or str(data.get("permission_reason") or "").strip():
                if not RBACService.has_permission(reg_db, current_user, company_id, "hr.attendance", "permission_entry"):
                    raise HTTPException(
                        status_code=403,
                        detail="Access Denied: Requires 'hr.attendance.permission_entry' permission to record Permission Hours.",
                    )

    elif tbl == "job_work_entries":
        if act == "insert":
            req_perms = [("hr.job_work", "create"), ("hr", "manage"), ("hr", "edit")]
        elif act == "update":
            req_perms = [("hr.job_work", "edit"), ("hr.job_work", "create"), ("hr", "manage"), ("hr", "edit")]
        elif act == "delete":
            req_perms = [("hr.job_work", "delete"), ("hr", "manage"), ("hr", "edit")]

    elif tbl == "transactions":
        src = str(data.get("source_module", "")).upper()
        stype = str(data.get("source_transaction_type", "")).upper()
        desc = str(data.get("description", "")).upper()

        if src == "HR_PAYROLL" or "ADVANCE" in stype or "ADVANCE" in desc:
            if "ADVANCE" in stype or "ADVANCE" in desc:
                req_perms = [("hr.advances", "disburse")]
            else:
                req_perms = [("hr.payroll", "disburse")]
        elif src in ("PURCHASE", "PURCHASE_INVOICE"):
            req_perms = [("purchases.payments", "disburse")]
        elif src == "SALES":
            req_perms = [("sales.receipts", "collect")]
        elif src == "ASSET_MAINTENANCE":
            req_perms = [
                ("assets.maintenance", "pay"),
                ("assets.maintenance", "payment"),
                ("assets.maintenance", "edit"),
                ("assets.maintenance", "create"),
                ("assets", "manage"),
            ]
        elif src == "TRANSFER" or stype == "TRANSFER" or "TRANSFER" in desc:
            req_perms = [("ledger.transfers", "create")]
        else:
            if act == "insert":
                req_perms = [("ledger.vouchers", "create")]
            elif act == "update":
                req_perms = [("ledger.vouchers", "edit")]
            elif act == "delete":
                req_perms = [("ledger.vouchers", "reverse")]

    elif tbl in ("raw_material_purchases", "purchases", "purchase_invoices", "purchase_invoice_items"):
        if act == "insert":
            req_perms = [("purchases.orders", "create"), ("purchases", "create")]
        elif act == "update":
            req_perms = [("purchases.orders", "edit"), ("purchases", "update"), ("purchases", "edit")]
        elif act == "delete":
            req_perms = [("purchases.orders", "cancel"), ("purchases", "delete")]

    elif tbl == "vendors":
        if act == "insert":
            req_perms = [("purchases.vendors", "create")]
        elif act == "update":
            req_perms = [("purchases.vendors", "edit")]
        elif act == "delete":
            req_perms = [("purchases.vendors", "delete")]

    elif tbl in ("invoices", "gst_invoices", "invoice_items", "gst_invoice_items"):
        if act == "insert":
            req_perms = [("sales.invoices", "create")]
        elif act == "update":
            req_perms = [("sales.invoices", "edit")]
        elif act == "delete":
            req_perms = [("sales.invoices", "cancel")]

    elif tbl == "invoice_payments":
        if act == "insert":
            req_perms = [("purchases.payments", "disburse"), ("sales.receipts", "collect")]
        elif act == "update":
            req_perms = [("purchases.payments", "disburse"), ("sales.receipts", "collect")]
        elif act == "delete":
            req_perms = [("purchases", "delete"), ("sales", "delete")]

    elif tbl in ("clients", "gst_customers"):
        if act == "insert":
            req_perms = [("sales.customers", "create"), ("sales.customers", "manage"), ("sales", "create"), ("sales", "manage")]
        elif act == "update":
            req_perms = [("sales.customers", "edit"), ("sales.customers", "manage"), ("sales", "update"), ("sales", "edit"), ("sales", "manage")]
        elif act == "delete":
            req_perms = [("sales.customers", "delete"), ("sales.customers", "manage"), ("sales", "delete"), ("sales", "manage")]

    elif tbl in ("factory_maintenance_records", "vehicle_maintenance_records", "asset_maintenance", "asset_expenses"):
        if data.get("payment_amount") or data.get("payment_account") or str(data.get("status", "")).lower() == "paid":
            req_perms = [("assets.maintenance", "pay")]
        else:
            if act == "insert":
                req_perms = [("assets.maintenance", "create")]
            elif act == "update":
                req_perms = [("assets.maintenance", "edit")]
            elif act == "delete":
                req_perms = [("assets.maintenance", "delete")]

    elif tbl in ("assets", "factory_assets", "vehicles"):
        if act == "insert":
            req_perms = [("assets.registry", "create")]
        elif act == "update":
            req_perms = [("assets.registry", "edit")]
        elif act == "delete":
            req_perms = [("assets.registry", "delete")]

    elif tbl in ("accounts", "payment_accounts"):
        if act == "insert":
            req_perms = [("ledger.accounts", "create"), ("ledger.accounts", "manage"), ("ledger", "create"), ("ledger", "manage"), ("lookup.payment_account", "create")]
        elif act == "update":
            req_perms = [("ledger.accounts", "edit"), ("ledger.accounts", "update"), ("ledger.accounts", "manage"), ("ledger", "update"), ("ledger", "manage"), ("lookup.payment_account", "edit")]
        elif act == "delete":
            req_perms = [("ledger.accounts", "delete"), ("ledger.accounts", "manage"), ("ledger", "delete"), ("ledger", "manage"), ("lookup.payment_account", "delete")]
        else:
            req_perms = [("ledger.accounts", "view"), ("ledger.accounts", "manage"), ("ledger", "read"), ("ledger", "manage")]

    elif tbl in ("inventory_ledger", "stock_adjustments"):
        req_perms = [
            ("inventory.adjustments", "create"),
            ("inventory.adjustments", "manage"),
            ("inventory", "manage"),
            ("inventory", "update"),
        ]
        if tbl == "inventory_ledger" and act in ("insert", "update"):
            src = str((data or {}).get("source_module") or "").lower()
            if "purchase" in src:
                req_perms.extend([
                    ("purchases.orders", "create"),
                    ("purchases.orders", "edit"),
                    ("purchases.orders", "cancel"),
                    ("purchases", "create"),
                    ("purchases", "update"),
                    ("purchases", "delete"),
                ])
            elif "sales" in src or "invoice" in src:
                req_perms.extend([
                    ("sales.invoices", "create"),
                    ("sales.invoices", "edit"),
                    ("sales.invoices", "cancel"),
                    ("sales", "create"),
                    ("sales", "update"),
                    ("sales", "delete"),
                ])
            elif "production" in src:
                req_perms.extend([
                    ("production.logs", "create"),
                    ("production.logs", "edit"),
                    ("production.logs", "delete"),
                    ("production", "create"),
                    ("production", "update"),
                    ("production", "delete"),
                ])

    elif tbl == "product_entries":
        if act == "insert":
            req_perms = [("production.logs", "create")]
        elif act == "update":
            req_perms = [("production.logs", "edit")]
        elif act == "delete":
            req_perms = [("production.logs", "delete")]

    elif tbl in ("roles", "role_permissions", "user_roles"):
        req_perms = [("settings.roles", "manage")]

    elif tbl in ("companies", "company_profile"):
        req_perms = [("settings.companies", "manage")]

    elif tbl in ("product_types", "unit_configs", "ratio_configs", "job_types", "expense_types", "app_configurations"):
        req_perms = [("settings.lookups", "manage")]

    elif tbl == "products":
        if act == "insert":
            req_perms = [("inventory.products", "create"), ("inventory", "create"), ("settings.products", "create"), ("inventory.products", "add")]
        elif act == "update":
            req_perms = [("inventory.products", "edit"), ("inventory", "edit"), ("settings.products", "edit"), ("inventory.products", "update")]
        elif act == "delete":
            req_perms = [("inventory.products", "delete"), ("inventory", "delete"), ("settings.products", "delete")]

    if req_perms:
        has_any = False
        for mod, a in req_perms:
            if RBACService.has_permission(reg_db, current_user, company_id, mod, a):
                has_any = True
                break
        if not has_any:
            perm_str = " or ".join([f"'{m}.{a}'" for m, a in req_perms])
            raise HTTPException(
                status_code=403,
                detail=f"Access Denied: Requires {perm_str} permission to {act} in '{table_name}'."
            )


@router.post("/push-table")
def push_table_batch(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    table_name = payload.get("table_name")
    if not table_name:
        raise HTTPException(status_code=400, detail="Missing 'table_name' in payload")
    records = payload.get("records", [])
    return push_table_records(table_name=table_name, records=records, company_id=company_id, current_user=current_user, reg_db=reg_db, db=db)


@router.post("/push/{table_name}")
def push_table_records(
    table_name: str,
    records: list[dict] = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    if table_name not in SYNC_TABLES:
        raise HTTPException(status_code=400, detail=f"Table '{table_name}' is not supported for synchronization")

    if records:
        for r in records:
            _verify_sync_action_permission(table_name, "insert", r, current_user, company_id, reg_db)
    
    target_table = "companies" if table_name == "company_profile" else table_name

    if not records:
        return {"status": "ok", "table": table_name, "processed": 0}
    
    if table_name == "product_entries":
        from routers.inventory_router import _ensure_product_entry_columns
        _ensure_product_entry_columns(db)

    # Introspect table columns to only insert columns that actually exist in target database
    inspector = inspect(db.bind)
    existing_tables = set(inspector.get_table_names())
    if target_table not in existing_tables:
        return {"status": "ok", "table": table_name, "processed": 0}

    valid_cols = {col["name"] for col in inspector.get_columns(target_table)}
    has_company_id = "company_id" in valid_cols
    has_offline_id = "offline_id" in valid_cols

    count = 0
    try:
        # Disable foreign key checks during batch ingestion
        
        id_mappings = {}
        for rec in records:
            data = {k: v for k, v in rec.items() if k in valid_cols}
            
            client_id = data.get("id")
            offline_id = data.get("offline_id") or (f"{table_name}_{client_id}" if client_id else None)
            
            if has_offline_id and "offline_id" not in data and offline_id:
                data["offline_id"] = str(offline_id)
            if has_company_id:
                data["company_id"] = company_id

            # Attendance invariant: When status is Absent, permission hours and worked hours must be 0
            if table_name == "attendances" and str(data.get("status", "")).strip().lower() == "absent":
                data["permission_hours"] = 0.0
                data["permission_reason"] = ""
                data["hours_worked"] = 0.0
                
            # Check if record already exists by (company_id, offline_id) or id
            existing = None
            if has_offline_id and data.get("offline_id"):
                query = f"SELECT id FROM `{table_name}` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "offline_id = :off LIMIT 1"
                params = {"off": data["offline_id"]}
                if has_company_id:
                    params["comp"] = company_id
                row = db.execute(text(query), params).fetchone()
                if row:
                    existing = row[0]
            elif client_id:
                query = f"SELECT id FROM `{table_name}` WHERE id = :cid LIMIT 1"
                row = db.execute(text(query), {"cid": client_id}).fetchone()
                if row:
                    existing = row[0]

            # Natural key deduplication to strictly prevent duplicate entries
            if not existing:
                if table_name == "attendances" and data.get("employee_id") and data.get("date"):
                    att_date = str(data["date"])[:10]
                    att_q = f"SELECT id FROM `attendances` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "employee_id = :empid AND DATE(date) = :attdate LIMIT 1"
                    att_p = {"empid": data["employee_id"], "attdate": att_date}
                    if has_company_id:
                        att_p["comp"] = company_id
                    att_row = db.execute(text(att_q), att_p).fetchone()
                    if att_row:
                        existing = att_row[0]
                elif table_name == "employees" and data.get("name") and data.get("phone"):
                    emp_q = f"SELECT id FROM `employees` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "name = :name AND phone = :phone LIMIT 1"
                    emp_p = {"name": data["name"], "phone": data["phone"]}
                    if has_company_id:
                        emp_p["comp"] = company_id
                    emp_row = db.execute(text(emp_q), emp_p).fetchone()
                    if emp_row:
                        existing = emp_row[0]
                elif table_name == "gst_invoices" and data.get("invoice_no"):
                    gst_q = f"SELECT id FROM `gst_invoices` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "invoice_no = :inv_no LIMIT 1"
                    gst_p = {"inv_no": data["invoice_no"]}
                    if has_company_id:
                        gst_p["comp"] = company_id
                    gst_row = db.execute(text(gst_q), gst_p).fetchone()
                    if gst_row:
                        existing = gst_row[0]
                elif table_name == "purchase_invoices" and data.get("invoice_no"):
                    pinv_q = f"SELECT id FROM `purchase_invoices` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "invoice_no = :inv_no LIMIT 1"
                    pinv_p = {"inv_no": data["invoice_no"]}
                    if has_company_id:
                        pinv_p["comp"] = company_id
                    pinv_row = db.execute(text(pinv_q), pinv_p).fetchone()
                    if pinv_row:
                        existing = pinv_row[0]
                elif table_name == "vendors" and data.get("name"):
                    v_q = f"SELECT id FROM `vendors` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "name = :name LIMIT 1"
                    v_p = {"name": data["name"]}
                    if has_company_id:
                        v_p["comp"] = company_id
                    v_row = db.execute(text(v_q), v_p).fetchone()
                    if v_row:
                        existing = v_row[0]
                elif table_name == "transactions" and data.get("source_module") and data.get("source_record_id") and data.get("source_transaction_type"):
                    tx_q = f"SELECT id FROM `transactions` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "source_module = :sm AND source_record_id = :srid AND source_transaction_type = :stt LIMIT 1"
                    tx_p = {"sm": data["source_module"], "srid": data["source_record_id"], "stt": data["source_transaction_type"]}
                    if has_company_id:
                        tx_p["comp"] = company_id
                    tx_row = db.execute(text(tx_q), tx_p).fetchone()
                    if tx_row:
                        existing = tx_row[0]
                elif table_name == "raw_material_purchases" and data.get("vendor_id") and data.get("date") and data.get("cost"):
                    rmp_q = f"SELECT id FROM `raw_material_purchases` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "vendor_id = :vid AND cost = :cost AND DATE(date) = :dt LIMIT 1"
                    rmp_p = {"vid": data["vendor_id"], "cost": data["cost"], "dt": str(data["date"])[:10]}
                    if has_company_id:
                        rmp_p["comp"] = company_id
                    rmp_row = db.execute(text(rmp_q), rmp_p).fetchone()
                    if rmp_row:
                        existing = rmp_row[0]
                elif table_name == "vehicle_documents" and data.get("vehicle_id") and data.get("document_type") and data.get("document_number"):
                    vd_q = f"SELECT id FROM `vehicle_documents` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "vehicle_id = :vid AND document_type = :dt AND document_number = :dn LIMIT 1"
                    vd_p = {"vid": data["vehicle_id"], "dt": data["document_type"], "dn": data["document_number"]}
                    if has_company_id:
                        vd_p["comp"] = company_id
                    vd_row = db.execute(text(vd_q), vd_p).fetchone()
                    if vd_row:
                        existing = vd_row[0]
                elif table_name == "app_configurations" and data.get("category") and data.get("name"):
                    cfg_q = f"SELECT id FROM `app_configurations` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "category = :cat AND name = :name LIMIT 1"
                    cfg_p = {"cat": data["category"], "name": data["name"]}
                    if has_company_id:
                        cfg_p["comp"] = company_id
                    cfg_row = db.execute(text(cfg_q), cfg_p).fetchone()
                    if cfg_row:
                        existing = cfg_row[0]
                elif table_name in ("products", "job_types", "product_types") and data.get("name"):
                    nat_q = f"SELECT id FROM `{table_name}` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "name = :name LIMIT 1"
                    nat_p = {"name": data["name"]}
                    if has_company_id:
                        nat_p["comp"] = company_id
                    nat_row = db.execute(text(nat_q), nat_p).fetchone()
                    if nat_row:
                        existing = nat_row[0]
                elif table_name == "accounts" and data.get("name"):
                    acc_q = f"SELECT id FROM `accounts` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "name = :name LIMIT 1"
                    acc_p = {"name": data["name"]}
                    if has_company_id:
                        acc_p["comp"] = company_id
                    acc_row = db.execute(text(acc_q), acc_p).fetchone()
                    if acc_row:
                        existing = acc_row[0]
                elif table_name == "ratio_configs" and data.get("product_id") and data.get("raw_material_product_id"):
                    rat_q = f"SELECT id FROM `ratio_configs` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "product_id = :pid AND raw_material_product_id = :rmid LIMIT 1"
                    rat_p = {"pid": data["product_id"], "rmid": data["raw_material_product_id"]}
                    if has_company_id:
                        rat_p["comp"] = company_id
                    rat_row = db.execute(text(rat_q), rat_p).fetchone()
                    if rat_row:
                        existing = rat_row[0]
                elif table_name == "unit_configs" and data.get("unit_type") and data.get("unit_name"):
                    uc_q = f"SELECT id FROM `unit_configs` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "unit_type = :utype AND unit_name = :uname LIMIT 1"
                    uc_p = {"utype": data["unit_type"], "uname": data["unit_name"]}
                    if has_company_id:
                        uc_p["comp"] = company_id
                    uc_row = db.execute(text(uc_q), uc_p).fetchone()
                    if uc_row:
                        existing = uc_row[0]

            server_id = existing
            if existing:
                # Owner Decision 2: Enforce verification locking guard on offline sync updates
                try:
                    VerificationLockGuard.check_mutation_allowed(
                        db=db,
                        current_user=current_user,
                        entity_type=table_name,
                        entity_id=existing,
                        is_delete=False
                    )
                except HTTPException as he:
                    if he.status_code == 423:
                        raise HTTPException(
                            status_code=423,
                            detail=f"CONFLICT_RECORD_LOCKED: Table '{table_name}' record #{existing} is locked/verified. Offline modification rejected."
                        )
                    raise he

                # Update existing record idempotently
                update_data = {k: v for k, v in data.items() if k != "id"}
                if table_name == "accounts" and not update_data.get("extra_data"):
                    update_data.pop("extra_data", None)
                if update_data:
                    set_clauses = [f"`{k}` = :{k}" for k in update_data.keys()]
                    update_data["target_id"] = existing
                    sql = f"UPDATE `{table_name}` SET {', '.join(set_clauses)} WHERE id = :target_id"
                    db.execute(text(sql), update_data)
            else:
                # Insert fresh record
                insert_data = dict(data)
                if "id" in insert_data:
                    id_exists = db.execute(text(f"SELECT id FROM `{table_name}` WHERE id = :id LIMIT 1"), {"id": insert_data["id"]}).fetchone()
                    if id_exists:
                        del insert_data["id"]
                        
                cols = [f"`{k}`" for k in insert_data.keys()]
                placeholders = [f":{k}" for k in insert_data.keys()]
                sql = f"INSERT INTO `{table_name}` ({', '.join(cols)}) VALUES ({', '.join(placeholders)})"
                result = db.execute(text(sql), insert_data)
                
                # Fetch inserted canonical ID
                if has_offline_id and insert_data.get("offline_id"):
                    fetch_q = f"SELECT id FROM `{table_name}` WHERE " + (f"company_id = :comp AND " if has_company_id else "") + "offline_id = :off LIMIT 1"
                    fetch_p = {"off": insert_data["offline_id"]}
                    if has_company_id:
                        fetch_p["comp"] = company_id
                    ins_row = db.execute(text(fetch_q), fetch_p).fetchone()
                    if ins_row:
                        server_id = ins_row[0]
                elif "id" in insert_data:
                    server_id = insert_data["id"]

            key = str(data.get("offline_id") or client_id or count)
            if server_id:
                id_mappings[key] = server_id

            count += 1

        db.commit()
        if table_name == "accounts" and id_mappings:
            try:
                from services.common_account_service import is_common_org_account, recalculate_account_balance_common_aware
                from services.financial_period_service import sync_account_opening_to_initial_period
                from services.ledger_cascade_service import recalculate_account_balance

                for aid in set(int(v) for v in id_mappings.values() if v):
                    acc_obj = db.query(models.Account).filter(models.Account.id == aid).first()
                    if not acc_obj:
                        continue
                    if is_common_org_account(acc_obj):
                        recalculate_account_balance_common_aware(db, company_id, account_id=aid, reg_db=reg_db)
                    else:
                        recalculate_account_balance(db, company_id, acc_obj.name, aid)
                    sync_account_opening_to_initial_period(
                        db, company_id=company_id, account=acc_obj, current_user=current_user, reg_db=reg_db
                    )
                db.commit()
            except Exception:
                pass
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Database error pushing {table_name}: {str(e)}")
    return {"status": "ok", "table": table_name, "processed": count, "id_mappings": id_mappings}

@router.post("/delete/{table_name}")
def delete_table_records(
    table_name: str,
    deletions: list[dict] = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    if table_name not in SYNC_TABLES:
        raise HTTPException(status_code=400, detail=f"Table '{table_name}' is not supported for synchronization")

    _verify_sync_action_permission(table_name, "delete", {}, current_user, company_id, reg_db)

    target_table = "companies" if table_name == "company_profile" else table_name
    inspector = inspect(db.bind)
    existing_tables = set(inspector.get_table_names())
    if target_table not in existing_tables:
        return {"status": "ok", "deleted": 0}

    valid_cols = {col["name"] for col in inspector.get_columns(target_table)}
    has_company_id = "company_id" in valid_cols
    has_offline_id = "offline_id" in valid_cols
    has_name = "name" in valid_cols

    deleted_count = 0
    try:

        for idx, item in enumerate(deletions):
            off_id = item.get("offline_id")
            rec_id = item.get("record_id") or item.get("id")
            entity_name = item.get("entity_name") or item.get("name")

            if rec_id:
                try:
                    VerificationLockGuard.check_mutation_allowed(
                        db=db,
                        current_user=current_user,
                        entity_type=target_table,
                        entity_id=int(rec_id),
                        is_delete=True,
                    )
                except HTTPException as he:
                    if he.status_code in (403, 423):
                        raise HTTPException(
                            status_code=423,
                            detail=f"CONFLICT_RECORD_LOCKED: Table '{target_table}' record #{rec_id} is locked/verified. Offline deletion rejected."
                        )
                    raise he

            clauses = []
            params = {}
            if has_company_id:
                params["comp"] = company_id

            if has_offline_id and off_id:
                clauses.append(f"offline_id = :off_id_{idx}")
                params[f"off_id_{idx}"] = str(off_id)
            if rec_id:
                clauses.append(f"id = :rec_id_{idx}")
                params[f"rec_id_{idx}"] = int(rec_id)
            if has_name and entity_name and target_table in ("products", "job_types", "product_types"):
                clauses.append(f"name = :entity_name_{idx}")
                params[f"entity_name_{idx}"] = str(entity_name)
            if target_table == "ratio_configs" and item.get("product_id") and item.get("raw_material_product_id"):
                clauses.append(f"(product_id = :pid_{idx} AND raw_material_product_id = :rmid_{idx})")
                params[f"pid_{idx}"] = int(item["product_id"])
                params[f"rmid_{idx}"] = int(item["raw_material_product_id"])

            if clauses:
                cond = " OR ".join(clauses)
                if target_table == "employees" and rec_id:
                    from services.hr_calculation_service import cleanup_employee_fk_references
                    cleanup_employee_fk_references(db, int(rec_id))
                elif target_table == "raw_material_purchases" and rec_id:
                    from routers.inventory_router import cleanup_raw_material_purchase_dependents
                    cleanup_raw_material_purchase_dependents(db, company_id, int(rec_id))
                if has_company_id:
                    sql = f"DELETE FROM `{target_table}` WHERE company_id = :comp AND ({cond})"
                else:
                    sql = f"DELETE FROM `{target_table}` WHERE {cond}"
                res = db.execute(text(sql), params)
                deleted_count += (res.rowcount or 0)

        db.commit()
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Database error deleting from {table_name}: {str(e)}")
    return {"status": "ok", "table": table_name, "deleted": deleted_count}

@router.get("/pull/{table_name}")
def pull_table_records(
    table_name: str,
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(get_tenant_db)
):
    if table_name not in SYNC_TABLES:
        raise HTTPException(status_code=400, detail=f"Table '{table_name}' is not supported for synchronization")
    
    target_table = "companies" if table_name == "company_profile" else table_name
    inspector = inspect(db.bind)
    existing_tables = set(inspector.get_table_names())
    if target_table not in existing_tables:
        return []

    valid_cols = {col["name"] for col in inspector.get_columns(target_table)}
    has_company_id = "company_id" in valid_cols
    
    if target_table == "app_configurations":
        sql = "SELECT * FROM `app_configurations` WHERE company_id = :comp OR (company_id IS NULL AND scope IN ('system', 'global'))"
        rows = db.execute(text(sql), {"comp": company_id}).mappings().all()
    elif has_company_id:
        sql = f"SELECT * FROM `{target_table}` WHERE company_id = :comp"
        rows = db.execute(text(sql), {"comp": company_id}).mappings().all()
    else:
        sql = f"SELECT * FROM `{target_table}`"
        rows = db.execute(text(sql)).mappings().all()

    # Convert to json-serializable dicts
    result = []
    for r in rows:
        d = dict(r)
        if table_name == "company_profile" and "name" in d and "company_name" not in d:
            d["company_name"] = d["name"]
        for k, v in d.items():
            if hasattr(v, "isoformat"):
                d[k] = v.isoformat()
        result.append(d)
    return result

@router.post("/wipe-user-data")
def wipe_user_data(
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    """Safely wipes all transactional and user-entered records while preserving app configurations, company profiles, and system metadata."""
    if not RBACService.is_system_admin_user(reg_db, current_user):
        raise HTTPException(status_code=403, detail="Only System Level Administrators are authorized to perform data wipe operations.")

    USER_DATA_TABLES = [
        'attendances',
        'wage_records',
        'payrolls',
        'transactions',
        'expenses',
        'expense_cost_items',
        'expense_attachments',
        'invoices',
        'invoice_items',
        'gst_invoices',
        'gst_invoice_items',
        'invoice_payments',
        'product_entries',
        'raw_material_purchases',
        'purchase_invoices',
        'purchase_invoice_items',
        'inventory_ledger',
        'job_work_entries',
        'asset_maintenance',
        'asset_maintenance_parts',
        'asset_expenses',
        'asset_expense_parts',
        'asset_documents',
        'factory_maintenance_records',
        'factory_maintenance_particulars',
        'vehicle_maintenance_records',
        'vehicle_maintenance_particulars',
        'vehicle_maintenance_documents',
        'vehicle_documents',
        'spare_parts',
        'spare_part_categories',
        'vehicles',
        'factory_assets',
        'assets',
        'employees',
        'clients',
        'vendors',
        'gst_customers',
        'products',
        'product_types',
        'accounts',
    ]

    deleted_counts = {}
    inspector = inspect(db.bind)
    existing_tables = set(inspector.get_table_names())

    try:

        for table in USER_DATA_TABLES:
            if table in existing_tables:
                valid_cols = {col["name"] for col in inspector.get_columns(table)}
                if "company_id" in valid_cols:
                    res = db.execute(text(f"DELETE FROM `{table}` WHERE company_id = :comp"), {"comp": company_id})
                else:
                    res = db.execute(text(f"DELETE FROM `{table}`"))
                deleted_counts[table] = res.rowcount
        db.commit()
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Failed to wipe user data: {str(e)}")
    return {"status": "ok", "message": "All user entered data successfully wiped.", "deleted": deleted_counts}

# -----------------------------------------------------------------------------
# REST DATABASE PROXY ENDPOINTS (Decoupling Flutter from direct MySQL TCP)
# -----------------------------------------------------------------------------

def _convert_positional_to_named(where_sql: str, args: list) -> tuple[str, dict]:
    params = {}
    converted = where_sql
    for idx, arg in enumerate(args):
        pname = f"p{idx}"
        converted = converted.replace("?", f":{pname}", 1)
        params[pname] = arg
    return converted, params


def _inject_governance_states(db: Session, company_id: int, table_name: str, rows: List[dict]) -> List[dict]:
    """
    Seamlessly projects centralized RecordVerification and RecordUnlockGrant states
    onto queried business entities (transactions, job_work_entries, employees, etc.).
    Skips dead SQL queries cleanly when legacy governance tables are not present.
    """
    if not rows or not table_name:
        return rows

    from services.schema_cache import is_guard_done, mark_guard_done
    bind = db.get_bind()
    if bind is not None:
        if not is_guard_done(db, "gov_tables_checked"):
            try:
                from sqlalchemy import inspect as _sqla_inspect
                insp = _sqla_inspect(bind)
                has_gov = insp.has_table("record_verifications") and insp.has_table("record_unlock_grants")
                if not has_gov:
                    mark_guard_done(db, "gov_tables_absent")
                mark_guard_done(db, "gov_tables_checked")
            except Exception:
                pass
        if is_guard_done(db, "gov_tables_absent"):
            return rows

    from services.policy_resolver import TABLE_ALIASES_MAP
    tbl = table_name.lower().strip()
    aliases = TABLE_ALIASES_MAP.get(tbl)
    if not aliases:
        return rows

    record_ids = [r['id'] for r in rows if isinstance(r, dict) and r.get('id') is not None]
    if not record_ids:
        return rows

    try:
        # 1. Active Verifications
        verif_rows = db.execute(text("""
            SELECT target_record_id, verified_by, verified_at, verification_metadata
            FROM record_verifications
            WHERE company_id = :comp
              AND target_table IN :aliases
              AND is_active = 1
              AND target_record_id IN :rids
        """), {"comp": company_id, "aliases": tuple(aliases), "rids": tuple(record_ids)}).fetchall()
        verif_map = {v[0]: {"verified_by": v[1], "verified_at": v[2], "meta": v[3]} for v in verif_rows}

        # 2. Active Unlock Grants
        now = datetime.utcnow()
        grant_rows = db.execute(text("""
            SELECT target_record_id, id, expires_at
            FROM record_unlock_grants
            WHERE company_id = :comp
              AND target_table IN :aliases
              AND status = 'ACTIVE'
              AND expires_at > :now
              AND target_record_id IN :rids
        """), {"comp": company_id, "aliases": tuple(aliases), "rids": tuple(record_ids), "now": now}).fetchall()
        grant_map = {g[0]: {"grant_id": g[1], "expires_at": g[2]} for g in grant_rows}

        # 3. Rejected Records (excluding those already corrected by authorized user)
        reject_rows = db.execute(text("""
            SELECT target_record_id, verified_by, verified_at, verification_notes, verification_metadata
            FROM record_verifications
            WHERE company_id = :comp
              AND target_table IN :aliases
              AND is_active = 0
              AND target_record_id IN :rids
        """), {"comp": company_id, "aliases": tuple(aliases), "rids": tuple(record_ids)}).fetchall()
        reject_map = {}
        for rej in reject_rows:
            meta = rej[4] if len(rej) > 4 else None
            if isinstance(meta, str):
                import json
                try:
                    meta = json.loads(meta)
                except Exception:
                    meta = {}
            # If status is CORRECTED, it has been edited and returned to UNVERIFIED (Pending Re-verification)
            if meta and meta.get("status") == "CORRECTED":
                continue
            if rej[0] not in verif_map:
                reject_map[rej[0]] = {"rejected_by": rej[1], "rejected_at": rej[2], "reason": rej[3]}

        for r in rows:
            rid = r.get('id')
            if rid in verif_map:
                r['is_verified'] = True
                r['is_locked'] = False if rid in grant_map else True
                r['is_unlocked'] = True if rid in grant_map else False
                r['is_rejected'] = False
                r['verified_by'] = verif_map[rid]['verified_by']
                r['verified_at'] = verif_map[rid]['verified_at'].isoformat() if hasattr(verif_map[rid]['verified_at'], 'isoformat') else str(verif_map[rid]['verified_at'])
            elif rid in reject_map:
                r['is_verified'] = False
                r['is_locked'] = False
                r['is_unlocked'] = False
                r['is_rejected'] = True
                r['rejection_reason'] = reject_map[rid]['reason']
            else:
                r['is_verified'] = False
                r['is_locked'] = False
                r['is_unlocked'] = False
                r['is_rejected'] = False
    except Exception as ex:
        pass

    return rows


REGISTRY_SYNC_TABLES = {
    "organizations",
    "organisations",
    "companies",
    "users",
    "roles",
    "permissions",
    "role_permissions",
    "user_roles",
    "holidays",
    "audit_logs",
}


SENSITIVE_SYNC_COLUMNS = {
    "hashed_password",
    "password_hash",
    "api_key_encrypted",
    "totp_secret",
    "recovery_codes_hash",
    "db_password_encrypted",
    "secret",
    "salt",
}

RESTRICTED_NON_ADMIN_RAW_TABLES = {
    "user_mfa_credentials",
    "stored_media_blobs",
    "asset_document_blobs",
    "notification_providers",
    "notification_provider_audits",
}


def _is_safe_identifier(name: str) -> bool:
    return bool(re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", name or ""))


def _sanitize_sync_row(row_dict: dict) -> dict:
    for k in list(row_dict.keys()):
        if k.lower() in SENSITIVE_SYNC_COLUMNS:
            row_dict.pop(k, None)
        elif hasattr(row_dict[k], "isoformat"):
            row_dict[k] = row_dict[k].isoformat()
    return row_dict


def _build_sync_tenant_clause(table: str, valid_cols: set[str], company_id: int, *, is_write: bool = False) -> Optional[str]:
    tbl = table.lower()
    if tbl in REGISTRY_SYNC_TABLES or "company_id" not in valid_cols or not company_id:
        return None
    if not is_write and tbl == "app_configurations" and "scope" in valid_cols:
        return "(company_id = :_sync_cid OR (company_id IS NULL AND scope IN ('system', 'global')))"
    return "company_id = :_sync_cid"


@contextmanager
def _open_sync_read_session(
    table_name: Optional[str],
    x_company_id: Optional[int],
    current_user: models.User,
    reg_db: Session,
):
    """Uses the central registry DB for global/registry tables and tenant DB for company tables."""
    clean_tbl = (table_name or "").strip().lower()
    if clean_tbl in REGISTRY_SYNC_TABLES:
        yield reg_db, 0
        return

    import main
    override = (
        main.app.dependency_overrides.get(get_tenant_db)
        or main.app.dependency_overrides.get(database.get_db)
    )
    if override is not None:
        company = get_current_company(
            x_company_id=x_company_id,
            reg_db=reg_db,
            current_user=current_user,
        )
        gen = override()
        if hasattr(gen, "__next__"):
            session = next(gen)
            try:
                yield session, company.id
            finally:
                try:
                    next(gen)
                except (StopIteration, Exception):
                    pass
        else:
            yield gen, company.id
        return

    company = get_current_company(
        x_company_id=x_company_id,
        reg_db=reg_db,
        current_user=current_user,
    )
    if TenantDatabaseManager.uses_shared_central_db(company):
        yield reg_db, company.id
        return
    session = TenantDatabaseManager.get_company_session(company)
    try:
        yield session, company.id
    finally:
        try:
            session.close()
        except Exception:
            pass


@router.post("/query")
def db_query(
    payload: dict = Body(...),
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    table = payload.get("table", "").strip().replace("`", "")
    if not table:
        raise HTTPException(status_code=400, detail="Missing 'table'")
    if table.lower() == "organisations":
        table = "organizations"
    if not _is_safe_identifier(table):
        raise HTTPException(status_code=400, detail="Invalid table identifier")

    columns = payload.get("columns")
    where = payload.get("where")
    where_args = payload.get("where_args", [])
    order_by = payload.get("order_by")
    limit = payload.get("limit")
    offset = payload.get("offset")
    distinct = payload.get("distinct", False)

    col_str = "*"
    if columns and isinstance(columns, list) and len(columns) > 0:
        clean_cols = [c.strip().replace("`", "") for c in columns]
        if not all(_is_safe_identifier(c) for c in clean_cols):
            raise HTTPException(status_code=400, detail="Invalid column identifier")
        col_str = ", ".join(f"`{c}`" for c in clean_cols)

    sql = f"SELECT {'DISTINCT ' if distinct else ''}{col_str} FROM `{table}`"
    params = {}
    where_parts = []
    if where:
        converted_where, params = _convert_positional_to_named(where, where_args)
        where_parts.append(f"({converted_where})")

    with _open_sync_read_session(table, x_company_id, current_user, reg_db) as (db, resolved_comp_id):
        try:
            insp = inspect(db.bind)
            existing_tables = set(insp.get_table_names())
            if table not in existing_tables:
                raise HTTPException(status_code=404, detail=f"Table '{table}' does not exist")
            valid_cols = {col["name"] for col in insp.get_columns(table)}
            is_super = RBACService.is_system_admin_user(reg_db, current_user)
            if not is_super and table.lower() in RESTRICTED_NON_ADMIN_RAW_TABLES:
                raise HTTPException(status_code=403, detail=f"Access denied for restricted table '{table}'")

            tenant_clause = _build_sync_tenant_clause(table, valid_cols, resolved_comp_id, is_write=False)
            if tenant_clause:
                where_parts.insert(0, tenant_clause)
                params["_sync_cid"] = resolved_comp_id
            elif table.lower() == "organizations" and not is_super:
                u_org = getattr(current_user, "organization_id", None) or getattr(current_user, "organisation_id", None)
                if u_org:
                    where_parts.insert(0, "organization_id = :_sync_oid")
                    params["_sync_oid"] = int(u_org)

            if where_parts:
                sql += " WHERE " + " AND ".join(where_parts)
            if order_by:
                sql += f" ORDER BY {order_by}"
            if limit is not None:
                sql += f" LIMIT {int(limit)}"
            if offset is not None:
                sql += f" OFFSET {int(offset)}"

            rows = db.execute(text(sql), params).mappings().all()
            result = [_sanitize_sync_row(dict(r)) for r in rows]
            if table.lower() not in REGISTRY_SYNC_TABLES:
                result = _inject_governance_states(db, resolved_comp_id, table, result)
            return result
        except HTTPException:
            raise
        except Exception as e:
            raise HTTPException(status_code=500, detail=f"Query failed: {str(e)}")


@router.post("/raw-query")
def db_raw_query(
    payload: dict = Body(...),
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
):
    sql = payload.get("sql", "").strip()
    args = payload.get("args", [])
    if not sql:
        raise HTTPException(status_code=400, detail="Missing 'sql'")

    upper_sql = sql.upper().strip()
    if not (upper_sql.startswith("SELECT") or upper_sql.startswith("SHOW") or upper_sql.startswith("DESCRIBE") or upper_sql.startswith("EXPLAIN")):
        raise HTTPException(status_code=403, detail="raw-query is restricted to read-only statements")

    if re.search(r";\s*\S", sql) or re.search(r"\b(UNION|INTO\s+OUTFILE|INTO\s+DUMPFILE|LOAD_FILE|SLEEP|BENCHMARK)\b", upper_sql):
        raise HTTPException(status_code=403, detail="Unsafe SQL construct rejected in raw-query")

    referenced_tables = [
        m.lower()
        for m in re.findall(r'\b(?:FROM|JOIN)\s+[`"]?([a-zA-Z0-9_]+)[`"]?', sql, re.IGNORECASE)
    ]
    detected_table = referenced_tables[0] if referenced_tables else None
    if detected_table == "organisations":
        detected_table = "organizations"

    is_super = RBACService.is_system_admin_user(reg_db, current_user)
    if not is_super:
        for rt in referenced_tables:
            if rt in RESTRICTED_NON_ADMIN_RAW_TABLES or rt == "information_schema":
                raise HTTPException(status_code=403, detail=f"Access denied for restricted table '{rt}' in raw-query")

    # Convert ? placeholders to :p0, :p1
    converted_sql, params = _convert_positional_to_named(sql, args)
    with _open_sync_read_session(detected_table, x_company_id, current_user, reg_db) as (db, resolved_comp_id):
        try:
            if not is_super and referenced_tables:
                company_tables = [
                    ("organizations" if rt == "organisations" else rt)
                    for rt in referenced_tables
                    if rt not in REGISTRY_SYNC_TABLES and rt in SYNC_TABLES
                ]
                if company_tables and resolved_comp_id:
                    has_cid_ref = bool(re.search(r"\bcompany_id\b", sql, re.IGNORECASE))
                    arg_ints = set()
                    for a in (args or []):
                        try:
                            arg_ints.add(int(a))
                        except (TypeError, ValueError):
                            pass
                    literal_cids = {int(m) for m in re.findall(r"\bcompany_id\s*=\s*(\d+)", sql, re.IGNORECASE)}
                    if not has_cid_ref or (resolved_comp_id not in arg_ints and resolved_comp_id not in literal_cids):
                        raise HTTPException(
                            status_code=403,
                            detail="Cross-tenant raw query rejected: missing active company_id scope."
                        )

            rows = db.execute(text(converted_sql), params).mappings().all()
            result = []
            for r in rows:
                d = _sanitize_sync_row(dict(r))
                if not is_super and resolved_comp_id and "company_id" in d and d["company_id"] is not None:
                    try:
                        row_cid = int(d["company_id"])
                        if row_cid != int(resolved_comp_id) and (detected_table != "app_configurations"):
                            continue
                    except (TypeError, ValueError):
                        pass
                result.append(d)

            if detected_table and detected_table not in REGISTRY_SYNC_TABLES:
                result = _inject_governance_states(db, resolved_comp_id, detected_table, result)

            return result
        except HTTPException:
            raise
        except Exception as e:
            raise HTTPException(status_code=500, detail=f"Raw query failed: {str(e)}")


def _recalculate_account_balance_sync(
    db: Session,
    company_id: int,
    account_name: str,
    account_id: Optional[int] = None,
    reg_db: Optional[Session] = None,
):
    """
    Central Transaction Engine helper to reliably synchronize the current_balance of an Account
    in MySQL whenever transactions or accounts are created, updated, or removed via sync proxy.
    Supports Common Organization Payment Accounts across all sibling companies in the same Org.
    """
    if not account_name and not account_id:
        return
    clean_name = str(account_name).strip() if account_name else ""
    try:
        acc = None
        if account_id:
            acc = db.query(models.Account).filter(
                models.Account.id == account_id,
                models.Account.company_id == company_id,
            ).first()
        if not acc and clean_name:
            acc = db.query(models.Account).filter(
                models.Account.company_id == company_id,
                models.Account.name == clean_name
            ).first()
        if not acc and clean_name:
            acc_type = "Bank" if "bank" in clean_name.lower() else "Cash"
            acc = models.Account(
                company_id=company_id,
                name=clean_name,
                type=acc_type,
                opening_balance=0.0,
                current_balance=0.0,
                active=1,
                created_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"),
                updated_at=datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
            )
            db.add(acc)
            db.flush()

        if acc:
            from services.common_account_service import recalculate_account_balance_common_aware

            recalculate_account_balance_common_aware(
                db,
                company_id,
                account_name=acc.name,
                account_id=acc.id,
                reg_db=reg_db,
            )
            db.commit()
    except Exception:
        db.rollback()


@router.post("/insert")
def db_insert(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    table = payload.get("table", "").strip().replace("`", "")
    values = payload.get("values", {})
    if not table or not values:
        raise HTTPException(status_code=400, detail="Missing 'table' or 'values'")
    if table.lower() == "organisations":
        table = "organizations"

    if table.lower() in ("gst_invoices", "purchase_invoices", "invoice_payments"):
        from services.invoice_payment_service import ensure_payment_management_schema
        ensure_payment_management_schema(db)
    elif table.lower() == "product_entries":
        from routers.inventory_router import _ensure_product_entry_columns
        _ensure_product_entry_columns(db)

    insp = inspect(db.bind)
    existing_tables = set(insp.get_table_names())
    if table not in existing_tables:
        raise HTTPException(status_code=404, detail=f"Table '{table}' does not exist")

    valid_cols = {col["name"] for col in insp.get_columns(table)}
    data = {k: v for k, v in values.items() if k in valid_cols}
    if "id" in data and (data["id"] is None or data["id"] == 0 or data["id"] == "0"):
        del data["id"]

    _verify_sync_action_permission(table, "insert", data, current_user, company_id, reg_db)

    # Central Transaction Engine Tenant Isolation:
    # Always guarantee company_id is populated from authenticated session if missing or None
    if "company_id" in valid_cols and table.lower() not in REGISTRY_SYNC_TABLES:
        if company_id:
            data["company_id"] = company_id

    target_cid = data.get("company_id") or company_id

    if table.lower() == "product_entries" and "date" in valid_cols and not data.get("date"):
        data["date"] = datetime.utcnow()

    # Central Transaction Engine Deduplication & Idempotency:
    # Enforces exactly one ledger posting per confirmed transaction at the backend/database level
    if table.lower() == "transactions":
        # 1. Populate offline_id deterministically if missing
        if "offline_id" in valid_cols and not data.get("offline_id"):
            if data.get("source_module") and data.get("source_record_id"):
                data["offline_id"] = f"{data['source_module']}_{data['source_record_id']}_{data.get('source_transaction_type') or 'TXN'}"
            elif data.get("reference") and str(data.get("reference")).strip():
                data["offline_id"] = f"REF_{str(data.get('reference')).strip()}"

        existing_tx = None
        # 2. Check by offline_id for strict idempotency
        if data.get("offline_id"):
            existing_tx = db.query(models.Transaction).filter(
                models.Transaction.company_id == target_cid,
                models.Transaction.offline_id == data["offline_id"]
            ).first()

        # 3. Check by source identity
        if not existing_tx and data.get("source_module") and data.get("source_record_id"):
            q = db.query(models.Transaction).filter(
                models.Transaction.company_id == target_cid,
                models.Transaction.source_module == data["source_module"],
                models.Transaction.source_record_id == data["source_record_id"]
            )
            if data.get("source_transaction_type"):
                q = q.filter(models.Transaction.source_transaction_type == data["source_transaction_type"])
            existing_tx = q.first()

        if existing_tx:
            # Update existing record instead of inserting a duplicate
            old_acc = existing_tx.payment_account
            for col, val in data.items():
                if col != "id" and hasattr(existing_tx, col):
                    setattr(existing_tx, col, val)
            existing_tx.company_id = target_cid
            existing_tx.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
            db.commit()

            if old_acc and old_acc != existing_tx.payment_account:
                _recalculate_account_balance_sync(db, target_cid, old_acc, reg_db=reg_db)
            if existing_tx.payment_account:
                _recalculate_account_balance_sync(db, target_cid, existing_tx.payment_account, reg_db=reg_db)

            return {"id": existing_tx.id, "status": "updated", "is_idempotent": True}

    if table.lower() == "product_types":
        clean_name = (data.get("name") or "").strip()
        existing_pt = None
        if data.get("id"):
            existing_pt = db.query(models.ProductType).filter(models.ProductType.id == data["id"]).first()
        if not existing_pt and clean_name:
            existing_pt = db.query(models.ProductType).filter(
                (models.ProductType.company_id == target_cid) | (models.ProductType.company_id.is_(None)),
                func.lower(models.ProductType.name) == clean_name.lower()
            ).first()
        if existing_pt:
            return {"id": existing_pt.id, "status": "exists", "is_idempotent": True}

    if table.lower() == "products":
        clean_name = (data.get("name") or "").strip()
        existing_prod = None
        if data.get("id"):
            existing_prod = db.query(models.Product).filter(models.Product.id == data["id"]).first()
        if not existing_prod and clean_name:
            existing_prod = db.query(models.Product).filter(
                models.Product.company_id == target_cid,
                func.lower(models.Product.name) == clean_name.lower()
            ).first()
        if existing_prod:
            for col, val in data.items():
                if col != "id" and hasattr(existing_prod, col):
                    setattr(existing_prod, col, val)
            if target_cid:
                existing_prod.company_id = target_cid
            db.commit()
            return {"id": existing_prod.id, "status": "updated", "is_idempotent": True}

    if table.lower() == "app_configurations":
        clean_name = (data.get("name") or "").strip()
        clean_cat = (data.get("category") or "").strip()
        existing_cfg = None
        if data.get("id"):
            existing_cfg = db.query(models.AppConfiguration).filter(models.AppConfiguration.id == data["id"]).first()
        if not existing_cfg and clean_name and clean_cat:
            existing_cfg = db.query(models.AppConfiguration).filter(
                models.AppConfiguration.category == clean_cat,
                func.lower(models.AppConfiguration.name) == clean_name.lower(),
                (models.AppConfiguration.company_id == target_cid) | (models.AppConfiguration.scope == "global")
            ).first()
        if existing_cfg:
            return {"id": existing_cfg.id, "status": "exists", "is_idempotent": True}

    cols = [f"`{k}`" for k in data.keys()]
    placeholders = [f":{k}" for k in data.keys()]
    sql = f"INSERT INTO `{table}` ({', '.join(cols)}) VALUES ({', '.join(placeholders)})"

    try:
        res = db.execute(text(sql), data)
        db.flush()
        last_id = res.lastrowid
        prod_ids_sync, fg_ids_sync = _collect_sync_inventory_targets_from_payload(table, data)
        if prod_ids_sync or fg_ids_sync:
            _sync_inventory_after_sync_mutation(
                db, target_cid, table, prod_ids_sync, fg_ids_sync, data=data
            )
        db.commit()

        # Automatic Payment Account Balance Recalculation for Transactions
        if table.lower() == "transactions" and data.get("payment_account"):
            _recalculate_account_balance_sync(db, target_cid, data.get("payment_account"), reg_db=reg_db)
        elif table.lower() == "accounts" and last_id:
            try:
                from services.common_account_service import (
                    is_common_org_account,
                    recalculate_account_balance_common_aware,
                )

                acc_obj = db.query(models.Account).filter(models.Account.id == int(last_id)).first()
                if acc_obj and is_common_org_account(acc_obj):
                    recalculate_account_balance_common_aware(
                        db,
                        target_cid,
                        account_id=int(last_id),
                        reg_db=reg_db,
                    )
                    db.commit()
            except Exception:
                db.rollback()

        return {"id": last_id, "status": "success"}
    except Exception as e:
        db.rollback()
        # Handle race condition where another worker inserted with same offline_id
        if table.lower() == "transactions" and data.get("offline_id"):
            try:
                conflicting_tx = db.query(models.Transaction).filter(
                    models.Transaction.company_id == target_cid,
                    models.Transaction.offline_id == data["offline_id"]
                ).first()
                if conflicting_tx:
                    for col, val in data.items():
                        if col != "id" and hasattr(conflicting_tx, col):
                            setattr(conflicting_tx, col, val)
                    conflicting_tx.company_id = target_cid
                    conflicting_tx.updated_at = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")
                    db.commit()
                    if conflicting_tx.payment_account:
                        _recalculate_account_balance_sync(db, target_cid, conflicting_tx.payment_account)
                    return {"id": conflicting_tx.id, "status": "updated", "is_idempotent": True}
            except Exception:
                db.rollback()
        raise HTTPException(status_code=500, detail=f"Insert failed: {str(e)}")


@router.post("/update")
def db_update(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    table = payload.get("table", "").strip().replace("`", "")
    values = payload.get("values", {})
    where = payload.get("where")
    where_args = payload.get("where_args", [])
    if not table or not values:
        raise HTTPException(status_code=400, detail="Missing 'table' or 'values'")
    if table.lower() == "organisations":
        table = "organizations"

    if table.lower() in ("gst_invoices", "purchase_invoices", "invoice_payments"):
        from services.invoice_payment_service import ensure_payment_management_schema
        ensure_payment_management_schema(db)
    elif table.lower() == "product_entries":
        from routers.inventory_router import _ensure_product_entry_columns
        _ensure_product_entry_columns(db)

    insp = inspect(db.bind)
    existing_tables = set(insp.get_table_names())
    if table not in existing_tables:
        raise HTTPException(status_code=404, detail=f"Table '{table}' does not exist")

    valid_cols = {col["name"] for col in insp.get_columns(table)}
    data = {k: v for k, v in values.items() if k in valid_cols and k != "id"}
    if "company_id" in data and table.lower() not in REGISTRY_SYNC_TABLES:
        data["company_id"] = company_id

    _verify_sync_action_permission(table, "update", data, current_user, company_id, reg_db)

    tenant_write_clause = _build_sync_tenant_clause(table, valid_cols, company_id, is_write=True)

    # Owner Decision 2: Guard against updating locked/verified records via DB update proxy
    id_rows = []
    if where:
        try:
            converted_w, w_p = _convert_positional_to_named(where, where_args)
            if tenant_write_clause:
                converted_w = f"({tenant_write_clause}) AND ({converted_w})"
                w_p["_sync_cid"] = company_id
            pk = "organization_id" if table.lower() in ("organizations", "organisations") else "id"
            id_rows = db.execute(text(f"SELECT `{pk}` FROM `{table}` WHERE {converted_w}"), w_p).fetchall()
            for r in id_rows:
                if r[0]:
                    VerificationLockGuard.check_mutation_allowed(
                        db=db,
                        current_user=current_user,
                        entity_type=table,
                        entity_id=int(r[0]),
                        is_delete=False
                    )
        except HTTPException as he:
            if he.status_code == 423:
                raise HTTPException(
                    status_code=423,
                    detail=f"CONFLICT_RECORD_LOCKED: Record in '{table}' is locked/verified. Update rejected."
                )
            raise he
        except Exception:
            pass

    # Track affected payment accounts for balance synchronization if updating transactions or accounts
    old_accounts = []
    prev_accounts_meta = {}
    if table.lower() == "transactions" and where:
        try:
            converted_w, w_p = _convert_positional_to_named(where, where_args)
            if tenant_write_clause:
                converted_w = f"({tenant_write_clause}) AND ({converted_w})"
                w_p["_sync_cid"] = company_id
            existing_txns = db.execute(text(f"SELECT payment_account, company_id FROM transactions WHERE {converted_w}"), w_p).fetchall()
            old_accounts = [(row[0], row[1]) for row in existing_txns if row[0]]
        except Exception:
            pass
    elif table.lower() in ("gst_invoices", "purchase_invoices") and where:
        try:
            from services.invoice_payment_service import validate_invoice_edit_against_payment_history

            is_pur = table.lower() == "purchase_invoices"
            model_cls = models.PurchaseInvoice if is_pur else models.GstInvoice
            for r in id_rows:
                if r and r[0]:
                    row_obj = db.query(model_cls).filter(model_cls.id == int(r[0])).first()
                    if row_obj:
                        new_grand = float(data["grand_total"]) if "grand_total" in data and data["grand_total"] is not None else float(row_obj.grand_total or 0.0)
                        new_paid = float(data["paid_amount"]) if "paid_amount" in data and data["paid_amount"] is not None else float(row_obj.paid_amount or 0.0)
                        new_disc = float(data["discount"]) if "discount" in data and data["discount"] is not None else float(row_obj.discount or 0.0)
                        prev_paid = float(getattr(row_obj, "previous_paid", 0.0) or 0.0) if is_pur else 0.0
                        validate_invoice_edit_against_payment_history(
                            db,
                            is_purchase=is_pur,
                            invoice_id=int(r[0]),
                            new_grand_total=new_grand,
                            new_paid_amount=new_paid,
                            new_discount=new_disc,
                            previous_paid=prev_paid,
                            company_id=getattr(row_obj, "company_id", None) or company_id,
                        )
        except HTTPException:
            raise
        except Exception:
            pass
    elif table.lower() == "accounts" and where:
        try:
            from services.common_account_service import get_common_account_key, is_common_org_account

            converted_w, w_p = _convert_positional_to_named(where, where_args)
            if tenant_write_clause:
                converted_w = f"({tenant_write_clause}) AND ({converted_w})"
                w_p["_sync_cid"] = company_id
            acc_id_rows = db.execute(text(f"SELECT id FROM accounts WHERE {converted_w}"), w_p).fetchall()
            for r in acc_id_rows:
                if r and r[0]:
                    acc_row = db.query(models.Account).filter(models.Account.id == int(r[0])).first()
                    if acc_row:
                        prev_accounts_meta[int(acc_row.id)] = (
                            acc_row.name,
                            is_common_org_account(acc_row),
                            get_common_account_key(acc_row),
                        )
        except Exception:
            pass

    set_clauses = [f"`{k}` = :val_{k}" for k in data.keys()]
    params = {f"val_{k}": v for k, v in data.items()}

    sql = f"UPDATE `{table}` SET {', '.join(set_clauses)}"
    upd_where_parts = []
    if tenant_write_clause:
        upd_where_parts.append(tenant_write_clause)
        params["_sync_cid"] = company_id
    if where:
        converted_where, where_params = _convert_positional_to_named(where, where_args)
        params.update(where_params)
        upd_where_parts.append(f"({converted_where})")
    if upd_where_parts:
        sql += " WHERE " + " AND ".join(upd_where_parts)

    pre_inv_prod_ids, pre_inv_fg_ids = _collect_sync_inventory_targets_from_where(
        db, table, where, where_args, company_id=company_id
    )

    try:
        if table.lower() == "employees" and where:
            from services.hr_calculation_service import cleanup_employee_fk_references
            for r in id_rows:
                if r and r[0]:
                    cleanup_employee_fk_references(db, int(r[0]))
        res = db.execute(text(sql), params)
        db.flush()

        # Recompute stock for affected products (both old and newly linked products)
        post_inv_prod_ids, post_inv_fg_ids = _collect_sync_inventory_targets_from_where(
            db, table, where, where_args, company_id=company_id
        )
        pay_inv_prod_ids, pay_inv_fg_ids = _collect_sync_inventory_targets_from_payload(table, data)
        all_inv_prods = pre_inv_prod_ids | post_inv_prod_ids | pay_inv_prod_ids
        all_inv_fgs = pre_inv_fg_ids | post_inv_fg_ids | pay_inv_fg_ids
        if all_inv_prods or all_inv_fgs:
            _sync_inventory_after_sync_mutation(
                db, company_id, table, all_inv_prods, all_inv_fgs, data=data
            )

        # Bidirectional cascade when transactions are edited via /sync/update
        if table.lower() == "transactions" and where:
            from services.ledger_cascade_service import cascade_update_from_transaction
            converted_w, w_p = _convert_positional_to_named(where, where_args)
            if tenant_write_clause:
                converted_w = f"({tenant_write_clause}) AND ({converted_w})"
                w_p["_sync_cid"] = company_id
            updated_id_rows = db.execute(text(f"SELECT id FROM transactions WHERE {converted_w}"), w_p).fetchall()
            updated_ids = [int(r[0]) for r in updated_id_rows if r and r[0]]
            if updated_ids:
                tx_objs = db.query(models.Transaction).filter(models.Transaction.id.in_(updated_ids)).all()
                for tx_obj in tx_objs:
                    cascade_update_from_transaction(db, tx_obj, tx_obj.company_id or company_id, current_user)
            db.flush()

        # Apply post-mutation transitions (e.g., transition rejected record to unverified, consume unlock grants)
        if where:
            try:
                for r in id_rows:
                    if r[0]:
                        VerificationLockGuard.apply_post_mutation_transition(
                            entity_type=table,
                            entity_id=int(r[0]),
                            is_delete=False,
                            db=db,
                            actor=current_user,
                            company_id=company_id
                        )
            except Exception:
                pass

        db.commit()

        # Recalculate balances for old accounts and new account
        if table.lower() == "transactions":
            for acc_name, c_id in old_accounts:
                _recalculate_account_balance_sync(db, c_id or company_id, acc_name, reg_db=reg_db)
            if data.get("payment_account"):
                _recalculate_account_balance_sync(db, company_id, data.get("payment_account"), reg_db=reg_db)
        elif table.lower() == "accounts" and where:
            try:
                from services.common_account_service import (
                    is_common_org_account,
                    recalculate_account_balance_common_aware,
                    unshare_common_org_account,
                )

                for r in id_rows:
                    if not r or not r[0]:
                        continue
                    aid = int(r[0])
                    prev_name, prev_was_common, prev_key = prev_accounts_meta.get(aid, ("", False, ""))
                    acc_obj = db.query(models.Account).filter(models.Account.id == aid).first()
                    if acc_obj and is_common_org_account(acc_obj):
                        recalculate_account_balance_common_aware(
                            db,
                            company_id,
                            account_id=aid,
                            old_names=[prev_name] if prev_name else (),
                            reg_db=reg_db,
                        )
                        db.commit()
                    elif acc_obj and prev_was_common and not is_common_org_account(acc_obj):
                        unshare_common_org_account(db, company_id, acc_obj, prev_key, reg_db=reg_db)
                        db.commit()
                    else:
                        _recalculate_account_balance_sync(db, company_id, "", account_id=aid, reg_db=reg_db)
                    if acc_obj:
                        try:
                            from services.financial_period_service import sync_account_opening_to_initial_period
                            sync_account_opening_to_initial_period(
                                db, company_id=company_id, account=acc_obj, current_user=current_user, reg_db=reg_db
                            )
                            db.commit()
                        except Exception:
                            pass
            except Exception:
                pass

        return {"rows_affected": res.rowcount, "status": "success"}
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Update failed: {str(e)}")


@router.post("/delete")
def db_delete(
    payload: dict = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db),
    db: Session = Depends(get_tenant_db)
):
    table = payload.get("table", "").strip().replace("`", "")
    where = payload.get("where")
    where_args = payload.get("where_args", [])
    if not table:
        raise HTTPException(status_code=400, detail="Missing 'table'")
    if table.lower() == "organisations":
        table = "organizations"
    if not _is_safe_identifier(table):
        raise HTTPException(status_code=400, detail="Invalid table identifier")

    _verify_sync_action_permission(table, "delete", {}, current_user, company_id, reg_db)

    insp = inspect(db.bind)
    existing_tables = set(insp.get_table_names())
    if table not in existing_tables:
        raise HTTPException(status_code=404, detail=f"Table '{table}' does not exist")
    valid_cols = {col["name"] for col in insp.get_columns(table)}
    tenant_del_clause = _build_sync_tenant_clause(table, valid_cols, company_id, is_write=True)

    # Owner Decision 2: Guard against deleting locked/verified records via DB delete proxy
    id_rows = []
    if where:
        try:
            converted_w, w_p = _convert_positional_to_named(where, where_args)
            if tenant_del_clause:
                converted_w = f"({tenant_del_clause}) AND ({converted_w})"
                w_p["_sync_cid"] = company_id
            pk = "organization_id" if table.lower() in ("organizations", "organisations") else "id"
            id_rows = db.execute(text(f"SELECT `{pk}` FROM `{table}` WHERE {converted_w}"), w_p).fetchall()
            for r in id_rows:
                if r[0]:
                    VerificationLockGuard.check_deletion_allowed(
                        db=db,
                        current_user=current_user,
                        entity_type=table,
                        entity_id=int(r[0])
                    )
        except HTTPException as he:
            if he.status_code in (403, 423):
                raise HTTPException(
                    status_code=423,
                    detail=f"CONFLICT_RECORD_LOCKED: Record in '{table}' is locked/verified or financial record. Deletion rejected."
                )
            raise he
        except Exception:
            pass

    # Track affected payment accounts for balance synchronization if deleting transactions
    old_accounts = []
    txn_ids_to_cascade = []
    if table.lower() == "transactions" and where:
        try:
            converted_w, w_p = _convert_positional_to_named(where, where_args)
            if tenant_del_clause:
                converted_w = f"({tenant_del_clause}) AND ({converted_w})"
                w_p["_sync_cid"] = company_id
            existing_txns = db.execute(text(f"SELECT id, payment_account, company_id FROM transactions WHERE {converted_w}"), w_p).fetchall()
            txn_ids_to_cascade = [int(row[0]) for row in existing_txns if row[0]]
            old_accounts = [(row[1], row[2]) for row in existing_txns if row[1]]
        except Exception:
            pass

    sql = f"DELETE FROM `{table}`"
    params = {}
    del_where_parts = []
    if tenant_del_clause:
        del_where_parts.append(tenant_del_clause)
        params["_sync_cid"] = company_id
    if where:
        converted_where, w_params = _convert_positional_to_named(where, where_args)
        params.update(w_params)
        del_where_parts.append(f"({converted_where})")
    if del_where_parts:
        sql += " WHERE " + " AND ".join(del_where_parts)

    pre_inv_prod_ids, pre_inv_fg_ids = _collect_sync_inventory_targets_from_where(
        db, table, where, where_args, company_id=company_id
    )

    try:
        tbl_low = table.lower()
        # Archive deleted core records into Recycle Bin before cascade/deletion so Safe Restore / Undo works consistently across REST & Sync delete paths
        if tbl_low in ("vendors", "clients", "products", "product_entries", "raw_material_purchases", "employees", "transactions") and where and id_rows:
            rec_ids = [int(r[0]) for r in id_rows if r and r[0]]
            if rec_ids:
                from services.audit_recycle_service import archive_to_recycle_bin
                _sync_model_map = {
                    "vendors": models.Vendor,
                    "clients": models.Client,
                    "products": models.Product,
                    "product_entries": models.ProductEntry,
                    "raw_material_purchases": models.RawMaterialPurchase,
                    "employees": models.Employee,
                    "transactions": models.Transaction,
                }
                model_cls = _sync_model_map[tbl_low]
                for obj in db.query(model_cls).filter(model_cls.id.in_(rec_ids)).all():
                    label = (
                        getattr(obj, "name", None)
                        or getattr(obj, "company_name", None)
                        or getattr(obj, "description", None)
                        or getattr(obj, "product_name", None)
                        or f"{tbl_low} #{obj.id}"
                    )
                    archive_to_recycle_bin(
                        db,
                        entity_type=tbl_low,
                        entity_id=obj.id,
                        parent_record=obj,
                        actor=current_user,
                        company_id=getattr(obj, "company_id", None) or company_id,
                        organisation_id=getattr(current_user, "organization_id", None),
                        action="DELETE",
                        summary=f"Deleted {tbl_low.replace('_', ' ').rstrip('s')} {label}",
                    )
        if tbl_low == "employees" and where:
            from services.hr_calculation_service import cleanup_employee_fk_references
            for r in id_rows:
                if r and r[0]:
                    cleanup_employee_fk_references(db, int(r[0]))
        elif table.lower() == "accounts" and where and id_rows:
            from routers.config_router import _account_has_fk_references
            from services.common_account_service import delete_or_archive_common_org_mirrors
            hard_delete_ids = []
            archived_count = 0
            for r in id_rows:
                if not r or not r[0]:
                    continue
                aid = int(r[0])
                acc_obj = db.query(models.Account).filter(models.Account.id == aid).first()
                if acc_obj is not None:
                    delete_or_archive_common_org_mirrors(db, company_id, acc_obj, reg_db=reg_db)
                if _account_has_fk_references(db, aid):
                    db.execute(text("UPDATE `accounts` SET active = -1 WHERE id = :aid"), {"aid": aid})
                    archived_count += 1
                else:
                    hard_delete_ids.append(aid)
            if hard_delete_ids:
                ids_str = ", ".join(str(x) for x in hard_delete_ids)
                res = db.execute(text(f"DELETE FROM `accounts` WHERE id IN ({ids_str})"))
                rows_affected = res.rowcount + archived_count
            else:
                rows_affected = archived_count
            res = type("_SyncRes", (), {"rowcount": rows_affected})()
            # Skip generic SQL DELETE below since we handled both archived & hard-deleted IDs
            sql = ""
        elif table.lower() == "transactions" and txn_ids_to_cascade:
            from services.ledger_cascade_service import cascade_delete_from_transaction
            for tid in txn_ids_to_cascade:
                t_obj = db.query(models.Transaction).filter(models.Transaction.id == tid).first()
                if t_obj:
                    cascade_delete_from_transaction(db, t_obj, t_obj.company_id or company_id, current_user)
        elif table.lower() == "wage_records" and where and id_rows:
            from services.ledger_cascade_service import delete_linked_ledger_transactions
            w_ids = [int(r[0]) for r in id_rows if r and r[0]]
            if w_ids:
                delete_linked_ledger_transactions(
                    db,
                    company_id,
                    source_modules=("HR_PAYROLL",),
                    record_ids=w_ids,
                    module_names=("HR", "Payroll", "HR & Payroll"),
                    source_txn_types=("EMPLOYEE_ADVANCE",),
                )
        if table.lower() == "gst_invoices" and where and id_rows:
            gi_ids = [int(r[0]) for r in id_rows if r and r[0]]
            if gi_ids:
                from services.audit_recycle_service import archive_to_recycle_bin
                for gi_obj in db.query(models.GstInvoice).filter(models.GstInvoice.id.in_(gi_ids)).all():
                    gi_items = db.query(models.GstInvoiceItem).filter(models.GstInvoiceItem.invoice_id == gi_obj.id).all()
                    archive_to_recycle_bin(
                        db,
                        entity_type="gst_invoices",
                        entity_id=gi_obj.id,
                        parent_record=gi_obj,
                        children={"items": gi_items},
                        actor=current_user,
                        company_id=gi_obj.company_id or company_id,
                        organisation_id=getattr(current_user, "organization_id", None),
                        action="DELETE",
                        summary=f"Deleted Sales GST Invoice {gi_obj.invoice_no or gi_obj.id}",
                    )
                affected_sale_ids = [
                    int(r[0])
                    for r in db.query(models.GstInvoice.sale_id)
                    .filter(models.GstInvoice.id.in_(gi_ids), models.GstInvoice.sale_id.isnot(None))
                    .all()
                    if r[0]
                ]
                linked_pays = db.query(models.InvoicePayment).filter(
                    models.InvoicePayment.invoice_type == "gst_invoice",
                    models.InvoicePayment.invoice_id.in_(gi_ids),
                ).all()
                tx_ids_to_del = {int(p.ledger_transaction_id) for p in linked_pays if p.ledger_transaction_id}
                for p in linked_pays:
                    db.delete(p)
                from services.ledger_cascade_service import delete_linked_ledger_transactions
                delete_linked_ledger_transactions(
                    db,
                    company_id,
                    source_modules=("GST_INVOICE", "SALES"),
                    record_ids=gi_ids,
                    module_names=("Sales",),
                )
                if tx_ids_to_del:
                    for tx_obj in db.query(models.Transaction).filter(models.Transaction.id.in_(list(tx_ids_to_del))).all():
                        if tx_obj.payment_account:
                            old_accounts.append((tx_obj.payment_account, tx_obj.company_id or company_id))
                        db.delete(tx_obj)
                db.query(models.GstInvoiceItem).filter(models.GstInvoiceItem.invoice_id.in_(gi_ids)).delete(synchronize_session=False)
                res = db.execute(text(sql), params)
                sql = ""
                db.flush()
                if affected_sale_ids:
                    from services.invoice_payment_service import _sync_sale_order_from_gst_invoices
                    for sid in set(affected_sale_ids):
                        _sync_sale_order_from_gst_invoices(db, sid, company_id)
        elif table.lower() == "purchase_invoices" and where and id_rows:
            pi_ids = [int(r[0]) for r in id_rows if r and r[0]]
            if pi_ids:
                from services.audit_recycle_service import archive_to_recycle_bin
                for pi_obj in db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id.in_(pi_ids)).all():
                    pi_items = db.query(models.PurchaseInvoiceItem).filter(models.PurchaseInvoiceItem.purchase_invoice_id == pi_obj.id).all()
                    archive_to_recycle_bin(
                        db,
                        entity_type="purchase_invoices",
                        entity_id=pi_obj.id,
                        parent_record=pi_obj,
                        children={"items": pi_items},
                        actor=current_user,
                        company_id=pi_obj.company_id or company_id,
                        organisation_id=getattr(current_user, "organization_id", None),
                        action="DELETE",
                        summary=f"Deleted Purchase Invoice {pi_obj.invoice_no or pi_obj.id}",
                    )
                affected_po_ids = [
                    int(r[0])
                    for r in db.query(models.PurchaseInvoice.purchase_id)
                    .filter(models.PurchaseInvoice.id.in_(pi_ids), models.PurchaseInvoice.purchase_id.isnot(None))
                    .all()
                    if r[0]
                ]
                linked_pays = db.query(models.InvoicePayment).filter(
                    models.InvoicePayment.invoice_type == "purchase_invoice",
                    models.InvoicePayment.invoice_id.in_(pi_ids),
                ).all()
                tx_ids_to_del = {int(p.ledger_transaction_id) for p in linked_pays if p.ledger_transaction_id}
                for p in linked_pays:
                    db.delete(p)
                from services.ledger_cascade_service import delete_linked_ledger_transactions
                delete_linked_ledger_transactions(
                    db,
                    company_id,
                    source_modules=("PURCHASE_INVOICE", "PURCHASE"),
                    record_ids=pi_ids,
                    module_names=("Purchases", "Purchase"),
                )
                if tx_ids_to_del:
                    for tx_obj in db.query(models.Transaction).filter(models.Transaction.id.in_(list(tx_ids_to_del))).all():
                        if tx_obj.payment_account:
                            old_accounts.append((tx_obj.payment_account, tx_obj.company_id or company_id))
                        db.delete(tx_obj)
                db.query(models.PurchaseInvoiceItem).filter(models.PurchaseInvoiceItem.purchase_invoice_id.in_(pi_ids)).delete(synchronize_session=False)
                res = db.execute(text(sql), params)
                sql = ""
                db.flush()
                if affected_po_ids:
                    from services.invoice_payment_service import _sync_purchase_order_from_invoices
                    for poid in set(affected_po_ids):
                        _sync_purchase_order_from_invoices(db, poid, company_id)
        if sql:
            res = db.execute(text(sql), params)

        if pre_inv_prod_ids or pre_inv_fg_ids:
            db.flush()
            _sync_inventory_after_sync_mutation(
                db, company_id, table, pre_inv_prod_ids, pre_inv_fg_ids, data=None
            )

        # Apply post-mutation transitions (e.g., tombstone soft-delete, consume unlock grants)
        if where:
            try:
                for r in id_rows:
                    if r[0]:
                        VerificationLockGuard.apply_post_mutation_transition(
                            entity_type=table,
                            entity_id=int(r[0]),
                            is_delete=True,
                            db=db,
                            actor=current_user,
                            company_id=company_id
                        )
            except Exception:
                pass

        db.commit()

        # Recalculate balances after transaction or linked invoice deletion
        if table.lower() in ("transactions", "gst_invoices", "purchase_invoices") and old_accounts:
            for acc_name, c_id in old_accounts:
                _recalculate_account_balance_sync(db, c_id or company_id, acc_name, reg_db=reg_db)

        return {"rows_affected": res.rowcount, "status": "success"}
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Delete failed: {str(e)}")


_SYNC_INVENTORY_TABLES = {
    "raw_material_purchases",
    "product_entries",
    "invoice_items",
    "invoices",
    "ratio_configs",
    "inventory_ledger",
    "stock_adjustments",
    "products",
}


def _collect_sync_inventory_targets_from_payload(table: str, data: dict) -> tuple[set[int], set[int]]:
    t = table.lower()
    prod_ids: set[int] = set()
    fg_ids: set[int] = set()
    if t not in _SYNC_INVENTORY_TABLES or not data:
        return prod_ids, fg_ids
    if t in ("raw_material_purchases", "invoice_items", "stock_adjustments"):
        if data.get("product_id"):
            prod_ids.add(int(data["product_id"]))
    elif t == "product_entries":
        if data.get("product_id"):
            fg_id = int(data["product_id"])
            prod_ids.add(fg_id)
            fg_ids.add(fg_id)
    elif t == "ratio_configs":
        if data.get("raw_material_product_id"):
            prod_ids.add(int(data["raw_material_product_id"]))
        if data.get("product_id"):
            prod_ids.add(int(data["product_id"]))
    elif t == "inventory_ledger":
        if "manual rm" in str(data.get("source_module") or "").lower() and data.get("item_id"):
            prod_ids.add(int(data["item_id"]))
    elif t == "products":
        has_opening_or_conv = any(
            k in data for k in ("opening_stock_primary", "opening_stock_secondary", "conversion_factor")
        )
        if has_opening_or_conv and "stock_primary" not in data and data.get("id"):
            prod_ids.add(int(data["id"]))
    return prod_ids, fg_ids


def _collect_sync_inventory_targets_from_where(
    db: Session, table: str, where: Optional[str], where_args: list, company_id: Optional[int] = None
) -> tuple[set[int], set[int]]:
    t = table.lower()
    prod_ids: set[int] = set()
    fg_ids: set[int] = set()
    if t not in _SYNC_INVENTORY_TABLES or not where:
        return prod_ids, fg_ids
    try:
        converted_w, w_p = _convert_positional_to_named(where, where_args or [])
        if company_id and t not in REGISTRY_SYNC_TABLES:
            converted_w = f"(company_id = :_sync_cid) AND ({converted_w})"
            w_p["_sync_cid"] = company_id
        if t == "raw_material_purchases":
            rows = db.execute(text(f"SELECT product_id FROM raw_material_purchases WHERE {converted_w}"), w_p).fetchall()
            for r in rows:
                if r and r[0]:
                    prod_ids.add(int(r[0]))
        elif t == "product_entries":
            rows = db.execute(text(f"SELECT product_id FROM product_entries WHERE {converted_w}"), w_p).fetchall()
            for r in rows:
                if r and r[0]:
                    fg_id = int(r[0])
                    prod_ids.add(fg_id)
                    fg_ids.add(fg_id)
        elif t == "invoice_items":
            rows = db.execute(text(f"SELECT product_id FROM invoice_items WHERE {converted_w}"), w_p).fetchall()
            for r in rows:
                if r and r[0]:
                    prod_ids.add(int(r[0]))
        elif t == "invoices":
            inv_rows = db.execute(text(f"SELECT id FROM invoices WHERE {converted_w}"), w_p).fetchall()
            inv_ids = [int(r[0]) for r in inv_rows if r and r[0]]
            if inv_ids:
                items = db.query(models.InvoiceItem).filter(models.InvoiceItem.invoice_id.in_(inv_ids)).all()
                for it in items:
                    if it.product_id:
                        prod_ids.add(int(it.product_id))
        elif t == "ratio_configs":
            rows = db.execute(text(f"SELECT product_id, raw_material_product_id FROM ratio_configs WHERE {converted_w}"), w_p).fetchall()
            for r in rows:
                if r and r[0]:
                    prod_ids.add(int(r[0]))
                if r and r[1]:
                    prod_ids.add(int(r[1]))
        elif t == "inventory_ledger":
            rows = db.execute(text(f"SELECT item_id, source_module FROM inventory_ledger WHERE {converted_w}"), w_p).fetchall()
            for r in rows:
                if r and r[0] and "manual rm" in str(r[1] or "").lower():
                    prod_ids.add(int(r[0]))
        elif t == "stock_adjustments":
            rows = db.execute(text(f"SELECT product_id FROM stock_adjustments WHERE {converted_w}"), w_p).fetchall()
            for r in rows:
                if r and r[0]:
                    prod_ids.add(int(r[0]))
        elif t == "products":
            rows = db.execute(text(f"SELECT id FROM products WHERE {converted_w}"), w_p).fetchall()
            for r in rows:
                if r and r[0]:
                    prod_ids.add(int(r[0]))
    except Exception:
        pass
    return prod_ids, fg_ids


def _sync_inventory_after_sync_mutation(
    db: Session,
    company_id: int,
    table: str,
    prod_ids: set[int],
    fg_ids: set[int],
    data: Optional[dict] = None,
):
    from routers.inventory_router import sync_product_stock_from_sources

    t = table.lower()
    if t == "products":
        if not data:
            return
        has_opening_or_conv = any(
            k in data for k in ("opening_stock_primary", "opening_stock_secondary", "conversion_factor")
        )
        if not has_opening_or_conv or "stock_primary" in data:
            return

    target_pids = set(prod_ids)
    if fg_ids:
        ratios = db.query(models.RatioConfig).filter(models.RatioConfig.product_id.in_(list(fg_ids))).all()
        for r in ratios:
            if r.raw_material_product_id:
                target_pids.add(int(r.raw_material_product_id))

    if not target_pids:
        return

    products = db.query(models.Product).filter(models.Product.id.in_(list(target_pids))).all()
    for p in products:
        eff_cid = getattr(p, "company_id", None) or company_id
        sync_product_stock_from_sources(db, eff_cid, p, skip_if_manually_adjusted=False)

