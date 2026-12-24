import os
from sqlalchemy import create_engine
from sqlalchemy.orm import declarative_base, sessionmaker

_TEST_OR_DEV_ENV = (
    "PYTEST_CURRENT_TEST" in os.environ
    or os.getenv("TESTING") == "1"
    or os.getenv("ENV") in ("testing", "development")
    or os.getenv("ALLOW_SQLITE") == "1"
)

SQLALCHEMY_DATABASE_URL = (os.getenv("DATABASE_URL") or "").strip()
if not SQLALCHEMY_DATABASE_URL:
    if _TEST_OR_DEV_ENV:
        SQLALCHEMY_DATABASE_URL = "sqlite:///:memory:"
    else:
        raise RuntimeError(
            "DATABASE_URL environment variable must be configured. "
            "Hardcoded production database credentials have been removed."
        )

if SQLALCHEMY_DATABASE_URL.startswith("sqlite"):
    # Enforce Hostinger Cloud MySQL for operational business database; allow development and test fallback
    if "PYTEST_CURRENT_TEST" not in os.environ and os.getenv("ENV") not in ("testing", "development") and os.getenv("ALLOW_SQLITE") != "1":
        raise RuntimeError(
            "Production architecture requires Hostinger Cloud MySQL. "
            "Local SQLite business database fallback is strictly disabled."
        )
    engine = create_engine(
        SQLALCHEMY_DATABASE_URL, connect_args={"check_same_thread": False}
    )
else:
    engine = create_engine(
        SQLALCHEMY_DATABASE_URL, 
        pool_pre_ping=True, 
        pool_recycle=1800,
        pool_size=10,
        max_overflow=10,
        connect_args={
            "connect_timeout": 45,
            "read_timeout": 60,
            "write_timeout": 60
        }
    )

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base = declarative_base()

# Dependency for FastAPI
def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        try:
            db.close()
        except Exception:
            pass
