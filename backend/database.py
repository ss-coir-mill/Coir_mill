import os
import time
from typing import Callable, TypeVar
from sqlalchemy import create_engine
from sqlalchemy.orm import declarative_base, sessionmaker

T = TypeVar("T")

_TEST_OR_DEV_ENV = (
    "PYTEST_CURRENT_TEST" in os.environ
    or os.getenv("TESTING") == "1"
    or os.getenv("ENV") in ("testing", "development")
    or os.getenv("ALLOW_SQLITE") == "1"
)


def _env_int(name: str, default: int, *, minimum: int = 0) -> int:
    raw = (os.getenv(name) or "").strip()
    if not raw:
        return default
    try:
        return max(minimum, int(raw))
    except ValueError:
        return default


def build_mysql_engine_kwargs() -> dict:
    """
    Conservative SQLAlchemy QueuePool settings tuned for Hostinger MariaDB
    (500 new connections/hour limit, wait_timeout=20s).
    - pool_use_lifo=True keeps active traffic on the hottest connection rather than
      rotating idle sockets into server-side wait_timeout drops.
    """
    return {
        "pool_pre_ping": True,
        "pool_recycle": _env_int("DB_POOL_RECYCLE", 1800, minimum=10),
        "pool_size": _env_int("DB_POOL_SIZE", 5, minimum=1),
        "max_overflow": _env_int("DB_MAX_OVERFLOW", 2, minimum=0),
        "pool_timeout": _env_int("DB_POOL_TIMEOUT", 30, minimum=1),
        "pool_use_lifo": True,
        "connect_args": {
            "connect_timeout": _env_int("DB_CONNECT_TIMEOUT", 15, minimum=2),
            "read_timeout": _env_int("DB_READ_TIMEOUT", 60, minimum=5),
            "write_timeout": _env_int("DB_WRITE_TIMEOUT", 60, minimum=5),
        },
    }


def get_mysql_errno(exc: Exception) -> int | None:
    """Extracts the numeric MySQL/PyMySQL error code from an exception chain."""
    seen: set[int] = set()
    cur: BaseException | None = exc
    while cur is not None and id(cur) not in seen:
        seen.add(id(cur))
        args = getattr(cur, "args", ()) or ()
        if args and isinstance(args[0], int):
            return args[0]
        orig = getattr(cur, "orig", None)
        if orig is not None and orig is not cur:
            o_args = getattr(orig, "args", ()) or ()
            if o_args and isinstance(o_args[0], int):
                return o_args[0]
        cur = getattr(cur, "__cause__", None) or getattr(cur, "__context__", None)
    return None


def is_connection_quota_error(exc: Exception) -> bool:
    """
    Returns True for MySQL/MariaDB quota/limit errors such as:
    - 1226: max_connections_per_hour / max_questions / max_updates exceeded
    - 1203: max_user_connections exceeded
    - 1040: Too many connections
    These must NEVER be aggressively retried.
    """
    errno = get_mysql_errno(exc)
    if errno in (1226, 1203, 1040):
        return True
    msg = str(exc).lower()
    return (
        "1226" in msg
        or "max_connections_per_hour" in msg
        or "max_user_connections" in msg
        or "too many connections" in msg
    )


def is_transient_connection_error(exc: Exception) -> bool:
    """Returns True only for transient socket drops (never quota/1226 errors)."""
    if is_connection_quota_error(exc):
        return False
    errno = get_mysql_errno(exc)
    if errno in (2003, 2006, 2013, 2055):
        return True
    if isinstance(exc, (BrokenPipeError, ConnectionResetError, TimeoutError)):
        return True
    msg = str(exc).lower()
    return (
        "mysql server has gone away" in msg
        or "lost connection to mysql server" in msg
        or "broken pipe" in msg
        or "connection reset by peer" in msg
    )


def execute_with_bounded_retry(
    fn: Callable[[], T],
    *,
    max_attempts: int = 3,
    base_delay: float = 0.15,
    max_delay: float = 1.0,
) -> T:
    """
    Executes `fn` with bounded backoff ONLY for transient socket/disconnect errors.
    Immediately propagates MySQL 1226 quota errors and application errors without retrying.
    """
    attempts = max(1, int(max_attempts))
    for attempt in range(1, attempts + 1):
        try:
            return fn()
        except Exception as exc:
            if attempt >= attempts or not is_transient_connection_error(exc):
                raise
            delay = min(max_delay, base_delay * (2 ** (attempt - 1)))
            time.sleep(delay)
    raise RuntimeError("Unreachable retry loop state")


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
    engine = create_engine(SQLALCHEMY_DATABASE_URL, **build_mysql_engine_kwargs())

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
