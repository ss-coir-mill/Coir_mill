import hashlib
import json
import os
import re
import subprocess
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

from fastapi import APIRouter, Body, Depends, HTTPException, Request, status
from fastapi.responses import FileResponse, StreamingResponse
from sqlalchemy.orm import Session

import auth
import database
import models

router = APIRouter(prefix="/app", tags=["app-updates"])

MANIFEST_PATH = Path(__file__).resolve().parent.parent / "app_release_manifest.json"
DEFAULT_RELEASES_URL = "https://am.veininfotech.com"
DEFAULT_LOCAL_RELEASES_DIR = "/opt/ssms/releases"
DEFAULT_VPS_SCRIPT = "/usr/local/sbin/ssms-safe-update"
DEFAULT_VPS_STATUS_FILE = "/var/lib/ssms/updater_status.json"
DEFAULT_WEB_DEPLOY_DIR = "/var/www/ssms-frontend-20261223"

_DEPLOY_LOCK = threading.Lock()
_LAST_DEPLOY_REQUEST_TS = 0.0
_VPS_STATE_MEM: dict[str, Any] = {
    "status": "idle",
    "in_progress": False,
    "last_action": None,
    "last_error": None,
    "rollback_verified": None,
    "updated_at": None,
}

_VALID_REF_RE = re.compile(r"^(local|current|[A-Za-z0-9][A-Za-z0-9._-]{1,63})$")
_VALID_SNAPSHOT_RE = re.compile(r"^(latest|[A-Za-z0-9][A-Za-z0-9._-]{1,63})$")


def _require_global_superadmin(
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
) -> models.User:
    """
    Strictly verifies actual Global SuperAdmin authority.
    Never authorizes merely because role text contains 'admin' or 'superadmin'.
    Rejects OrgAdmin, CompanyAdmin, spoofed non-global roles, and inactive users.
    """
    if not current_user:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Authentication required.")

    persisted = None
    if getattr(current_user, "id", None):
        persisted = db.query(models.User).filter(models.User.id == current_user.id).first()
    user_obj = persisted or current_user

    if not getattr(user_obj, "is_active", True) or (getattr(user_obj, "status", "Active") or "Active").lower() != "active":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Inactive account cannot manage system updates.")

    is_global = getattr(user_obj, "is_global_admin", False) is True
    raw_role = (getattr(user_obj, "role", "") or "").strip()
    norm_role = raw_role.lower().replace(" ", "").replace("_", "")

    non_global_roles = {
        "orgadmin",
        "organizationadmin",
        "organisationadmin",
        "companyadmin",
        "manager",
        "supervisor",
        "accountant",
        "worker",
        "staff",
        "readonly",
        "viewer",
        "user",
    }
    if not is_global or norm_role in non_global_roles:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only a verified Global SuperAdmin may perform system update or deployment actions.",
        )

    has_system_role = norm_role == "superadmin"
    if not has_system_role and getattr(user_obj, "id", None):
        urs = db.query(models.UserRole).filter(
            models.UserRole.user_id == user_obj.id,
            models.UserRole.is_active == True,
        ).all()
        for ur in urs:
            if ur.role_id:
                role_row = db.query(models.Role).filter(models.Role.id == ur.role_id).first()
                if role_row and (getattr(role_row, "scope", "") or "").strip().lower() == "system":
                    has_system_role = True
                    break

    if not has_system_role:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only a verified Global SuperAdmin with system scope may manage server updates.",
        )
    return user_obj


def _read_bundled_manifest() -> dict[str, Any]:
    if MANIFEST_PATH.exists():
        try:
            with open(MANIFEST_PATH, "r", encoding="utf-8") as fh:
                data = json.load(fh)
            if isinstance(data, dict):
                return data
        except Exception:
            pass
    return {
        "latest_version": "1.0.8",
        "build_number": 9,
        "tag": "v1.0.8",
        "release_notes": "",
        "apk_url": "",
        "repo_releases_url": DEFAULT_RELEASES_URL,
        "mandatory": False,
    }


def _read_db_release_config(db: Session) -> Optional[dict[str, Any]]:
    row = (
        db.query(models.AppConfiguration)
        .filter(
            models.AppConfiguration.category == "SYSTEM_APP_RELEASE",
            models.AppConfiguration.name == "android",
            models.AppConfiguration.status == "Active",
        )
        .order_by(models.AppConfiguration.id.desc())
        .first()
    )
    if not row or not row.description:
        return None
    try:
        parsed = json.loads(row.description)
        if isinstance(parsed, dict):
            return parsed
    except Exception:
        pass
    return None


def _get_local_releases_dir() -> str:
    return (os.getenv("SSMS_LOCAL_RELEASES_DIR") or DEFAULT_LOCAL_RELEASES_DIR).strip()


