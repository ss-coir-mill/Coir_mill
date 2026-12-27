import io
import os
import sys
from pathlib import Path
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(os.environ.get("TEST_APP_UPDATE_DB", Path(__file__).parent / ".pytest_app_update.db"))
if SCRATCH_DB.exists():
    SCRATCH_DB.unlink()

os.environ["DATABASE_URL"] = f"sqlite:///{SCRATCH_DB.as_posix()}"
os.environ["ALLOW_SQLITE"] = "1"
os.environ["ENV"] = "testing"

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
from main import app
from routers import app_update_router

client = TestClient(app)


class _DummyUpstreamResponse:
    def __init__(self, body: bytes, content_type: str = "application/vnd.android.package-archive"):
        self._buf = io.BytesIO(body)
        self.status = 200
        self.headers = {
            "Content-Type": content_type,
            "Content-Length": str(len(body)),
        }

    def read(self, size: int = -1) -> bytes:
        return self._buf.read(size)

    def close(self) -> None:
        self._buf.close()


@pytest.fixture(scope="module")
def update_env():
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        admin_user = models.User(
            username="updater_superadmin",
            email="updater_superadmin@test.local",
            hashed_password=auth.get_password_hash("AdminPass123!"),
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
        )
        regular_user = models.User(
            username="updater_staff",
            email="updater_staff@test.local",
            hashed_password=auth.get_password_hash("StaffPass123!"),
            role="Accountant",
            is_global_admin=False,
            is_active=True,
        )
        db.add(admin_user)
        db.add(regular_user)
        db.commit()
        db.refresh(admin_user)
        db.refresh(regular_user)

        admin_token = auth.create_access_token(data={"sub": admin_user.username})
        staff_token = auth.create_access_token(data={"sub": regular_user.username})
        yield {
            "admin_headers": {"Authorization": f"Bearer {admin_token}"},
            "staff_headers": {"Authorization": f"Bearer {staff_token}"},
        }
    finally:
        db.close()
        database.engine.dispose()
        if SCRATCH_DB.exists():
            SCRATCH_DB.unlink()


def test_get_default_app_version(update_env):
    manifest = app_update_router._read_bundled_manifest()
    resp = client.get("/app/version")
    assert resp.status_code == 200
    data = resp.json()
    assert data["latest_version"] == str(manifest["latest_version"]).lstrip("vV")
    assert data["build_number"] == int(manifest["build_number"])
    assert data["tag"] == manifest["tag"]
    assert data["update_source"] == "hostinger_local"


def test_put_app_version_rbac_and_persistence(update_env):
    forbidden = client.put(
        "/app/version",
        json={"latest_version": "1.0.9", "build_number": 10},
        headers=update_env["staff_headers"],
    )
    assert forbidden.status_code == 403

    updated = client.put(
        "/app/version",
        json={
            "latest_version": "v1.0.9",
            "build_number": 10,
            "release_notes": "Bug fixes and faster ledger sync.",
            "apk_url": "https://api.am.veininfotech.com/static/SSMS_Account_Manager_v1.0.9.apk",
            "mandatory": True,
        },
        headers=update_env["admin_headers"],
    )
    assert updated.status_code == 200
    assert updated.json()["latest_version"] == "1.0.9"
    assert updated.json()["build_number"] == 10

    fetched = client.get("/app/version").json()
    assert fetched["latest_version"] == "1.0.9"
    assert fetched["build_number"] == 10
    assert fetched["tag"] == "v1.0.9"
    assert fetched["mandatory"] is True
    assert fetched["direct_apk_url"] == "https://api.am.veininfotech.com/static/SSMS_Account_Manager_v1.0.9.apk"
    assert fetched["apk_url"].endswith("/app/download-apk")


def test_download_apk_serves_hostinger_local_file_and_blocks_html(update_env, tmp_path, monkeypatch):
    fake_apk = b"PK\x03\x04FAKE_APK_PAYLOAD"
    local_apk = tmp_path / "SSMS_Account_Manager.apk"
    local_apk.write_bytes(fake_apk)

    # 1. Serves directly from Hostinger local storage with zero external network calls
    monkeypatch.setenv("SSMS_LOCAL_APK_PATH", str(local_apk))
    ver_data = client.get("/app/version").json()
    assert ver_data["local_apk_available"] is True
    assert ver_data["apk_size_bytes"] == len(fake_apk)
    assert len(ver_data["apk_sha256"]) == 64

    local_dl = client.get("/app/download-apk")
    assert local_dl.status_code == 200
    assert local_dl.content == fake_apk
    assert "application/vnd.android.package-archive" in local_dl.headers["content-type"]
    assert local_dl.headers.get("x-checksum-sha256") == ver_data["apk_sha256"]

    # 1b. Windows package endpoint serves staged package or 404 when absent
    assert client.get("/app/download-windows").status_code == 404
    fake_win = b"MZ\x90\x00FAKE_WIN_INSTALLER"
    local_win = tmp_path / "SSMS_Account_Manager_Windows_Setup.exe"
    local_win.write_bytes(fake_win)
    monkeypatch.setenv("SSMS_LOCAL_WINDOWS_PATH", str(local_win))
    ver_win = client.get("/app/version").json()
    assert ver_win["local_windows_available"] is True
    assert ver_win["windows_size_bytes"] == len(fake_win)
    assert len(ver_win["windows_sha256"]) == 64
    win_dl = client.get("/app/download-windows")
    assert win_dl.status_code == 200
    assert win_dl.content == fake_win
    assert win_dl.headers.get("x-checksum-sha256") == ver_win["windows_sha256"]

    # 2. If no local APK file exists, streams direct URL and blocks HTML responses
    monkeypatch.setenv("SSMS_LOCAL_APK_PATH", str(tmp_path / "missing.apk"))
    monkeypatch.setattr(app_update_router, "_resolve_local_apk_path", lambda _meta: None)
    with patch.object(
        app_update_router.urllib.request,
        "urlopen",
        return_value=_DummyUpstreamResponse(fake_apk),
    ):
        dl = client.get("/app/download-apk")
    assert dl.status_code == 200
    assert dl.content == fake_apk

    with patch.object(
        app_update_router.urllib.request,
        "urlopen",
        return_value=_DummyUpstreamResponse(b"<html>Login</html>", content_type="text/html; charset=utf-8"),
    ):
        bad = client.get("/app/download-apk")
    assert bad.status_code == 502
