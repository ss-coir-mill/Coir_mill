import json
import os
import subprocess
import sys
from pathlib import Path
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import main as app_main
import models
import schema_reconciler
from routers import app_update_router
from tenant_db_manager import TenantDatabaseManager

_test_engine = create_engine(
    "sqlite:///:memory:",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool,
)
_TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=_test_engine)


@pytest.fixture(scope="module")
def vps_env(tmp_path_factory):
    prev_db = app_main.app.dependency_overrides.get(database.get_db)
    prev_session_local = database.SessionLocal

    def _override_db():
        db = _TestingSessionLocal()
        try:
            yield db
        finally:
            db.close()

    app_main.app.dependency_overrides[database.get_db] = _override_db
    database.SessionLocal = _TestingSessionLocal
    models.Base.metadata.create_all(bind=_test_engine)

    db = _TestingSessionLocal()
    try:
        users = [
            models.User(
                id=501,
                username="vps_superadmin",
                email="super@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="SuperAdmin",
                is_global_admin=True,
                is_active=True,
                status="Active",
            ),
            models.User(
                id=502,
                username="vps_orgadmin",
                email="org@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="OrgAdmin",
                is_global_admin=False,
                is_active=True,
                status="Active",
            ),
            models.User(
                id=503,
                username="vps_compadmin",
                email="comp@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="CompanyAdmin",
                is_global_admin=False,
                is_active=True,
                status="Active",
            ),
            models.User(
                id=504,
                username="vps_spoofed_text",
                email="spoof@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="SuperAdmin",
                is_global_admin=False,
                is_active=True,
                status="Active",
            ),
            models.User(
                id=505,
                username="vps_staff",
                email="staff@test.local",
                hashed_password=auth.get_password_hash("Pass@123"),
                role="Accountant",
                is_global_admin=False,
                is_active=True,
                status="Active",
            ),
        ]
        for u in users:
            db.add(u)
        db.commit()

        script_dir = tmp_path_factory.mktemp("vps_updater")
        fake_script = script_dir / "ssms-safe-update"
        fake_script.write_text("#!/bin/sh\necho '{\"state\":\"succeeded\"}'\n", encoding="utf-8")
        status_file = script_dir / "updater_status.json"
        backup_dir = script_dir / "backups"
        backup_dir.mkdir()
        (backup_dir / "20261223_120000_8ff787c").mkdir()
        releases_dir = script_dir / "releases"
        (releases_dir / "staged" / "v1.0.15_bundle").mkdir(parents=True)
        (releases_dir / "apk").mkdir(parents=True)

        def headers_for(uname: str) -> dict[str, str]:
            tok = auth.create_access_token(data={"sub": uname})
            return {"Authorization": f"Bearer {tok}"}

        yield {
            "client": TestClient(app_main.app),
            "script_path": str(fake_script),
            "status_file": str(status_file),
            "backup_root": str(backup_dir),
            "releases_dir": str(releases_dir),
            "super": headers_for("vps_superadmin"),
            "org_admin": headers_for("vps_orgadmin"),
            "comp_admin": headers_for("vps_compadmin"),
            "spoof": headers_for("vps_spoofed_text"),
            "staff": headers_for("vps_staff"),
        }
    finally:
        db.close()
        database.SessionLocal = prev_session_local
        if prev_db is not None:
            app_main.app.dependency_overrides[database.get_db] = prev_db
        else:
            app_main.app.dependency_overrides.pop(database.get_db, None)
        app_update_router._LAST_DEPLOY_REQUEST_TS = 0.0
        if app_update_router._DEPLOY_LOCK.locked():
            app_update_router._DEPLOY_LOCK.release()


def test_01_strict_global_superadmin_authorization_for_vps_endpoints(vps_env, monkeypatch):
    c = vps_env["client"]
    monkeypatch.setenv("SSMS_LOCAL_RELEASES_DIR", vps_env["releases_dir"])

    # Simulate zero GitHub/external internet connectivity: status endpoints must still succeed offline
    with patch("urllib.request.urlopen", side_effect=RuntimeError("External network disabled")):
        # Unauthenticated -> 401
        assert c.get("/app/vps-status").status_code == 401
        assert c.post("/app/vps-update", json={"target_ref": "local"}).status_code == 401
        assert c.post("/app/vps-rollback", json={}).status_code == 401

        # OrgAdmin, CompanyAdmin, spoofed role='SuperAdmin' with is_global_admin=False, and staff -> 403
        for hdr_key in ("org_admin", "comp_admin", "spoof", "staff"):
            hdr = vps_env[hdr_key]
            assert c.get("/app/vps-status", headers=hdr).status_code == 403, hdr_key
            assert c.get("/app/vps-history", headers=hdr).status_code == 403, hdr_key
            assert c.post("/app/vps-update", json={"target_ref": "local"}, headers=hdr).status_code == 403, hdr_key
            assert c.post("/app/vps-rollback", json={}, headers=hdr).status_code == 403, hdr_key

        # True Global SuperAdmin -> 200 (Hostinger-local standalone)
        ok = c.get("/app/vps-status", headers=vps_env["super"])
        assert ok.status_code == 200, ok.text
        data = ok.json()
        assert data["authorized"] is True
        assert data["update_source"] == "hostinger_local"
        assert "v1.0.15_bundle" in data["staged_releases"]


