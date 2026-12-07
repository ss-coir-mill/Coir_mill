import database
from sqlalchemy import text, inspect

def dry_run_reset():
    print("=== STARTING DRY-RUN RESET (SIMULATION IN TRANSACTION ROLLBACK) ===")
    
    insp = inspect(database.engine)
    
    with database.engine.connect() as conn:
        trans = conn.begin()
        try:
            deletion_counts = {}
            
            # 1. Verification & Governance records
            for t in ["record_unlock_grants", "record_edit_delete_requests", "record_verifications", 
                      "record_verification_approvals", "verification_policy_verifiers", 
                      "verification_policy_history", "verification_policies"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                deletion_counts[t] = cnt
                print(f"Deleted {cnt} rows from {t}")

            # 2. Audit logs & heads
            for t in ["audit_logs", "audit_chain_heads"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                deletion_counts[t] = cnt
                print(f"Deleted {cnt} rows from {t}")

            # 3. Universal Asset instances & maintenance
            for t in ["universal_asset_documents", "asset_document_blobs", "asset_field_values",
                      "asset_maintenance_particulars", "asset_maintenance_payments", 
                      "asset_maintenance_records", "universal_assets"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                deletion_counts[t] = cnt
                print(f"Deleted {cnt} rows from {t}")

            # 4. HR, Payroll & Job Work
            for t in ["job_work_entries", "attendances", "payrolls", "wage_records", "employees"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                deletion_counts[t] = cnt
                print(f"Deleted {cnt} rows from {t}")

            # 5. Financial, Ledger & Operations
            for t in ["transactions", "accounts", "products", "product_types", "job_types"]:
                cnt = conn.execute(text(f"DELETE FROM `{t}`")).rowcount
                deletion_counts[t] = cnt
                print(f"Deleted {cnt} rows from {t}")

            # 6. Tenant-specific app configurations (preserve global settings)
            app_cols = [c["name"] for c in insp.get_columns("app_configurations")]
            org_col_name = "organisation_id" if "organisation_id" in app_cols else "organization_id"
            cnt = conn.execute(text(f"DELETE FROM app_configurations WHERE scope != 'global' AND ({org_col_name} IS NOT NULL OR company_id IS NOT NULL)")).rowcount
            deletion_counts["app_configurations (tenant)"] = cnt
            print(f"Deleted {cnt} rows from app_configurations (tenant)")

            # 7. User Roles & Custom Roles
            # Delete user_roles for non-admin users
            cnt = conn.execute(text("DELETE FROM user_roles WHERE user_id != 1")).rowcount
            deletion_counts["user_roles (non-admin)"] = cnt
            print(f"Deleted {cnt} rows from user_roles")

            # Delete role_permissions for custom roles
            cnt = conn.execute(text("DELETE FROM role_permissions WHERE role_id NOT IN (1, 2, 100018)")).rowcount
            deletion_counts["role_permissions (custom)"] = cnt
            print(f"Deleted {cnt} rows from role_permissions (custom)")

            # Delete custom roles
            cnt = conn.execute(text("DELETE FROM roles WHERE id NOT IN (1, 2, 100018)")).rowcount
            deletion_counts["roles (custom)"] = cnt
            print(f"Deleted {cnt} rows from roles (custom)")

            # 8. Reset Admin user and delete other users
            # Update admin user to unbind from org & company
            conn.execute(text("UPDATE users SET organization_id = NULL, company_id = NULL WHERE id = 1 OR username = 'admin'"))
            print("Reset Admin user (id=1) org and company bindings to NULL")
            
            # Update Admin's user_role mapping to unbind from org & company
            conn.execute(text("UPDATE user_roles SET organization_id = NULL, company_id = NULL WHERE user_id = 1"))
            print("Reset Admin user_role binding to NULL")

            # Delete non-admin users
            cnt = conn.execute(text("DELETE FROM users WHERE id != 1 AND username != 'admin'")).rowcount
            deletion_counts["users (non-admin)"] = cnt
            print(f"Deleted {cnt} rows from users (non-admin)")

            # 9. Companies and Organizations
            cnt_c = conn.execute(text("DELETE FROM companies")).rowcount
            deletion_counts["companies"] = cnt_c
            print(f"Deleted {cnt_c} rows from companies")

            cnt_o = conn.execute(text("DELETE FROM organizations")).rowcount
            deletion_counts["organizations"] = cnt_o
            print(f"Deleted {cnt_o} rows from organizations")

            # 10. Verify preserved system state
            admin_chk = conn.execute(text("SELECT id, username, role, organization_id, company_id FROM users")).fetchall()
            print("\nPreserved Users:", admin_chk)
            roles_chk = conn.execute(text("SELECT id, name, scope FROM roles")).fetchall()
            print("Preserved Roles:", roles_chk)
            perms_chk = conn.execute(text("SELECT COUNT(*) FROM permissions")).scalar()
            print("Preserved Permissions:", perms_chk)
            app_cfg_chk = conn.execute(text("SELECT COUNT(*) FROM app_configurations")).scalar()
            print("Preserved App Configurations:", app_cfg_chk)
            org_chk = conn.execute(text("SELECT COUNT(*) FROM organizations")).scalar()
            print("Organizations remaining:", org_chk)
            comp_chk = conn.execute(text("SELECT COUNT(*) FROM companies")).scalar()
            print("Companies remaining:", comp_chk)

            print("\nSIMULATION SUCCESS: No Foreign Key errors encountered.")
        finally:
            trans.rollback()
            print("\nTRANSACTION ROLLED BACK: 0 changes committed to the production database.")

if __name__ == "__main__":
    dry_run_reset()
