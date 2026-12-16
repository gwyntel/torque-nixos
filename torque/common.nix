{ config, lib, pkgs, ... }:
let
  env = {
    TORQUE_DB_PATH = "/var/lib/torque/data/torque.db";
    TORQUE_ARCHIVE_ZST = "/var/lib/torque/archive/archive.db.zst";
    TORQUE_ARCHIVE_DB = "/run/torque/archive.db";
    TORQUE_API_KEY_FILE = "/var/lib/torque/secrets/api-key";
    TORQUE_ZSTD = "${pkgs.zstd}/bin/zstd";
    TORQUE_BIND = "127.0.0.1";
    TORQUE_PORT = "8467";
  };
in
{
  imports = [ ../modules/proxmox-lxc-profile-init.nix ];

  system.stateVersion = "26.05";
  networking.hostName = "torque";
  time.timeZone = "Etc/UTC";

  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "prohibit-password";
  # 公開範本：root 僅以公鑰登入；此乃占位，部署前必易為己鑰，私鑰永不入庫
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 REPLACE_WITH_YOUR_PUBLIC_KEY"
  ];
  services.tailscale.enable = true;
  networking.firewall.allowedTCPPorts = [ 22 ];

  users.groups.torque = { };
  users.users.torque = {
    isSystemUser = true;
    group = "torque";
    home = "/var/lib/torque";
    createHome = false;
  };

  environment.systemPackages = with pkgs; [
    python3
    zstd
    sqlite
    curl
    tailscale
    rsync
    util-linux
  ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.settings.sandbox = false;

  # 無特權 LXC 無 debugfs mount 之權；唯抑此上游單元，勿動他項
  systemd.suppressedSystemUnits = lib.mkIf config.boot.isContainer [ "sys-kernel-debug.mount" ];

  systemd.tmpfiles.rules = [
    "d /opt/torque 0755 root root -"
    "d /var/lib/torque/data 0700 torque torque -"
    "d /var/lib/torque/archive 0700 torque torque -"
    "d /var/lib/torque/secrets 0700 torque torque -"
  ];

  systemd.services.torque-capture = {
    description = "Torque OBD2 capture";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    environment = env;
    # 碼與鑰未預置則自息：/opt/torque 之 server.py、archive.py 與鑰檔俱在，方得起
    # 終庫未至亦不起：staging 備碼、備鑰，不得誤啟空生產庫
    unitConfig.ConditionPathExists = [
      "/opt/torque/server.py"
      "/opt/torque/archive.py"
      "/var/lib/torque/secrets/api-key"
      "/var/lib/torque/data/torque.db"
    ];
    # preStart 者，所釘 nixpkgs 譯為純 ExecStartPre（無 + 前綴），與顯式 ExecStartPre 同權，皆以 User 行，非 root；水合以 torque 身分先行，敗則不起
    preStart = ''
      ${pkgs.python3}/bin/python3 /opt/torque/archive.py hydrate
    '';
    serviceConfig = {
      Type = "simple";
      User = "torque";
      Group = "torque";
      StateDirectory = "torque";
      StateDirectoryMode = "0700";
      RuntimeDirectory = "torque";
      RuntimeDirectoryMode = "0700";
      ExecStart = "${pkgs.python3}/bin/python3 /opt/torque/server.py";
      Restart = "on-failure";
      RestartSec = "5s";
      UMask = "0077";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ReadWritePaths = [ "/var/lib/torque" "/run/torque" ];
    };
  };

  systemd.services.torque-archive = {
    description = "Prepare and rotate compressed Torque history";
    wants = [ "torque-capture.service" ];
    after = [ "torque-capture.service" ];
    environment = env;
    # 碼未預置則自息：rotate.sh 首用 /opt/torque/archive.py
    unitConfig.ConditionPathExists = "/opt/torque/archive.py";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.bash}/bin/bash ${./rotate.sh}";
      Nice = 19;
      IOSchedulingClass = "idle";
      UMask = "0077";
    };
  };

  systemd.services.torque-backup = {
    description = "Verified Torque hot/cold backup pair";
    wants = [ "torque-capture.service" "torque-archive.service" ];
    after = [ "torque-capture.service" "torque-archive.service" ];
    environment = {
      TORQUE_DB_PATH = env.TORQUE_DB_PATH;
      TORQUE_ARCHIVE_ZST = env.TORQUE_ARCHIVE_ZST;
      TORQUE_ZSTD = env.TORQUE_ZSTD;
      TORQUE_ROTATION_LOCK = "/var/lib/torque/.rotation.lock";
      TORQUE_HYDRATED_RECEIPT = "/run/torque/hydrated.json";
    };
    # 與輪替共握鎖；待輪替完成再備，前單世代始可承繼
    unitConfig.ConditionPathExists = [
      "/opt/torque/torque_backup_pair.py"
      "/opt/torque/pairlib.py"
      "/opt/torque/prune_backups.py"
      "/var/lib/torque/data/torque.db"
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.bash}/bin/bash ${./backup.sh}";
      Nice = 19;
      IOSchedulingClass = "best-effort";
      IOSchedulingPriority = 7;
      UMask = "0077";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ReadWritePaths = [ "/var/lib/torque" "/run/torque" ];
    };
  };

  systemd.timers.torque-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 05:00:00 UTC";
      Persistent = false;
    };
  };

  systemd.timers.torque-archive = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 04:30:00 UTC";
      Persistent = true;
      RandomizedDelaySec = "15min";
    };
  };
}