def _list_staged_releases() -> list[str]:
    staged_dir = Path(_get_local_releases_dir()) / "staged"
    if not staged_dir.is_dir():
        return []
    items: list[str] = []
    try:
        for entry in staged_dir.iterdir():
            name = entry.name
            if name.startswith(".") or ".." in name:
                continue
            if entry.is_dir() or name.endswith((".tar.gz", ".tgz")):
                items.append(name)
        return sorted(items, reverse=True)[:20]
    except Exception:
        return []


def _read_active_staged_manifest() -> Optional[dict[str, Any]]:
    staged_dir = Path(_get_local_releases_dir()) / "staged"
    for item in _list_staged_releases():
        cand = staged_dir / item
        if cand.is_dir():
            mf = cand / "manifest.json"
            if mf.is_file():
                try:
                    data = json.loads(mf.read_text(encoding="utf-8"))
                    if isinstance(data, dict):
                        return data
                except Exception:
                    pass
    return None


def _resolve_local_apk_path(meta: dict[str, Any]) -> Optional[Path]:
    env_apk = (os.getenv("SSMS_LOCAL_APK_PATH") or "").strip()
    releases_root = Path(_get_local_releases_dir())
    repo_root = Path(__file__).resolve().parent.parent.parent
    candidates = [
        Path(env_apk) if env_apk else None,
        Path(str(meta.get("local_apk_path")).strip()) if meta.get("local_apk_path") else None,
        releases_root / "apk" / "SSMS_Account_Manager.apk",
        repo_root / "frontend" / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk",
    ]
    for cand in candidates:
        if cand and cand.is_file() and cand.stat().st_size > 0:
            return cand
    return None


def _resolve_local_windows_path(meta: dict[str, Any]) -> Optional[Path]:
    env_win = (os.getenv("SSMS_LOCAL_WINDOWS_PATH") or "").strip()
    releases_root = Path(_get_local_releases_dir())
    win_dir = releases_root / "windows"
    candidates: list[Optional[Path]] = [
        Path(env_win) if env_win else None,
        Path(str(meta.get("local_windows_path")).strip()) if meta.get("local_windows_path") else None,
        win_dir / "SSMS_Account_Manager_Windows_Setup.exe",
        win_dir / "SSMS_Account_Manager.msix",
        win_dir / "SSMS_Account_Manager_Windows.zip",
    ]
    if win_dir.is_dir():
        try:
            for entry in sorted(win_dir.iterdir(), reverse=True):
                if entry.is_file() and entry.suffix.lower() in (".exe", ".msix", ".zip"):
                    candidates.append(entry)
        except Exception:
            pass
    for cand in candidates:
        if cand and cand.is_file() and cand.stat().st_size > 0:
            return cand
    return None


_DIGEST_CACHE: dict[tuple[str, int, int], str] = {}


def _get_file_size_and_sha256(path: Path) -> tuple[int, str]:
    st = path.stat()
    key = (str(path.resolve()), int(st.st_mtime_ns), int(st.st_size))
    cached = _DIGEST_CACHE.get(key)
    if cached is not None:
        return int(st.st_size), cached
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    digest = h.hexdigest()
    if len(_DIGEST_CACHE) > 32:
        _DIGEST_CACHE.clear()
    _DIGEST_CACHE[key] = digest
    return int(st.st_size), digest


def _has_pending_vps_update(
    staged_releases: list[str],
    vps_state: dict[str, Any],
    latest_ver: str,
    backend_ver: str,
) -> bool:
    if latest_ver != backend_ver:
        return True
    if not staged_releases:
        return False
    state_label = str(vps_state.get("state") or vps_state.get("status") or "idle").strip().lower()
    if state_label != "succeeded":
        return True
    newest_name = staged_releases[0]
    last_target = str(vps_state.get("target_ref") or "").strip()
    last_msg = str(vps_state.get("message") or "")
    if last_target == newest_name or f"'{newest_name}'" in last_msg:
        return False
    updated_raw = str(vps_state.get("updated_at") or "").strip()
    if updated_raw:
        try:
            dep_ts = datetime.fromisoformat(updated_raw.replace("Z", "+00:00")).timestamp()
            newest_path = Path(_get_local_releases_dir()) / "staged" / newest_name
            if newest_path.exists() and newest_path.stat().st_mtime <= dep_ts + 10.0:
                return False
        except Exception:
            pass
    return True