def test_02_vps_update_validation_concurrency_ratelimit_success_and_rollback(vps_env, monkeypatch):
    c = vps_env["client"]
    monkeypatch.setenv("SSMS_VPS_UPDATER_SCRIPT", vps_env["script_path"])
    monkeypatch.setenv("SSMS_VPS_STATUS_FILE", vps_env["status_file"])
    monkeypatch.setenv("SSMS_BACKUP_ROOT", vps_env["backup_root"])
    monkeypatch.setenv("SSMS_LOCAL_RELEASES_DIR", vps_env["releases_dir"])
    monkeypatch.setenv("SSMS_VPS_UPDATER_NO_SUDO", "1")
    monkeypatch.setenv("SSMS_VPS_UPDATE_COOLDOWN_SEC", "60")

    app_update_router._LAST_DEPLOY_REQUEST_TS = 0.0

    # Rejects arbitrary shell chars, repo_url, path traversal, or missing staged bundle
    assert c.post("/app/vps-update", json={"target_ref": "local; cat /etc/ssms/ssms.env"}, headers=vps_env["super"]).status_code == 400
    assert c.post("/app/vps-update", json={"target_ref": "local", "repo_url": "https://evil.test/repo.git"}, headers=vps_env["super"]).status_code == 400
    assert c.post("/app/vps-update", json={"target_ref": "nonexistent_bundle"}, headers=vps_env["super"]).status_code == 404
    assert c.post("/app/vps-rollback", json={"snapshot_id": "../etc/passwd"}, headers=vps_env["super"]).status_code == 400

    # Concurrent lock held -> 409
    assert app_update_router._DEPLOY_LOCK.acquire(blocking=False)
    try:
        conflict = c.post("/app/vps-update", json={"target_ref": "local"}, headers=vps_env["super"])
        assert conflict.status_code == 409
    finally:
        app_update_router._DEPLOY_LOCK.release()

    # Successful deployment (synchronous mock)
    with patch.object(
        app_update_router,
        "_invoke_vps_updater_script",
        return_value={
            "returncode": 0,
            "parsed": {"state": "succeeded"},
            "message": "Hostinger-local deployment 'local' succeeded.",
            "state": "succeeded",
            "snapshot_id": "20261223_120000_8ff787c",
            "deployed_commit": "19fd6d9",
            "rollback_verified": None,
        },
    ):
        dep_ok = c.post("/app/vps-update", json={"target_ref": "local", "synchronous": True}, headers=vps_env["super"])
        assert dep_ok.status_code == 200, dep_ok.text
        assert dep_ok.json()["status"] == "succeeded"

    # Rate limit triggers 429 on immediate repeat
    rate_limited = c.post("/app/vps-update", json={"target_ref": "local"}, headers=vps_env["super"])
    assert rate_limited.status_code == 429

    # Failed deployment of staged bundle with automatic rollback reports 500 + rolled_back audit record
    app_update_router._LAST_DEPLOY_REQUEST_TS = 0.0
    with patch.object(
        app_update_router,
        "_invoke_vps_updater_script",
        return_value={
            "returncode": 8,
            "parsed": {"state": "rolled_back", "rollback_verified": True},
            "message": "Flutter Web build failed; automatically restored snapshot and verified service health.",
            "state": "rolled_back",
            "snapshot_id": "20261223_120000_8ff787c",
            "deployed_commit": "8ff787c",
            "rollback_verified": True,
        },
    ):
        dep_fail = c.post("/app/vps-update", json={"target_ref": "v1.0.15_bundle", "synchronous": True}, headers=vps_env["super"])
        assert dep_fail.status_code == 500
        assert "restored snapshot" in dep_fail.json()["detail"]

    # Manual rollback -> 200 + audit trail
    with patch.object(
        app_update_router,
        "_invoke_vps_updater_script",
        return_value={
            "returncode": 0,
            "parsed": {"state": "rolled_back", "rollback_verified": True},
            "message": "Manually rolled back to snapshot 20261223_120000_8ff787c.",
            "state": "rolled_back",
            "snapshot_id": "20261223_120000_8ff787c",
            "deployed_commit": "8ff787c",
            "rollback_verified": True,
        },
    ):
        rb_ok = c.post(
            "/app/vps-rollback",
            json={"snapshot_id": "20261223_120000_8ff787c", "synchronous": True},
            headers=vps_env["super"],
        )
        assert rb_ok.status_code == 200, rb_ok.text
        assert rb_ok.json()["rollback_verified"] is True

    hist = c.get("/app/vps-history", headers=vps_env["super"])
    assert hist.status_code == 200
    actions = [h["action"] for h in hist.json()]
    assert "VPS_UPDATE_DEPLOYED" in actions
    assert "VPS_UPDATE_FAILED_ROLLED_BACK" in actions
    assert "VPS_ROLLBACK_SUCCEEDED" in actions


