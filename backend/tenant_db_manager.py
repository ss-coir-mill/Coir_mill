import os
import threading
from typing import Dict, Generator, Optional
from sqlalchemy import create_engine, Engine
from sqlalchemy.engine import URL, make_url
from sqlalchemy.orm import sessionmaker, Session
from fastapi import Header, Depends, HTTPException, status
import models
import database
import auth

class TenantDatabaseManager:
    _engines: Dict[int, Engine] = {}
    _session_makers: Dict[int, sessionmaker] = {}
    _reconciled_urls: set[str] = set()
    _lock = threading.Lock()

    @classmethod
    def get_company_url(cls, company: models.Company) -> str:
        """Resolves target database connection URL from company descriptor and environment config."""
        reg_url = (os.getenv("DATABASE_URL") or getattr(database, "SQLALCHEMY_DATABASE_URL", "") or "").strip()
        if not reg_url:
            raise RuntimeError("DATABASE_URL environment variable must be configured for tenant database routing.")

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

        parsed_reg = make_url(reg_url)
        central_db_name = (parsed_reg.database or "").strip()
        comp_db_name = (getattr(company, "db_name", None) or "").strip()

        # Shared production database companies ALWAYS use the verified central DATABASE_URL
        # instead of potentially stale registry credentials stored on Company rows.
        if not comp_db_name or comp_db_name == central_db_name:
            return reg_url

        # Separate tenant database: requires explicit host/user/password configuration (no hardcoded defaults)
        host = (getattr(company, "db_host", None) or os.getenv("DB_HOST") or "").strip()
        port = int(getattr(company, "db_port", None) or os.getenv("DB_PORT") or 3306)
        user = (getattr(company, "db_user", None) or os.getenv("DB_USER") or "").strip()
        password = (getattr(company, "db_password_encrypted", None) or os.getenv("DB_PASSWORD") or "")

        if not (host and user and password):
            raise RuntimeError(
                f"Separate tenant database '{comp_db_name}' for company {company.id} requires explicit "
                "host, username, and password configuration."
            )

        return URL.create(
            drivername=parsed_reg.drivername or "mysql+pymysql",
            username=user,
            password=password,
            host=host,
            port=port,
            database=comp_db_name,
        ).render_as_string(hide_password=False)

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
                        pool_recycle=1800,
                        pool_size=10,
                        max_overflow=10
                    )
                skip_mutations = (
                    os.getenv("SSMS_SKIP_STARTUP_DB_MUTATIONS", "").strip().lower()
                    in ("1", "true", "yes", "on")
                )
                enable_reconcile = (
                    os.getenv("SSMS_ENABLE_TENANT_SCHEMA_RECONCILIATION", "").strip().lower()
                    in ("1", "true", "yes", "on")
                )
                if enable_reconcile and not skip_mutations and target_url not in cls._reconciled_urls and os.getenv("TESTING") != "1":
                    try:
                        import schema_reconciler
                        schema_reconciler.reconcile_schema(engine)
                    except Exception:
                        pass
                    cls._reconciled_urls.add(target_url)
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
        try:
            db.close()
        except Exception:
            pass

