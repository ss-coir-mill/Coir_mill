import os
import sys
import datetime
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))

from database import SessionLocal
import models
from permission_registry import MASTER_PERMISSIONS, ROLE_PRESETS

# Import the declarative mapping
from sqlalchemy import text

LEGACY_TO_NEW_MAP = {
    # HR & Payroll
    "hr.employees.view": "hr.employees.view",
    "hr.employees.view_sensitive": "hr.employees.view",
    "hr.read": "hr.employees.view",
    "hr.employees.create": "hr.employees.create",
    "hr.create": "hr.employees.create",
    "hr.employees.edit": "hr.employees.edit",
    "hr.employees.update": "hr.employees.edit",
    "hr.update": "hr.employees.edit",
    "hr.employees.delete": "hr.employees.delete",
    "hr.delete": "hr.employees.delete",
    "hr.attendance.view": "hr.attendance.view",
    "hr.attendance.read": "hr.attendance.view",
    "hr.attendance.create": "hr.attendance.mark",
    "hr.attendance.mark": "hr.attendance.mark",
    "hr.attendance.edit": "hr.attendance.mark",
    "hr.job_work.view": "hr.job_work.view",
    "hr.job_work.create": "hr.job_work.create",
    "hr.job_work.edit": "hr.job_work.edit",
    "hr.job_work.delete": "hr.job_work.delete",
    "hr.job_work.manage": "hr.job_work.create",
    "hr.advances.view": "hr.advances.view",
    "hr.advances.create": "hr.advances.create",
    "hr.advances.disburse": "hr.advances.disburse",
    "hr.advances.manage": "hr.advances.create",
    "hr.payroll.view": "hr.payroll.view",
    "payroll.view": "hr.payroll.view",
    "payroll.read": "hr.payroll.view",
    "hr.payroll.calculate": "hr.payroll.calculate",
    "payroll.calculate": "hr.payroll.calculate",
    "hr.payroll.pay": "hr.payroll.disburse",
    "hr.payroll.disburse": "hr.payroll.disburse",
    "payroll.pay": "hr.payroll.disburse",

    # Purchases & Vendors
    "purchases.vendors.view": "purchases.vendors.view",
    "purchases.vendors.read": "purchases.vendors.view",
    "purchases.vendors.create": "purchases.vendors.create",
    "purchases.vendors.edit": "purchases.vendors.edit",
    "purchases.vendors.manage": "purchases.vendors.create",
    "purchases.orders.view": "purchases.orders.view",
    "purchases.read": "purchases.orders.view",
    "purchases.orders.create": "purchases.orders.create",
    "purchases.create": "purchases.orders.create",
    "purchases.orders.edit": "purchases.orders.edit",
    "purchases.update": "purchases.orders.edit",
    "purchases.orders.cancel": "purchases.orders.cancel",
    "purchases.delete": "purchases.orders.cancel",
    "purchases.payments.disburse": "purchases.payments.disburse",
    "purchases.pay": "purchases.payments.disburse",

    # Sales & Customers
    "sales.customers.view": "sales.customers.view",
    "sales.customers.read": "sales.customers.view",
    "sales.customers.create": "sales.customers.create",
    "sales.customers.edit": "sales.customers.edit",
    "sales.customers.manage": "sales.customers.create",
    "sales.invoices.view": "sales.invoices.view",
    "sales.read": "sales.invoices.view",
    "sales.invoices.create": "sales.invoices.create",
    "sales.create": "sales.invoices.create",
    "sales.invoices.edit": "sales.invoices.edit",
    "sales.update": "sales.invoices.edit",
    "sales.invoices.cancel": "sales.invoices.cancel",
    "sales.delete": "sales.invoices.cancel",
    "sales.receipts.collect": "sales.receipts.collect",
    "sales.pay": "sales.receipts.collect",

    # Inventory
    "inventory.stock.view": "inventory.stock.view",
    "inventory.read": "inventory.stock.view",
    "inventory.items.manage": "inventory.items.manage",
    "inventory.manage": "inventory.items.manage",
    "inventory.movements.view": "inventory.movements.view",
    "inventory.adjustments.view": "inventory.adjustments.view",
    "inventory.adjustments.create": "inventory.adjustments.create",
    "inventory.transfers.manage": "inventory.transfers.manage",
    "inventory.valuation.view": "inventory.valuation.view",

    # Production
    "production.logs.view": "production.logs.view",
    "production.read": "production.logs.view",
    "production.logs.create": "production.logs.create",
    "production.create": "production.logs.create",
    "production.logs.edit": "production.logs.edit",
    "production.update": "production.logs.edit",
    "production.logs.delete": "production.logs.delete",
    "production.delete": "production.logs.delete",
    "production.reports.view": "production.reports.view",

    # Universal Assets
    "assets.registry.view": "assets.registry.view",
    "assets.view": "assets.registry.view",
    "assets.assets.view": "assets.registry.view",
    "universal_assets.view": "assets.registry.view",
    "assets.registry.create": "assets.registry.create",
    "assets.create": "assets.registry.create",
    "universal_assets.create": "assets.registry.create",
    "assets.registry.edit": "assets.registry.edit",
    "assets.update": "assets.registry.edit",
    "universal_assets.edit": "assets.registry.edit",
    "assets.registry.delete": "assets.registry.delete",
    "assets.delete": "assets.registry.delete",
    "universal_assets.delete": "assets.registry.delete",
    "assets.config.view": "assets.config.view",
    "assets.config.manage": "assets.config.manage",
    "assets.maintenance.view": "assets.maintenance.view",
    "universal_assets.maintenance.view": "assets.maintenance.view",
    "assets.maintenance.create": "assets.maintenance.create",
    "assets.maintenance.record": "assets.maintenance.create",
    "assets.maintenance.edit": "assets.maintenance.edit",
    "assets.maintenance.pay": "assets.maintenance.pay",
    "assets.payments.manage": "assets.maintenance.pay",
    "assets.documents.view": "assets.documents.view",
    "documents.view": "assets.documents.view",
    "assets.documents.upload": "assets.documents.upload",
    "documents.upload": "assets.documents.upload",
    "assets.documents.delete": "assets.documents.delete",
    "documents.delete": "assets.documents.delete",

    # Treasury & Daily Ledger
    "ledger.daily.view": "ledger.daily.view",
    "ledger.read": "ledger.daily.view",
    "ledger.vouchers.create": "ledger.vouchers.create",
    "ledger.daily.create": "ledger.vouchers.create",
    "ledger.create": "ledger.vouchers.create",
    "ledger.vouchers.edit": "ledger.vouchers.edit",
    "ledger.daily.update": "ledger.vouchers.edit",
    "ledger.update": "ledger.vouchers.edit",
    "ledger.vouchers.reverse": "ledger.vouchers.reverse",
    "ledger.daily.delete": "ledger.vouchers.reverse",
    "ledger.delete": "ledger.vouchers.reverse",
    "ledger.accounts.view": "ledger.accounts.view",
    "ledger.accounts.read": "ledger.accounts.view",
    "ledger.accounts.manage": "ledger.accounts.manage",
    "ledger.transfers.create": "ledger.transfers.create",
    "ledger.transfers.manage": "ledger.transfers.create",
    "ledger.reconciliation.perform": "ledger.reconciliation.perform",
    "ledger.balance.recalculate": "ledger.balance.recalculate",
    "sync.trigger": "ledger.balance.recalculate",
    "sync.manage": "ledger.balance.recalculate",
    "ledger.reports.export": "ledger.reports.export",

    # Settings & System
    "settings.organisation.view": "settings.organisation.view",
    "organisation.read": "settings.organisation.view",
    "settings.organisation.manage": "settings.organisation.manage",
    "organisation.update": "settings.organisation.manage",
    "settings.companies.view": "settings.companies.view",
    "company.read": "settings.companies.view",
    "settings.companies.create": "settings.companies.create",
    "company.create": "settings.companies.create",
    "settings.companies.manage": "settings.companies.manage",
    "company.update": "settings.companies.manage",
    "settings.users.view": "settings.users.view",
    "users.read": "settings.users.view",
    "settings.users.create": "settings.users.create",
    "users.create": "settings.users.create",
    "settings.users.edit": "settings.users.edit",
    "users.update": "settings.users.edit",
    "settings.users.assign_role": "settings.users.assign_role",
    "settings.users.delete": "settings.users.delete",
    "users.delete": "settings.users.delete",
    "settings.roles.view": "settings.roles.view",
    "roles.read": "settings.roles.view",
    "settings.roles.manage": "settings.roles.manage",
    "roles.manage": "settings.roles.manage",
    "settings.lookups.view": "settings.lookups.view",
    "settings.lookups.manage": "settings.lookups.manage",
    "config.manage": "settings.lookups.manage",
    "system.dashboard.view": "system.dashboard.view",
    "system.reports.view": "system.reports.view",
    "system.reports.export": "system.reports.export",
    "system.audit.view": "system.audit.view",
    "audit.read": "system.audit.view",
    "system.audit.export": "system.audit.export",
    "system.database.backup": "system.database.backup",
    "database.backup": "system.database.backup",
    "system.database.restore": "system.database.restore",
    "database.restore": "system.database.restore",
}

