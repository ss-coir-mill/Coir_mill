#!/usr/bin/env bash
# Fixed, root-owned Hostinger-local standalone updater & automatic rollback script for SSMS.
# Installed at /usr/local/sbin/ssms-safe-update (root:root 0750).
# Zero dependency on GitHub or Render at runtime or during deployment.
# Preserves /etc/ssms/ssms.env, MariaDB production database, and uploaded files.

set -Eeuo pipefail

REPO_DIR="${SSMS_REPO_DIR:-/opt/ssms/Coir_mill}"
BACKEND_DIR="${REPO_DIR}/backend"
FRONTEND_DIR="${REPO_DIR}/frontend"
WEB_DEPLOY_DIR="${SSMS_WEB_DEPLOY_DIR:-/var/www/ssms-frontend-20261223}"
BACKUP_ROOT="${SSMS_BACKUP_ROOT:-/opt/ssms/backups/releases}"
RELEASES_ROOT="${SSMS_LOCAL_RELEASES_DIR:-/opt/ssms/releases}"
STAGED_DIR="${RELEASES_ROOT}/staged"
APK_DIR="${RELEASES_ROOT}/apk"
STATUS_FILE="${SSMS_STATUS_FILE:-/var/lib/ssms/updater_status.json}"
LOCK_FILE="${SSMS_LOCK_FILE:-/run/lock/ssms-updater.lock}"
SYSTEMD_SERVICE="${SSMS_SYSTEMD_SERVICE:-ssms}"
API_URL="https://api.am.veininfotech.com"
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

mkdir -p "$(dirname "$STATUS_FILE")" "$(dirname "$LOCK_FILE")" "$BACKUP_ROOT" "$STAGED_DIR" "$APK_DIR"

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
    CUR_SHA="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo 'local')"
    write_status "idle" "Hostinger standalone updater ready." "$CUR_SHA" "" "null"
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
  mkdir -p /var/lib/ssms/.config /var/lib/ssms/.pub-cache /var/lib/ssms/.cache
  chown -R "${SERVICE_USER}:${SERVICE_USER}" /var/lib/ssms 2>/dev/null || true
  if [[ "$(id -u)" == "0" ]] && id "$SERVICE_USER" >/dev/null 2>&1; then
    sudo -u "$SERVICE_USER" env \
      HOME=/var/lib/ssms \
      XDG_CONFIG_HOME=/var/lib/ssms/.config \
      PUB_CACHE=/var/lib/ssms/.pub-cache \
      "$@"
  else
    "$@"
  fi
}

find_flutter() {
  for cand in "${SSMS_FLUTTER_BIN:-}" "/opt/flutter/bin/flutter" "/usr/local/bin/flutter" "$(command -v flutter || true)"; do
    if [[ -n "$cand" && -x "$cand" ]]; then
      echo "$cand"
      return 0
    fi
  done
  return 1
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
    if curl -fsS --max-time 4 "$HEALTH_URL" 2>/dev/null | grep -q '"database"[[:space:]]*:[[:space:]]*"connected"'; then
      ok_api=1
      break
    fi
    sleep 2
  done
  if [[ "$ok_api" -ne 1 ]]; then
    return 1
  fi
  if command -v nginx >/dev/null 2>&1; then
    local code
    code="$(curl -ksS -o /dev/null -w "%{http_code}" --max-time 5 --resolve "${FRONTEND_HOST_HEADER}:443:127.0.0.1" "https://${FRONTEND_HOST_HEADER}/" 2>/dev/null || echo "000")"
    if [[ "$code" != "200" ]]; then
      code="$(curl -ksS -L -o /dev/null -w "%{http_code}" --max-time 5 -H "Host: ${FRONTEND_HOST_HEADER}" "$FRONTEND_LOCAL_CHECK_URL" 2>/dev/null || echo "000")"
    fi
    if [[ "$code" != "200" ]]; then
      return 2
    fi
  fi
  return 0
}