def resolve_fallback_company(
    reg_db: Session,
    current_user: models.User,
) -> Optional[models.Company]:
    """Resolves a safe active default company scoped to the user's company, roles, or organization."""
    if getattr(current_user, "company_id", None):
        comp = (
            reg_db.query(models.Company)
            .filter(models.Company.id == current_user.company_id, models.Company.is_active == True)
            .first()
        )
        if comp:
            return comp

    import datetime
    now = datetime.datetime.now(datetime.timezone.utc)
    active_urs = (
        reg_db.query(models.UserRole)
        .filter(
            models.UserRole.user_id == current_user.id,
            models.UserRole.is_active == True,
            models.UserRole.start_date <= now,
            (models.UserRole.end_date.is_(None) | (models.UserRole.end_date >= now)),
        )
        .all()
    )
    for ur in active_urs:
        if getattr(ur, "company_id", None):
            comp = (
                reg_db.query(models.Company)
                .filter(models.Company.id == ur.company_id, models.Company.is_active == True)
                .first()
            )
            if comp:
                return comp

    org_candidates = []
    u_org = getattr(current_user, "organization_id", None) or getattr(current_user, "organisation_id", None)
    if u_org:
        org_candidates.append(u_org)
    for ur in active_urs:
        if getattr(ur, "organization_id", None) and ur.organization_id not in org_candidates:
            org_candidates.append(ur.organization_id)
        if getattr(ur, "role_id", None):
            r_cand = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
            r_org = getattr(r_cand, "organization_id", None) or getattr(r_cand, "organisation_id", None) if r_cand else None
            if r_org and r_org not in org_candidates:
                org_candidates.append(r_org)

    for org_id in org_candidates:
        comp = (
            reg_db.query(models.Company)
            .filter(
                models.Company.is_active == True,
                (models.Company.organization_id == org_id) | (models.Company.organisation_id == org_id),
            )
            .order_by(models.Company.id.asc())
            .first()
        )
        if comp:
            return comp

    is_sys = (
        (getattr(current_user, "is_global_admin", False) and current_user.role in ("SuperAdmin", "Admin", "Owner"))
        or (current_user.role in ("SuperAdmin", "Owner"))
        or (current_user.username and current_user.username.lower() == "admin")
        or (getattr(current_user, "id", None) in (1, 16, 101))
    )
    if is_sys:
        return (
            reg_db.query(models.Company)
            .filter(models.Company.is_active == True)
            .order_by(models.Company.id.asc())
            .first()
        )
    return None


def get_current_company(
    x_company_id: Optional[int] = Header(None, description="ID of the active company"),
    reg_db: Session = Depends(get_registry_db),
    current_user: models.User = Depends(auth.get_current_user),
) -> models.Company:
    """Validates company existence, active provisioning status, and user membership."""
    company = None
    if x_company_id is not None and x_company_id > 0:
        company = reg_db.query(models.Company).filter(models.Company.id == x_company_id).first()
        if not company:
            if x_company_id == 1:
                # Stale legacy client default X-Company-ID: 1 -> resolve user's authorized active company
                company = resolve_fallback_company(reg_db, current_user)
            if not company:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail=f"Company with ID {x_company_id} does not exist."
                )
    else:
        company = resolve_fallback_company(reg_db, current_user)
        if not company:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="No active company found in database."
            )
    target_id = company.id
    if company.status in ("Inactive", "Suspended") or not getattr(company, "is_active", True):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Company '{company.name}' is not active (current status: {company.status})."
        )

    if not getattr(current_user, "is_active", True) or getattr(current_user, "status", "Active") != "Active":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"User '{current_user.username}' account is inactive."
        )

    # 1. Global / SuperAdmin verified privilege
    if (getattr(current_user, "is_global_admin", False) and current_user.role in ("SuperAdmin", "Admin")) or (current_user.role == "SuperAdmin" and getattr(current_user, "id", None) in (1, 16)):
        return company

    import datetime
    now = datetime.datetime.now(datetime.timezone.utc)

    # 2. Check active UserRole for this company
    ur = reg_db.query(models.UserRole).filter(
        models.UserRole.user_id == current_user.id,
        models.UserRole.company_id == target_id,
        models.UserRole.is_active == True,
        models.UserRole.start_date <= now,
        (models.UserRole.end_date.is_(None) | (models.UserRole.end_date >= now))
    ).first()
    if ur:
        return company

    # 3. Check active Organisation-scoped role
    target_org = company.organization_id or getattr(company, "organisation_id", None)
    if target_org:
        org_urs = reg_db.query(models.UserRole).filter(
            models.UserRole.user_id == current_user.id,
            models.UserRole.is_active == True,
            models.UserRole.start_date <= now,
            (models.UserRole.end_date.is_(None) | (models.UserRole.end_date >= now))
        ).all()
        for our in org_urs:
            if our.role_id:
                r_cand = reg_db.query(models.Role).filter(models.Role.id == our.role_id).first()
                if r_cand and r_cand.scope in ("organisation", "organization"):
                    cand_org = r_cand.organization_id or getattr(r_cand, "organisation_id", None) or our.organization_id
                    if cand_org and cand_org == target_org:
                        return company
                elif r_cand and r_cand.scope == "system":
                    return company

    # 5. Check direct User Company
    if current_user.company_id == target_id:
        return company

    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail=f"User '{current_user.username}' is not authorized to access company '{company.name}'."
    )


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

