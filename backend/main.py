import os
import sys

# Ensure backend directory is in sys.path for cloud runners (Render, Docker, etc.)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy.orm import Session
from database import engine, Base, SessionLocal, get_db
import models
import auth
import schema_reconciler

from routers import (
    auth_router, config_router, hr_router, inventory_router, sales_router,
    vendor_router, product_type_router, ledger_router, sync_router,
    document_router, organisation_router, role_router, audit_router, notification_router,
    asset_config_router, asset_router, asset_maintenance_router, asset_report_router,
    app_update_router, financial_period_router, party_router
)

def init_db_safely():
    print("[main] Verifying database connectivity...")
    try:
        from sqlalchemy import text
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
        print("[main] Database connection established successfully.")
    except Exception as conn_err:
        print(f"[main] WARNING: Could not connect to database: {conn_err}")
        print("[main] NOTE: If hosted on Hostinger, ensure Remote MySQL allows '%' in Hostinger hPanel -> Databases -> Remote MySQL.")
        print("[main] Server will proceed starting to bind to $PORT for health checks.")
        return False

    # 1. Automated Schema Reconciliation: ensures all model tables & columns exist in DB
    try:
        schema_reconciler.reconcile_schema(engine)
    except Exception as e:
        print(f"[main] Note during schema reconciliation: {e}")

    # 2. Synchronize Central Permission Registry safely
    try:
        import permission_registry
        db = SessionLocal()
        permission_registry.sync_permissions(db)
        db.close()
    except Exception as e:
        print(f"[main] Permission sync notice: {e}")

    # 3. Create Default Admin safely
    try:
        db = SessionLocal()
        auth.setup_default_admin(db)
        db.close()
    except Exception as e:
        print(f"[main] Note setting up default admin: {e}")

    return True

if os.getenv("TESTING") != "1":
    init_db_safely()

app = FastAPI(title="Account Manager API")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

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
app.include_router(asset_config_router.router)
app.include_router(asset_router.router)
app.include_router(asset_maintenance_router.router)
app.include_router(asset_report_router.router)
app.include_router(app_update_router.router)
app.include_router(financial_period_router.router)
app.include_router(party_router.router)


import os
from fastapi import Depends, HTTPException, Response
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
    return {"message": "Welcome to the Account Manager API"}

@app.get("/health")
def health_check():
    db_status = "connected"
    try:
        from sqlalchemy import text
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
    except Exception as e:
        db_status = f"unreachable: {e}"
    return {
        "status": "healthy",
        "service": "Account Manager API",
        "database": db_status
    }

@app.get("/debug-ip")
def get_render_ip():
    import urllib.request
    try:
        with urllib.request.urlopen("https://api.ipify.org", timeout=5) as r:
            outbound_ip = r.read().decode().strip()
    except Exception as e:
        outbound_ip = f"Error: {e}"
    return {"render_outbound_ip": outbound_ip}

@app.get("/debug-db")
def debug_db():
    import socket
    import time
    import traceback
    
    try:
        url_obj = engine.url
        safe_url = str(url_obj)
        if url_obj.password:
            safe_url = safe_url.replace(url_obj.password, "******")
            
        host = url_obj.host
        port = url_obj.port or 3306
        
        # 1. Test raw TCP socket connection
        sock_result = None
        stopwatch = time.time()
        try:
            s = socket.create_connection((host, port), timeout=3)
            sock_time_ms = round((time.time() - stopwatch) * 1000, 2)
            s.close()
            sock_result = f"TCP socket connected in {sock_time_ms}ms"
        except Exception as se:
            sock_time_ms = round((time.time() - stopwatch) * 1000, 2)
            sock_result = f"TCP socket failed after {sock_time_ms}ms: {se}"

        # Current outbound IP
        import urllib.request
        current_outbound_ip = None
        try:
            with urllib.request.urlopen("https://api.ipify.org", timeout=3) as r:
                current_outbound_ip = r.read().decode().strip()
        except Exception as e:
            current_outbound_ip = f"Error: {e}"

        # Test DNS resolution
        dns_resolved = None
        try:
            dns_resolved = socket.gethostbyname("srv1493.hstgr.io")
        except Exception as de:
            dns_resolved = f"DNS error: {de}"

        # Also test srv1493.hstgr.io direct TCP socket connection
        hostname_socket_test = None
        try:
            s2 = socket.create_connection(("srv1493.hstgr.io", 3306), timeout=3)
            s2.close()
            hostname_socket_test = "TCP socket to srv1493.hstgr.io SUCCESS!"
        except Exception as he:
            hostname_socket_test = f"Failed: {he}"

        # Test pymysql connection directly
        pymysql_result = None
        try:
            import pymysql
            conn = pymysql.connect(
                host=host,
                user=url_obj.username,
                password=url_obj.password,
                database=url_obj.database,
                port=port,
                connect_timeout=3
            )
            pymysql_result = f"MySQL connect OK! Version: {conn.server_version}"
            conn.close()
        except Exception as pe:
            pymysql_result = f"MySQL connect failed: {pe}"

        return {
            "current_render_outbound_ip": current_outbound_ip,
            "configured_url": safe_url,
            "host": host,
            "port": port,
            "dns_resolved": dns_resolved,
            "username": url_obj.username,
            "database": url_obj.database,
            "tcp_socket_test": sock_result,
            "hostname_socket_test": hostname_socket_test,
            "pymysql_test": pymysql_result
        }
    except Exception as ex:
        return {
            "debug_error": str(ex),
            "traceback": traceback.format_exc()
        }





import asyncio

async def background_notification_health_loop():
    """Automated provider health monitoring every 5 minutes (300 seconds) - Decision 85"""
    while True:
        try:
            await asyncio.sleep(300)
            from services.notification_provider_service import NotificationProviderService
            from database import SessionLocal
            db = SessionLocal()
            try:
                NotificationProviderService.run_all_health_checks(db)
            finally:
                db.close()
        except asyncio.CancelledError:
            break
        except Exception as e:
            print(f"[NotificationHealthLoop] Background check notice: {e}")

@app.on_event("startup")
async def start_notification_health_scheduler():
    asyncio.create_task(background_notification_health_loop())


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

