{ config, ... }:

{
  system.autoUpgrade.enable = true;
  system.autoUpgrade.allowReboot = false;

  nix = {
    settings.auto-optimise-store = true;
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 7d";
    };
  };

  boot.tmp.cleanOnBoot = true;

  services.journald.extraConfig = ''
    SystemMaxUse=500M
  '';

  systemd.coredump.settings.Coredump = {
    MaxUse = "500M";
  };
}
