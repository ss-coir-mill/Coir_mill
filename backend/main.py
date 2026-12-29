import os
import sys

# Ensure backend directory is in sys.path for cloud runners (Render, Docker, etc.)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from sqlalchemy.orm import Session
from database import engine, Base, SessionLocal, get_db
import models
import auth
import schema_reconciler

from routers import (
    auth_router, config_router, hr_router, inventory_router, sales_router,
    vendor_router, product_type_router, ledger_router, sync_router,
    document_router, organisation_router, role_router, audit_router, notification_router,
    inapp_notification_router, dashboard_router,
    asset_config_router, asset_router, asset_maintenance_router, asset_report_router,
    app_update_router, financial_period_router, party_router
)

def _is_env_enabled(name: str, default: bool = False) -> bool:
    raw = os.getenv(name)
    if raw is None:
        return default
    return raw.strip().lower() in ("1", "true", "yes", "on")


def init_db_safely():
    print("[main] Verifying database connectivity...")
    try:
        from sqlalchemy import text
        from database import execute_with_bounded_retry

        def _probe():
            with engine.connect() as conn:
                conn.execute(text("SELECT 1"))

        execute_with_bounded_retry(_probe, max_attempts=2)
        print("[main] Database connection established successfully.")
    except Exception as conn_err:
        print(f"[main] WARNING: Could not connect to database: {conn_err}")
        print("[main] Server will proceed starting to bind to $PORT for health checks.")
        return False

    if _is_env_enabled("SSMS_SKIP_STARTUP_DB_MUTATIONS", default=False):
        print("[main] SSMS_SKIP_STARTUP_DB_MUTATIONS=1: skipping startup schema/permission/admin mutations.")
        return True

    # 1. Automated Schema Reconciliation: ensures all model tables & columns exist in DB
    try:
        schema_reconciler.reconcile_schema(engine)
    except Exception as e:
        print(f"[main] Note during schema reconciliation: {e}")

    # 2. Synchronize Central Permission Registry safely
    db = SessionLocal()
    try:
        import permission_registry
        permission_registry.sync_permissions(db)
    except Exception as e:
        print(f"[main] Permission sync notice: {e}")
    finally:
        try:
            db.close()
        except Exception:
            pass

    # 3. Create Default Admin safely
    db = SessionLocal()
    try:
        auth.setup_default_admin(db)
    except Exception as e:
        print(f"[main] Note setting up default admin: {e}")
    finally:
        try:
            db.close()
        except Exception:
            pass

    return True

if os.getenv("TESTING") != "1":
    init_db_safely()

app = FastAPI(title="Trakly API")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
app.add_middleware(GZipMiddleware, minimum_size=1024)

app.include_router(auth_router.router)
app.include_router(config_router.router)
app.include_router(hr_router.router)
app.include_router(inventory_router.router)
app.include_router(sales_router.router)
app.include_router(vendor_router.router)
app.include_router(product_type_router.router)
app.include_router(ledger_router.router)
app.include_router(sync_router.router)
app.include_router(document_router.router)
app.include_router(organisation_router.router)
app.include_router(role_router.router)
app.include_router(audit_router.router)
app.include_router(notification_router.router)
app.include_router(inapp_notification_router.router)
app.include_router(dashboard_router.router)
app.include_router(asset_config_router.router)
app.include_router(asset_router.router)
app.include_router(asset_maintenance_router.router)
app.include_router(asset_report_router.router)
app.include_router(app_update_router.router)
app.include_router(financial_period_router.router)
app.include_router(party_router.router)


import threading
import time as _time
from fastapi import Depends, HTTPException, Query, Response
from fastapi.responses import FileResponse
from services.media_storage_service import get_media_blob

@app.get("/uploads/avatars/{filename}")
def serve_legacy_avatar(filename: str, db: Session = Depends(get_db)):
    safe_name = os.path.basename(filename)
    found = get_media_blob(db, storage_key=safe_name, media_category="avatar")
    if not found:
        found = get_media_blob(db, storage_key=safe_name)
    if found:
        data_bytes, media_type, _ = found
        return Response(content=data_bytes, media_type=media_type, headers={"Cache-Control": "public, max-age=3600"})
    disk_path = os.path.join("uploads", "avatars", safe_name)
    if os.path.isfile(disk_path):
        return FileResponse(disk_path)
    raise HTTPException(status_code=404, detail="Avatar not found")

