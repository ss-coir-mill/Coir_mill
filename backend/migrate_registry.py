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
        ("organisation_id", "INT NULL"),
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
        # Standard Permission List
        STANDARD_PERMISSIONS = [
            # Sales
            ("sales", "create", "Create sales entries, clients, and invoices"),
            ("sales", "read", "View sales records and invoices"),
            ("sales", "update", "Update sales records"),
            ("sales", "delete", "Delete unposted sales records"),
            ("sales", "export", "Export sales invoices and summaries"),
            # Purchases
            ("purchases", "create", "Create purchases and vendor entries"),
            ("purchases", "read", "View purchase records"),
            ("purchases", "update", "Update purchase records"),
            ("purchases", "delete", "Delete unposted purchase records"),
            ("purchases", "export", "Export purchase invoices and summaries"),
            # HR & Payroll
            ("hr", "create", "Create employees, attendance, and wages"),
            ("hr", "read", "View employees, attendance, and payroll records"),
            ("hr", "update", "Update HR and payroll records"),
            ("hr", "delete", "Delete unposted HR records"),
            ("hr", "approve", "Approve payroll disbursements"),
            ("hr", "export", "Export employee payroll reports"),
            # Inventory
            ("inventory", "create", "Create products, raw materials, production logs"),
            ("inventory", "read", "View stock, inventory, and production logs"),
            ("inventory", "update", "Update product configurations and stock"),
            ("inventory", "delete", "Delete unposted inventory records"),
            ("inventory", "export", "Export inventory balance reports"),
            # Assets & Vehicles
            ("assets", "create", "Create vehicles, machines, maintenance records"),
            ("assets", "read", "View assets, maintenance logs, and spare parts"),
            ("assets", "update", "Update asset records and maintenance logs"),
            ("assets", "delete", "Delete asset records"),
            # Daily Ledger
            ("ledger", "create", "Post central ledger transactions"),
            ("ledger", "read", "View ledger transactions and accounts"),
            ("ledger", "update", "Update ledger entries"),
            ("ledger", "export", "Export ledger reports"),
            # Configuration & Settings
            ("config", "read", "View system configurations"),
            ("config", "update", "Modify company configurations"),
            ("config", "manage", "Manage global system configurations"),
            # User & Tenant Management
            ("users", "manage", "Create and manage user accounts and roles"),
            ("company", "manage", "Manage company settings and database status"),
            ("organisation", "manage", "Manage organisation details and companies"),
        ]

        existing_perms = {
            (p.module, p.action): p.id 
            for p in db.query(models.Permission).all()
        }

        perm_objects = {}
        for mod, act, desc in STANDARD_PERMISSIONS:
            if (mod, act) not in existing_perms:
                p = models.Permission(module=mod, action=act, description=desc)
                db.add(p)
                db.flush()
                perm_objects[(mod, act)] = p.id
            else:
                perm_objects[(mod, act)] = existing_perms[(mod, act)]

        db.commit()

        # Seed Standard Roles
        standard_roles = [
            (1, 'SuperAdmin', 'super_admin', 'system', 'Full unrestricted system administration access', 'Active', True),
            (2, 'OrgAdmin', 'org_admin', 'organisation', 'Full administration access across an organisation and its companies', 'Active', True),
            (3, 'CompanyAdmin', 'company_admin', 'company', 'Full administration access within an authorized company', 'Active', True),
            (4, 'Admin', 'admin', 'company', 'Business administrator with management & operational privileges', 'Active', True),
            (5, 'Manager', 'manager', 'company', 'Operational manager supervising production, assets, and inventory', 'Active', True),
            (6, 'Accountant', 'accountant', 'company', 'Financial and tax accountant managing ledger, bills, and payroll', 'Active', True),
            (7, 'SalesUser', 'sales_user', 'company', 'Sales, invoicing, and client billing staff', 'Active', True),
            (8, 'PurchaseUser', 'purchase_user', 'company', 'Purchasing, vendor bills, and inward materials staff', 'Active', True),
            (9, 'HRUser', 'hr_user', 'company', 'HR staff recording attendance, wages, and employee details', 'Active', True),
            (10, 'Staff', 'staff', 'company', 'General operational mill worker / machinery operator', 'Active', True),
            (11, 'ReadOnly', 'read_only', 'company', 'Auditor view-only access across business records', 'Active', True),
            (12, 'User', 'user', 'company', 'Standard user with basic assigned profile access', 'Active', True),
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

        # Seed Role Permissions
        # Role Definitions:
        ROLE_DEFAULTS = {
            "OrgAdmin": list(perm_objects.keys()),  # Everything
            "CompanyAdmin": [
                k for k in perm_objects.keys() if k[0] != "organisation"
            ],
            "Accountant": [
                ("ledger", "create"), ("ledger", "read"), ("ledger", "update"), ("ledger", "export"),
                ("sales", "read"), ("sales", "export"),
                ("purchases", "read"), ("purchases", "export"),
                ("hr", "read"), ("hr", "export"),
                ("inventory", "read"), ("inventory", "export"),
                ("assets", "read"),
                ("config", "read"),
            ],
            "SalesUser": [
                ("sales", "create"), ("sales", "read"), ("sales", "update"), ("sales", "export"),
                ("inventory", "read"),
                ("ledger", "read"),
            ],
            "PurchaseUser": [
                ("purchases", "create"), ("purchases", "read"), ("purchases", "update"), ("purchases", "export"),
                ("inventory", "read"),
                ("ledger", "read"),
            ],
            "HRUser": [
                ("hr", "create"), ("hr", "read"), ("hr", "update"), ("hr", "approve"), ("hr", "export"),
                ("ledger", "read"),
            ],
            "ReadOnly": [
                ("sales", "read"), ("purchases", "read"), ("hr", "read"),
                ("inventory", "read"), ("assets", "read"), ("ledger", "read"),
                ("config", "read"),
            ],
            "User": [
                ("sales", "read"), ("purchases", "read"), ("inventory", "read"),
                ("ledger", "read"),
            ],
        }

        existing_rp = {
            (rp.role_name, rp.permission_id)
            for rp in db.query(models.RolePermission).all()
        }

        for role_name, perm_keys in ROLE_DEFAULTS.items():
            for key in perm_keys:
                if key in perm_objects:
                    pid = perm_objects[key]
                    if (role_name, pid) not in existing_rp:
                        db.add(models.RolePermission(role_name=role_name, permission_id=pid))
        db.commit()

        # 4. Ensure Default Organisation Exists
        default_org = db.query(models.Organisation).filter(models.Organisation.id == 1).first()
        if not default_org:
            default_org = db.query(models.Organisation).filter(models.Organisation.code == "ss_coir_group").first()
        if not default_org:
            default_org = models.Organisation(
                name="SS Coir Group",
                code="ss_coir_group",
                status="Active"
            )
            db.add(default_org)
            db.commit()
            db.refresh(default_org)
            print(f"[RegistryMigration] Created default organisation: ID {default_org.id} ({default_org.name})")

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
            print("[RegistryMigration] Ensured admin user is global admin with SuperAdmin role.")

        print("[RegistryMigration] Central Registry migration successfully completed.")

    finally:
        db.close()

if __name__ == "__main__":
    migrate_registry()