def _resolve_release_metadata(db: Session) -> dict[str, Any]:
    meta = dict(_read_bundled_manifest())
    staged_meta = _read_active_staged_manifest()
    if staged_meta:
        for k, v in staged_meta.items():
            if v is not None and v != "":
                meta[k] = v

    db_meta = _read_db_release_config(db)
    if db_meta:
        for k, v in db_meta.items():
            if v is not None and v != "":
                meta[k] = v

    if os.getenv("APP_LATEST_VERSION"):
        meta["latest_version"] = os.getenv("APP_LATEST_VERSION", "").strip().lstrip("vV")
    if os.getenv("APP_LATEST_BUILD"):
        try:
            meta["build_number"] = int(os.getenv("APP_LATEST_BUILD", "0"))
        except ValueError:
            pass
    if os.getenv("APP_APK_URL"):
        meta["apk_url"] = os.getenv("APP_APK_URL", "").strip()
    if os.getenv("APP_RELEASE_NOTES"):
        meta["release_notes"] = os.getenv("APP_RELEASE_NOTES", "").strip()
    if os.getenv("APP_UPDATE_MANDATORY"):
        meta["mandatory"] = os.getenv("APP_UPDATE_MANDATORY", "").strip().lower() in ("1", "true", "yes")

    meta.setdefault("tag", f"v{meta.get('latest_version', '1.0.8')}")
    meta.setdefault("repo_releases_url", DEFAULT_RELEASES_URL)
    meta.setdefault("update_source", "hostinger_local")
    meta.setdefault("mandatory", False)
    return meta


def _external_base_url(request: Request) -> str:
    proto = request.headers.get("x-forwarded-proto") or request.url.scheme or "https"
    host = request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc
    return f"{proto}://{host}".rstrip("/")


@router.get("/version")
def get_latest_app_version(request: Request, db: Session = Depends(database.get_db)):
    """Returns latest Hostinger-hosted release metadata for Android, Windows, Web, and Backend status checks."""
    manifest = _read_bundled_manifest()
    meta = _resolve_release_metadata(db)
    direct_url = (meta.get("apk_url") or "").strip()
    local_apk = _resolve_local_apk_path(meta)
    has_apk = bool(local_apk or direct_url)
    base_ext = _external_base_url(request)
    proxy_url = f"{base_ext}/app/download-apk" if has_apk else ""

    apk_size_bytes: Optional[int] = int(meta["apk_size_bytes"]) if meta.get("apk_size_bytes") else None
    apk_sha256: str = str(meta.get("apk_sha256") or "").strip().lower()
    if local_apk:
        apk_size_bytes, apk_sha256 = _get_file_size_and_sha256(local_apk)

    local_win = _resolve_local_windows_path(meta)
    direct_win_url = (meta.get("windows_url") or "").strip()
    has_win = bool(local_win or direct_win_url)
    win_url = f"{base_ext}/app/download-windows" if has_win else ""
    win_size_bytes: Optional[int] = int(meta["windows_size_bytes"]) if meta.get("windows_size_bytes") else None
    win_sha256: str = str(meta.get("windows_sha256") or "").strip().lower()
    if local_win:
        win_size_bytes, win_sha256 = _get_file_size_and_sha256(local_win)

    script_path = _get_vps_updater_script_path()
    vps_state = _read_vps_state_snapshot(db)
    staged = _list_staged_releases()
    latest_ver = str(meta.get("latest_version") or "1.0.8").lstrip("vV")
    latest_build = int(meta.get("build_number") or 1)
    min_supported_build = int(meta.get("min_supported_build") or 1)

    return {
        "latest_version": latest_ver,
        "build_number": latest_build,
        "min_supported_build": min_supported_build,
        "tag": str(meta.get("tag") or f"v{latest_ver}"),
        "release_notes": str(meta.get("release_notes") or ""),
        "mandatory": bool(meta.get("mandatory", False)),
        "apk_url": proxy_url or direct_url,
        "direct_apk_url": direct_url,
        "apk_size_bytes": apk_size_bytes,
        "apk_sha256": apk_sha256,
        "windows_url": win_url or direct_win_url,
        "windows_version": str(meta.get("windows_version") or (latest_ver if has_win else "")).lstrip("vV"),
        "windows_build_number": int(meta.get("windows_build_number") or (latest_build if has_win else 0)),
        "windows_size_bytes": win_size_bytes,
        "windows_sha256": win_sha256,
        "local_windows_available": local_win is not None,
        "repo_releases_url": str(meta.get("repo_releases_url") or DEFAULT_RELEASES_URL),
        "update_source": "hostinger_local",
        "local_apk_available": local_apk is not None,
        "staged_releases": staged,
        "backend_version": str(manifest.get("latest_version") or "1.0.8").lstrip("vV"),
        "web_version": _read_deployed_web_version() or str(manifest.get("latest_version") or "1.0.8").lstrip("vV"),
        "android_version": latest_ver,
        "vps_updater_configured": bool(script_path and Path(script_path).exists()),
        "last_updated_at": vps_state.get("updated_at"),
        "affected_components": ["FastAPI Backend", "Flutter Web (Hostinger)", "Android APK (Hostinger)"],
    }


