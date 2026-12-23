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
from fastapi.responses import StreamingResponse
from sqlalchemy.orm import Session

import auth
import database
import models

router = APIRouter(prefix="/app", tags=["app-updates"])

MANIFEST_PATH = Path(__file__).resolve().parent.parent / "app_release_manifest.json"
DEFAULT_REPO = os.getenv("GITHUB_REPO", "ss-coir-mill/Coir_mill")
DEFAULT_RELEASES_URL = f"https://github.com/{DEFAULT_REPO}/releases"
DEFAULT_VPS_SCRIPT = "/usr/local/sbin/ssms-safe-update"
DEFAULT_VPS_STATUS_FILE = "/var/lib/ssms/updater_status.json"
DEFAULT_WEB_DEPLOY_DIR = "/var/www/ssms-frontend-20261223"

_GITHUB_CACHE: dict[str, Any] = {"ts": 0.0, "data": None}
_GITHUB_MAIN_CACHE: dict[str, Any] = {"ts": 0.0, "data": None}
_GITHUB_CACHE_TTL_SEC = 300.0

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

_VALID_REF_RE = re.compile(r"^(main|v\d+\.\d+\.\d+(?:[-+][A-Za-z0-9._-]+)?|[0-9a-f]{7,40})$")
_VALID_SNAPSHOT_RE = re.compile(r"^(latest|[A-Za-z0-9._-]{3,64})$")
_VALID_REPO_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")


def _get_trusted_repo() -> str:
    repo = (os.getenv("GITHUB_REPO", DEFAULT_REPO) or DEFAULT_REPO).strip()
    if not _VALID_REPO_RE.match(repo):
        return "ss-coir-mill/Coir_mill"
    return repo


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


def _fetch_github_latest_release(target_tag: Optional[str] = None) -> Optional[dict[str, Any]]:
    token = (os.getenv("GITHUB_TOKEN") or "").strip()
    now = time.time()
    cache_tag = _GITHUB_CACHE.get("tag")
    if (
        _GITHUB_CACHE["data"] is not None
        and (now - _GITHUB_CACHE["ts"]) < _GITHUB_CACHE_TTL_SEC
        and (not target_tag or cache_tag == target_tag)
    ):
        return _GITHUB_CACHE["data"]

    repo = os.getenv("GITHUB_REPO", DEFAULT_REPO).strip()
    endpoints = []
    if target_tag:
        endpoints.append(f"https://api.github.com/repos/{repo}/releases/tags/{target_tag}")
    endpoints.append(f"https://api.github.com/repos/{repo}/releases/latest")
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "SSMS-Account-Manager-Updater/1.0",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"

    for api_url in endpoints:
        req = urllib.request.Request(api_url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=8) as resp:
                if resp.status == 200:
                    data = json.loads(resp.read().decode("utf-8"))
                    assets = data.get("assets") or []
                    apk_asset = next(
                        (a for a in assets if str(a.get("name", "")).lower().endswith(".apk")),
                        None,
                    )
                    tag = str(data.get("tag_name") or "").strip()
                    ver = tag.lstrip("vV") or "1.0.8"
                    resolved = {
                        "latest_version": ver,
                        "tag": tag or f"v{ver}",
                        "release_notes": str(data.get("body") or "").strip(),
                        "github_asset_api_url": apk_asset.get("url") if apk_asset else None,
                        "browser_download_url": apk_asset.get("browser_download_url") if apk_asset else None,
                        "html_url": data.get("html_url") or DEFAULT_RELEASES_URL,
                    }
                    _GITHUB_CACHE["ts"] = now
                    _GITHUB_CACHE["tag"] = target_tag or resolved["tag"]
                    _GITHUB_CACHE["data"] = resolved
                    return resolved
        except Exception:
            continue
    return None


