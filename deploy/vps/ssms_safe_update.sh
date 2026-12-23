#!/usr/bin/env bash
# Fixed, root-owned Hostinger VPS safe updater & automatic rollback script for SSMS.
# Installed at /usr/local/sbin/ssms-safe-update (root:root 0750).
# Preserves /etc/ssms/ssms.env, MariaDB production database, and uploaded files.

set -Eeuo pipefail

REPO_DIR="${SSMS_REPO_DIR:-/opt/ssms/Coir_mill}"
BACKEND_DIR="${REPO_DIR}/backend"
FRONTEND_DIR="${REPO_DIR}/frontend"
WEB_DEPLOY_DIR="${SSMS_WEB_DEPLOY_DIR:-/var/www/ssms-frontend-20261223}"
BACKUP_ROOT="${SSMS_BACKUP_ROOT:-/opt/ssms/backups/releases}"
STATUS_FILE="${SSMS_STATUS_FILE:-/var/lib/ssms/updater_status.json}"
LOCK_FILE="${SSMS_LOCK_FILE:-/run/lock/ssms-updater.lock}"
SYSTEMD_SERVICE="${SSMS_SYSTEMD_SERVICE:-ssms}"
API_URL="https://api.am.veininfotech.com"
TRUSTED_REMOTE="origin"
HEALTH_URL="${SSMS_HEALTH_URL:-http://127.0.0.1:8000/health}"
FRONTEND_LOCAL_CHECK_URL="${SSMS_FRONTEND_CHECK_URL:-http://127.0.0.1/}"
FRONTEND_HOST_HEADER="${SSMS_FRONTEND_HOST:-am.veininfotech.com}"
SERVICE_USER="${SSMS_SERVICE_USER:-ssms}"

ACTION="${1:-}"
ARG="${2:-}"

if [[ ! "$ACTION" =~ ^(status|deploy|rollback)$ ]]; then
  echo '{"ok":false,"error":"Unsupported updater action. Allowed: status, deploy, rollback."}' >&2
  exit 2
fi

mkdir -p "$(dirname "$STATUS_FILE")" "$(dirname "$LOCK_FILE")" "$BACKUP_ROOT"

write_status() {
  local state="$1"
  local msg="$2"
  local commit_sha="${3:-}"
  local snapshot_id="${4:-}"
  local rollback_verified="${5:-null}"
  python3 - "$STATUS_FILE" "$state" "$msg" "$commit_sha" "$snapshot_id" "$rollback_verified" "$BACKUP_ROOT" <<'PYEOF'
import json, sys, datetime, os
status_path, state, msg, commit_sha, snapshot_id, rb_raw, backup_root = sys.argv[1:8]
rb_val = True if rb_raw == "true" else (False if rb_raw == "false" else None)
latest_link = os.path.join(backup_root, "latest")
has_rollback = os.path.exists(latest_link) or (
    os.path.isdir(backup_root) and any(os.path.isdir(os.path.join(backup_root, d)) for d in os.listdir(backup_root))
)
payload = {
    "state": state,
    "message": msg,
    "deployed_commit": commit_sha or None,
    "snapshot_id": snapshot_id or None,
    "rollback_available": has_rollback,
    "rollback_verified": rb_val,
    "updated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
}
tmp = status_path + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(payload, fh, indent=2)
os.replace(tmp, status_path)
print(json.dumps(payload))
PYEOF
}

if [[ "$ACTION" == "status" ]]; then
  if [[ -f "$STATUS_FILE" ]]; then
    cat "$STATUS_FILE"
  else
    CUR_SHA="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo '')"
    write_status "idle" "Updater ready." "$CUR_SHA" "" "null"
  fi
  exit 0
fi

# Acquire exclusive lock to prevent concurrent deployments or rollbacks
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo '{"ok":false,"error":"Another deployment or rollback is already in progress."}' >&2
  exit 4
fi

run_as_repo_owner() {
  if [[ "$(id -u)" == "0" ]] && id "$SERVICE_USER" >/dev/null 2>&1; then
    sudo -u "$SERVICE_USER" "$@"
  else
    "$@"
  fi
}

find_pip() {
  for cand in "${BACKEND_DIR}/venv/bin/pip" "${BACKEND_DIR}/.venv/bin/pip" "$(command -v pip3 || true)"; do
    if [[ -n "$cand" && -x "$cand" ]]; then
      echo "$cand"
      return 0
    fi
  done
  return 1
}

check_health() {
  local attempts=15
  local ok_api=0
  for _ in $(seq 1 "$attempts"); do
    if curl -fsS --max-time 4 "$HEALTH_URL" | grep -q '"database"[[:space:]]*:[[:space:]]*"connected"'; then
      ok_api=1
      break
    fi
    sleep 2
  done
  if [[ "$ok_api" -ne 1 ]]; then
    return 1
  fi
  # Check frontend HTTP 200 via Nginx host header (non-fatal if no Nginx locally in custom test override)
  if command -v nginx >/dev/null 2>&1; then
    local code
    code="$(curl -ksS -o /dev/null -w "%{http_code}" --max-time 5 -H "Host: ${FRONTEND_HOST_HEADER}" "$FRONTEND_LOCAL_CHECK_URL" || echo "000")"
    if [[ "$code" != "200" ]]; then
      return 2
    fi
  fi
  return 0
}

