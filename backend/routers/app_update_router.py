import json
import os
import time
import urllib.error
import urllib.request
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

_GITHUB_CACHE: dict[str, Any] = {"ts": 0.0, "data": None}
_GITHUB_CACHE_TTL_SEC = 300.0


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


@router.get("/version")
def get_latest_app_version(request: Request, db: Session = Depends(database.get_db)):
    """Returns latest published Android release metadata for in-app update notifications."""
    meta = _resolve_release_metadata(db)
    direct_url = (meta.get("apk_url") or "").strip()
    gh_asset_url = (meta.get("github_asset_api_url") or "").strip()
    proxy_url = f"{_external_base_url(request)}/app/download-apk" if (direct_url or gh_asset_url) else ""

    return {
        "latest_version": str(meta.get("latest_version") or "1.0.8").lstrip("vV"),
        "build_number": int(meta.get("build_number") or 1),
        "tag": str(meta.get("tag") or "v1.0.8"),
        "release_notes": str(meta.get("release_notes") or ""),
        "mandatory": bool(meta.get("mandatory", False)),
        "apk_url": proxy_url or direct_url,
        "direct_apk_url": direct_url,
        "repo_releases_url": str(meta.get("repo_releases_url") or DEFAULT_RELEASES_URL),
    }


@router.put("/version")
def update_published_app_version(
    payload: dict = Body(...),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db),
):
    """Allows Global SuperAdmin to update app release version / direct APK URL in DB."""
    if not getattr(current_user, "is_global_admin", False) and (current_user.role or "").lower() not in ("superadmin", "admin"):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Only administrators can publish app update metadata.")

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
