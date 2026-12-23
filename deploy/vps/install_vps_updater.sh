#!/usr/bin/env bash
# Installs the root-owned Hostinger-local safe updater, release directories, sudoers rule, and systemd drop-in.
# Run once with sudo on Hostinger VPS: sudo bash /opt/ssms/Coir_mill/deploy/vps/install_vps_updater.sh

set -euo pipefail

REPO_DIR="${SSMS_REPO_DIR:-/opt/ssms/Coir_mill}"
SRC_SCRIPT="${REPO_DIR}/deploy/vps/ssms_safe_update.sh"
DST_SCRIPT="/usr/local/sbin/ssms-safe-update"
SUDOERS_SRC="${REPO_DIR}/deploy/vps/ssms-sudoers.example"
SUDOERS_DST="/etc/sudoers.d/ssms-updater"

if [[ ! -f "$SRC_SCRIPT" ]]; then
  echo "Missing source script: $SRC_SCRIPT" >&2
  exit 1
fi

install -o root -g root -m 0750 "$SRC_SCRIPT" "$DST_SCRIPT"
mkdir -p /var/lib/ssms/.config /var/lib/ssms/.pub-cache /var/lib/ssms/.cache /opt/ssms/backups/releases /opt/ssms/releases/apk /opt/ssms/releases/staged /etc/systemd/system/ssms.service.d
chown -R ssms:ssms /var/lib/ssms /opt/ssms/releases
chown -R root:ssms /opt/ssms/backups/releases
chmod 0750 /opt/ssms/backups/releases

install -o root -g root -m 0440 "$SUDOERS_SRC" "${SUDOERS_DST}.tmp"
visudo -cf "${SUDOERS_DST}.tmp"
mv "${SUDOERS_DST}.tmp" "$SUDOERS_DST"

cat >/etc/systemd/system/ssms.service.d/updater.conf <<'EOF'
[Service]
Environment="SSMS_VPS_UPDATER_SCRIPT=/usr/local/sbin/ssms-safe-update"
Environment="SSMS_VPS_STATUS_FILE=/var/lib/ssms/updater_status.json"
Environment="SSMS_LOCAL_RELEASES_DIR=/opt/ssms/releases"
Environment="SSMS_WEB_DEPLOY_DIR=/var/www/ssms-frontend-20261223"
EOF

systemctl daemon-reload
echo "Installed Hostinger standalone updater: $DST_SCRIPT, $SUDOERS_DST, and systemd updater drop-in."