restore_snapshot() {
  local snap_dir="$1"
  if [[ -f "${snap_dir}/backend_code.tar.gz" ]]; then
    tar -xzf "${snap_dir}/backend_code.tar.gz" -C "$REPO_DIR"
    chown -R "${SERVICE_USER}:${SERVICE_USER}" "${BACKEND_DIR}" || true
  fi
  if [[ -f "${snap_dir}/frontend_src.tar.gz" ]]; then
    tar -xzf "${snap_dir}/frontend_src.tar.gz" -C "$REPO_DIR"
    chown -R "${SERVICE_USER}:${SERVICE_USER}" "${FRONTEND_DIR}" || true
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
  if [[ ! "$SNAP_REF" =~ ^(latest|[A-Za-z0-9][A-Za-z0-9._-]{1,63})$ || "$SNAP_REF" == *".."* ]]; then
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

  PREV_SHA="$(cat "${SNAP_DIR}/prev_commit.txt" 2>/dev/null || echo 'local')"
  if restore_snapshot "$SNAP_DIR"; then
    write_status "rolled_back" "Rolled back to snapshot $(basename "$SNAP_DIR") and verified Hostinger health." "$PREV_SHA" "$(basename "$SNAP_DIR")" "true"
    exit 0
  else
    write_status "failed" "Rollback attempted for $(basename "$SNAP_DIR"), but post-rollback health check failed." "$PREV_SHA" "$(basename "$SNAP_DIR")" "false"
    exit 5
  fi
fi

# ── HOSTINGER-LOCAL DEPLOY ACTION ────────────────────────────────────────────
TARGET_REF="${ARG:-local}"
if [[ ! "$TARGET_REF" =~ ^(local|current|[A-Za-z0-9][A-Za-z0-9._-]{1,63})$ || "$TARGET_REF" == *".."* ]]; then
  echo '{"ok":false,"error":"Invalid release identifier. Allowed: local, current, or staged bundle ID."}' >&2
  exit 2
fi

if [[ ! -f "/etc/ssms/ssms.env" ]]; then
  write_status "failed" "Refusing update: /etc/ssms/ssms.env is missing." "" "" "null"
  exit 6
fi

PREV_SHA="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo 'local')"
SNAPSHOT_ID="$(date -u +%Y%m%d_%H%M%S)_${PREV_SHA}"
SNAP_DIR="${BACKUP_ROOT}/${SNAPSHOT_ID}"
mkdir -p "$SNAP_DIR"

echo "$PREV_SHA" > "${SNAP_DIR}/prev_commit.txt"
tar --exclude='venv' --exclude='.venv' --exclude='__pycache__' --exclude='*.pyc' \
    --exclude='backups' --exclude='uploads' --exclude='.pytest*' \
    -czf "${SNAP_DIR}/backend_code.tar.gz" -C "$REPO_DIR" backend

tar --exclude='build' --exclude='.dart_tool' \
    -czf "${SNAP_DIR}/frontend_src.tar.gz" -C "$REPO_DIR" frontend

if [[ -d "$WEB_DEPLOY_DIR" ]]; then
  tar -czf "${SNAP_DIR}/frontend_web.tar.gz" -C "$WEB_DEPLOY_DIR" .
fi
ln -sfn "$SNAP_DIR" "${BACKUP_ROOT}/latest"

write_status "in_progress" "Created backup ${SNAPSHOT_ID}; applying Hostinger release '${TARGET_REF}'..." "$PREV_SHA" "$SNAPSHOT_ID" "null"

on_deploy_failure() {
  local exit_code=$?
  set +e
  if restore_snapshot "$SNAP_DIR"; then
    write_status "rolled_back" "Deployment failed (exit ${exit_code}); automatically restored ${SNAPSHOT_ID} and verified service health." "$PREV_SHA" "$SNAPSHOT_ID" "true"
  else
    write_status "failed" "Deployment failed (exit ${exit_code}) and automatic rollback health check failed for ${SNAPSHOT_ID}." "$PREV_SHA" "$SNAPSHOT_ID" "false"
  fi
  exit "$exit_code"
}
trap on_deploy_failure ERR

if [[ "$TARGET_REF" != "local" && "$TARGET_REF" != "current" ]]; then
  STAGED_PATH="${STAGED_DIR}/${TARGET_REF}"
  if [[ ! -e "$STAGED_PATH" ]]; then
    echo "Staged release not found: $STAGED_PATH" >&2
    exit 7
  fi
  if [[ -f "${STAGED_PATH}.sha256" ]]; then
    (cd "$STAGED_DIR" && sha256sum -c "$(basename "${STAGED_PATH}.sha256")")
  fi
  STAGE_TMP="/opt/ssms/.stage_extract.$$"
  rm -rf "$STAGE_TMP"
  mkdir -p "$STAGE_TMP"
  if [[ -f "$STAGED_PATH" ]]; then
    tar -xzf "$STAGED_PATH" -C "$STAGE_TMP"
  else
    cp -a "${STAGED_PATH}/." "$STAGE_TMP/"
  fi
  if [[ -d "${STAGE_TMP}/backend" ]]; then
    rsync -a --exclude='venv/' --exclude='.venv/' --exclude='uploads/' --exclude='backups/' --exclude='*.env' \
      "${STAGE_TMP}/backend/" "${BACKEND_DIR}/"
  fi
  if [[ -d "${STAGE_TMP}/frontend" ]]; then
    rsync -a --exclude='build/' --exclude='.dart_tool/' \
      "${STAGE_TMP}/frontend/" "${FRONTEND_DIR}/"
  fi
  if [[ -f "${STAGE_TMP}/SSMS_Account_Manager.apk" ]]; then
    cp -f "${STAGE_TMP}/SSMS_Account_Manager.apk" "${APK_DIR}/SSMS_Account_Manager.apk"
  fi
  chown -R "${SERVICE_USER}:${SERVICE_USER}" "${BACKEND_DIR}" "${FRONTEND_DIR}" "$APK_DIR" || true
  rm -rf "$STAGE_TMP"
fi

# Install backend dependencies safely without executing any DB migrations or reset scripts
PIP_BIN="$(find_pip)"
run_as_repo_owner "$PIP_BIN" install --no-input -r "${BACKEND_DIR}/requirements.txt" >/dev/null

# Build Flutter Web strictly against Hostinger VPS API URL
FLUTTER_BIN="$(find_flutter)"
(
  cd "$FRONTEND_DIR"
  run_as_repo_owner "$FLUTTER_BIN" pub get >/dev/null
  run_as_repo_owner "$FLUTTER_BIN" build web --release --dart-define="API_URL=${API_URL}"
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

systemctl restart "$SYSTEMD_SERVICE"
check_health

trap - ERR
write_status "succeeded" "Hostinger-local deployment '${TARGET_REF}' succeeded; backend DB health & frontend HTTP 200 verified." "$PREV_SHA" "$SNAPSHOT_ID" "null"
exit 0