@app.get("/uploads/company_logos/{filename}")
def serve_legacy_company_logo(filename: str, db: Session = Depends(get_db)):
    safe_name = os.path.basename(filename)
    found = get_media_blob(db, storage_key=safe_name, media_category="company_logo")
    if not found:
        found = get_media_blob(db, storage_key=safe_name)
    if found:
        data_bytes, media_type, _ = found
        return Response(content=data_bytes, media_type=media_type, headers={"Cache-Control": "public, max-age=3600"})
    disk_path = os.path.join("uploads", "company_logos", safe_name)
    if os.path.isfile(disk_path):
        return FileResponse(disk_path)
    raise HTTPException(status_code=404, detail="Company logo not found")

if not os.path.exists("uploads"):
    os.makedirs("uploads")
app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")

@app.get("/api")
def read_root():
    return {"message": "Welcome to the Trakly API"}

_HEALTH_LOCK = threading.Lock()
_HEALTH_CACHE: dict = {"checked_at": 0.0, "database": None, "quota_blocked": False}


def _health_ttl_seconds() -> int:
    try:
        return max(0, int(os.getenv("HEALTH_CHECK_CACHE_SECONDS", "15")))
    except ValueError:
        return 15


def _health_quota_cooldown_seconds() -> int:
    try:
        return max(5, int(os.getenv("HEALTH_QUOTA_COOLDOWN_SECONDS", "60")))
    except ValueError:
        return 60


@app.get("/health")
def health_check(fresh: bool = Query(False)):
    now = _time.monotonic()
    with _HEALTH_LOCK:
        cached_db = _HEALTH_CACHE.get("database")
        checked_at = float(_HEALTH_CACHE.get("checked_at") or 0.0)
        quota_blocked = bool(_HEALTH_CACHE.get("quota_blocked"))
        ttl = _health_quota_cooldown_seconds() if quota_blocked else _health_ttl_seconds()
        if not fresh and cached_db is not None and (now - checked_at) < ttl:
            return {
                "status": "healthy",
                "service": "Trakly API",
                "database": cached_db,
            }

    from sqlalchemy import text
    from database import execute_with_bounded_retry, is_connection_quota_error

    db_status = "connected"
    quota_err = False
    try:
        def _ping():
            with engine.connect() as conn:
                conn.execute(text("SELECT 1"))

        execute_with_bounded_retry(_ping, max_attempts=2)
    except Exception as e:
        quota_err = is_connection_quota_error(e)
        db_status = f"unreachable: {e}"

    with _HEALTH_LOCK:
        _HEALTH_CACHE["checked_at"] = _time.monotonic()
        _HEALTH_CACHE["database"] = db_status
        _HEALTH_CACHE["quota_blocked"] = quota_err

    return {
        "status": "healthy",
        "service": "Trakly API",
        "database": db_status,
    }

def _require_debug_access(
    current_user: models.User = Depends(auth.get_current_user),
):
    if not _is_env_enabled("SSMS_ENABLE_DEBUG_ENDPOINTS", default=False):
        raise HTTPException(status_code=404, detail="Not found")
    if not (
        getattr(current_user, "is_global_admin", False) is True
        and (getattr(current_user, "role", "") or "").strip() == "SuperAdmin"
    ):
        raise HTTPException(status_code=403, detail="Global SuperAdmin required.")
    return current_user


@app.get("/debug-ip")
def get_outbound_ip(_: models.User = Depends(_require_debug_access)):
    import urllib.request
    try:
        with urllib.request.urlopen("https://api.ipify.org", timeout=5) as r:
            outbound_ip = r.read().decode().strip()
    except Exception as e:
        outbound_ip = f"Error: {e}"
    return {"outbound_ip": outbound_ip}