def _resolve_release_metadata(db: Session) -> dict[str, Any]:
    meta = dict(_read_bundled_manifest())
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

    gh_meta = _fetch_github_latest_release(meta.get("tag"))
    if gh_meta:
        if not db_meta and not os.getenv("APP_LATEST_VERSION"):
            meta["latest_version"] = gh_meta["latest_version"]
            meta["tag"] = gh_meta["tag"]
        if gh_meta.get("release_notes") and not meta.get("release_notes"):
            meta["release_notes"] = gh_meta["release_notes"]
        if gh_meta.get("github_asset_api_url"):
            meta["github_asset_api_url"] = gh_meta["github_asset_api_url"]
        if gh_meta.get("browser_download_url"):
            meta["apk_url"] = gh_meta["browser_download_url"]
        if gh_meta.get("html_url"):
            meta["repo_releases_url"] = gh_meta["html_url"]

    meta.setdefault("tag", f"v{meta.get('latest_version', '1.0.8')}")
    meta.setdefault("repo_releases_url", DEFAULT_RELEASES_URL)
    meta.setdefault("mandatory", False)
    return meta


def _external_base_url(request: Request) -> str:
    proto = request.headers.get("x-forwarded-proto") or request.url.scheme or "https"
    host = request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc
    return f"{proto}://{host}".rstrip("/")


