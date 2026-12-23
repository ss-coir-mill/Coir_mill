# SSMS Hostinger-Only Operations & Development Workflow

Hostinger VPS (`189.72.151.174`) is the standalone production environment for SSMS with zero runtime or deployment dependencies on GitHub or Render.

## 1. Production Layout on Hostinger
- **Source of truth:** `/opt/ssms/Coir_mill`
- **Backend:** `/opt/ssms/Coir_mill/backend` (`systemd` service `ssms`, Uvicorn bound strictly to `127.0.0.1:8000`)
- **Frontend Web root:** `/var/www/ssms-frontend-20261223` (served over HTTPS by Nginx at `https://am.veininfotech.com`)
- **Environment config:** `/etc/ssms/ssms.env` (never committed or synced in release bundles)
- **Database:** Existing Hostinger MariaDB (`SSMS_SKIP_STARTUP_DB_MUTATIONS=1`, `SSMS_ENABLE_DEBUG_ENDPOINTS=0`)
- **Updater & rollback engine:** `/usr/local/sbin/ssms-safe-update`
- **Staged release bundles:** `/opt/ssms/releases/staged/`
- **Hosted Android APK:** `/opt/ssms/releases/apk/SSMS_Account_Manager.apk`
- **Release backup snapshots:** `/opt/ssms/backups/releases/` (`latest` symlink -> most recent snapshot)

## 2. Standard Development -> Testing -> Hostinger Release Flow

1. **Test locally first** before packaging:
   - Backend: `.\backend\venv\Scripts\python.exe -m pytest backend\test_app_update_router.py backend\test_vps_migration_and_updater.py -q`
   - Frontend: `cd frontend && flutter test --no-pub` and `dart analyze --no-fatal-warnings`
2. **Stage a verified release directly to Hostinger** (no GitHub pull/fetch):
   - Stage only (to trigger via Global SuperAdmin **Update Now** inside SSMS):
     ```powershell
     .\deploy_to_hostinger.ps1 -StageOnly
     ```
   - Stage & deploy immediately (with optional fresh Android APK):
     ```powershell
     .\deploy_to_hostinger.ps1 -UploadApk
     ```
3. **What `/usr/local/sbin/ssms-safe-update deploy <bundle>` guarantees:**
   - Acquires `/run/lock/ssms-updater.lock` so concurrent deploys/rollbacks are blocked.
   - Archives full snapshots (`backend_code.tar.gz`, `frontend_src.tar.gz`, `frontend_web.tar.gz`, `prev_commit.txt`) under `/opt/ssms/backups/releases/<timestamp>_<sha>/` and updates `latest`.
   - Verifies SHA-256 checksums for staged bundles before extracting (preserving `venv/`, `uploads/`, `backups/`, and `.env`).
   - Rebuilds Flutter Web strictly with `--dart-define=API_URL=https://api.am.veininfotech.com` as user `ssms`.
   - Atomically swaps `/var/www/ssms-frontend-20261223`, restarts `ssms`, and verifies both `http://127.0.0.1:8000/health` (`"database":"connected"`) and HTTPS `am.veininfotech.com` (`200`).
   - Automatically restores the snapshot if any step or health check fails.

## 3. Manual Rollback
- **Via UI:** Global SuperAdmin -> **Check for Updates** -> **Rollback Previous Snapshot**.
- **Via SSH:**
  ```bash
  sudo /usr/local/sbin/ssms-safe-update rollback latest
  ```
