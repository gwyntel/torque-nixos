{ pkgs, ... }:
{
  system.activationScripts.proxmoxLxcProfileInit = {
    text = ''
      if [ -f /sbin/init ] && ${pkgs.gnugrep}/bin/grep -q '^systemConfig=' /sbin/init; then
        ${pkgs.gnused}/bin/sed -i 's|^systemConfig=.*$|systemConfig=/nix/var/nix/profiles/system|' /sbin/init
      fi
    '';
  };
}