def execute_migration():
    db = SessionLocal()
    print("=== STARTING ZERO-DOWNTIME DATABASE MIGRATION ===")
    
    try:
        now = datetime.datetime.now(datetime.timezone.utc)
        
        # 1. Ensure all 88 MASTER_PERMISSIONS are present in permissions table
        print("\nStep 1: Upserting 88 clean permissions...")
        db_perms = db.query(models.Permission).all()
        by_code = {p.permission_code: p for p in db_perms if p.permission_code}
        
        for p_def in MASTER_PERMISSIONS:
            target = by_code.get(p_def.code)
            if target:
                target.name = p_def.name
                target.module = p_def.module
                target.screen = p_def.screen
                target.tab_name = p_def.tab_name
                target.page_name = p_def.screen
                target.action = p_def.action
                target.description = p_def.description
                target.scope = p_def.scope
                target.is_active = True
                target.updated_at = now
            else:
                new_p = models.Permission(
                    permission_code=p_def.code,
                    name=p_def.name,
                    module=p_def.module,
                    screen=p_def.screen,
                    tab_name=p_def.tab_name,
                    page_name=p_def.screen,
                    action=p_def.action,
                    description=p_def.description,
                    scope=p_def.scope,
                    is_active=True,
                    created_at=now,
                    updated_at=now,
                )
                db.add(new_p)
        db.flush()
        
        # Re-index all active permissions for the 88 MASTER_PERMISSIONS
        clean_88_codes = {p_def.code for p_def in MASTER_PERMISSIONS}
        assert len(clean_88_codes) == 88, f"MASTER_PERMISSIONS has {len(clean_88_codes)} codes, expected 88"

        all_new_perms = db.query(models.Permission).all()
        new_perm_by_code = {p.permission_code: p.id for p in all_new_perms if p.permission_code in clean_88_codes}
        print(f"  Total clean 88 permissions available: {len(new_perm_by_code)}")
        assert len(new_perm_by_code) == 88, f"Expected exactly 88 clean permissions, got {len(new_perm_by_code)}"
        
        # 2. Check and safely purge orphaned duplicate role 100011
        print("\nStep 2: Checking duplicate role 100011...")
        role_100011 = db.query(models.Role).filter(models.Role.id == 100011).first()
        if role_100011:
            ur_count = db.query(models.UserRole).filter(models.UserRole.role_id == 100011).count()
            rp_count = db.query(models.RolePermission).filter(models.RolePermission.role_id == 100011).count()
            print(f"  Role 100011 has {ur_count} users and {rp_count} permissions.")
            if ur_count == 0 and rp_count == 0:
                db.delete(role_100011)
                db.flush()
                print("  Successfully purged duplicate orphaned role 100011.")
            else:
                print("  WARNING: Role 100011 has dependencies! Skipping delete.")
        else:
            print("  Role 100011 does not exist.")

        # 3. Remap role_permissions for each active role
        print("\nStep 3: Remapping role_permissions to new 88 permission IDs...")
        all_roles = db.query(models.Role).all()
        
        for r in all_roles:
            print(f"  Processing role ID {r.id} ({r.name})...")
            # Existing mapped permission IDs
            existing_rps = db.query(models.RolePermission).filter(models.RolePermission.role_id == r.id).all()
            mapped_new_ids = set()
            
            for rp in existing_rps:
                # Find old permission
                old_p = db.query(models.Permission).filter(models.Permission.id == rp.permission_id).first()
                if old_p:
                    old_code = old_p.permission_code or f"{old_p.module}.{old_p.action}"
                    # Check if already a clean code
                    if old_code in new_perm_by_code:
                        mapped_new_ids.add(new_perm_by_code[old_code])
                    elif old_code in LEGACY_TO_NEW_MAP:
                        target_code = LEGACY_TO_NEW_MAP[old_code]
                        if target_code in new_perm_by_code:
                            mapped_new_ids.add(new_perm_by_code[target_code])
            
            # If role is SuperAdmin, ensure ALL 88 permissions
            if r.name == "SuperAdmin" or r.code == "super_admin":
                for code, pid in new_perm_by_code.items():
                    mapped_new_ids.add(pid)
            
            # If role has a preset, ensure preset codes are mapped
            clean_role_key = (r.code or r.name).lower().strip().replace(" ", "_")
            if clean_role_key in ROLE_PRESETS:
                for p_code in ROLE_PRESETS[clean_role_key]["permissions"]:
                    if p_code in new_perm_by_code:
                        mapped_new_ids.add(new_perm_by_code[p_code])
            
            # Delete old role_permissions for this role
            db.query(models.RolePermission).filter(models.RolePermission.role_id == r.id).delete()
            db.flush()
            
            # Insert remapped clean role_permissions
            for pid in mapped_new_ids:
                db.add(models.RolePermission(role_id=r.id, permission_id=pid))
            db.flush()
            print(f"    Role {r.id} now has {len(mapped_new_ids)} clean permissions.")

        # 4. Clean up old deprecated permissions from permissions table
        print("\nStep 4: Purging deprecated legacy and lookup permissions...")
        clean_88_codes = set(new_perm_by_code.keys())
        all_perms_in_db = db.query(models.Permission).all()
        deprecated_perms = [p for p in all_perms_in_db if p.permission_code not in clean_88_codes]
        print(f"  Found {len(deprecated_perms)} deprecated permissions to purge.")
        
        for dp in deprecated_perms:
            # Delete any remaining role_permissions for safety
            db.query(models.RolePermission).filter(models.RolePermission.permission_id == dp.id).delete()
            db.delete(dp)
        db.flush()
        
        # 5. Validation Queries
        print("\nStep 5: Validating post-migration state...")
        final_perms_count = db.query(models.Permission).count()
        final_roles_count = db.query(models.Role).count()
        superadmin_perms_count = db.query(models.RolePermission).filter(models.RolePermission.role_id == 1).count()
        
        print(f"  Final permissions count: {final_perms_count} (Expected: 88)")
        print(f"  Final roles count: {final_roles_count} (Expected: 8)")
        print(f"  SuperAdmin permissions count: {superadmin_perms_count} (Expected: 88)")
        
        assert final_perms_count == 88, f"Validation Failed: Expected 88 permissions, got {final_perms_count}"
        assert final_roles_count == 8, f"Validation Failed: Expected 8 roles, got {final_roles_count}"
        assert superadmin_perms_count == 88, f"Validation Failed: SuperAdmin has {superadmin_perms_count} perms"
        
        # Commit transaction!
        db.commit()
        print("\n=== ZERO-DOWNTIME DATABASE MIGRATION COMMITTED SUCCESSFULLY! ===")
        
    except Exception as e:
        db.rollback()
        print(f"\nCRITICAL ERROR DURING MIGRATION: {e}")
        import traceback
        traceback.print_exc()
        raise e
    finally:
        db.close()

if __name__ == "__main__":
    execute_migration()
