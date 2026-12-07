import json
import database
from sqlalchemy import text, inspect
from rbac import invalidate_permissions_cache

def execute_reset():
    print("=====================================================================")
    print("EXECUTING APPLICATION DATA RESET ON PRODUCTION DATABASE")
    print("=====================================================================")
    
    insp = inspect(database.engine)
    results = {
        "deleted": {},
        "preserved": {}
    }
    
    with database.engine.connect() as conn:
        trans = conn.begin()
        try:
            # 1. Verification & Governance records
            for t in ["record_unlock_grants", "record_edit_delete_requests", "record_verifications", 
                      "record_verification_approvals", "verification_policy_verifiers", 
                      "verification_policy_history", "verification_policies"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                results["deleted"][t] = cnt
                print(f"[RESET] Deleted {cnt:4} rows from {t}")

            # 2. Audit logs & heads
            for t in ["audit_logs", "audit_chain_heads"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                results["deleted"][t] = cnt
                print(f"[RESET] Deleted {cnt:4} rows from {t}")

            # 3. Universal Asset instances & maintenance
            for t in ["universal_asset_documents", "asset_document_blobs", "asset_field_values",
                      "asset_maintenance_particulars", "asset_maintenance_payments", 
                      "asset_maintenance_records", "universal_assets"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                results["deleted"][t] = cnt
                print(f"[RESET] Deleted {cnt:4} rows from {t}")

            # 4. HR, Payroll & Job Work
            for t in ["job_work_entries", "attendances", "payrolls", "wage_records", "employees"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                results["deleted"][t] = cnt
                print(f"[RESET] Deleted {cnt:4} rows from {t}")

            # 5. Financial, Ledger & Operations
            for t in ["transactions", "accounts", "products", "product_types", "job_types",
                      "raw_material_purchases", "invoices", "invoice_items", "gst_invoices",
                      "gst_invoice_items", "inventory_ledger", "daily_ledger_balances",
                      "expenses", "expense_attachments", "expense_cost_items", "vehicles",
                      "vehicle_documents", "vehicle_maintenance_records", "factory_assets",
                      "factory_maintenance_records", "clients", "vendors", "notifications"]:
                try:
                    cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                    results["deleted"][t] = cnt
                    if cnt > 0:
                        print(f"[RESET] Deleted {cnt:4} rows from {t}")
                except Exception as e:
                    print(f"Notice on {t}: {e}")

            # 6. Tenant-specific app configurations (preserve global settings)
            app_cols = [c["name"] for c in insp.get_columns("app_configurations")]
            org_col_name = "organisation_id" if "organisation_id" in app_cols else "organization_id"
            cnt = conn.execute(text(f"DELETE FROM app_configurations WHERE scope != 'global' AND ({org_col_name} IS NOT NULL OR company_id IS NOT NULL)")).rowcount
            results["deleted"]["app_configurations (tenant)"] = cnt
            print(f"[RESET] Deleted {cnt:4} rows from app_configurations (tenant-scoped)")

            # 7. User Roles & Custom Roles
            cnt = conn.execute(text("DELETE FROM user_roles WHERE user_id != 1")).rowcount
            results["deleted"]["user_roles (non-admin)"] = cnt
            print(f"[RESET] Deleted {cnt:4} rows from user_roles")

            cnt = conn.execute(text("DELETE FROM role_permissions WHERE role_id NOT IN (1, 2, 100018)")).rowcount
            results["deleted"]["role_permissions (custom)"] = cnt
            print(f"[RESET] Deleted {cnt:4} rows from role_permissions (custom)")

            cnt = conn.execute(text("DELETE FROM roles WHERE id NOT IN (1, 2, 100018)")).rowcount
            results["deleted"]["roles (custom)"] = cnt
            print(f"[RESET] Deleted {cnt:4} rows from roles (custom)")

            # 8. Reset Admin user and delete other users
            conn.execute(text("UPDATE users SET organization_id = NULL, company_id = NULL WHERE id = 1 OR username = 'admin'"))
            print("[RESET] Cleared Admin (id=1) organization_id and company_id to NULL")
            
            conn.execute(text("UPDATE user_roles SET organization_id = NULL, company_id = NULL WHERE user_id = 1"))
            print("[RESET] Cleared Admin user_role organization_id and company_id to NULL")

            cnt = conn.execute(text("DELETE FROM users WHERE id != 1 AND username != 'admin'")).rowcount
            results["deleted"]["users (non-admin)"] = cnt
            print(f"[RESET] Deleted {cnt:4} rows from users (non-admin)")

            # 9. Companies and Organizations
            cnt_c = conn.execute(text("DELETE FROM companies")).rowcount
            results["deleted"]["companies"] = cnt_c
            print(f"[RESET] Deleted {cnt_c:4} rows from companies")

            cnt_o = conn.execute(text("DELETE FROM organizations")).rowcount
            results["deleted"]["organizations"] = cnt_o
            print(f"[RESET] Deleted {cnt_o:4} rows from organizations")

            # COMMIT ALL CHANGES
            trans.commit()
            print("\n>>> TRANSACTION COMMITTED SUCCESSFULLY TO PRODUCTION DATABASE <<<")

        except Exception as e:
            trans.rollback()
            print(f"\nFATAL ERROR DURING RESET: {e}. TRANSACTION ROLLED BACK.")
            raise e

    # Clear permissions cache
    invalidate_permissions_cache()
    print("RBAC permission cache invalidated successfully.")

    # Record preserved data stats
    with database.engine.connect() as conn:
        results["preserved"]["users"] = conn.execute(text("SELECT id, username, role, is_active, organization_id, company_id FROM users")).fetchall()
        results["preserved"]["roles"] = conn.execute(text("SELECT id, name, code, scope FROM roles")).fetchall()
        results["preserved"]["permissions_count"] = conn.execute(text("SELECT COUNT(*) FROM permissions")).scalar()
        results["preserved"]["global_app_configurations"] = conn.execute(text("SELECT COUNT(*) FROM app_configurations")).scalar()
        results["preserved"]["asset_types_count"] = conn.execute(text("SELECT COUNT(*) FROM asset_types")).scalar()
        results["preserved"]["asset_sections_count"] = conn.execute(text("SELECT COUNT(*) FROM asset_sections")).scalar()
        results["preserved"]["asset_fields_count"] = conn.execute(text("SELECT COUNT(*) FROM asset_field_definitions")).scalar()
        results["preserved"]["asset_lookups_count"] = conn.execute(text("SELECT COUNT(*) FROM asset_lookup_fields")).scalar()
        results["preserved"]["organizations_count"] = conn.execute(text("SELECT COUNT(*) FROM organizations")).scalar()
        results["preserved"]["companies_count"] = conn.execute(text("SELECT COUNT(*) FROM companies")).scalar()

    print("\n--- PRESERVED SYSTEM VERIFICATION ---")
    print("Root Admin User:", results["preserved"]["users"])
    print("System Roles:", results["preserved"]["roles"])
    print(f"System Permissions: {results['preserved']['permissions_count']} rows")
    print(f"Global App Configurations: {results['preserved']['global_app_configurations']} rows")
    print(f"Asset Categories: {results['preserved']['asset_types_count']} rows")
    print(f"Organizations: {results['preserved']['organizations_count']} rows")
    print(f"Companies: {results['preserved']['companies_count']} rows")

    with open("reset_execution_log.json", "w", encoding="utf-8") as f:
        json.dump({
            "deleted": results["deleted"],
            "preserved": {
                "users": [str(u) for u in results["preserved"]["users"]],
                "roles": [str(r) for r in results["preserved"]["roles"]],
                "permissions_count": results["preserved"]["permissions_count"],
                "global_app_configurations": results["preserved"]["global_app_configurations"],
                "organizations_count": results["preserved"]["organizations_count"],
                "companies_count": results["preserved"]["companies_count"]
            }
        }, f, indent=2)

    return True

if __name__ == "__main__":
    execute_reset()
