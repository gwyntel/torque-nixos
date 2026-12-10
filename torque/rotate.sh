#!/usr/bin/env bash
# 輪替腳本：以 root 執行，鎖定後切換至 torque 使用者備妥封存並發布
set -euo pipefail

PY=/run/current-system/sw/bin/python3
RUNUSER=/run/current-system/sw/bin/runuser
SYSTEMCTL=/run/current-system/sw/bin/systemctl
FLOCK=/run/current-system/sw/bin/flock

# 獨占鎖：備份作業須共用此鎖，防同時輪替
exec 9>/var/lib/torque/.rotation.lock
"$FLOCK" -n 9 || exit 0

"$RUNUSER" -u torque -- "$PY" /opt/torque/archive.py prepare
[ -f /var/lib/torque/archive/archive-next.json ] || exit 0

# 發布期間暫停擷取服務，無論成敗終須復啟
"$SYSTEMCTL" stop torque-capture.service
trap '"$SYSTEMCTL" start torque-capture.service' EXIT

"$RUNUSER" -u torque -- "$PY" /opt/torque/archive.py activate