@router.put("/version")
def update_published_app_version(
    payload: dict = Body(...),
    current_user: models.User = Depends(_require_global_superadmin),
    db: Session = Depends(database.get_db),
):
    """Allows Global SuperAdmin to update app release version / APK URL in DB."""

    existing = (
        db.query(models.AppConfiguration)
        .filter(
            models.AppConfiguration.category == "SYSTEM_APP_RELEASE",
            models.AppConfiguration.name == "android",
        )
        .order_by(models.AppConfiguration.id.desc())
        .first()
    )
    current_data = _resolve_release_metadata(db)
    new_meta = {
        "latest_version": str(payload.get("latest_version") or current_data.get("latest_version") or "1.0.8").lstrip("vV"),
        "build_number": int(payload.get("build_number") or current_data.get("build_number") or 1),
        "tag": str(payload.get("tag") or f"v{str(payload.get('latest_version') or current_data.get('latest_version') or '1.0.8').lstrip('vV')}"),
        "release_notes": str(payload.get("release_notes") if payload.get("release_notes") is not None else current_data.get("release_notes") or ""),
        "apk_url": str(payload.get("apk_url") if payload.get("apk_url") is not None else current_data.get("apk_url") or "").strip(),
        "repo_releases_url": str(payload.get("repo_releases_url") or current_data.get("repo_releases_url") or DEFAULT_RELEASES_URL).strip(),
        "mandatory": bool(payload.get("mandatory", current_data.get("mandatory", False))),
    }
    encoded = json.dumps(new_meta)
    if existing:
        existing.description = encoded
        existing.status = "Active"
    else:
        db.add(
            models.AppConfiguration(
                category="SYSTEM_APP_RELEASE",
                name="android",
                scope="global",
                description=encoded,
                status="Active",
            )
        )
    db.commit()
    try:
        from services.inapp_notification_service import InAppNotificationService
        InAppNotificationService.emit_app_update_notification(
            db,
            version=new_meta["latest_version"],
            build_number=new_meta["build_number"],
            release_notes=new_meta["release_notes"],
            actor=current_user,
            commit=True,
        )
    except Exception:
        pass
    return {"status": "updated", **new_meta}


@router.get("/download-apk")
def download_latest_apk(db: Session = Depends(database.get_db)):
    """
    Serves the Hostinger-staged Android APK directly from local VPS storage,
    or streams an explicitly configured direct APK URL without depending on GitHub or Render.
    """
    meta = _resolve_release_metadata(db)
    tag = str(meta.get("tag") or "latest")
    filename = f'SSMS_Account_Manager_{tag}.apk'

    local_apk = _resolve_local_apk_path(meta)
    if local_apk:
        size_bytes, sha_hex = _get_file_size_and_sha256(local_apk)
        return FileResponse(
            path=str(local_apk),
            media_type="application/vnd.android.package-archive",
            filename=filename,
            headers={
                "X-Checksum-SHA256": sha_hex,
                "Content-Length": str(size_bytes),
                "Cache-Control": "no-store",
            },
        )

    direct_url = (meta.get("apk_url") or "").strip()
    if not direct_url:
        raise HTTPException(
            status_code=404,
            detail="No APK package is staged on Hostinger VPS yet.",
        )

    req = urllib.request.Request(direct_url, headers={"User-Agent": "SSMS-Account-Manager-Updater/1.0"})
    try:
        upstream = urllib.request.urlopen(req, timeout=30)
    except urllib.error.HTTPError as he:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Upstream APK download failed (HTTP {he.code}).",
        )
    except Exception as exc:
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=f"Failed to fetch APK: {exc}")

    content_type = (upstream.headers.get("Content-Type") or "").lower()
    if "text/html" in content_type:
        upstream.close()
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Download URL returned an HTML page instead of an APK file.",
        )

    content_len = upstream.headers.get("Content-Length")
    resp_headers = {"Content-Disposition": f'attachment; filename="{filename}"'}
    if content_len:
        resp_headers["Content-Length"] = content_len

    def _iter_chunks():
        try:
            while True:
                chunk = upstream.read(65536)
                if not chunk:
                    break
                yield chunk
        finally:
            try:
                upstream.close()
            except Exception:
                pass

    return StreamingResponse(
        _iter_chunks(),
        media_type="application/vnd.android.package-archive",
        headers=resp_headers,
    )


