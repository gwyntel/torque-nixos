#!/usr/bin/env bash
set -euo pipefail

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
init="$workdir/init"

cat > "$init" <<'EOF'
#!/bin/sh
systemConfig=/nix/store/image-generation-nixos-system
exec "$systemConfig"/init "$@"
EOF

rewrite_init() {
  if [ -f "$1" ] && grep -q '^systemConfig=' "$1"; then
    sed -i 's|^systemConfig=.*$|systemConfig=/nix/var/nix/profiles/system|' "$1"
  fi
}

rewrite_init "$init"
grep -Fqx 'systemConfig=/nix/var/nix/profiles/system' "$init"
cp "$init" "$workdir/once"
rewrite_init "$init"
cmp "$workdir/once" "$init"

cat > "$workdir/no-assignment" <<'EOF'
#!/bin/sh
exec /nix/store/image-generation/init "$@"
EOF
cp "$workdir/no-assignment" "$workdir/no-assignment.before"
rewrite_init "$workdir/no-assignment"
cmp "$workdir/no-assignment.before" "$workdir/no-assignment"
rewrite_init "$workdir/absent"

printf '%s\n' 'PASS: profile init rewrite is guarded and idempotent'
