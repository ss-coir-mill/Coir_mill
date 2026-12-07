import json
import database
from sqlalchemy import inspect, text

def run_audit():
    insp = inspect(database.engine)
    tables = sorted(insp.get_table_names())
    table_info = {}
    
    with database.engine.connect() as conn:
        for t in tables:
            try:
                cnt = conn.execute(text(f"SELECT COUNT(*) FROM `{t}`")).scalar()
            except Exception as e:
                cnt = f"ERROR: {e}"
            fks = insp.get_foreign_keys(t)
            fk_list = []
            for fk in fks:
                fk_list.append({
                    "constrained_columns": fk.get("constrained_columns"),
                    "referred_table": fk.get("referred_table"),
                    "referred_columns": fk.get("referred_columns")
                })
            table_info[t] = {
                "count": cnt,
                "foreign_keys": fk_list
            }

    print(f"Total tables: {len(tables)}")
    print("\n--- TABLES WITH ROWS (> 0) ---")
    non_empty = {t: info for t, info in table_info.items() if isinstance(info["count"], int) and info["count"] > 0}
    for t, info in sorted(non_empty.items(), key=lambda x: x[1]["count"], reverse=True):
        print(f"{t:40} : {info['count']:6} rows | FKs out: {len(info['foreign_keys'])}")

    print(f"\n--- TABLES WITH 0 ROWS ---")
    empty = [t for t, info in table_info.items() if info["count"] == 0]
    for t in empty:
        print(f"  {t}")

    # Inspect users and roles to see what system defaults exist
    print("\n--- USERS IN DATABASE ---")
    with database.engine.connect() as conn:
        users = conn.execute(text("SELECT id, username, email, role, is_active, is_global_admin, organization_id, company_id FROM users")).fetchall()
        for u in users:
            print(f"User ID {u[0]}: {u[1]} ({u[2]}), role={u[3]}, active={u[4]}, global_admin={u[5]}, org={u[6]}, comp={u[7]}")

    print("\n--- ROLES IN DATABASE ---")
    with database.engine.connect() as conn:
        role_cols = [c["name"] for c in insp.get_columns("roles")]
        print("Roles columns:", role_cols)
        roles = conn.execute(text(f"SELECT id, name, code, scope, is_system_role, organization_id FROM roles")).fetchall()
        for r in roles:
            print(f"Role ID {r[0]}: {r[1]} ({r[2]}), scope={r[3]}, system={r[4]}, org={r[5]}")

    print("\n--- ORGANIZATIONS AND COMPANIES ---")
    with database.engine.connect() as conn:
        try:
            org_cols = [c["name"] for c in insp.get_columns("organizations")]
            print("Organizations columns:", org_cols)
            orgs = conn.execute(text("SELECT id, name, code FROM organizations")).fetchall()
            for o in orgs:
                print(f"Org ID {o[0]}: {o[1]} ({o[2]})")
        except Exception as e:
            print(f"Org query error: {e}")
        try:
            comp_cols = [c["name"] for c in insp.get_columns("companies")]
            print("Companies columns:", comp_cols)
            comps = conn.execute(text("SELECT id, name, code, organization_id FROM companies")).fetchall()
            for c in comps:
                print(f"Company ID {c[0]}: {c[1]} ({c[2]}), org={c[3]}")
        except Exception as e:
            print(f"Company query error: {e}")

    # Inspect app_configurations to see what is stored there
    print("\n--- APP CONFIGURATIONS SAMPLE ---")
    with database.engine.connect() as conn:
        app_conf = conn.execute(text("SELECT id, config_key, category, organization_id, company_id FROM app_configurations LIMIT 20")).fetchall()
        for ac in app_conf:
            print(f"AppConfig ID {ac[0]}: key={ac[1]}, cat={ac[2]}, org={ac[3]}, comp={ac[4]}")
        conf_org_cnt = conn.execute(text("SELECT COUNT(*), organization_id, company_id FROM app_configurations GROUP BY organization_id, company_id")).fetchall()
        for cc in conf_org_cnt:
            print(f"AppConfig Group: count={cc[0]}, org={cc[1]}, comp={cc[2]}")

    # Inspect asset_types, asset_sections, asset_lookup_fields
    print("\n--- ASSET CONFIGURATIONS SAMPLE ---")
    with database.engine.connect() as conn:
        at_types = conn.execute(text("SELECT id, name, code, is_system FROM asset_types")).fetchall()
        for at in at_types:
            print(f"AssetType ID {at[0]}: {at[1]} ({at[2]}), system={at[3]}")

    # Save raw audit json for backup & planning
    with open("audit_results.json", "w", encoding="utf-8") as f:
        json.dump(table_info, f, indent=2)
    print("\nAudit results saved to audit_results.json successfully.")

if __name__ == "__main__":
    run_audit()