@router.get("/download-windows")
def download_latest_windows_package(db: Session = Depends(database.get_db)):
    """Serves a Hostinger-staged Windows desktop package directly when available."""
    meta = _resolve_release_metadata(db)
    local_win = _resolve_local_windows_path(meta)
    if local_win:
        size_bytes, sha_hex = _get_file_size_and_sha256(local_win)
        ext = local_win.suffix.lower()
        media_type = "application/zip" if ext == ".zip" else "application/octet-stream"
        return FileResponse(
            path=str(local_win),
            media_type=media_type,
            filename=local_win.name,
            headers={
                "X-Checksum-SHA256": sha_hex,
                "Content-Length": str(size_bytes),
                "Cache-Control": "no-store",
            },
        )
    direct_win_url = (meta.get("windows_url") or "").strip()
    if not direct_win_url:
        raise HTTPException(
            status_code=404,
            detail="No Windows update package is staged on Hostinger VPS.",
        )
    req = urllib.request.Request(direct_win_url, headers={"User-Agent": "SSMS-Account-Manager-Updater/1.0"})
    try:
        upstream = urllib.request.urlopen(req, timeout=30)
    except Exception as exc:
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=f"Failed to fetch Windows update: {exc}")
    resp_headers = {"Content-Disposition": f'attachment; filename="SSMS_Account_Manager_Windows_Setup.exe"'}
    if upstream.headers.get("Content-Length"):
        resp_headers["Content-Length"] = upstream.headers["Content-Length"]

    def _iter_win():
        try:
            while True:
                chunk = upstream.read(65536)
                if not chunk:
                    break
                yield chunk
        finally:
            try:
                upstream.close()
            except Exception:
                pass

    return StreamingResponse(_iter_win(), media_type="application/octet-stream", headers=resp_headers)


# ─────────────────────────────────────────────────────────────────────────────
# Hostinger VPS Safe Update & Rollback Endpoints (Strict Global SuperAdmin)
# ─────────────────────────────────────────────────────────────────────────────

def _get_vps_updater_script_path() -> str:
    return (os.getenv("SSMS_VPS_UPDATER_SCRIPT") or DEFAULT_VPS_SCRIPT).strip()


def _get_vps_status_file_path() -> str:
    return (os.getenv("SSMS_VPS_STATUS_FILE") or DEFAULT_VPS_STATUS_FILE).strip()


def _get_web_deploy_dir() -> str:
    return (os.getenv("SSMS_WEB_DEPLOY_DIR") or DEFAULT_WEB_DEPLOY_DIR).strip()


def _get_vps_backup_root() -> str:
    return (os.getenv("SSMS_BACKUP_ROOT") or "/opt/ssms/backups/releases").strip()


def _get_rate_limit_seconds() -> float:
    try:
        return max(0.0, float(os.getenv("SSMS_VPS_UPDATE_COOLDOWN_SEC", "20")))
    except Exception:
        return 20.0


def _sanitize_deploy_message(raw: str) -> str:
    if not raw:
        return ""
    cleaned = re.sub(r"://[^:@/\s]+:[^@/\s]+@", "://***:***@", raw)
    cleaned = re.sub(r"(?i)(password|secret_key|token|authorization)\s*[=:]\s*\S+", r"\1=***", cleaned)
    return cleaned.strip()[:1200]


def _read_local_git_commit() -> Optional[str]:
    repo_root = Path(__file__).resolve().parent.parent.parent
    if not (repo_root / ".git").exists():
        return None
    try:
        res = subprocess.run(
            ["git", "-C", str(repo_root), "rev-parse", "--short", "HEAD"],
            capture_output=True,
            text=True,
            timeout=5,
            shell=False,
        )
        if res.returncode == 0:
            return res.stdout.strip()
    except Exception:
        pass
    return None


def _read_deployed_web_version() -> Optional[str]:
    candidates = [
        Path(_get_web_deploy_dir()) / "version.json",
        Path(__file__).resolve().parent.parent.parent / "frontend" / "build" / "web" / "version.json",
    ]
    for path in candidates:
        if path.is_file():
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
                if isinstance(data, dict) and data.get("version"):
                    ver = str(data["version"]).strip().lstrip("vV")
                    bn = data.get("build_number")
                    return f"{ver}+{bn}" if bn else ver
            except Exception:
                pass
    return None


def _list_vps_snapshots() -> list[str]:
    root = Path(_get_vps_backup_root())
    if not root.is_dir():
        return []
    try:
        dirs = [d.name for d in root.iterdir() if d.is_dir() and d.name != "latest"]
        return sorted(dirs, reverse=True)[:10]
    except Exception:
        return []


def _read_vps_state_snapshot(db: Session) -> dict[str, Any]:
    state = dict(_VPS_STATE_MEM)
    status_path = Path(_get_vps_status_file_path())
    if status_path.is_file():
        try:
            file_data = json.loads(status_path.read_text(encoding="utf-8"))
            if isinstance(file_data, dict):
                state.update(file_data)
        except Exception:
            pass

    row = (
        db.query(models.AppConfiguration)
        .filter(
            models.AppConfiguration.category == "SYSTEM_VPS_DEPLOY_STATE",
            models.AppConfiguration.name == "vps",
        )
        .order_by(models.AppConfiguration.id.desc())
        .first()
    )
    if row and row.description:
        try:
            db_data = json.loads(row.description)
            if isinstance(db_data, dict):
                for k, v in db_data.items():
                    if k not in state or state[k] is None:
                        state[k] = v
                if not state.get("state") and db_data.get("status"):
                    state["state"] = db_data["status"]
        except Exception:
            pass
    return state


