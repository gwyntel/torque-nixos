#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

require_file() {
  [[ -f "$1" ]] || { printf 'FAIL: missing required file: %s\n' "$1" >&2; exit 1; }
}

for file in torque/common.nix torque/image.nix torque/configuration.nix torque/rotate.sh; do
  require_file "$file"
done

for file in torque/image.nix torque/configuration.nix; do
  grep -Fq 'imports = [ ./common.nix ];' "$file" || {
    printf 'FAIL: %s must import ./common.nix\n' "$file" >&2; exit 1;
  }
done

grep -Fq 'TORQUE_DB_PATH = "/var/lib/torque/data/torque.db";' torque/common.nix
grep -Fq 'TORQUE_ARCHIVE_ZST = "/var/lib/torque/archive/archive.db.zst";' torque/common.nix
grep -Fq 'TORQUE_ARCHIVE_DB = "/run/torque/archive.db";' torque/common.nix
grep -Fq 'TORQUE_API_KEY_FILE = "/var/lib/torque/secrets/api-key";' torque/common.nix
grep -Fq 'TORQUE_BIND = "127.0.0.1";' torque/common.nix
grep -Fq 'TORQUE_PORT = "8467";' torque/common.nix
grep -Fq 'TORQUE_ZSTD' torque/common.nix

grep -Fq 'systemd.services.torque-capture' torque/common.nix
grep -Fq 'systemd.services.torque-archive' torque/common.nix
grep -Fq 'systemd.timers.torque-archive' torque/common.nix

# F1: PermitRootLogin prohibit-password 必配 root 公鑰；範本以占位示之，部署前必易
grep -Fq 'users.users.root.openssh.authorizedKeys.keys' torque/common.nix
grep -Fq 'REPLACE_WITH_YOUR_PUBLIC_KEY' torque/common.nix
if grep -Eq 'ssh-(ed25519|rsa)[[:space:]]+AAAA' torque/common.nix; then
  printf 'FAIL: concrete SSH public key material found in torque/common.nix\n' >&2
  exit 1
fi

# F2: /opt/torque 目錄規則必在；碼與鑰未預置，服務當自息（ConditionPathExists），勿空轉
grep -Fq 'd /opt/torque 0755 root root -' torque/common.nix
grep -Fq 'ConditionPathExists' torque/common.nix
grep -Fq '"/opt/torque/server.py"' torque/common.nix
grep -Fq '"/var/lib/torque/secrets/api-key"' torque/common.nix
grep -Fq '"/var/lib/torque/data/torque.db"' torque/common.nix
python3 - <<'PY'
from pathlib import Path
text = Path('torque/common.nix').read_text()
guards = text.split('unitConfig.ConditionPathExists = [', 1)[1].split('];', 1)[0]
assert '"/var/lib/torque/data/torque.db"' in guards, 'capture must wait for final DB'
PY

# F4: 無特權 LXC 不得強載 debugfs；僅抑此上游 mount，勿全局棄守
grep -Fq 'systemd.suppressedSystemUnits' torque/common.nix
grep -Fq '"sys-kernel-debug.mount"' torque/common.nix

# F5: 成對備份與輪替共鎖；碼、終庫未備則不起；異機還原方稱完成
grep -Fq 'systemd.services.torque-backup' torque/common.nix
grep -Fq 'systemd.timers.torque-backup' torque/common.nix
python3 - <<'PY'
from pathlib import Path
text = Path('torque/common.nix').read_text()
service = text.split('systemd.services.torque-backup = {', 1)[1].split('\n  };', 1)[0]
timer = text.split('systemd.timers.torque-backup = {', 1)[1].split('\n  };', 1)[0]
assert 'after = [ "torque-capture.service" "torque-archive.service" ];' in service
assert 'wants = [ "torque-capture.service" ];' in service
assert 'torque-archive.service' not in service.split('wants =', 1)[1].split(';', 1)[0]
assert 'OnCalendar = "*-*-* 05:00:00 UTC";' in timer
assert 'Persistent = false;' in timer, 'avoid catch-up racing archive timer'
PY
grep -Fq 'TORQUE_ROTATION_LOCK = "/var/lib/torque/.rotation.lock"' torque/common.nix
grep -Fq 'TORQUE_HYDRATED_RECEIPT = "/run/torque/hydrated.json"' torque/common.nix
grep -Fq '/opt/torque/torque_backup_pair.py' torque/common.nix
grep -Fq '"/opt/torque/prune_backups.py"' torque/common.nix
test -f torque/backup.sh
test -f torque/prune_backups.py
bash -n torque/backup.sh
python3 -m unittest discover -s tests -p 'test_prune_backups.py' -q

# 水合必以服務使用者（User=torque）身分先於 ExecStart 執行。所釘 nixpkgs 之 nixos/lib/systemd-unit-options.nix 以純 ExecStartPre 譯 preStart，無 + 前綴，二者同權，皆非 root；敗則不起。
grep -Fq 'preStart' torque/common.nix
grep -Fq 'archive.py hydrate' torque/common.nix
grep -Fq 'TORQUE_API_KEY_FILE' torque/common.nix
# 嚴禁全域繫結或嵌入憑證；命中即敗
if grep -R -n -E '0\.0\.0\.0|tskey-[A-Za-z0-9]+' torque; then
  printf 'FAIL: forbidden binding or literal credential found in torque/\n' >&2
  exit 1
fi
bash -n torque/rotate.sh

if command -v nix-instantiate >/dev/null 2>&1; then
  rev=$(<nixpkgs-rev.txt)
  export NIX_PATH="nixpkgs=https://github.com/NixOS/nixpkgs/archive/${rev}.tar.gz"
  nix-instantiate '<nixpkgs/nixos>' -A config.system.build.toplevel \
    --arg configuration "$ROOT/torque/configuration.nix" >/dev/null
else
  printf 'SKIP: nix-instantiate unavailable; runtime config eval not performed\n'
fi

printf 'PASS: Torque template contract checks passed\n'
