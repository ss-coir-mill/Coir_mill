import os
import datetime
from sqlalchemy import text, inspect
from sqlalchemy.orm import sessionmaker
from database import engine, SessionLocal, Base
import models

def migrate_registry(db_engine=None):
    if db_engine is None:
        db_engine = engine

    print(f"[RegistryMigration] Starting Central Registry migration on: {db_engine.url.database or 'default'}")
    
    # 1. Create all missing tables in the metadata
    models.Base.metadata.create_all(bind=db_engine)
    print("[RegistryMigration] Base.metadata.create_all completed.")

    # 2. Check and safely add missing columns to 'companies'
    inspector = inspect(db_engine)
    existing_comp_cols = {c["name"] for c in inspector.get_columns("companies")}

    columns_to_add_companies = [
        ("code", "VARCHAR(50) NULL"),
        ("db_name", "VARCHAR(128) NULL"),
        ("db_host", "VARCHAR(255) NULL"),
        ("db_port", "INT DEFAULT 3306"),
        ("db_user", "VARCHAR(128) NULL"),
        ("db_password_encrypted", "TEXT NULL"),
        ("status", "VARCHAR(50) DEFAULT 'Provisioning'"),
        ("schema_version", "VARCHAR(50) DEFAULT '1.0.0'"),
        ("provisioning_error", "TEXT NULL"),
        ("updated_at", "DATETIME NULL"),
        ("address", "VARCHAR(255) NULL"),
        ("phone", "VARCHAR(255) NULL"),
        ("gst", "VARCHAR(255) NULL"),
        ("email", "VARCHAR(255) NULL"),
        ("owner", "VARCHAR(255) NULL"),
        ("logo_filename", "VARCHAR(255) NULL"),
    ]

    with db_engine.connect() as conn:
        for col_name, col_def in columns_to_add_companies:
            if col_name not in existing_comp_cols:
                try:
                    conn.execute(text(f"ALTER TABLE companies ADD COLUMN {col_name} {col_def}"))
                    conn.commit()
                    print(f"[RegistryMigration] Added column '{col_name}' to 'companies'.")
                except Exception as e:
                    print(f"[RegistryMigration] Note on column '{col_name}' for 'companies': {e}")

        # Check and add columns to 'users'
        existing_user_cols = {c["name"] for c in inspector.get_columns("users")}
        if "is_global_admin" not in existing_user_cols:
            try:
                conn.execute(text("ALTER TABLE users ADD COLUMN is_global_admin BOOLEAN DEFAULT 0"))
                conn.commit()
                print("[RegistryMigration] Added 'is_global_admin' to 'users'.")
            except Exception as e:
                print(f"[RegistryMigration] Note on 'is_global_admin': {e}")

        if "created_at" not in existing_user_cols:
            try:
                conn.execute(text("ALTER TABLE users ADD COLUMN created_at DATETIME NULL"))
                conn.commit()
                print("[RegistryMigration] Added 'created_at' to 'users'.")
            except Exception as e:
                print(f"[RegistryMigration] Note on 'created_at': {e}")


    # 3. Seed Permissions & Default Roles
    db = SessionLocal() if db_engine == engine else sessionmaker(bind=db_engine)()
    try:
        # Comprehensive Granular Process Permissions List
        # Format: (module, page_name, action, permission_code, description)
        GRANULAR_PERMISSIONS = [
            # 1. Organization & Company Management
            ("organisation", "Organisation", "view", "organisation.view", "View organisation details and profile"),
            ("organisation", "Organisation", "create", "organisation.create", "Create new organisation"),
            ("organisation", "Organisation", "edit", "organisation.edit", "Edit organisation details and configuration"),
            ("organisation", "Organisation", "change_status", "organisation.change_status", "Activate or deactivate organisation"),
            ("organisation", "Organisation", "manage", "organisation.manage", "Manage organisation configuration"),
            ("organisation", "Organisation", "companies_view", "organisation.companies.view", "View associated companies of organisation"),

            ("company", "Company", "view", "company.view", "List and view company profiles"),
            ("company", "Company", "details_view", "company.details.view", "View detailed company configuration and settings"),
            ("company", "Company", "create", "company.create", "Create new company under organisation"),
            ("company", "Company", "edit", "company.edit", "Edit company details, address and tax configuration"),
            ("company", "Company", "change_status", "company.change_status", "Activate or deactivate company"),
            ("company", "Company", "assign_users", "company.users.assign", "Assign users and memberships to company"),
            ("company", "Company", "database_status_view", "company.database.status.view", "View company database provisioning status"),
            ("company", "Company", "database_provision", "company.database.provision", "Provision tenant database for company"),
            ("company", "Company", "database_retry", "company.database.retry", "Retry failed database provisioning"),
            ("company", "Company", "migration_status_view", "company.migration.status.view", "View company schema migration status"),

            # 2. Users, Roles & Permissions
            ("users", "Users", "view", "users.view", "List users and view user directory"),
            ("users", "Users", "details_view", "users.details.view", "View user profile details and company memberships"),
            ("users", "Users", "create", "users.create", "Create new user account"),
            ("users", "Users", "edit", "users.edit", "Edit user account profile details"),
            ("users", "Users", "change_status", "users.change_status", "Activate or deactivate user account"),
            ("users", "Users", "password_reset", "users.password.reset", "Initiate password reset for user"),
            ("users", "Users", "company_assign", "users.company.assign", "Assign company access to user"),
            ("users", "Users", "company_revoke", "users.company.revoke", "Revoke company access from user"),
            ("users", "Users", "roles_assign", "users.roles.assign", "Assign role to user for a company"),
            ("users", "Users", "roles_change", "users.roles.change", "Change user role assignment"),
            ("users", "Users", "roles_revoke", "users.roles.revoke", "Revoke role assignment from user"),

            ("roles", "Roles", "view", "roles.view", "View role catalog across authorized scopes"),
            ("roles", "Roles", "details_view", "roles.details.view", "View role details and granted permission configuration"),
            ("roles", "Roles", "create", "roles.create", "Create new custom role"),
            ("roles", "Roles", "edit", "roles.edit", "Edit role name, description and scope"),
            ("roles", "Roles", "change_status", "roles.change_status", "Activate or deactivate role"),
            ("roles", "Roles", "delete", "roles.delete", "Delete unassigned custom role"),
            ("roles", "Roles", "permissions_view", "roles.permissions.view", "View role permission configuration matrix"),
            ("roles", "Roles", "permissions_grant", "roles.permissions.grant", "Grant permissions to role"),
            ("roles", "Roles", "permissions_revoke", "roles.permissions.revoke", "Revoke permissions from role"),
            ("roles", "Roles", "effective_permissions_view", "roles.effective_permissions.view", "Inspect calculated effective permissions for user"),

            ("permissions", "Permissions", "view", "permissions.view", "View permission registry and definitions"),
            ("permissions", "Permissions", "manage", "permissions.manage", "Manage system permission definitions"),

            # 3. Sales & Invoicing
            ("sales", "Invoices", "view", "sales.invoice.view", "View sales entries and invoice list"),
            ("sales", "Invoices", "details_view", "sales.invoice.details.view", "View invoice items, taxes and pricing"),
            ("sales", "Invoices", "create", "sales.invoice.create", "Create sales entries and draft invoices"),
            ("sales", "Invoices", "edit", "sales.invoice.edit", "Edit draft or unposted sales invoice"),
            ("sales", "Invoices", "submit", "sales.invoice.submit", "Submit and confirm sales invoice"),
            ("sales", "Invoices", "print", "sales.invoice.print", "Print sales invoice"),
            ("sales", "Invoices", "export", "sales.invoice.export", "Export sales invoices and summaries"),
            ("sales", "Invoices", "cancel", "sales.invoice.cancel", "Cancel or delete sales invoice"),
            ("sales", "Sales Invoices", "view", "sales.gst_invoices.view", "View Sales Invoices List"),
            ("sales", "Sales Invoices", "print", "sales.gst_invoices.print", "View / Print GST Tax Invoice"),
            ("sales", "Sales Invoices", "edit", "sales.gst_invoices.edit", "Edit GST Tax Invoice"),
            ("sales", "Sales Invoices", "delete", "sales.gst_invoices.delete", "Delete GST Tax Invoice"),
            ("sales", "Clients", "view", "sales.clients.view", "View client directory and client balances"),
            ("sales", "Clients", "view_details", "sales.customers.view_details", "View Client Info"),
            ("sales", "Clients", "create", "sales.clients.create", "Create client record"),
            ("sales", "Clients", "edit", "sales.clients.edit", "Edit client contact and billing details"),
            ("sales", "Clients", "delete", "sales.clients.delete", "Delete client record"),

            # 4. Purchases & Vendors
            ("purchases", "Raw Materials", "view", "purchases.view", "View purchase records and raw materials"),
            ("purchases", "Raw Materials", "details_view", "purchases.details.view", "View purchase transaction details"),
            ("purchases", "Raw Materials", "create", "purchases.create", "Record raw material purchases and intake"),
            ("purchases", "Raw Materials", "edit", "purchases.edit", "Edit purchase record quantities and rates"),
            ("purchases", "Raw Materials", "cancel", "purchases.cancel", "Cancel or delete purchase record"),
            ("purchases", "Raw Materials", "export", "purchases.export", "Export purchase invoices and records"),
            ("purchases", "Purchases Invoices", "view_details", "purchases.invoices.view_details", "View Purchase Invoice Details"),
            ("purchases", "Purchases Invoices", "print", "purchases.invoices.print", "Print/PDF Purchase Invoice"),
            ("purchases", "Purchases Invoices", "edit", "purchases.invoices.edit", "Edit Purchase Invoice"),
            ("purchases", "Purchases Invoices", "delete", "purchases.invoices.delete", "Delete Purchase Invoice"),
            ("purchases", "Vendors", "view", "purchases.vendors.view", "View vendor directory and balances"),
            ("purchases", "Vendors", "view_details", "purchases.vendors.view_details", "View Vendor Info"),
            ("purchases", "Vendors", "create", "purchases.vendors.create", "Create vendor record"),
            ("purchases", "Vendors", "edit", "purchases.vendors.edit", "Edit vendor details and payment terms"),
            ("purchases", "Vendors", "delete", "purchases.vendors.delete", "Delete vendor record"),

            # 5. Products & Inventory
            ("inventory", "Products", "view", "inventory.products.view", "View product master catalog"),
            ("inventory", "Products", "create", "inventory.products.create", "Create finished good or product"),
            ("inventory", "Products", "edit", "inventory.products.edit", "Edit product details and pricing"),
            ("inventory", "Products", "delete", "inventory.products.delete", "Delete product from catalog"),
            ("inventory", "Products", "categories_manage", "inventory.categories.manage", "Manage product categories and types"),
            ("inventory", "Stock Levels", "view", "inventory.stock.view", "View current stock and historical stock at date"),
            ("inventory", "Stock Levels", "export", "inventory.reports.export", "Export inventory balance reports"),
            ("inventory", "Master Lookups", "units_configure", "inventory.units.configure", "Configure units and conversion factors"),
            ("inventory", "Master Lookups", "ratios_configure", "inventory.ratios.configure", "Configure raw material conversion ratios"),

            # 6. Production
            ("production", "Production Entries", "view", "production.entries.view", "View production entries and output logs"),
            ("production", "Production Entries", "create", "production.entries.create", "Record production output and consumption"),
            ("production", "Production Entries", "edit", "production.entries.edit", "Edit draft production quantities"),
            ("production", "Production Entries", "delete", "production.entries.delete", "Correct or delete production log"),
            ("production", "Production Entries", "ratios_view", "production.ratios.view", "View production ratios and consumption history"),
            ("production", "Production Entries", "export", "production.reports.export", "Export production logs and summaries"),

            # 7. HR
            ("hr", "Employees", "view", "hr.employees.view", "View employee directory and status"),
            ("hr", "Employees", "view_sensitive", "hr.employees.view_sensitive", "View sensitive employee wage rates and bank details"),
            ("hr", "Employees", "create", "hr.employees.create", "Create employee profile"),
            ("hr", "Employees", "edit", "hr.employees.edit", "Edit employee details"),
            ("hr", "Employees", "delete", "hr.employees.delete", "Delete employee profile"),
            ("hr", "Attendance", "view", "hr.attendance.view", "View attendance records"),
            ("hr", "Attendance", "record", "hr.attendance.record", "Record daily attendance and permission hours"),
            ("hr", "Wages", "view", "hr.wages.view", "View wage rates and wage records"),
            ("hr", "Wages", "configure", "hr.wages.configure", "Configure wage types and hourly/daily rates"),
            ("hr", "Wages", "pay", "hr.wages.pay", "Record wage disbursement payment"),

            # 8. Payroll
            ("payroll", "Payroll Calculation", "view", "payroll.records.view", "View calculated payroll history and summaries"),
            ("payroll", "Payroll Calculation", "calculate", "payroll.salary.calculate", "Calculate payroll across attendance and production"),
            ("payroll", "Payroll Calculation", "process", "payroll.salary.process", "Process and finalize payroll periods"),
            ("payroll", "Payroll Calculation", "approve", "payroll.salary.approve", "Approve payroll disbursements"),
            ("payroll", "Payroll Calculation", "export", "payroll.reports.export", "Export payroll summaries and payslips"),

            # 9. Accounts & Daily Ledger
            ("ledger", "Accounts", "view", "ledger.accounts.view", "View chart of accounts and account balances"),
            ("ledger", "Accounts", "manage", "ledger.accounts.manage", "Create, edit and configure payment accounts"),
            ("ledger", "Transactions", "view", "ledger.transactions.view", "View central ledger transactions"),
            ("ledger", "Transactions", "post", "ledger.transactions.post", "Post ledger entries and receipts/payments"),
            ("ledger", "Transactions", "sync", "ledger.transactions.sync", "Sync offline ledger transactions"),
            ("ledger", "Transactions", "export", "ledger.reports.export", "Export ledger journal and trial balance reports"),

            # 10. Vehicles, Factory Assets & Maintenance
            ("assets", "Vehicles & Assets", "view", "assets.view", "View vehicles, machines, and factory assets"),
            ("assets", "Vehicles & Assets", "create", "assets.create", "Create asset, vehicle or machine record"),
            ("assets", "Vehicles & Assets", "edit", "assets.edit", "Edit asset details, registration, and specifications"),
            ("assets", "Vehicles & Assets", "delete", "assets.delete", "Delete asset record"),
            ("assets", "Maintenance", "record", "assets.maintenance.record", "Record maintenance, repairs, and service expenses"),
            ("assets", "Maintenance", "spare_parts_manage", "assets.spare_parts.manage", "Manage spare parts inventory and usage"),
            ("assets", "Maintenance", "export", "assets.reports.export", "Export asset maintenance reports"),

            # 11. Documents & Attachments
            ("documents", "Attachments", "view", "documents.attachments.view", "View uploaded documents and bill attachments"),
            ("documents", "Attachments", "upload", "documents.attachments.upload", "Upload document attachments"),
            ("documents", "Attachments", "download", "documents.attachments.download", "Download document attachments"),
            ("documents", "Attachments", "delete", "documents.attachments.delete", "Delete document attachments"),

            # 12. Configuration
            ("config", "Settings", "view", "config.items.view", "View system and company configuration items"),
            ("config", "Settings", "update", "config.items.update", "Update company-level configuration values"),
            ("config", "Settings", "manage", "config.items.manage", "Manage global system configurations"),

            # 13. Database & Sync (Admin only)
            ("database", "Cloud Database", "view", "database.status.view", "View database configuration and status"),
            ("database", "Cloud Database", "provision", "database.provision", "Provision and manage cloud databases"),
            ("sync", "System Sync", "view", "sync.status.view", "View cloud synchronization status and errors"),
            ("sync", "System Sync", "manage", "sync.manage", "Manage synchronization schedules and diagnostics"),

            # 14. Audit Trail
            ("audit", "Audit Trail", "view", "audit.logs.view", "View system audit trail and activity logs"),
            ("audit", "Audit Trail", "export", "audit.logs.export", "Export audit trails"),
        ]

        # Fetch existing permissions by code and (module, action)
        existing_all = db.query(models.Permission).all()
        existing_by_code = {p.permission_code: p for p in existing_all if p.permission_code}
        existing_by_mod_act = {(p.module, p.action): p for p in existing_all}

        perm_objects = {}
        for mod, page, act, code, desc in GRANULAR_PERMISSIONS:
            target_perm = existing_by_code.get(code) or existing_by_mod_act.get((mod, act))
            if target_perm:
                # Update metadata if missing
                changed = False
                if not target_perm.permission_code:
                    target_perm.permission_code = code
                    changed = True
                if not target_perm.page_name:
                    target_perm.page_name = page
                    changed = True
                if changed:
                    db.add(target_perm)
                perm_objects[(mod, act)] = target_perm.id
                perm_objects[code] = target_perm.id
            else:
                p = models.Permission(
                    module=mod,
                    page_name=page,
                    action=act,
                    permission_code=code,
                    description=desc
                )
                db.add(p)
                db.flush()
                perm_objects[(mod, act)] = p.id
                perm_objects[code] = p.id
                existing_by_code[code] = p
                existing_by_mod_act[(mod, act)] = p

        db.commit()

        # Seed Standard Roles: Only SuperAdmin and OrgAdmin are default system roles
        standard_roles = [
            (1, 'SuperAdmin', 'super_admin', 'system', 'Full unrestricted system administration access', 'Active', True),
            (2, 'OrgAdmin', 'org_admin', 'organisation', 'Full administration access across an organisation and its companies', 'Active', True),
        ]
        existing_role_codes = {r.code: r.id for r in db.query(models.Role).all()}
        for rid, rname, rcode, rscope, rdesc, rstatus, rsys in standard_roles:
            if rcode not in existing_role_codes:
                try:
                    db.add(models.Role(
                        id=rid,
                        name=rname,
                        code=rcode,
                        scope=rscope,
                        description=rdesc,
                        status=rstatus,
                        is_system_role=rsys
                    ))
                    db.commit()
                except Exception:
                    db.rollback()
                    db.add(models.Role(
                        name=rname,
                        code=rcode,
                        scope=rscope,
                        description=rdesc,
                        status=rstatus,
                        is_system_role=rsys
                    ))
                    db.commit()

        # Remove rest of the system roles (keeping only SuperAdmin and OrgAdmin as default roles)
        legacy_sys_roles = db.query(models.Role).filter(
            models.Role.code.notin_(["super_admin", "org_admin"]),
            models.Role.is_system_role == True
        ).all()
        if legacy_sys_roles:
            legacy_role_ids = [r.id for r in legacy_sys_roles]
            legacy_role_names = [r.name for r in legacy_sys_roles]

            # 1. Delete associated permissions
            db.query(models.RolePermission).filter(
                (models.RolePermission.role_id.in_(legacy_role_ids)) |
                (models.RolePermission.role_name.in_(legacy_role_names))
            ).delete(synchronize_session=False)

            # 2. Reassign admin users who had legacy admin roles to 'OrgAdmin'
            db.query(models.User).filter(
                models.User.role.in_(["Admin", "CompanyAdmin", "Owner"])
            ).update({"role": "OrgAdmin"}, synchronize_session=False)

            # 5. Delete the legacy system roles
            for r in legacy_sys_roles:
                db.delete(r)
            db.commit()
            print(f"[RegistryMigration] Removed legacy system roles: {legacy_role_names}")

        # Seed Role Permissions
        # Role Definitions:
        ROLE_DEFAULTS = {
            "SuperAdmin": list(perm_objects.keys()),
            "OrgAdmin": list(perm_objects.keys()),
        }

        existing_rp = {
            (rp.role_name, rp.permission_id)
            for rp in db.query(models.RolePermission).all()
        }

        for role_name, perm_keys in ROLE_DEFAULTS.items():
            role_obj = db.query(models.Role).filter(models.Role.name == role_name).first()
            role_id = role_obj.id if role_obj else None
            if not role_id:
                continue
            unique_pids = {perm_objects[k] for k in perm_keys if k in perm_objects}
            for pid in unique_pids:
                if (role_name, pid) not in existing_rp:
                    db.add(models.RolePermission(role_name=role_name, role_id=role_id, permission_id=pid))
                    existing_rp.add((role_name, pid))
        db.commit()

        # 4. Resolve Default Organisation if it exists (Do not auto-create to allow clean testing)
        default_org = db.query(models.Organisation).filter(models.Organisation.id == 1).first()
        if not default_org:
            default_org = db.query(models.Organisation).filter(models.Organisation.code == "ss_coir_group").first()

        # 5. Ensure Legacy Company is associated with Default Organisation
        legacy_company = db.query(models.Company).filter(models.Company.id == 1).first()
        if legacy_company:
            changed = False
            if not legacy_company.organisation_id:
                legacy_company.organisation_id = default_org.id
                changed = True
            if not legacy_company.code:
                legacy_company.code = "ss_coir_mill"
                changed = True
            if not legacy_company.db_name:
                legacy_company.db_name = os.getenv("DB_NAME", "u528000132_ssms_db")
                changed = True
            if legacy_company.status != "Active":
                legacy_company.status = "Active"
                changed = True
            if not legacy_company.schema_version:
                legacy_company.schema_version = "1.0.0"
                changed = True
            if changed:
                legacy_company.updated_at = datetime.datetime.utcnow()
                db.commit()
                print(f"[RegistryMigration] Updated legacy company 1 with organisation {default_org.id} and status Active.")

        # 6. Ensure admin user has SuperAdmin role and legacy company assignment
        admin_user = db.query(models.User).filter(models.User.username == "admin").first()
        if admin_user:
            admin_user.is_global_admin = True
            admin_user.role = "SuperAdmin"
            if legacy_company and not admin_user.company_id:
                admin_user.company_id = legacy_company.id
            db.commit()
        # 7. Run Master Restructure Migration (Organizations, UserRoles, Normalization)
        try:
            from migrate_master_restructure import run_master_restructure_migration
            run_master_restructure_migration()
        except Exception as e:
            print(f"[RegistryMigration] Master Restructure Migration notice: {e}")

        print("[RegistryMigration] Central Registry migration successfully completed.")

    finally:
        db.close()

if __name__ == "__main__":
    migrate_registry()