def _save_vps_state_and_audit(
    db: Session,
    *,
    user_id: Optional[int],
    action: str,
    status_label: str,
    message: str,
    target_ref: Optional[str] = None,
    snapshot_id: Optional[str] = None,
    deployed_commit: Optional[str] = None,
    rollback_verified: Optional[bool] = None,
) -> None:
    now_iso = datetime.now(timezone.utc).isoformat()
    clean_msg = _sanitize_deploy_message(message)
    payload = {
        "status": status_label,
        "state": status_label,
        "in_progress": status_label == "in_progress",
        "last_action": action,
        "target_ref": target_ref,
        "snapshot_id": snapshot_id,
        "deployed_commit": deployed_commit,
        "rollback_verified": rollback_verified,
        "message": clean_msg,
        "updated_at": now_iso,
        "updated_by": user_id,
    }
    _VPS_STATE_MEM.update(payload)

    encoded = json.dumps(payload)
    row = (
        db.query(models.AppConfiguration)
        .filter(
            models.AppConfiguration.category == "SYSTEM_VPS_DEPLOY_STATE",
            models.AppConfiguration.name == "vps",
        )
        .order_by(models.AppConfiguration.id.desc())
        .first()
    )
    if row:
        row.description = encoded
        row.status = "Active"
    else:
        db.add(
            models.AppConfiguration(
                category="SYSTEM_VPS_DEPLOY_STATE",
                name="vps",
                scope="global",
                description=encoded,
                status="Active",
            )
        )

    db.add(
        models.AuditLog(
            user_id=user_id,
            action=action,
            entity_type="VPSDeployment",
            entity_id=str(snapshot_id or target_ref or "vps"),
            details=clean_msg or f"{action} ({status_label})",
        )
    )
    db.commit()


def _invoke_vps_updater_script(action: str, arg: Optional[str] = None) -> dict[str, Any]:
    script_path = _get_vps_updater_script_path()
    if not script_path or not Path(script_path).exists():
        raise FileNotFoundError(
            "Hostinger VPS updater script is not installed on this host. "
            "Install deploy/vps/ssms_safe_update.sh to /usr/local/sbin/ssms-safe-update first."
        )

    cmd: list[str] = [script_path, action]
    if arg:
        cmd.append(arg)

    if os.name != "nt" and hasattr(os, "geteuid") and os.geteuid() != 0:
        if os.getenv("SSMS_VPS_UPDATER_NO_SUDO", "").strip() != "1":
            cmd = ["sudo", "-n", *cmd]

    proc = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        timeout=900,
        check=False,
        shell=False,
    )
    stdout = _sanitize_deploy_message(proc.stdout or "")
    stderr = _sanitize_deploy_message(proc.stderr or "")
    parsed: dict[str, Any] = {}
    for line in reversed((proc.stdout or "").splitlines()):
        line_s = line.strip()
        if line_s.startswith("{") and line_s.endswith("}"):
            try:
                cand = json.loads(line_s)
                if isinstance(cand, dict):
                    parsed = cand
                    break
            except Exception:
                pass

    return {
        "returncode": proc.returncode,
        "parsed": parsed,
        "message": parsed.get("message") or stderr or stdout or f"Updater exited with code {proc.returncode}.",
        "state": parsed.get("state") or ("succeeded" if proc.returncode == 0 else "failed"),
        "snapshot_id": parsed.get("snapshot_id"),
        "deployed_commit": parsed.get("deployed_commit"),
        "rollback_verified": parsed.get("rollback_verified"),
    }


def _run_vps_job_worker(
    action: str,
    ref_or_snap: str,
    user_id: Optional[int],
    db_session: Optional[Session] = None,
) -> None:
    owns_db = db_session is None
    db = db_session or database.SessionLocal()
    try:
        res = _invoke_vps_updater_script(action, ref_or_snap)
        rc = res["returncode"]
        state = res["state"]
        if rc == 0:
            audit_action = "VPS_ROLLBACK_SUCCEEDED" if action == "rollback" else "VPS_UPDATE_DEPLOYED"
            _save_vps_state_and_audit(
                db,
                user_id=user_id,
                action=audit_action,
                status_label=state,
                message=res["message"],
                target_ref=ref_or_snap if action == "deploy" else None,
                snapshot_id=res.get("snapshot_id") or (ref_or_snap if action == "rollback" else None),
                deployed_commit=res.get("deployed_commit"),
                rollback_verified=res.get("rollback_verified"),
            )
        else:
            audit_action = (
                "VPS_ROLLBACK_FAILED"
                if action == "rollback"
                else ("VPS_UPDATE_FAILED_ROLLED_BACK" if res.get("rollback_verified") else "VPS_UPDATE_FAILED")
            )
            _save_vps_state_and_audit(
                db,
                user_id=user_id,
                action=audit_action,
                status_label=state,
                message=res["message"],
                target_ref=ref_or_snap if action == "deploy" else None,
                snapshot_id=res.get("snapshot_id"),
                deployed_commit=res.get("deployed_commit"),
                rollback_verified=res.get("rollback_verified"),
            )
            if action == "deploy" and state == "succeeded":
                try:
                    from services.inapp_notification_service import InAppNotificationService
                    meta = _resolve_release_metadata(db)
                    InAppNotificationService.emit_app_update_notification(
                        db,
                        version=str(meta.get("latest_version") or "1.0.22").lstrip("vV"),
                        build_number=int(meta.get("build_number") or 1),
                        release_notes=str(meta.get("release_notes") or ""),
                        commit=True,
                    )
                except Exception:
                    pass
    except Exception as exc:
        _save_vps_state_and_audit(
            db,
            user_id=user_id,
            action="VPS_ROLLBACK_FAILED" if action == "rollback" else "VPS_UPDATE_FAILED",
            status_label="failed",
            message=str(exc),
            target_ref=ref_or_snap if action == "deploy" else None,
            rollback_verified=False if action == "rollback" else None,
        )
    finally:
        if owns_db:
            try:
                db.close()
            except Exception:
                pass
        if _DEPLOY_LOCK.locked():
            _DEPLOY_LOCK.release()


