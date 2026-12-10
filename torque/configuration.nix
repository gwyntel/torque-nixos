# 容器內組態：補上 boot.isContainer 與根檔案系統，供 nixos-rebuild 之用
{ ... }:
{
  imports = [ ./common.nix ];

  boot.isContainer = true;
  fileSystems."/" = {
    device = "/dev/root";
    fsType = "ext4";
  };
}
