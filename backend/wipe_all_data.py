import os
import shutil
import database
import auth
from sqlalchemy import text

TABLES_TO_CLEAR = [
    # Operational & Invoicing
    'invoice_items', 'invoices', 'gst_invoice_items', 'gst_invoices', 'gst_customers',
    'raw_material_purchases',
    
    # Financial & Ledger
    'transactions', 'inventory_ledger', 'accounts',
    
    # Products & Production
    'product_entries', 'products', 'product_types',
    'job_work_entries', 'job_types',
    
    # Employees & HR
    'attendances', 'wage_records', 'payrolls', 'employees',
    
    # Expenses
    'expense_attachments', 'expense_cost_items', 'expense_cost_fields', 'expense_types', 'expenses',
    
    # Machinery & Assets
    'asset_documents', 'asset_expense_parts', 'asset_expenses', 'asset_maintenance_parts', 'asset_maintenance', 'assets',
    'factory_maintenance_particulars', 'factory_maintenance_records', 'factory_assets',
    'vehicle_documents', 'vehicle_maintenance_documents', 'vehicle_maintenance_particulars', 'vehicle_maintenance_records', 'vehicles',
    'spare_parts', 'spare_part_categories',
    
    # Master Parties & Logs
    'clients', 'vendors', 'audit_logs',
    
    # Configurations
    'app_configurations', 'unit_configs', 'ratio_configs',
    
    # Archival tables
    '_archive_organisations', '_archive_role_companies',
    '_archive_user_company_permissions', '_archive_duplicate_repair_logs',
    
    # Role & Multi-Tenant Assignments
    'user_company_permissions', 'role_companies', 'user_roles',
    
    # Entities
    'companies', 'organizations'
]

def wipe_all_data():
    print("=" * 60)
    print("STARTING ABSOLUTE ZERO DATABASE WIPE")
    print("=" * 60)
    
    with database.engine.connect() as conn:
        conn.execute(text("SET FOREIGN_KEY_CHECKS = 0;"))
        
        # 1. Truncate/Delete all target tables
        for table in TABLES_TO_CLEAR:
            try:
                conn.execute(text(f"DELETE FROM `{table}`;"))
                print(f"[OK] Cleared table: `{table}`")
            except Exception as e:
                print(f"[Notice] Clearing `{table}`: {e}")
        
        # 2. Clean custom roles and permissions (keep only system roles: SuperAdmin=1, OrgAdmin=2)
        try:
            conn.execute(text("DELETE FROM `role_permissions` WHERE role_id > 2;"))
            conn.execute(text("DELETE FROM `roles` WHERE id > 2;"))
            print("[OK] Cleared all custom non-system roles and custom role permissions.")
        except Exception as e:
            print(f"[Error] Cleaning custom roles: {e}")

        # Ensure Role 1 (SuperAdmin) has 100% of all system permissions
        try:
            all_perms = conn.execute(text("SELECT id FROM permissions;")).fetchall()
            for (p_id,) in all_perms:
                exists = conn.execute(
                    text("SELECT 1 FROM role_permissions WHERE role_id = 1 AND permission_id = :p LIMIT 1"),
                    {"p": p_id}
                ).fetchone()
                if not exists:
                    conn.execute(
                        text("INSERT INTO role_permissions (role_id, permission_id) VALUES (1, :p)"),
                        {"p": p_id}
                    )
            print("[OK] Verified all system permissions mapped to SuperAdmin (Role 1).")
        except Exception as e:
            print(f"[Notice] Mapping permissions to SuperAdmin: {e}")
            
        # 3. Delete all non-admin users
        try:
            conn.execute(text("DELETE FROM `users` WHERE username != 'admin' AND id != 1;"))
            print("[OK] Deleted all test/non-admin users.")
        except Exception as e:
            print(f"[Error] Deleting users: {e}")

        # 4. Reset primary 'admin' account
        try:
            hashed = auth.get_password_hash("admin")
            conn.execute(text("""
                UPDATE `users` 
                SET company_id = NULL,
                    organization_id = NULL,
                    role = 'SuperAdmin', 
                    is_global_admin = 1,
                    is_active = 1,
                    name = 'System Administrator',
                    hashed_password = :h
                WHERE username = 'admin' OR id = 1;
            """), {"h": hashed})
            
            # Map admin to SuperAdmin in user_roles
            conn.execute(text("""
                INSERT INTO `user_roles` (user_id, role_id, is_active, status)
                VALUES (1, 1, 1, 'Active');
            """))
            print("[OK] Reset admin credentials: username='admin', password='admin', role='SuperAdmin'")
        except Exception as e:
            print(f"[Error] Resetting admin user: {e}")

        conn.execute(text("SET FOREIGN_KEY_CHECKS = 1;"))
        conn.commit()

    # 5. Clean local cache & temporary SQLite databases
    tenant_dbs_dir = os.path.join(os.path.dirname(__file__), "tenant_dbs")
    if os.path.exists(tenant_dbs_dir):
        for f in os.listdir(tenant_dbs_dir):
            file_path = os.path.join(tenant_dbs_dir, f)
            try:
                if os.path.isfile(file_path):
                    os.remove(file_path)
            except Exception as e:
                print(f"[Notice] Removing tenant db {f}: {e}")
        print("[OK] Cleaned local tenant_dbs directory.")

    # 6. Clean temporary uploaded documents (preserving root logos)
    docs_dir = os.path.join(os.path.dirname(__file__), "uploads", "documents")
    if os.path.exists(docs_dir):
        for item in os.listdir(docs_dir):
            item_path = os.path.join(docs_dir, item)
            try:
                if os.path.isdir(item_path):
                    shutil.rmtree(item_path)
                elif os.path.isfile(item_path):
                    os.remove(item_path)
            except Exception as e:
                print(f"[Notice] Removing uploaded document {item}: {e}")
        print("[OK] Cleaned uploaded documents directory.")

    print("=" * 60)
    print("ABSOLUTE ZERO DATABASE WIPE COMPLETED SUCCESSFULLY!")
    print("=" * 60)

if __name__ == "__main__":
    wipe_all_data()