restore_snapshot() {
  local snap_dir="$1"
  local target_sha
  target_sha="$(cat "${snap_dir}/prev_commit.txt" 2>/dev/null || true)"

  if [[ -n "$target_sha" && -d "${REPO_DIR}/.git" ]]; then
    # Restore tracked code cleanly without touching uploads/ or /etc/ssms/ssms.env
    run_as_repo_owner git -C "$REPO_DIR" checkout -f "$target_sha" >/dev/null 2>&1 || true
  fi
  if [[ -f "${snap_dir}/backend_code.tar.gz" ]]; then
    tar -xzf "${snap_dir}/backend_code.tar.gz" -C "$REPO_DIR"
    chown -R "${SERVICE_USER}:${SERVICE_USER}" "${BACKEND_DIR}" || true
  fi
  if [[ -f "${snap_dir}/frontend_web.tar.gz" ]]; then
    local rb_stage="/var/www/.ssms-frontend-rollback.$$"
    local rb_old="/var/www/.ssms-frontend-broken.$$"
    rm -rf "$rb_stage" "$rb_old"
    mkdir -p "$rb_stage"
    tar -xzf "${snap_dir}/frontend_web.tar.gz" -C "$rb_stage"
    chmod -R a+rX "$rb_stage"
    if [[ -d "$WEB_DEPLOY_DIR" ]]; then
      mv "$WEB_DEPLOY_DIR" "$rb_old"
    fi
    mv "$rb_stage" "$WEB_DEPLOY_DIR"
    rm -rf "$rb_old"
  fi
  systemctl restart "$SYSTEMD_SERVICE"
  check_health
}

if [[ "$ACTION" == "rollback" ]]; then
  SNAP_REF="${ARG:-latest}"
  if [[ ! "$SNAP_REF" =~ ^(latest|[A-Za-z0-9._-]{3,64})$ ]]; then
    echo '{"ok":false,"error":"Invalid snapshot identifier."}' >&2
    exit 2
  fi
  if [[ "$SNAP_REF" == "latest" ]]; then
    SNAP_DIR="$(readlink -f "${BACKUP_ROOT}/latest" 2>/dev/null || true)"
  else
    SNAP_DIR="${BACKUP_ROOT}/${SNAP_REF}"
  fi
  if [[ -z "$SNAP_DIR" || ! -d "$SNAP_DIR" ]]; then
    write_status "failed" "Rollback snapshot not found: ${SNAP_REF}" "" "" "false"
    exit 3
  fi

  PREV_SHA="$(cat "${SNAP_DIR}/prev_commit.txt" 2>/dev/null || echo '')"
  if restore_snapshot "$SNAP_DIR"; then
    write_status "rolled_back" "Manually rolled back to snapshot $(basename "$SNAP_DIR") and verified health." "$PREV_SHA" "$(basename "$SNAP_DIR")" "true"
    exit 0
  else
    write_status "failed" "Rollback attempted for $(basename "$SNAP_DIR"), but post-rollback health check failed." "$PREV_SHA" "$(basename "$SNAP_DIR")" "false"
    exit 5
  fi
fi

# ── DEPLOY ACTION ────────────────────────────────────────────────────────────
TARGET_REF="${ARG:-main}"
if [[ ! "$TARGET_REF" =~ ^(main|v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?|[0-9a-f]{7,40})$ ]]; then
  echo '{"ok":false,"error":"Invalid release reference. Allowed: main, vX.Y.Z, or git commit SHA."}' >&2
  exit 2
fi

if [[ ! -f "/etc/ssms/ssms.env" ]]; then
  write_status "failed" "Refusing update: /etc/ssms/ssms.env is missing." "" "" "null"
  exit 6
fi

PREV_SHA="$(git -C "$REPO_DIR" rev-parse HEAD)"
PREV_SHORT="$(git -C "$REPO_DIR" rev-parse --short HEAD)"
SNAPSHOT_ID="$(date -u +%Y%m%d_%H%M%S)_${PREV_SHORT}"
SNAP_DIR="${BACKUP_ROOT}/${SNAPSHOT_ID}"
mkdir -p "$SNAP_DIR"

echo "$PREV_SHA" > "${SNAP_DIR}/prev_commit.txt"
# Back up tracked + modified backend code (excluding venv, __pycache__, backups, uploads)
tar --exclude='venv' --exclude='.venv' --exclude='__pycache__' --exclude='*.pyc' \
    --exclude='backups' --exclude='uploads' --exclude='.pytest*' \
    -czf "${SNAP_DIR}/backend_code.tar.gz" -C "$REPO_DIR" backend