@app.get("/debug-db")
def debug_db(_: models.User = Depends(_require_debug_access)):
    import socket
    import time

    url_obj = engine.url
    safe_url = url_obj.render_as_string(hide_password=True) if hasattr(url_obj, "render_as_string") else str(url_obj)
    host = url_obj.host
    port = url_obj.port or 3306

    sock_result = "skipped"
    if host:
        stopwatch = time.time()
        try:
            s = socket.create_connection((host, port), timeout=3)
            sock_time_ms = round((time.time() - stopwatch) * 1000, 2)
            s.close()
            sock_result = f"TCP socket connected in {sock_time_ms}ms"
        except Exception as se:
            sock_time_ms = round((time.time() - stopwatch) * 1000, 2)
            sock_result = f"TCP socket failed after {sock_time_ms}ms: {se}"

    sql_result = "OK"
    try:
        from sqlalchemy import text
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
    except Exception as ex:
        sql_result = f"Error: {ex}"

    return {
        "configured_url": safe_url,
        "host": host,
        "port": port,
        "database": url_obj.database,
        "tcp_socket_test": sock_result,
        "sql_connectivity": sql_result,
    }





import asyncio

async def background_notification_health_loop():
    """Automated provider health monitoring & asset expiry reminder sync every 5 minutes."""
    tick = 0
    while True:
        try:
            await asyncio.sleep(300)
            tick += 1
            from services.notification_provider_service import NotificationProviderService
            from services.inapp_notification_service import InAppNotificationService
            from database import SessionLocal
            db = SessionLocal()
            try:
                NotificationProviderService.run_all_health_checks(db)
                # Sync asset expiry notifications every ~15 minutes (cooldown-guarded)
                if tick % 3 == 1:
                    comp_ids = [
                        row[0] for row in db.query(models.Company.id).filter(
                            models.Company.is_active == True
                        ).all()
                    ]
                    for cid in comp_ids:
                        InAppNotificationService.sync_asset_expiry_notifications(db, cid)
            finally:
                db.close()
        except asyncio.CancelledError:
            break
        except Exception as e:
            print(f"[NotificationHealthLoop] Background check notice: {e}")

@app.on_event("startup")
async def start_notification_health_scheduler():
    if _is_env_enabled("SSMS_ENABLE_NOTIFICATION_SCHEDULER", default=False):
        asyncio.create_task(background_notification_health_loop())


@app.on_event("shutdown")
def dispose_database_pools_on_shutdown():
    try:
        from tenant_db_manager import TenantDatabaseManager
        TenantDatabaseManager.reset_all_pools()
    except Exception as e:
        print(f"[main] Shutdown tenant pool disposal note: {e}")
    try:
        engine.dispose()
    except Exception as e:
        print(f"[main] Shutdown engine disposal note: {e}")


# --- Mount Frontend Web Build for Seamless Browser Viewing ---
from starlette.exceptions import HTTPException as StarletteHTTPException
from fastapi.responses import FileResponse, JSONResponse

frontend_web_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "frontend", "build", "web"))

@app.exception_handler(StarletteHTTPException)
async def spa_exception_handler(request, exc):
    accept = request.headers.get("accept", "")
    if exc.status_code == 404 and "text/html" in accept:
        api_prefixes = (
            "/auth", "/config", "/hr", "/inventory", "/sales", "/vendor",
            "/product_type", "/ledger", "/sync", "/document", "/organisation",
            "/organization", "/companies", "/permissions", "/user-roles", "/users",
            "/role", "/roles", "/audit", "/notification", "/asset", "/docs", "/openapi", "/api", "/uploads"
        )
        path = request.url.path
        if not any(path.startswith(prefix) for prefix in api_prefixes):
            index_file = os.path.join(frontend_web_dir, "index.html")
            if os.path.exists(index_file):
                return FileResponse(index_file)
    return JSONResponse(status_code=exc.status_code, content={"detail": exc.detail})

if os.path.exists(frontend_web_dir):
    @app.get("/")
    async def serve_spa_root():
        index_file = os.path.join(frontend_web_dir, "index.html")
        if os.path.exists(index_file):
            return FileResponse(index_file)
        return JSONResponse(status_code=404, content={"detail": "Frontend web build not found"})

    app.mount("/", StaticFiles(directory=frontend_web_dir, html=False), name="frontend_web")

