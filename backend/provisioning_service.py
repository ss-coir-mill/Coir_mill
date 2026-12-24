import os
import re
import datetime
from typing import Optional, Tuple, Dict, Any
from sqlalchemy import create_engine, text, inspect
from sqlalchemy.orm import Session
import models

# Registry-only tables that must NOT be duplicated in company databases
REGISTRY_TABLES = {
    "organizations",
    "companies",
    "users",
    "roles",
    "permissions",
    "role_permissions",
    "user_roles",
    "audit_logs",
    "alembic_version",
}

class DatabaseProvisioningService:
    @staticmethod
    def sanitize_database_name(raw_name: str) -> str:
        """Generates a safe, alphanumeric database identifier."""
        clean = re.sub(r'[^a-zA-Z0-9_]', '_', raw_name.lower().strip())
        clean = re.sub(r'_+', '_', clean).strip('_')
        if not clean:
            clean = "company"
        # MySQL database identifier max length is 64 characters
        return f"ssms_{clean}"[:63]

    @staticmethod
    def get_admin_connection_url() -> Optional[str]:
        """Resolves administrative database connection string for MySQL CREATE DATABASE operations."""
        # 1. Direct admin URL
        admin_url = os.getenv("MYSQL_ADMIN_DATABASE_URL")
        if admin_url:
            return admin_url
        
        # 2. Assembled from admin environment variables
        admin_host = os.getenv("DB_ADMIN_HOST")
        admin_user = os.getenv("DB_ADMIN_USER", "root")
        admin_pass = os.getenv("DB_ADMIN_PASSWORD")
        admin_port = os.getenv("DB_ADMIN_PORT", "3306")
        if admin_host and admin_pass:
            return f"mysql+pymysql://{admin_user}:{admin_pass}@{admin_host}:{admin_port}/"

        # 3. Check regular database URL
        regular_url = os.getenv("DATABASE_URL")
        if regular_url and regular_url.startswith("sqlite"):
            return regular_url
            
        return None

    @classmethod
    def provision_company(
        cls,
        registry_db: Session,
        company_id: int,
        admin_user_id: Optional[int] = None
    ) -> Tuple[bool, str]:
        """
        Idempotent 12-step company database provisioning workflow.
        Returns: (success: bool, message: str)
        """
        company = registry_db.query(models.Company).filter(models.Company.id == company_id).first()
        if not company:
            return False, f"Company ID {company_id} not found in Central Registry."

        # Verify state is eligible for provisioning
        if company.status == "Active":
            return True, f"Company '{company.name}' is already active and provisioned."

        # Step 3: Generate safe unique database name if not already set
        if not company.db_name:
            base_code = company.code or company.name
            target_db_name = cls.sanitize_database_name(f"comp_{company.id}_{base_code}")
            company.db_name = target_db_name
            registry_db.commit()

        # Step 4: Mark company as Provisioning
        company.status = "Provisioning"
        company.provisioning_error = None
        registry_db.commit()

        db_name = company.db_name

        target_engine = None
        try:
            # Step 5: Provision database on server
            target_engine, target_db_url = cls._create_database_on_server(company)

            # Step 6 & 7: Apply schema (tables, foreign keys, constraints)
            cls._apply_company_schema(target_engine)

            # Step 8: Initialize company-specific defaults
            cls._seed_company_defaults(target_engine, company.id, company.name)

            # Step 11: Verify connectivity and table verification check
            cls._verify_company_database(target_engine)

            # Step 10 & 12: Activate company in registry
            company.status = "Active"
            company.schema_version = "1.0.0"
            company.provisioning_error = None
            company.updated_at = datetime.datetime.utcnow()
            
            # Log audit event safely
            try:
                audit = models.AuditLog(
                    organisation_id=company.organisation_id or getattr(company, "organization_id", None),
                    company_id=company.id,
                    user_id=admin_user_id,
                    action="COMPANY_PROVISIONED_SUCCESSFULLY",
                    entity_type="Company",
                    entity_id=str(company.id),
                    details=f"Database '{db_name}' provisioned and verified successfully."
                )
                registry_db.add(audit)
                registry_db.commit()
            except Exception:
                try:
                    registry_db.rollback()
                    c_rec = registry_db.query(models.Company).filter(models.Company.id == company_id).first()
                    if c_rec:
                        c_rec.status = "Active"
                        c_rec.provisioning_error = None
                        registry_db.commit()
                except Exception:
                    pass

            print(f"[ProvisioningService] Company {company.id} ('{company.name}') successfully provisioned.")
            return True, f"Company database '{db_name}' provisioned and activated successfully."

        except Exception as e:
            try:
                registry_db.rollback()
            except Exception:
                pass
            err_msg = str(e)
            # Sanitize error to avoid leaking credentials
            clean_err = re.sub(r':[^:@]+@', ':***@', err_msg)
            
            try:
                c_fail = registry_db.query(models.Company).filter(models.Company.id == company_id).first()
                if c_fail:
                    c_fail.status = "Provisioning-Failed"
                    c_fail.provisioning_error = clean_err
                    c_fail.updated_at = datetime.datetime.utcnow()
                    
                    audit = models.AuditLog(
                        organisation_id=c_fail.organisation_id or getattr(c_fail, "organization_id", None),
                        company_id=c_fail.id,
                        user_id=admin_user_id,
                        action="COMPANY_PROVISIONING_FAILED",
                        entity_type="Company",
                        entity_id=str(c_fail.id),
                        details=clean_err
                    )
                    registry_db.add(audit)
                    registry_db.commit()
            except Exception:
                pass

            print(f"[ProvisioningService] Error provisioning company {company_id}: {clean_err}")
            return False, f"Provisioning failed: {clean_err}"
        finally:
            try:
                import database as _db_mod
                if target_engine is not None and target_engine is not _db_mod.engine:
                    target_engine.dispose()
            except Exception:
                pass

    @classmethod
    def _create_database_on_server(cls, company: models.Company) -> Tuple[Any, str]:
        """Creates the database catalog and returns a connected SQLAlchemy engine."""
        from sqlalchemy.engine import URL, make_url
        admin_url = cls.get_admin_connection_url()
        reg_url = (os.getenv("DATABASE_URL") or "").strip()

        # A. SQLite environment (e.g. testing or local dev)
        if (admin_url and admin_url.startswith("sqlite")) or (reg_url and reg_url.startswith("sqlite")):
            db_dir = os.path.join(os.path.dirname(__file__), "tenant_dbs")
            os.makedirs(db_dir, exist_ok=True)
            sqlite_path = os.path.join(db_dir, f"{company.db_name}.db")
            target_url = f"sqlite:///{sqlite_path}"
            target_engine = create_engine(target_url, connect_args={"check_same_thread": False})
            return target_engine, target_url

        if not reg_url:
            raise RuntimeError("DATABASE_URL environment variable must be configured for provisioning.")

        # B. MySQL environment
        parsed_reg = make_url(reg_url)
        def_host = parsed_reg.host or (os.getenv("DB_HOST") or "").strip()
        def_port = parsed_reg.port or int(os.getenv("DB_PORT") or 3306)
        def_user = parsed_reg.username or (os.getenv("DB_USER") or "").strip()
        def_pass = parsed_reg.password or (os.getenv("DB_PASSWORD") or "")
        def_db = parsed_reg.database or (os.getenv("DB_NAME") or "").strip()

        host = (company.db_host or def_host or "").strip()
        port = company.db_port or def_port
        user = (company.db_user or def_user or "").strip()
        password = company.db_password_encrypted or def_pass

        if not (host and user and password and def_db):
            raise RuntimeError("Incomplete database configuration for provisioning; check DATABASE_URL.")

        # If company has a specified dedicated db_name other than the central DB, test if reachable
        if company.db_name and company.db_name != def_db:
            dedicated_url = URL.create(
                drivername=parsed_reg.drivername or "mysql+pymysql",
                username=user,
                password=password,
                host=host,
                port=port,
                database=company.db_name,
            ).render_as_string(hide_password=False)
            try:
                import database as _db_mod
                pool_kwargs = _db_mod.build_mysql_engine_kwargs()
                direct_engine = create_engine(dedicated_url, **pool_kwargs)
                with direct_engine.connect() as conn:
                    conn.execute(text("SELECT 1"))
                print(f"[ProvisioningService] Connected to dedicated database '{company.db_name}'.")
                return direct_engine, dedicated_url
            except Exception as conn_err:
                print(f"[ProvisioningService] Dedicated database '{company.db_name}' not reachable ({conn_err}). Attempting fallback or creation...")

            try:
                if admin_url:
                    admin_engine = create_engine(admin_url, pool_pre_ping=True, pool_size=1, max_overflow=0)
                    try:
                        with admin_engine.connect() as conn:
                            conn.execute(text(
                                f"CREATE DATABASE IF NOT EXISTS `{company.db_name}` "
                                f"CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
                            ))
                            conn.commit()
                    finally:
                        admin_engine.dispose()
                    target_engine = create_engine(dedicated_url, **pool_kwargs)
                    return target_engine, dedicated_url
            except Exception as create_err:
                print(f"[ProvisioningService] Dynamic CREATE DATABASE failed ({create_err}). Utilizing primary database with tenant isolation.")

        # Shared multi-tenant database fallback (central DATABASE_URL) -> reuse shared app engine
        company.db_name = def_db
        import database as _db_mod
        return _db_mod.engine, reg_url

    @classmethod
    def _apply_company_schema(cls, target_engine):
        """Applies all company business tables to the provisioned database."""
        tables_to_create = [
            t for name, t in models.Base.metadata.tables.items()
            if name not in REGISTRY_TABLES
        ]
        models.Base.metadata.create_all(bind=target_engine, tables=tables_to_create)

    @classmethod
    def _seed_company_defaults(cls, target_engine, company_id: int, company_name: Optional[str] = None):
        """Seeds default payment accounts and basic configurations for the company."""
        with target_engine.connect() as conn:
            # 1. Default Accounts (Petty Cash, Cash, Bank Account)
            default_accounts = [
                ("Petty Cash", "Cash", 0.0, 0.0, 1),
                ("Cash", "Cash", 0.0, 0.0, 1),
                ("Bank Account", "Bank", 0.0, 0.0, 1),
            ]
            for name, acc_type, op_bal, cur_bal, active in default_accounts:
                check = conn.execute(
                    text("SELECT id FROM accounts WHERE name = :name AND company_id = :comp_id LIMIT 1"),
                    {"name": name, "comp_id": company_id}
                ).fetchone()
                if not check:
                    conn.execute(
                        text("INSERT INTO accounts (company_id, name, type, opening_balance, current_balance, active, created_at) "
                             "VALUES (:comp_id, :name, :type, :op, :cur, :active, :created)"),
                        {
                            "comp_id": company_id,
                            "name": name,
                            "type": acc_type,
                            "op": op_bal,
                            "cur": cur_bal,
                            "active": active,
                            "created": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
                        }
                    )

            # 2. Default App Configurations
            default_configs = [
                ("Wage Type", "Monthly"),
                ("Wage Type", "Daily"),
                ("Wage Type", "Per Unit"),
                ("Wage Type", "Hourly"),
                ("Unit Type", "KGs"),
                ("Unit Type", "Bags"),
                ("Unit Type", "Pieces"),
                ("Unit Type", "Bundles"),
                ("Unit Type", "Loads"),
                ("Unit of Measurement", "KG"),
                ("Unit of Measurement", "Bags"),
                ("Unit of Measurement", "Pieces"),
                ("Unit of Measurement", "Bundles"),
                ("Unit of Measurement", "Loads"),
                ("Unit of Measurement", "Tons"),
                ("Unit of Measurement", "Meters"),
                ("Expense Type", "Spare Part"),
                ("Expense Type", "Service"),
                ("Expense Type", "Fuel"),
                ("Maintenance Type", "Preventive Maintenance"),
                ("Maintenance Type", "Breakdown Maintenance"),
                ("Customer Group", "Wholesale"),
                ("Customer Group", "Retail"),
                ("Customer Group", "Export"),
                ("Vendor Group", "Raw Material"),
                ("Vendor Group", "Spare Parts"),
                ("Vehicle Type", "Lorry"),
                ("Vehicle Type", "Tractor"),
                ("Vehicle Type", "Van"),
                ("Machine Type", "Decorticator"),
                ("Machine Type", "Baling Press"),
                ("Payment Mode", "Cash"),
                ("Payment Mode", "UPI"),
                ("Payment Mode", "Bank Transfer"),
                ("Payment Mode", "NEFT"),
                ("Payment Mode", "RTGS"),
                ("Payment Mode", "IMPS"),
                ("Payment Mode", "Cheque"),
                ("Payment Mode", "Debit Card"),
                ("Payment Mode", "Credit Card"),
                ("Payment Mode", "Other"),
            ]
            for cat, name in default_configs:
                check = conn.execute(
                    text("SELECT id FROM app_configurations WHERE category = :cat AND name = :name AND company_id = :comp_id LIMIT 1"),
                    {"cat": cat, "name": name, "comp_id": company_id}
                ).fetchone()
                if not check:
                    conn.execute(
                        text("INSERT INTO app_configurations (company_id, category, name, status, created_at) "
                             "VALUES (:comp_id, :cat, :name, 'Active', :created)"),
                        {
                            "comp_id": company_id,
                            "cat": cat,
                            "name": name,
                            "created": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
                        }
                    )

            # 3. Default Product Types
            for pt in ["Raw Material", "Finished Good", "By-Product", "Waste"]:
                alt_pt = "byproduct" if pt == "By-Product" else None
                check = conn.execute(
                    text("SELECT id FROM product_types WHERE (name = :name OR (:alt IS NOT NULL AND name = :alt)) AND company_id = :comp_id LIMIT 1"),
                    {"name": pt, "alt": alt_pt, "comp_id": company_id}
                ).fetchone()
                if not check:
                    conn.execute(
                        text("INSERT INTO product_types (company_id, name) VALUES (:comp_id, :name)"),
                        {"comp_id": company_id, "name": pt}
                    )
                # Also ensure in app_configurations
                cfg_check = conn.execute(
                    text("SELECT id FROM app_configurations WHERE category = 'Product Type' AND (name = :name OR (:alt IS NOT NULL AND name = :alt)) AND company_id = :comp_id LIMIT 1"),
                    {"name": pt, "alt": alt_pt, "comp_id": company_id}
                ).fetchone()
                if not cfg_check:
                    conn.execute(
                        text("INSERT INTO app_configurations (company_id, category, name, scope, status, sort_order, created_at) "
                             "VALUES (:comp_id, 'Product Type', :name, 'company', 'Active', 0, :created)"),
                        {
                            "comp_id": company_id,
                            "name": pt,
                            "created": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
                        }
                    )

            # 4. Default Job Types
            for jt in ["Curling", "Drying", "Baling", "Loading", "Unloading", "Machine Operator", "Maintenance"]:
                check = conn.execute(
                    text("SELECT id FROM job_types WHERE name = :name AND company_id = :comp_id LIMIT 1"),
                    {"name": jt, "comp_id": company_id}
                ).fetchone()
                if not check:
                    conn.execute(
                        text("INSERT INTO job_types (company_id, name) VALUES (:comp_id, :name)"),
                        {"comp_id": company_id, "name": jt}
                    )

            conn.commit()

    @classmethod
    def _verify_company_database(cls, target_engine):
        """Verifies database connectivity and existence of key business tables."""
        inspector = inspect(target_engine)
        created_tables = set(inspector.get_table_names())
        
        required_tables = [
            "accounts", "transactions", "invoices", "invoice_items",
            "gst_invoices", "clients", "vendors", "employees",
            "products", "product_entries", "raw_material_purchases"
        ]
        
        missing = [t for t in required_tables if t not in created_tables]
        if missing:
            raise RuntimeError(f"Database verification failed: missing tables {missing}")
