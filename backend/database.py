import os
from sqlalchemy import create_engine
from sqlalchemy.orm import declarative_base, sessionmaker

SQLALCHEMY_DATABASE_URL = os.getenv(
    "DATABASE_URL", 
    "mysql+pymysql://u528000132_ssms_user:Saravaa100%25@srv1493.hstgr.io:3306/u528000132_ssms_db"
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
        pool_recycle=300,
        pool_size=5,
        max_overflow=2,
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
