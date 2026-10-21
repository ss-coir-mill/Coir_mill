import os
import threading
from typing import Dict, Generator, Optional
from sqlalchemy import create_engine, Engine
from sqlalchemy.orm import sessionmaker, Session
from fastapi import Header, Depends, HTTPException, status
import models
import database
import auth

class TenantDatabaseManager:
    _engines: Dict[int, Engine] = {}
    _session_makers: Dict[int, sessionmaker] = {}
    _lock = threading.Lock()

    @classmethod
    def get_company_url(cls, company: models.Company) -> str:
        """Resolves target database connection URL from company descriptor."""
        reg_url = os.getenv("DATABASE_URL", database.SQLALCHEMY_DATABASE_URL)
        
        # SQLite / Test Bed Mode
        if reg_url.startswith("sqlite"):
            # For Legacy Company 1, reuse the primary SQLite database if existing
            if company.id == 1 and not company.db_name:
                return reg_url
            
            db_name = company.db_name or f"comp_{company.id}"
            db_dir = os.path.join(os.path.dirname(__file__), "tenant_dbs")
            os.makedirs(db_dir, exist_ok=True)
            sqlite_path = os.path.join(db_dir, f"{db_name}.db")
            return f"sqlite:///{sqlite_path}"

        # MySQL Production Mode
        host = company.db_host or os.getenv("DB_HOST", "193.203.184.96")
        port = company.db_port or int(os.getenv("DB_PORT", 3306))
        user = company.db_user or os.getenv("DB_USER", "u528000132_ssms_user")
        password = company.db_password_encrypted or os.getenv("DB_PASSWORD", "Saravaa100%25")
        
        # Safe URL encoding for password if % is present
        if "%" in password and not "%25" in password:
            password = password.replace("%", "%25")

        db_name = company.db_name or os.getenv("DB_NAME", "u528000132_ssms_db")
        return f"mysql+pymysql://{user}:{password}@{host}:{port}/{db_name}"

    @classmethod
    def get_company_engine(cls, company: models.Company) -> Engine:
        """Retrieves or creates a thread-safe connection pool for the company."""
        with cls._lock:
            if company.id not in cls._engines:
                target_url = cls.get_company_url(company)
                if target_url.startswith("sqlite"):
                    engine = create_engine(
                        target_url,
                        connect_args={"check_same_thread": False}
                    )
                else:
                    engine = create_engine(
                        target_url,
                        pool_pre_ping=True,
                        pool_recycle=3600,
                        pool_size=5,
                        max_overflow=10
                    )
                cls._engines[company.id] = engine
                cls._session_makers[company.id] = sessionmaker(
                    autocommit=False, autoflush=False, bind=engine
                )
            return cls._engines[company.id]

    @classmethod
    def get_company_session(cls, company: models.Company) -> Session:
        """Yields a new database session bound to the company's dedicated database."""
        cls.get_company_engine(company)
        return cls._session_makers[company.id]()

    @classmethod
    def close_company_engine(cls, company_id: int):
        with cls._lock:
            engine = cls._engines.pop(company_id, None)
            cls._session_makers.pop(company_id, None)
            if engine:
                try:
                    engine.dispose()
                except Exception:
                    pass

    @classmethod
    def reset_all_pools(cls):
        with cls._lock:
            for engine in cls._engines.values():
                try:
                    engine.dispose()
                except Exception:
                    pass
            cls._engines.clear()
            cls._session_makers.clear()


# =========================================================================
# FastAPI Dependency Injection for Per-Company Database Sessions
# =========================================================================

def get_registry_db() -> Generator[Session, None, None]:
    """Dependency that yields a session connected to the Central Registry database."""
    import main
    if database.get_db in main.app.dependency_overrides:
        override = main.app.dependency_overrides[database.get_db]
        gen = override()
        if hasattr(gen, '__next__'):
            try:
                yield next(gen)
            finally:
                try:
                    next(gen)
                except (StopIteration, Exception):
                    pass
        else:
            yield gen
        return

    db = database.SessionLocal()
    try:
        yield db
    finally:
        db.close()

def get_current_company(
    x_company_id: int = Header(..., description="ID of the active company"),
    reg_db: Session = Depends(get_registry_db),
    current_user: models.User = Depends(auth.get_current_user),
) -> models.Company:
    """Validates company existence, active provisioning status, and user membership."""
    company = reg_db.query(models.Company).filter(models.Company.id == x_company_id).first()
    if not company:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Company with ID {x_company_id} does not exist."
        )
    if company.status and company.status != "Active":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Company '{company.name}' is not active (current status: {company.status})."
        )

    # 1. Global / SuperAdmin bypass
    if current_user.is_global_admin or current_user.role == "SuperAdmin":
        return company

    # 2. Check direct Company Membership
    membership = reg_db.query(models.CompanyUser).filter(
        models.CompanyUser.user_id == current_user.id,
        models.CompanyUser.company_id == x_company_id
    ).first()

    # 3. Check Organisation Admin Status if no direct membership
    if not membership and company.organisation_id:
        org_admin = reg_db.query(models.OrganisationUser).filter(
            models.OrganisationUser.organisation_id == company.organisation_id,
            models.OrganisationUser.user_id == current_user.id,
            models.OrganisationUser.role == "OrgAdmin"
        ).first()
        if org_admin:
            return company

    if not membership:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"User '{current_user.username}' is not authorized to access company '{company.name}'."
        )

    return company

def get_tenant_db(
    company: models.Company = Depends(get_current_company)
) -> Generator[Session, None, None]:
    """
    FastAPI dependency yielding a safe, scoped database session
    connected directly to the company's dedicated database.
    Guarantees session cleanup after request.
    """
    import main
    if database.get_db in main.app.dependency_overrides:
        override = main.app.dependency_overrides[database.get_db]
        gen = override()
        if hasattr(gen, '__next__'):
            try:
                yield next(gen)
            finally:
                try:
                    next(gen)
                except (StopIteration, Exception):
                    pass
        else:
            yield gen
        return

    session = TenantDatabaseManager.get_company_session(company)
    try:
        yield session
    finally:
        session.close()

