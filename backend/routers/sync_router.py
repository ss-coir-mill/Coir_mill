from fastapi import APIRouter, Depends, HTTPException, Body
from sqlalchemy.orm import Session
from sqlalchemy import text, inspect
import models, auth, database

router = APIRouter(prefix="/sync", tags=["sync"])

# List of tables supported for bidirectional client-server synchronization
SYNC_TABLES = [
    'company_profile',
    'app_configurations',
    'product_types',
    'unit_configs',
    'clients',
    'vendors',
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
    'invoices',
    'invoice_items',
    'gst_customers',
    'gst_invoices',
    'gst_invoice_items',
    'attendances',
    'wage_records',
    'payrolls',
    'job_work_entries',
    'transactions',
    'inventory_ledger',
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
    db: Session = Depends(database.get_db)
):
    """Returns row counts for each syncable table for the current company."""
    inspector = inspect(db.bind)
    existing_tables = set(inspector.get_table_names())
    stats = {}
    for table_name in SYNC_TABLES:
        if table_name not in existing_tables:
            continue
        valid_cols = {col["name"] for col in inspector.get_columns(table_name)}
        if "company_id" in valid_cols:
            count = db.execute(text(f"SELECT COUNT(*) FROM `{table_name}` WHERE company_id = :comp OR company_id IS NULL"), {"comp": company_id}).scalar()
        else:
            count = db.execute(text(f"SELECT COUNT(*) FROM `{table_name}`")).scalar()
        stats[table_name] = count
    return stats

@router.post("/push/{table_name}")
def push_table_records(
    table_name: str,
    records: list[dict] = Body(...),
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(database.get_db)
):
    if table_name not in SYNC_TABLES:
        raise HTTPException(status_code=400, detail=f"Table '{table_name}' is not supported for synchronization")
    
    if not records:
        return {"status": "ok", "table": table_name, "processed": 0}
    
    # Introspect table columns to only insert columns that actually exist in MySQL
    inspector = inspect(db.bind)
    valid_cols = {col["name"] for col in inspector.get_columns(table_name)}
    has_company_id = "company_id" in valid_cols
    has_offline_id = "offline_id" in valid_cols

    count = 0
    try:
        # Disable foreign key checks during batch ingestion
        db.execute(text("SET FOREIGN_KEY_CHECKS = 0;"))
        
        for rec in records:
            data = {k: v for k, v in rec.items() if k in valid_cols}
            
            client_id = data.get("id")
            offline_id = data.get("offline_id") or (f"{table_name}_{client_id}" if client_id else None)
            
            if has_offline_id and "offline_id" not in data and offline_id:
                data["offline_id"] = str(offline_id)
            if has_company_id:
                data["company_id"] = company_id
                
            # Check if record already exists by offline_id or id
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

            if existing:
                # Update existing record
                update_data = {k: v for k, v in data.items() if k != "id"}
                if update_data:
                    set_clauses = [f"`{k}` = :{k}" for k in update_data.keys()]
                    update_data["target_id"] = existing
                    sql = f"UPDATE `{table_name}` SET {', '.join(set_clauses)} WHERE id = :target_id"
                    db.execute(text(sql), update_data)
            else:
                # Insert fresh record
                insert_data = dict(data)
                if "id" in insert_data:
                    # If this ID already exists, drop ID to allow MySQL auto-increment
                    id_exists = db.execute(text(f"SELECT id FROM `{table_name}` WHERE id = :id LIMIT 1"), {"id": insert_data["id"]}).fetchone()
                    if id_exists:
                        del insert_data["id"]
                        
                cols = [f"`{k}`" for k in insert_data.keys()]
                placeholders = [f":{k}" for k in insert_data.keys()]
                sql = f"INSERT INTO `{table_name}` ({', '.join(cols)}) VALUES ({', '.join(placeholders)})"
                db.execute(text(sql), insert_data)

            count += 1

        db.commit()
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Database error pushing {table_name}: {str(e)}")
    finally:
        try:
            db.execute(text("SET FOREIGN_KEY_CHECKS = 1;"))
            db.commit()
        except Exception:
            pass

    return {"status": "ok", "table": table_name, "processed": count}

@router.get("/pull/{table_name}")
def pull_table_records(
    table_name: str,
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(database.get_db)
):
    if table_name not in SYNC_TABLES:
        raise HTTPException(status_code=400, detail=f"Table '{table_name}' is not supported for synchronization")
    
    inspector = inspect(db.bind)
    valid_cols = {col["name"] for col in inspector.get_columns(table_name)}
    has_company_id = "company_id" in valid_cols
    
    if has_company_id:
        sql = f"SELECT * FROM `{table_name}` WHERE company_id = :comp OR company_id IS NULL"
        rows = db.execute(text(sql), {"comp": company_id}).mappings().all()
    else:
        sql = f"SELECT * FROM `{table_name}`"
        rows = db.execute(text(sql)).mappings().all()

    # Convert to json-serializable dicts
    result = []
    for r in rows:
        d = dict(r)
        for k, v in d.items():
            if hasattr(v, "isoformat"):
                d[k] = v.isoformat()
        result.append(d)
    return result

@router.post("/wipe-user-data")
def wipe_user_data(
    company_id: int = Depends(auth.get_current_company_id),
    db: Session = Depends(database.get_db)
):
    """Safely wipes all transactional and user-entered records while preserving app configurations, company profiles, and system metadata."""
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
        'product_entries',
        'raw_material_purchases',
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
        try:
            db.execute(text("SET FOREIGN_KEY_CHECKS = 0;"))
        except Exception:
            pass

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
    finally:
        try:
            db.execute(text("SET FOREIGN_KEY_CHECKS = 1;"))
            db.commit()
        except Exception:
            pass

    return {"status": "ok", "message": "All user entered data successfully wiped.", "deleted": deleted_counts}