def test_03_shared_and_separate_tenant_database_routing_safety(monkeypatch):
    central_url = "mysql+pymysql://u_prod:Sec%25123@db.internal:3306/u528000132_ssms_db"
    monkeypatch.setenv("DATABASE_URL", central_url)

    # Shared production company with stale registry host/password MUST use verified central DATABASE_URL
    shared_comp = models.Company(
        id=100008,
        name="SS Coir Mill",
        db_name="u528000132_ssms_db",
        db_host="193.203.184.96",
        db_user="stale_user",
        db_password_encrypted="stale_password",
    )
    assert TenantDatabaseManager.get_company_url(shared_comp) == central_url

    # Separate tenant DB requires explicit config (no hardcoded fallback)
    missing_creds_comp = models.Company(
        id=100099,
        name="Isolated Co",
        db_name="ssms_isolated_co",
        db_host=None,
        db_user=None,
        db_password_encrypted=None,
    )
    monkeypatch.delenv("DB_HOST", raising=False)
    monkeypatch.delenv("DB_USER", raising=False)
    monkeypatch.delenv("DB_PASSWORD", raising=False)
    with pytest.raises(RuntimeError):
        TenantDatabaseManager.get_company_url(missing_creds_comp)

    # Separate tenant DB with explicit credentials uses URL.create and encodes '%' safely
    sep_comp = models.Company(
        id=100100,
        name="Isolated Co",
        db_name="ssms_isolated_co",
        db_host="10.0.0.50",
        db_port=3307,
        db_user="tenant_u",
        db_password_encrypted="P@ss%Word",
    )
    sep_url = TenantDatabaseManager.get_company_url(sep_comp)
    assert sep_url == "mysql+pymysql://tenant_u:P%40ss%25Word@10.0.0.50:3307/ssms_isolated_co"

    # SSMS_SKIP_STARTUP_DB_MUTATIONS=1 blocks tenant schema reconciliation even if opt-in flag is set
    monkeypatch.setenv("DATABASE_URL", "sqlite:///:memory:")
    monkeypatch.setenv("SSMS_ENABLE_TENANT_SCHEMA_RECONCILIATION", "1")
    monkeypatch.setenv("SSMS_SKIP_STARTUP_DB_MUTATIONS", "1")
    monkeypatch.setenv("TESTING", "0")
    TenantDatabaseManager.reset_all_pools()
    TenantDatabaseManager._reconciled_urls.clear()
    try:
        with patch.object(schema_reconciler, "reconcile_schema") as mock_tenant_rec:
            TenantDatabaseManager.get_company_engine(models.Company(id=99001, name="SQLite Test Co"))
            mock_tenant_rec.assert_not_called()
    finally:
        monkeypatch.setenv("TESTING", "1")
        TenantDatabaseManager.reset_all_pools()


def test_04_startup_safe_mode_debug_gate_and_missing_env_protection(vps_env, monkeypatch):
    c = vps_env["client"]

    # Debug endpoints disabled unless SSMS_ENABLE_DEBUG_ENDPOINTS=1
    monkeypatch.delenv("SSMS_ENABLE_DEBUG_ENDPOINTS", raising=False)
    assert c.get("/debug-db", headers=vps_env["super"]).status_code == 404
    assert c.get("/debug-ip", headers=vps_env["super"]).status_code == 404

    monkeypatch.setenv("SSMS_ENABLE_DEBUG_ENDPOINTS", "1")
    assert c.get("/debug-db", headers=vps_env["org_admin"]).status_code == 403

    # SSMS_SKIP_STARTUP_DB_MUTATIONS=1 disables reconcile_schema during init_db_safely()
    monkeypatch.setenv("SSMS_SKIP_STARTUP_DB_MUTATIONS", "1")
    with patch.object(schema_reconciler, "reconcile_schema") as mock_rec:
        ok = app_main.init_db_safely()
        assert ok is True
        mock_rec.assert_not_called()

    # Non-test production process without DATABASE_URL / SECRET_KEY fails fast
    clean_env = {k: v for k, v in os.environ.items() if k not in ("PYTEST_CURRENT_TEST", "DATABASE_URL", "SECRET_KEY", "TESTING", "ENV", "ALLOW_SQLITE")}
    backend_dir = str(Path(__file__).resolve().parent)
    db_fail = subprocess.run(
        [sys.executable, "-c", "import database"],
        cwd=backend_dir,
        env=clean_env,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert db_fail.returncode != 0
    assert "DATABASE_URL" in (db_fail.stderr + db_fail.stdout)

    auth_env = dict(clean_env)
    auth_env["DATABASE_URL"] = "mysql+pymysql://u:p@localhost:3306/db"
    auth_fail = subprocess.run(
        [sys.executable, "-c", "import auth"],
        cwd=backend_dir,
        env=auth_env,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert auth_fail.returncode != 0
    assert "SECRET_KEY" in (auth_fail.stderr + auth_fail.stdout)