@router.get("/vps-status")
def get_vps_update_status(
    current_user: models.User = Depends(_require_global_superadmin),
    db: Session = Depends(database.get_db),
):
    """Returns Hostinger-local backend/web/android version and rollback state for verified Global SuperAdmin."""
    manifest = _read_bundled_manifest()
    meta = _resolve_release_metadata(db)
    local_commit = _read_local_git_commit()
    snapshots = _list_vps_snapshots()
    staged_releases = _list_staged_releases()
    vps_state = _read_vps_state_snapshot(db)
    script_path = _get_vps_updater_script_path()
    script_ready = bool(script_path and Path(script_path).exists())
    local_apk = _resolve_local_apk_path(meta)

    latest_ver = str(meta.get("latest_version") or "1.0.8").lstrip("vV")
    backend_ver = str(manifest.get("latest_version") or latest_ver).lstrip("vV")
    web_ver = _read_deployed_web_version() or backend_ver
    apk_size_bytes, apk_sha256 = _get_file_size_and_sha256(local_apk) if local_apk else (None, "")
    local_win = _resolve_local_windows_path(meta)
    pending_update = _has_pending_vps_update(staged_releases, vps_state, latest_ver, backend_ver)

    return {
        "authorized": True,
        "update_source": "hostinger_local",
        "installed_version": backend_ver,
        "latest_version": latest_ver,
        "backend_version": backend_ver,
        "web_version": web_ver,
        "android_version": latest_ver,
        "build_number": int(meta.get("build_number") or 1),
        "tag": str(meta.get("tag") or f"v{latest_ver}"),
        "release_notes": str(meta.get("release_notes") or ""),
        "current_commit": local_commit,
        "local_apk_available": local_apk is not None,
        "apk_size_bytes": apk_size_bytes,
        "apk_sha256": apk_sha256,
        "local_windows_available": local_win is not None,
        "staged_releases": staged_releases,
        "update_available": pending_update,
        "affected_components": ["FastAPI Backend", "Flutter Web (am.veininfotech.com)", "Dependencies"],
        "vps_updater_configured": script_ready,
        "is_deploying": _DEPLOY_LOCK.locked() or bool(vps_state.get("in_progress")),
        "deployment_status": vps_state.get("state") or vps_state.get("status") or "idle",
        "last_message": vps_state.get("message") or "",
        "last_updated_at": vps_state.get("updated_at"),
        "backup_available": bool(snapshots or vps_state.get("snapshot_id")),
        "rollback_available": bool(snapshots or vps_state.get("rollback_available")),
        "rollback_verified": vps_state.get("rollback_verified"),
        "latest_snapshot_id": (snapshots[0] if snapshots else vps_state.get("snapshot_id")),
        "snapshots": snapshots,
    }


@router.get("/vps-history")
def get_vps_update_history(
    limit: int = 20,
    current_user: models.User = Depends(_require_global_superadmin),
    db: Session = Depends(database.get_db),
):
    """Returns audit history of VPS deployments and rollbacks for verified Global SuperAdmin."""
    safe_limit = min(max(int(limit or 20), 1), 100)
    rows = (
        db.query(models.AuditLog)
        .filter(models.AuditLog.entity_type == "VPSDeployment")
        .order_by(models.AuditLog.id.desc())
        .limit(safe_limit)
        .all()
    )
    return [
        {
            "id": r.id,
            "action": r.action,
            "entity_id": r.entity_id,
            "details": _sanitize_deploy_message(r.details or ""),
            "user_id": r.user_id,
            "timestamp": r.created_at.isoformat() if r.created_at else None,
        }
        for r in rows
    ]


