"""
Automated Database Schema Reconciler
Introspects all SQLAlchemy models and automatically ensures that all tables
and columns exist in the active database engine (MySQL, SQLite, PostgreSQL).
Prevents 'Unknown column' errors during cloud deployment and migrations.
"""

import sys
import os
import datetime
from sqlalchemy import inspect, text
from sqlalchemy.engine import Engine

def reconcile_schema(engine: Engine):
    """
    Idempotent schema reconciliation:
    1. Creates any missing tables defined in models.Base.
    2. Dynamically alters tables to add any missing columns.
    3. Normalizes default data for organizations, companies, and users.
    """
    import models

    print("=" * 65)
    print("[SchemaReconciler] Starting Automated Database Schema Reconciliation")
    print("=" * 65)

    try:
        # Step 1: Create any tables that don't exist
        models.Base.metadata.create_all(bind=engine)
    except Exception as e:
        print(f"[SchemaReconciler] Note during create_all: {e}")

    try:
        inspector = inspect(engine)
        existing_tables = set(inspector.get_table_names())

        with engine.connect() as conn:
            # Optimize: In MySQL, fetch all columns across all tables in a single fast query
            table_columns_map = {}
            if engine.dialect.name == "mysql":
                try:
                    col_rows = conn.execute(text("SELECT TABLE_NAME, COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = DATABASE()")).fetchall()
                    for t_name, c_name in col_rows:
                        table_columns_map.setdefault(t_name, set()).add(c_name)
                except Exception as map_err:
                    print(f"[SchemaReconciler] Note fast column scan: {map_err}")

            # Step 2: Compare each model table with database columns
            for table_name, table_obj in models.Base.metadata.tables.items():
                if table_name not in existing_tables:
                    continue

                try:
                    if table_name in table_columns_map:
                        existing_columns = table_columns_map[table_name]
                    else:
                        existing_columns = {col["name"] for col in inspector.get_columns(table_name)}
                except Exception as inspect_err:
                    print(f"[SchemaReconciler] Warning: Could not inspect columns for '{table_name}': {inspect_err}")
                    continue

                for col in table_obj.columns:
                    if col.name not in existing_columns:
                        try:
                            col_type = col.type.compile(engine.dialect)
                            print(f"[SchemaReconciler] Adding missing column: {table_name}.{col.name} ({col_type})")
                            
                            # SQLite vs MySQL syntax
                            if engine.dialect.name == "sqlite":
                                conn.execute(text(f'ALTER TABLE "{table_name}" ADD COLUMN "{col.name}" {col_type}'))
                            else:
                                conn.execute(text(f'ALTER TABLE `{table_name}` ADD COLUMN `{col.name}` {col_type} NULL'))
                            conn.commit()
                            print(f"[SchemaReconciler]   Successfully added {table_name}.{col.name}")
                        except Exception as add_col_err:
                            print(f"[SchemaReconciler]   Note adding {table_name}.{col.name}: {add_col_err}")

            # Step 2b: Ensure critical financial columns on MySQL use 64-bit DOUBLE (prevents 32-bit FLOAT rounding on rupee point values)
            if engine.dialect.name == "mysql":
                precision_targets = [
                    ("accounts", "opening_balance"),
                    ("accounts", "current_balance"),
                    ("transactions", "amount"),
                ]
                try:
                    dtype_rows = conn.execute(
                        text(
                            "SELECT TABLE_NAME, COLUMN_NAME, DATA_TYPE "
                            "FROM INFORMATION_SCHEMA.COLUMNS "
                            "WHERE TABLE_SCHEMA = DATABASE() "
                            "AND TABLE_NAME IN ('accounts', 'transactions')"
                        )
                    ).fetchall()
                    dtype_map = {(r[0], r[1]): str(r[2] or "").lower() for r in dtype_rows}
                    for tbl, col_name in precision_targets:
                        if dtype_map.get((tbl, col_name)) == "float":
                            print(f"[SchemaReconciler] Upgrading {tbl}.{col_name} from FLOAT to DOUBLE for exact decimal precision...")
                            conn.execute(text(f"ALTER TABLE `{tbl}` MODIFY COLUMN `{col_name}` DOUBLE DEFAULT 0"))
                            conn.commit()
                    # Heal any existing Payment Account rows whose FLOAT value was rounded compared to exact JSON opening_balance
                    if "accounts" in existing_tables:
                        import json
                        acc_rows = conn.execute(
                            text("SELECT id, company_id, name, opening_balance, current_balance, extra_data FROM accounts WHERE extra_data IS NOT NULL")
                        ).fetchall()
                        for aid, cid, aname, db_open, db_curr, extra_raw in acc_rows:
                            try:
                                ed = json.loads(extra_raw) if isinstance(extra_raw, str) else extra_raw
                                if isinstance(ed, dict) and ed.get("opening_balance") is not None:
                                    exact_open = round(float(ed["opening_balance"]), 2)
                                    curr_open = float(db_open or 0.0)
                                    if 0.0001 < abs(exact_open - curr_open) <= 2.0:
                                        tx_rows = conn.execute(
                                            text(
                                                "SELECT txn_type, amount FROM transactions "
                                                "WHERE payment_account = :pname AND (company_id = :cid OR company_id IS NULL)"
                                            ),
                                            {"pname": aname, "cid": cid},
                                        ).fetchall()
                                        credits = sum(float(t[1] or 0.0) for t in tx_rows if str(t[0] or "").strip().lower() == "credit")
                                        debits = sum(float(t[1] or 0.0) for t in tx_rows if str(t[0] or "").strip().lower() == "debit")
                                        new_curr = round(exact_open + credits - debits, 2)
                                        conn.execute(
                                            text("UPDATE accounts SET opening_balance = :ob, current_balance = :cb WHERE id = :aid"),
                                            {"ob": exact_open, "cb": new_curr, "aid": aid},
                                        )
                                        conn.commit()
                                        print(f"[SchemaReconciler] Restored exact opening_balance={exact_open} on account #{aid} ({aname})")
                            except Exception:
                                pass
                except Exception as prec_err:
                    print(f"[SchemaReconciler] Note upgrading float precision: {prec_err}")

                # Step 2c: Ensure app_configurations.extra_data can store global appearance JSON
                if "app_configurations" in existing_tables:
                    try:
                        cfg_col = conn.execute(
                            text(
                                "SELECT DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS "
                                "WHERE TABLE_SCHEMA = DATABASE() "
                                "AND TABLE_NAME = 'app_configurations' "
                                "AND COLUMN_NAME = 'extra_data'"
                            )
                        ).fetchone()
                        if cfg_col and str(cfg_col[0] or "").lower() == "varchar":
                            print("[SchemaReconciler] Widening app_configurations.extra_data from VARCHAR to TEXT...")
                            conn.execute(text("ALTER TABLE `app_configurations` MODIFY COLUMN `extra_data` TEXT NULL"))
                            conn.commit()
                    except Exception as cfg_err:
                        print(f"[SchemaReconciler] Note widening app_configurations.extra_data: {cfg_err}")

                    for blob_tbl in ("stored_media_blobs", "asset_document_blobs"):
                        if blob_tbl in existing_tables:
                            try:
                                blob_col = conn.execute(
                                    text(
                                        "SELECT DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS "
                                        "WHERE TABLE_SCHEMA = DATABASE() "
                                        f"AND TABLE_NAME = '{blob_tbl}' "
                                        "AND COLUMN_NAME = 'blob_data'"
                                    )
                                ).fetchone()
                                if blob_col and str(blob_col[0] or "").lower() in ("blob", "tinyblob", "mediumblob"):
                                    print(f"[SchemaReconciler] Widening {blob_tbl}.blob_data to LONGBLOB...")
                                    conn.execute(text(f"ALTER TABLE `{blob_tbl}` MODIFY COLUMN `blob_data` LONGBLOB NOT NULL"))
                                    conn.commit()
                            except Exception as blob_err:
                                print(f"[SchemaReconciler] Note widening {blob_tbl}.blob_data: {blob_err}")

            # Step 3: Ensure at least one default organization exists
            default_org_id = None
            if "organizations" in existing_tables:
                try:
                    org_row = conn.execute(text("SELECT organization_id FROM organizations ORDER BY organization_id ASC LIMIT 1")).fetchone()
                    if org_row:
                        default_org_id = org_row[0]
                    else:
                        conn.execute(text("""
                            INSERT INTO organizations (org_name, code, founder_name, phone, email, description, is_active)
                            VALUES ('SS Coir Group', 'SSCG', 'Saravanan Ganesan', '7550370400', 'saravanan.ng@gmail.com', 'SS Coir Group of Companies', 1)
                        """))
                        conn.commit()
                        new_org = conn.execute(text("SELECT organization_id FROM organizations ORDER BY organization_id DESC LIMIT 1")).fetchone()
                        default_org_id = new_org[0] if new_org else 1
                        print(f"[SchemaReconciler] Seeded default organization (ID: {default_org_id}).")
                except Exception as o_err:
                    print(f"[SchemaReconciler] Note updating organizations: {o_err}")

            # Step 4: Specific data integrity repairs for 'companies'
            if "companies" in existing_tables:
                try:
                    conn.execute(text("UPDATE companies SET status = 'Active' WHERE status IS NULL OR status = ''"))
                    conn.execute(text("UPDATE companies SET is_active = 1 WHERE is_active IS NULL"))
                    if default_org_id:
                        conn.execute(text(f"UPDATE companies SET organization_id = {default_org_id} WHERE organization_id IS NULL"))
                    conn.commit()
                except Exception as c_err:
                    print(f"[SchemaReconciler] Note updating companies data defaults: {c_err}")

            # Step 5: Specific data integrity repairs for 'users'
            if "users" in existing_tables:
                try:
                    conn.execute(text("UPDATE users SET status = 'Active' WHERE status IS NULL OR status = ''"))
                    conn.execute(text("UPDATE users SET is_active = 1 WHERE is_active IS NULL"))
                    conn.execute(text("UPDATE users SET is_global_admin = 0 WHERE is_global_admin IS NULL"))
                    
                    # Link users to company organization
                    conn.execute(text("""
                        UPDATE users u
                        INNER JOIN companies c ON u.company_id = c.id
                        SET u.organization_id = c.organization_id
                        WHERE u.organization_id IS NULL AND c.organization_id IS NOT NULL
                    """))

                    # Ensure system admin has full SuperAdmin privileges
                    conn.execute(text("""
                        UPDATE users 
                        SET is_global_admin = 1, role = 'SuperAdmin', status = 'Active', is_active = 1
                        WHERE username = 'admin'
                    """))
                    # Set saravanan as Organization Admin
                    conn.execute(text("""
                        UPDATE users 
                        SET is_global_admin = 0, role = 'OrgAdmin', status = 'Active', is_active = 1
                        WHERE username = 'saravanan'
                    """))
                    conn.commit()
                except Exception as u_err:
                    print(f"[SchemaReconciler] Note updating users data defaults: {u_err}")

        print("[SchemaReconciler] Schema reconciliation completed successfully.")
        print("=" * 65)
        return True
    except Exception as e:
        print(f"[SchemaReconciler] Schema reconciliation error: {e}")
        return False

if __name__ == "__main__":
    from database import engine
    reconcile_schema(engine)