def _fetch_github_main_info() -> Optional[dict[str, Any]]:
    now = time.time()
    if _GITHUB_MAIN_CACHE["data"] is not None and (now - _GITHUB_MAIN_CACHE["ts"]) < _GITHUB_CACHE_TTL_SEC:
        return _GITHUB_MAIN_CACHE["data"]

    repo = _get_trusted_repo()
    token = (os.getenv("GITHUB_TOKEN") or "").strip()
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "SSMS-Account-Manager-Updater/1.0",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"

    req = urllib.request.Request(f"https://api.github.com/repos/{repo}/commits/main", headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            if resp.status == 200:
                payload = json.loads(resp.read().decode("utf-8"))
                commit_obj = payload.get("commit") or {}
                author_obj = commit_obj.get("author") or {}
                info = {
                    "sha": str(payload.get("sha") or "")[:40],
                    "short_sha": str(payload.get("sha") or "")[:7],
                    "message": str(commit_obj.get("message") or "").splitlines()[0] if commit_obj.get("message") else "",
                    "committed_at": author_obj.get("date"),
                }
                _GITHUB_MAIN_CACHE["ts"] = now
                _GITHUB_MAIN_CACHE["data"] = info
                return info
    except Exception:
        pass
    return None


@router.get("/version")
def get_latest_app_version(request: Request, db: Session = Depends(database.get_db)):
    """Returns latest published release metadata for Android and VPS Web/Backend status checks."""
    manifest = _read_bundled_manifest()
    meta = _resolve_release_metadata(db)
    direct_url = (meta.get("apk_url") or "").strip()
    gh_asset_url = (meta.get("github_asset_api_url") or "").strip()
    proxy_url = f"{_external_base_url(request)}/app/download-apk" if (direct_url or gh_asset_url) else ""
    script_path = _get_vps_updater_script_path()
    vps_state = _read_vps_state_snapshot(db)

    return {
        "latest_version": str(meta.get("latest_version") or "1.0.8").lstrip("vV"),
        "build_number": int(meta.get("build_number") or 1),
        "tag": str(meta.get("tag") or "v1.0.8"),
        "release_notes": str(meta.get("release_notes") or ""),
        "mandatory": bool(meta.get("mandatory", False)),
        "apk_url": proxy_url or direct_url,
        "direct_apk_url": direct_url,
        "repo_releases_url": str(meta.get("repo_releases_url") or DEFAULT_RELEASES_URL),
        "backend_version": str(manifest.get("latest_version") or "1.0.8").lstrip("vV"),
        "web_version": _read_deployed_web_version() or str(manifest.get("latest_version") or "1.0.8").lstrip("vV"),
        "android_version": str(meta.get("latest_version") or "1.0.8").lstrip("vV"),
        "vps_updater_configured": bool(script_path and Path(script_path).exists()),
        "last_updated_at": vps_state.get("updated_at"),
        "affected_components": ["FastAPI Backend", "Flutter Web", "Android APK Metadata"],
    }


@router.put("/version")
def update_published_app_version(
    payload: dict = Body(...),
    current_user: models.User = Depends(_require_global_superadmin),
    db: Session = Depends(database.get_db),
):
    """Allows Global SuperAdmin to update app release version / direct APK URL in DB."""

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
    _GITHUB_CACHE["ts"] = 0.0
    return {"status": "updated", **new_meta}


@router.get("/download-apk")
def download_latest_apk(db: Session = Depends(database.get_db)):
    """
    Streams the configured APK release asset to the Android app so private GitHub assets
    (when GITHUB_TOKEN is set on server) or direct APK links install seamlessly in-app.
    """
    meta = _resolve_release_metadata(db)
    token = (os.getenv("GITHUB_TOKEN") or "").strip()
    gh_asset_url = (meta.get("github_asset_api_url") or "").strip()
    direct_url = (meta.get("apk_url") or "").strip()

    target_url = gh_asset_url if (token and gh_asset_url) else direct_url
    if not target_url:
        raise HTTPException(status_code=404, detail="No APK download URL is configured on the server.")

    headers = {"User-Agent": "SSMS-Account-Manager-Updater/1.0"}
    if token and "github.com" in target_url:
        headers["Authorization"] = f"Bearer {token}"
        if "api.github.com" in target_url:
            headers["Accept"] = "application/octet-stream"

    req = urllib.request.Request(target_url, headers=headers)
    try:
        upstream = urllib.request.urlopen(req, timeout=30)
    except urllib.error.HTTPError as he:
        if he.code in (401, 403, 404) and "github.com" in target_url and not token:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail="GitHub repository is private and GITHUB_TOKEN is not configured on Render. Use the release page or set GITHUB_TOKEN / a direct APK link.",
            )
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=f"Upstream APK download failed (HTTP {he.code}).")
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
    tag = str(meta.get("tag") or "latest")
    resp_headers = {
        "Content-Disposition": f'attachment; filename="SSMS_Account_Manager_{tag}.apk"',
    }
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
            _GITHUB_CACHE["ts"] = 0.0
            _GITHUB_MAIN_CACHE["ts"] = 0.0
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
    """Returns full VPS backend/web/android version and rollback state for verified Global SuperAdmin."""
    manifest = _read_bundled_manifest()
    meta = _resolve_release_metadata(db)
    main_info = _fetch_github_main_info() or {}
    local_commit = _read_local_git_commit()
    snapshots = _list_vps_snapshots()
    vps_state = _read_vps_state_snapshot(db)
    script_path = _get_vps_updater_script_path()
    script_ready = bool(script_path and Path(script_path).exists())

    latest_ver = str(meta.get("latest_version") or "1.0.8").lstrip("vV")
    backend_ver = str(manifest.get("latest_version") or latest_ver).lstrip("vV")
    web_ver = _read_deployed_web_version() or backend_ver
    commit_behind = bool(
        main_info.get("short_sha")
        and local_commit
        and main_info.get("short_sha") != local_commit
    )

    return {
        "authorized": True,
        "repository": _get_trusted_repo(),
        "branch": "main",
        "installed_version": backend_ver,
        "latest_version": latest_ver,
        "backend_version": backend_ver,
        "web_version": web_ver,
        "android_version": latest_ver,
        "build_number": int(meta.get("build_number") or 1),
        "tag": str(meta.get("tag") or f"v{latest_ver}"),
        "release_notes": str(meta.get("release_notes") or ""),
        "current_commit": local_commit,
        "latest_commit_sha": main_info.get("short_sha"),
        "latest_commit_message": main_info.get("message"),
        "update_available": commit_behind or (latest_ver != backend_ver),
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
    Triggers an authenticated, locked, root-scripted deployment to Hostinger VPS
    from trusted GitHub `ss-coir-mill/Coir_mill` (`main` or validated tag/commit).
    """
    global _LAST_DEPLOY_REQUEST_TS

    target_ref = str(payload.get("target_ref") or "main").strip()
    if not _VALID_REF_RE.match(target_ref):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid release identifier. Allowed: 'main', semantic tag 'vX.Y.Z', or commit SHA.",
        )

    if any(k in payload for k in ("repo_url", "command", "script", "shell")):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Arbitrary repository URLs or custom shell commands are strictly forbidden.",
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
            message=f"Queued safe VPS deployment for {target_ref} from trusted GitHub origin.",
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