@router.post("/vps-update")
def trigger_vps_update(
    payload: dict = Body(default={}),
    current_user: models.User = Depends(_require_global_superadmin),
    db: Session = Depends(database.get_db),
):
    """
    Triggers an authenticated, locked, root-scripted Hostinger-local deployment
    ('local'/'current' rebuild or validated staged release bundle under /opt/ssms/releases/staged).
    """
    global _LAST_DEPLOY_REQUEST_TS

    target_ref = str(payload.get("target_ref") or "local").strip()
    if not _VALID_REF_RE.match(target_ref) or ".." in target_ref:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid release identifier. Allowed: 'local', 'current', or staged release bundle ID.",
        )

    if any(k in payload for k in ("repo_url", "command", "script", "shell")):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Arbitrary repository URLs or custom shell commands are strictly forbidden.",
        )

    if target_ref not in ("local", "current"):
        staged_base = Path(_get_local_releases_dir()) / "staged"
        staged_item = staged_base / target_ref
        if not staged_item.exists():
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Staged Hostinger release '{target_ref}' was not found under {staged_base}.",
            )

    now = time.time()
    cooldown = _get_rate_limit_seconds()
    if cooldown > 0 and _LAST_DEPLOY_REQUEST_TS > 0 and (now - _LAST_DEPLOY_REQUEST_TS) < cooldown:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=f"Please wait {int(cooldown)}s between VPS update requests.",
        )

    script_path = _get_vps_updater_script_path()
    if not script_path or not Path(script_path).exists():
        raise HTTPException(
            status_code=status.HTTP_501_NOT_IMPLEMENTED,
            detail="VPS safe updater script is not installed on this server yet.",
        )

    if not _DEPLOY_LOCK.acquire(blocking=False):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A VPS deployment or rollback is already in progress.",
        )

    _LAST_DEPLOY_REQUEST_TS = now
    synchronous = bool(payload.get("synchronous", False))

    try:
        _save_vps_state_and_audit(
            db,
            user_id=getattr(current_user, "id", None),
            action="VPS_UPDATE_STARTED",
            status_label="in_progress",
            message=f"Queued Hostinger-local VPS deployment for '{target_ref}'.",
            target_ref=target_ref,
        )
    except Exception:
        _DEPLOY_LOCK.release()
        raise

    if synchronous:
        _run_vps_job_worker("deploy", target_ref, getattr(current_user, "id", None), db_session=db)
        state = _read_vps_state_snapshot(db)
        if state.get("status") not in ("succeeded",):
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=state.get("message") or "VPS deployment failed.",
            )
        return {"started": False, "completed": True, **state}

    t = threading.Thread(
        target=_run_vps_job_worker,
        args=("deploy", target_ref, getattr(current_user, "id", None)),
        daemon=True,
    )
    t.start()
    return {
        "started": True,
        "status": "in_progress",
        "target_ref": target_ref,
        "message": f"VPS update started safely for '{target_ref}'. Poll /app/vps-status for progress.",
    }


@router.post("/vps-rollback")
def trigger_vps_rollback(
    payload: dict = Body(default={}),
    current_user: models.User = Depends(_require_global_superadmin),
    db: Session = Depends(database.get_db),
):
    """Triggers an authenticated rollback to a verified previous VPS release snapshot."""
    snapshot_id = str(payload.get("snapshot_id") or "latest").strip()
    if not _VALID_SNAPSHOT_RE.match(snapshot_id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid snapshot identifier.",
        )

    script_path = _get_vps_updater_script_path()
    if not script_path or not Path(script_path).exists():
        raise HTTPException(
            status_code=status.HTTP_501_NOT_IMPLEMENTED,
            detail="VPS safe updater script is not installed on this server yet.",
        )

    if not _DEPLOY_LOCK.acquire(blocking=False):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A VPS deployment or rollback is already in progress.",
        )

    synchronous = bool(payload.get("synchronous", False))
    try:
        _save_vps_state_and_audit(
            db,
            user_id=getattr(current_user, "id", None),
            action="VPS_ROLLBACK_STARTED",
            status_label="in_progress",
            message=f"Queued VPS rollback to snapshot '{snapshot_id}'.",
            snapshot_id=snapshot_id,
        )
    except Exception:
        _DEPLOY_LOCK.release()
        raise

    if synchronous:
        _run_vps_job_worker("rollback", snapshot_id, getattr(current_user, "id", None), db_session=db)
        state = _read_vps_state_snapshot(db)
        if state.get("status") not in ("rolled_back", "succeeded"):
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=state.get("message") or "VPS rollback failed.",
            )
        return {"started": False, "completed": True, **state}

    t = threading.Thread(
        target=_run_vps_job_worker,
        args=("rollback", snapshot_id, getattr(current_user, "id", None)),
        daemon=True,
    )
    t.start()
    return {
        "started": True,
        "status": "in_progress",
        "snapshot_id": snapshot_id,
        "message": f"VPS rollback to '{snapshot_id}' started. Poll /app/vps-status for result.",
    }
