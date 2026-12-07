import os
import sys
import json
import datetime
from sqlalchemy import inspect, text
import database
import models

def audit_and_backup():
    timestamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_dir = os.path.join(os.path.dirname(__file__), "backups", f"backup_{timestamp}")
    os.makedirs(backup_dir, exist_ok=True)
    
    insp = inspect(database.engine)
    tables = sorted(insp.get_table_names())
    
    print(f"=== SSMS DATABASE AUDIT AND BACKUP: {timestamp} ===")
    print(f"Backup directory: {backup_dir}")
    print(f"Total tables: {len(tables)}\n")
    
    table_stats = {}
    backup_manifest = {}
    
    with database.engine.connect() as conn:
        for t in tables:
            cnt = conn.execute(text(f"SELECT COUNT(*) FROM `{t}`")).scalar()
            fks = insp.get_foreign_keys(t)
            table_stats[t] = {
                "count": cnt,
                "fks": [
                    {
                        "constrained_columns": fk.get("constrained_columns"),
                        "referred_table": fk.get("referred_table"),
                        "referred_columns": fk.get("referred_columns")
                    }
                    for fk in fks
                ]
            }
            
            # Perform Full Backup of every table with rows > 0
            if cnt > 0:
                rows = conn.execute(text(f"SELECT * FROM `{t}`")).fetchall()
                cols = [c["name"] for c in insp.get_columns(t)]
                
                # Serialize rows
                row_dicts = []
                for r in rows:
                    r_dict = {}
                    for col_name, val in zip(cols, r):
                        if isinstance(val, (datetime.datetime, datetime.date, datetime.time)):
                            r_dict[col_name] = val.isoformat()
                        elif isinstance(val, bytes):
                            r_dict[col_name] = val.hex() # safe hex encoding for blobs
                        else:
                            r_dict[col_name] = val
                    row_dicts.append(r_dict)
                
                table_file = os.path.join(backup_dir, f"{t}.json")
                with open(table_file, "w", encoding="utf-8") as f:
                    json.dump(row_dicts, f, indent=2)
                
                backup_manifest[t] = {
                    "row_count": len(row_dicts),
                    "file": f"{t}.json"
                }
            else:
                backup_manifest[t] = {
                    "row_count": 0,
                    "file": None
                }

    # Save manifest
    manifest_file = os.path.join(backup_dir, "manifest.json")
    with open(manifest_file, "w", encoding="utf-8") as f:
        json.dump({
            "timestamp": timestamp,
            "total_tables": len(tables),
            "manifest": backup_manifest
        }, f, indent=2)
        
    print("--- BACKUP VERIFICATION ---")
    all_matched = True
    for t, m in backup_manifest.items():
        if m["row_count"] > 0:
            table_file = os.path.join(backup_dir, m["file"])
            with open(table_file, "r", encoding="utf-8") as f:
                loaded = json.load(f)
            if len(loaded) != table_stats[t]["count"]:
                print(f"MISMATCH in {t}: DB has {table_stats[t]['count']}, backup has {len(loaded)}")
                all_matched = False
    
    if all_matched:
        print("Backup Verified: 100% of rows and tables successfully backed up and validated.\n")
    else:
        print("ERROR: Backup verification failed!")
        return False
        
    # Categorize data: Preserved vs Reset
    print("=== DATA CATEGORIZATION & INSPECTION ===")
    
    # Check permissions
    print(f"Permissions: {table_stats['permissions']['count']} rows (All System Predefined -> PRESERVED)")
    
    # Check roles
    with database.engine.connect() as conn:
        system_roles = conn.execute(text("SELECT id, name, code, scope FROM roles WHERE is_system_role=1 OR scope='system'")).fetchall()
        custom_roles = conn.execute(text("SELECT id, name, code, scope, organization_id FROM roles WHERE is_system_role=0 AND (scope != 'system' OR scope IS NULL)")).fetchall()
        print(f"Roles: {len(system_roles)} System Roles (PRESERVED), {len(custom_roles)} Custom/Org Roles (RESET)")
        for r in system_roles:
            print(f"  [PRESERVE] System Role: ID {r[0]}, {r[1]} ({r[2]}), scope={r[3]}")
        for r in custom_roles:
            print(f"  [RESET] Custom Role: ID {r[0]}, {r[1]} ({r[2]}), scope={r[3]}, org={r[4]}")

    # Check users
    with database.engine.connect() as conn:
        system_admin = conn.execute(text("SELECT id, username, email, role, is_global_admin FROM users WHERE id=1 OR username='admin'")).fetchall()
        user_accounts = conn.execute(text("SELECT id, username, email, role, organization_id, company_id FROM users WHERE id!=1 AND username!='admin'")).fetchall()
        print(f"\nUsers: {len(system_admin)} Root System Administrator (PRESERVED), {len(user_accounts)} User Accounts (RESET)")
        for u in system_admin:
            print(f"  [PRESERVE] System Admin: ID {u[0]}, username={u[1]}, role={u[3]}")
        for u in user_accounts:
            print(f"  [RESET] User Account: ID {u[0]}, username={u[1]}, role={u[3]}, org={u[4]}, comp={u[5]}")

    # Check app configurations
    with database.engine.connect() as conn:
        app_cols = [c["name"] for c in insp.get_columns("app_configurations")]
        org_col_name = "organisation_id" if "organisation_id" in app_cols else "organization_id"
        global_configs = conn.execute(text(f"SELECT COUNT(*) FROM app_configurations WHERE scope='global' OR ({org_col_name} IS NULL AND company_id IS NULL)")).scalar()
        tenant_configs = conn.execute(text(f"SELECT COUNT(*) FROM app_configurations WHERE scope!='global' AND ({org_col_name} IS NOT NULL OR company_id IS NOT NULL)")).scalar()
        print(f"\nApp Configurations: {global_configs} Global Predefined Settings (PRESERVED), {tenant_configs} Org/Company Configurations (RESET)")

    # Check asset schema & lookups
    with database.engine.connect() as conn:
        sys_asset_types = conn.execute(text("SELECT id, name, code FROM asset_types")).fetchall()
        print(f"\nAsset Types: {len(sys_asset_types)} System Predefined Types (PRESERVED)")
        for at in sys_asset_types:
            print(f"  - ID {at[0]}: {at[1]} ({at[2]})")
            
    # Check organizations and companies
    with database.engine.connect() as conn:
        orgs = conn.execute(text("SELECT organization_id, org_name, code FROM organizations")).fetchall()
        comps = conn.execute(text("SELECT id, name, code, organization_id FROM companies")).fetchall()
        print(f"\nOrganizations: {len(orgs)} User-Created Organizations (RESET)")
        for o in orgs:
            print(f"  - Org ID {o[0]}: {o[1]} ({o[2]})")
        print(f"Companies: {len(comps)} User-Created Companies (RESET)")
        for c in comps:
            print(f"  - Company ID {c[0]}: {c[1]} ({c[2]}), org={c[3]}")

    # Save detailed audit summary json
    summary_file = os.path.join(backup_dir, "reset_audit_summary.json")
    with open(summary_file, "w", encoding="utf-8") as f:
        json.dump({
            "timestamp": timestamp,
            "backup_dir": backup_dir,
            "table_stats": table_stats
        }, f, indent=2)

    print(f"\nComplete Audit & Verified Backup saved to: {backup_dir}")
    return True

if __name__ == "__main__":
    audit_and_backup()
