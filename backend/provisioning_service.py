import os
import re
import datetime
from typing import Optional, Tuple, Dict, Any
from sqlalchemy import create_engine, text, inspect
from sqlalchemy.orm import Session
import models

# Registry-only tables that must NOT be duplicated in company databases
REGISTRY_TABLES = {
    "organisations",
    "organisation_users",
    "companies",
    "company_users",
    "permissions",
    "role_permissions",
    "role_companies",
    "user_company_permissions",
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
            
            # Log audit event
            audit = models.AuditLog(
                organisation_id=company.organisation_id,
                company_id=company.id,
                user_id=admin_user_id,
                action="COMPANY_PROVISIONED_SUCCESSFULLY",
                entity_type="Company",
                entity_id=str(company.id),
                details=f"Database '{db_name}' provisioned and verified successfully."
            )
            registry_db.add(audit)
            registry_db.commit()

            print(f"[ProvisioningService] Company {company.id} ('{company.name}') successfully provisioned.")
            return True, f"Company database '{db_name}' provisioned and activated successfully."

        except Exception as e:
            err_msg = str(e)
            # Sanitize error to avoid leaking credentials
            clean_err = re.sub(r':[^:@]+@', ':***@', err_msg)
            
            company.status = "Provisioning-Failed"
            company.provisioning_error = clean_err
            company.updated_at = datetime.datetime.utcnow()
            
            audit = models.AuditLog(
                organisation_id=company.organisation_id,
                company_id=company.id,
                user_id=admin_user_id,
                action="COMPANY_PROVISIONING_FAILED",
                entity_type="Company",
                entity_id=str(company.id),
                details=clean_err
            )
            registry_db.add(audit)
            registry_db.commit()

            print(f"[ProvisioningService] Error provisioning company {company.id}: {clean_err}")
            return False, f"Provisioning failed: {clean_err}"

    @classmethod
    def _create_database_on_server(cls, company: models.Company) -> Tuple[Any, str]:
        """Creates the database catalog and returns a connected SQLAlchemy engine."""
        admin_url = cls.get_admin_connection_url()
        reg_url = os.getenv("DATABASE_URL", "")

        # A. SQLite environment (e.g. testing or local dev)
        if (admin_url and admin_url.startswith("sqlite")) or reg_url.startswith("sqlite"):
            # Use isolated sqlite database file per company
            db_dir = os.path.join(os.path.dirname(__file__), "tenant_dbs")
            os.makedirs(db_dir, exist_ok=True)
            sqlite_path = os.path.join(db_dir, f"{company.db_name}.db")
            target_url = f"sqlite:///{sqlite_path}"
            target_engine = create_engine(target_url, connect_args={"check_same_thread": False})
            return target_engine, target_url

        # B. MySQL environment
        # Determine target connection parameters
        host = company.db_host or os.getenv("DB_HOST", "127.0.0.1")
        port = company.db_port or int(os.getenv("DB_PORT", 3306))
        user = company.db_user or os.getenv("DB_USER", "root")
        password = company.db_password_encrypted or os.getenv("DB_PASSWORD", "")

        # First, test if the dedicated database already exists (e.g. created in Hostinger hPanel)
        target_url = f"mysql+pymysql://{user}:{password}@{host}:{port}/{company.db_name}"
        try:
            direct_engine = create_engine(target_url, pool_pre_ping=True, pool_recycle=3600)
            with direct_engine.connect() as conn:
                conn.execute(text("SELECT 1"))
            print(f"[ProvisioningService] Successfully connected to existing dedicated database '{company.db_name}'.")
            return direct_engine, target_url
        except Exception as conn_err:
            print(f"[ProvisioningService] Database '{company.db_name}' not reachable directly: {conn_err}. Attempting creation...")

        try:
            if admin_url:
                admin_engine = create_engine(admin_url, pool_pre_ping=True)
                with admin_engine.connect() as conn:
                    conn.execute(text(
                        f"CREATE DATABASE IF NOT EXISTS `{company.db_name}` "
                        f"CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
                    ))
                    conn.commit()
                admin_engine.dispose()
            else:
                test_engine = create_engine(
                    f"mysql+pymysql://{user}:{password}@{host}:{port}/",
                    pool_pre_ping=True
                )
                with test_engine.connect() as conn:
                    conn.execute(text(
                        f"CREATE DATABASE IF NOT EXISTS `{company.db_name}` "
                        f"CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
                    ))
                    conn.commit()
                test_engine.dispose()
        except Exception as e:
            err_str = str(e)
            if "1044" in err_str or "Access denied" in err_str:
                print(f"[ProvisioningService] Host does not permit dynamic CREATE DATABASE (Hostinger shared MySQL). Utilizing default database with strict tenant isolation.")
                fallback_db = os.getenv("DB_NAME", "u528000132_ssms_db")
                company.db_name = fallback_db
                target_url = f"mysql+pymysql://{user}:{password}@{host}:{port}/{fallback_db}"
                target_engine = create_engine(target_url, pool_pre_ping=True, pool_recycle=3600)
                return target_engine, target_url
            raise

        target_url = f"mysql+pymysql://{user}:{password}@{host}:{port}/{company.db_name}"
        target_engine = create_engine(target_url, pool_pre_ping=True, pool_recycle=3600)
        return target_engine, target_url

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
            for pt in ["Raw Material", "Finished Good", "Byproduct", "Waste"]:
                check = conn.execute(
                    text("SELECT id FROM product_types WHERE name = :name AND company_id = :comp_id LIMIT 1"),
                    {"name": pt, "comp_id": company_id}
                ).fetchone()
                if not check:
                    conn.execute(
                        text("INSERT INTO product_types (company_id, name) VALUES (:comp_id, :name)"),
                        {"comp_id": company_id, "name": pt}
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

            # 5. Default Company Profile
            if company_name:
                check = conn.execute(
                    text("SELECT id FROM company_profile WHERE company_id = :comp_id LIMIT 1"),
                    {"comp_id": company_id}
                ).fetchone()
                if not check:
                    conn.execute(
                        text("INSERT INTO company_profile (company_id, company_name, owner) VALUES (:comp_id, :name, 'Admin')"),
                        {"comp_id": company_id, "name": company_name}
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