# Preserve uncommitted backend migration fixes separately before updating git
mkdir -p "${SNAP_DIR}/preserved_git_diff"
git -C "$REPO_DIR" diff > "${SNAP_DIR}/preserved_git_diff/pre_update.patch" || true

if [[ -d "$WEB_DEPLOY_DIR" ]]; then
  tar -czf "${SNAP_DIR}/frontend_web.tar.gz" -C "$WEB_DEPLOY_DIR" .
fi
ln -sfn "$SNAP_DIR" "${BACKUP_ROOT}/latest"

write_status "in_progress" "Created backup ${SNAPSHOT_ID}; fetching trusted GitHub ref ${TARGET_REF}..." "$PREV_SHORT" "$SNAPSHOT_ID" "null"

on_deploy_failure() {
  local exit_code=$?
  set +e
  if restore_snapshot "$SNAP_DIR"; then
    write_status "rolled_back" "Deployment failed (exit ${exit_code}); automatically restored ${SNAPSHOT_ID} and verified service health." "$PREV_SHORT" "$SNAPSHOT_ID" "true"
  else
    write_status "failed" "Deployment failed (exit ${exit_code}) and automatic rollback health check failed for ${SNAPSHOT_ID}." "$PREV_SHORT" "$SNAPSHOT_ID" "false"
  fi
  exit "$exit_code"
}
trap on_deploy_failure ERR

# Verify trusted GitHub origin URL (reject unexpected remotes)
ORIGIN_URL="$(git -C "$REPO_DIR" remote get-url "$TRUSTED_REMOTE")"
if [[ "$ORIGIN_URL" != *"github.com"*ss-coir-mill/Coir_mill* ]]; then
  echo "Untrusted git origin remote configured: $ORIGIN_URL" >&2
  exit 7
fi

if [[ -n "$(git -C "$REPO_DIR" diff --name-only)" ]]; then
  echo "Refusing update: tracked files in $REPO_DIR have uncommitted local modifications (backup saved in $SNAP_DIR)." >&2
  exit 9
fi

run_as_repo_owner git -C "$REPO_DIR" fetch --tags "$TRUSTED_REMOTE" main

if [[ "$TARGET_REF" == "main" ]]; then
  RESOLVED_SHA="$(git -C "$REPO_DIR" rev-parse "${TRUSTED_REMOTE}/main")"
  run_as_repo_owner git -C "$REPO_DIR" checkout main
  run_as_repo_owner git -C "$REPO_DIR" merge --ff-only "$RESOLVED_SHA"
else
  RESOLVED_SHA="$(git -C "$REPO_DIR" rev-parse "${TARGET_REF}^{commit}")"
  # Verify tag signature if PGP/SSH signature is attached
  if git -C "$REPO_DIR" tag -l "$TARGET_REF" | grep -qx "$TARGET_REF"; then
    if git -C "$REPO_DIR" cat-file -p "$TARGET_REF" 2>/dev/null | grep -q "BEGIN PGP SIGNATURE"; then
      git -C "$REPO_DIR" tag -v "$TARGET_REF"
    fi
  fi
  run_as_repo_owner git -C "$REPO_DIR" checkout "$RESOLVED_SHA"
fi

NEW_SHORT="$(git -C "$REPO_DIR" rev-parse --short HEAD)"

# Install backend dependencies safely without running any DB migrations or reset scripts
PIP_BIN="$(find_pip)"
run_as_repo_owner "$PIP_BIN" install --no-input -r "${BACKEND_DIR}/requirements.txt" >/dev/null

# Build Flutter Web strictly against configured VPS API URL
(
  cd "$FRONTEND_DIR"
  run_as_repo_owner flutter pub get >/dev/null
  run_as_repo_owner flutter build web --release --dart-define="API_URL=${API_URL}"
)

if [[ ! -f "${FRONTEND_DIR}/build/web/index.html" ]]; then
  echo "Flutter Web build failed: index.html missing" >&2
  exit 8
fi

# Atomically deploy Flutter Web build
WEB_STAGE="/var/www/.ssms-frontend-stage.$$"
WEB_OLD="/var/www/.ssms-frontend-prev.$$"
rm -rf "$WEB_STAGE" "$WEB_OLD"
mkdir -p "$WEB_STAGE"
cp -a "${FRONTEND_DIR}/build/web/." "$WEB_STAGE/"
chmod -R a+rX "$WEB_STAGE"
if [[ -d "$WEB_DEPLOY_DIR" ]]; then
  mv "$WEB_DEPLOY_DIR" "$WEB_OLD"
fi
mv "$WEB_STAGE" "$WEB_DEPLOY_DIR"
rm -rf "$WEB_OLD"

# Restart backend systemd service only if backend files or service manifest changed (or force restart for clean release state)
systemctl restart "$SYSTEMD_SERVICE"
check_health

trap - ERR
write_status "succeeded" "Deployed commit ${NEW_SHORT} (${TARGET_REF}), verified backend DB health & frontend HTTP 200." "$NEW_SHORT" "$SNAPSHOT_ID" "null"
exit 0
