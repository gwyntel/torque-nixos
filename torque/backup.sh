#!/usr/bin/env bash
set -euo pipefail
export PATH=/run/current-system/sw/bin:/run/wrappers/bin
umask 077

# 僅許專用之客；他機誤置此器，即閉門
[ "$(hostname)" = torque ]

backup_root=/var/lib/torque/backups
install -d -m 0700 "$backup_root"
destination="$backup_root/$(date -u +%Y%m%dT%H%M%SZ)"

# 取最近之成對清單，以驗史不縮、世代相承；初世則無
previous="$(python3 - <<'PY'
from pathlib import Path
root = Path('/var/lib/torque/backups')
pairs = sorted(
    (p for p in root.iterdir() if p.is_dir() and (p / 'backup-pair-manifest.json').is_file()),
    key=lambda p: p.name,
    reverse=True,
)
print(str(pairs[0] / 'backup-pair-manifest.json') if pairs else '')
PY
)"

args=()
if [ -n "$previous" ]; then
  args=(--previous-manifest "$previous")
fi

python3 /opt/torque/torque_backup_pair.py --backup-dir "$destination" "${args[@]}"
python3 /opt/torque/prune_backups.py --root "$backup_root" --keep 7
