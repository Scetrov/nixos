{
  config,
  lib,
  options,
  ...
}:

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

  services.journald =
    if lib.hasAttrByPath [ "services" "journald" "settings" "Journal" ] options then
      { settings.Journal.SystemMaxUse = "500M"; }
    else
      { extraConfig = "SystemMaxUse=500M"; };

  systemd.coredump.settings.Coredump = {
    MaxUse = "500M";
  };
}
