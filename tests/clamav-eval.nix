let
  evaluated = import <nixpkgs/nixos/lib/eval-config.nix> {
    system = "x86_64-linux";
    modules = [
      ../src/roles/nixos/files/etc/nixos/modules/clamav.nix
      { system.stateVersion = "26.05"; }
    ];
  };
  cfg = evaluated.config;
in
assert cfg.services.clamav.scanner.scanDirectories == [ "/home/scetrov" ];
assert cfg.services.clamav.daemon.settings.AlertExceedsMax;
assert evaluated.pkgs.lib.hasInfix "clamav-scan.py"
  cfg.systemd.services.clamdscan.serviceConfig.ExecStart;
assert evaluated.pkgs.lib.hasInfix "--fdpass"
  cfg.systemd.services.clamdscan.serviceConfig.ExecStart;
true
