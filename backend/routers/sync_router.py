from fastapi import APIRouter, Depends, HTTPException, Body
from sqlalchemy.orm import Session
from sqlalchemy import text, inspect
import models, auth, database

router = APIRouter(prefix="/sync", tags=["sync"])

# List of tables supported for bidirectional client-server synchronization
SYNC_TABLES = [
    'users',
    'company_profile',
    'employees',
    'attendances',
    'wage_records',
    'payrolls',
    'job_types',
    'job_work_entries',
    'product_types',
    'products',
    'ratio_configs',
    'product_entries',
    'unit_configs',
    'vendors',
    'raw_material_purchases',
    'clients',
    'invoices',
    'invoice_items',
    'gst_customers',
    'gst_invoices',
    'gst_invoice_items',
    'accounts',
    'transactions',
    'inventory_ledger',
    'app_configurations',
    'assets',
    'vehicles',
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
    'expense_types',
    'expenses',
    'expense_cost_fields',
    'expense_cost_items',
    'expense_attachments',
    'spare_part_categories',
    'spare_parts'
]

@router.get("/tables")
def get_supported_tables():
    return {"tables": SYNC_TABLES}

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
        return {"status": "ok", "inserted_or_updated": 0}
    
    # Introspect table columns to only insert matching columns
    inspector = inspect(db.bind)
    valid_cols = {col["name"] for col in inspector.get_columns(table_name)}
    has_company_id = "company_id" in valid_cols
    has_offline_id = "offline_id" in valid_cols

    count = 0
    for rec in records:
        data = {k: v for k, v in rec.items() if k in valid_cols}
        
        # Strip client-local auto-increment primary key if we want to rely on offline_id or server id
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

        if existing:
            # Update
            update_data = {k: v for k, v in data.items() if k != "id"}
            if update_data:
                set_clauses = [f"`{k}` = :{k}" for k in update_data.keys()]
                update_data["target_id"] = existing
                sql = f"UPDATE `{table_name}` SET {', '.join(set_clauses)} WHERE id = :target_id"
                db.execute(text(sql), update_data)
        else:
            # Insert - remove 'id' if null or let MySQL generate a fresh unique PK if needed,
            # or preserve if absent in DB
            insert_data = dict(data)
            # If id exists in table and is not yet used, insert it; otherwise drop id to avoid collisions
            if "id" in insert_data:
                # check if this id exists in DB
                id_exists = db.execute(text(f"SELECT id FROM `{table_name}` WHERE id = :id LIMIT 1"), {"id": insert_data["id"]}).fetchone()
                if id_exists:
                    del insert_data["id"]
                    
            cols = [f"`{k}`" for k in insert_data.keys()]
            placeholders = [f":{k}" for k in insert_data.keys()]
            sql = f"INSERT INTO `{table_name}` ({', '.join(cols)}) VALUES ({', '.join(placeholders)})"
            db.execute(text(sql), insert_data)

        count += 1

    db.commit()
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
        # Convert datetime objects to ISO strings
        for k, v in d.items():
            if hasattr(v, "isoformat"):
                d[k] = v.isoformat()
        result.append(d)
        
    return result
