# Torque NixOS LXC template

A small NixOS template for running the Torque OBD2 capture service in an
unprivileged Proxmox VE LXC container. It provides:

- a loopback-only Python HTTP capture backend on `127.0.0.1:8467`;
- SQLite hot storage plus a hydrated, compressed cold-history archive;
- a nightly archive-rotation timer;
- a daily paired-backup timer, ordered after archive rotation and retaining seven local generations;
- systemd sandboxing and fail-closed startup conditions;
- an in-container profile-init fix for Proxmox LXC images; and
- static contract tests plus a public-release disclosure audit.

The capture application itself (`server.py`, `archive.py`, archive/backup helper
modules) is staged at runtime under `/opt/torque` and is **not bundled** in this
image template.

## Layout

```text
torque/
  common.nix                 shared NixOS configuration
  image.nix                  nixos-generators proxmox-lxc entry point
  configuration.nix          in-container nixos-rebuild entry point
  rotate.sh                  nightly archive rotation wrapper
  backup.sh                  daily paired-backup and retention wrapper
  prune_backups.py           verified-pair retention helper
modules/
  proxmox-lxc-profile-init.nix
tests/
  test_torque_config.sh
  test_lxc_init_rewrite.sh
  test_public_release.py
nixpkgs-rev.txt              pinned nixpkgs revision
```

## Prerequisites

- Proxmox VE with a `proxmox-lxc` NixOS image template
- [`nixos-generators`](https://github.com/nix-community/nixos-generators)
- Nix with flakes and `nix-command` enabled
- An SSH public key to replace the placeholder in `torque/common.nix`
- A Torque capture application build for the runtime paths shown below

The pinned nixpkgs revision is in `nixpkgs-rev.txt`. Use it for both image
generation and in-container rebuilds so the running generation and profile agree.

## Build the image

From the repository root:

```bash
export NIX_PATH="nixpkgs=https://github.com/NixOS/nixpkgs/archive/$(tr -d '\n' < nixpkgs-rev.txt).tar.gz"
nix run github:nix-community/nixos-generators -- \
  -f proxmox-lxc -c torque/image.nix -o result/torque
```

Copy the resulting tarball into the Proxmox template store, then create an
unprivileged container. The template binds the service to loopback only. If the
container also runs Tailscale inside an unprivileged LXC, expose `/dev/net/tun`
through the container configuration:

```ini
lxc.cgroup2.devices.allow: c 10:200 rwm
lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file
```

Those lines belong in the Proxmox container configuration, not in the image or
this repository. Restart the container after changing them.

## First-boot staging

The capture unit deliberately stays inactive until all required runtime inputs
exist. Stage the application and credential on the guest:

```bash
install -d -o root -g root -m 0755 /opt/torque
install -d -o torque -g torque -m 0700 \
  /var/lib/torque/data /var/lib/torque/archive /var/lib/torque/secrets

install -o root -g root -m 0644 server.py archive.py /opt/torque/
install -o torque -g torque -m 0600 /path/to/api-key /var/lib/torque/secrets/api-key
```

Do not put the API key in Git, a Nix store path, a command-line argument, or a
chat transcript. The final hot database must be promoted to
`/var/lib/torque/data/torque.db` before the capture unit will start. On first
activation without an archive, the service can start with the hot database
alone; the hydration pre-start is fail-closed when an archive manifest exists but
the archive cannot be verified.

The backup wrapper additionally expects runtime-staged
`/opt/torque/torque_backup_pair.py` and `/opt/torque/pairlib.py`. Its timer stays
skipped when those files or the final hot database are absent.

## In-container rebuild

`image.nix` and `configuration.nix` both import the same `common.nix`. The
Proxmox-LXC profile-init module rewrites the image-generation `/sbin/init`
shim so a later `nixos-rebuild switch` survives reboot:

```ini
systemConfig=/nix/var/nix/profiles/system
```

Use the same pinned nixpkgs source when rebuilding inside the container:

```bash
export NIX_PATH="nixpkgs=https://github.com/NixOS/nixpkgs/archive/$(tr -d '\n' < nixpkgs-rev.txt).tar.gz"
nixos-rebuild switch --option sandbox false
```

`common.nix` sets `nix.settings.sandbox = false` because unprivileged LXC
containers cannot use the sandbox on some Proxmox hosts. Review that setting for
your own threat model.

## Security model

- The HTTP backend binds to `127.0.0.1`; it is not directly internet-facing.
- Publish it deliberately (for example, through a reverse proxy or an
  authenticated tunnel) and verify the public path from outside your network.
- Root SSH login is key-only (`PermitRootLogin prohibit-password`); replace
  `REPLACE_WITH_YOUR_PUBLIC_KEY` before deployment.
- The API credential is read from a `0600` file and never appears in the Nix
  store.
- systemd units run with `NoNewPrivileges`, `ProtectSystem=strict`,
  `ProtectHome`, `PrivateTmp`, and explicit writable paths.
- Capture and backup units use `ConditionPathExists` so missing staged code,
  credentials, or the final database cannot silently create an empty production
  database.

## Tests

```bash
bash tests/test_torque_config.sh
bash tests/test_lxc_init_rewrite.sh
python3 tests/test_public_release.py --self-test
```

Where `nix-instantiate` is available, `test_torque_config.sh` also evaluates the
runtime configuration against the pinned nixpkgs revision.

The public-release audit rejects literal credential shapes, private key blocks,
concrete SSH public keys, private tailnet hostnames, LAN/CGNAT addresses, and
database/archive artifacts. It is an automated backstop, not a substitute for
reviewing deployment-specific values before publishing a fork.
