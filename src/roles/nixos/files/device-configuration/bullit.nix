{ config, pkgs, ... }:

{
  imports = [
    ./modules/home-wifi.nix
    ./modules/local-networking.nix
    ./modules/plasma6.nix
    ./modules/user-scetrov-gui.nix
    ./modules/user-scetrov-syncthing.nix
    ./modules/krdp.nix
  ];

  # Build Fyne's ARM64 rehearsal guests locally without loading the production Pi.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  environment.systemPackages = [ pkgs.cloudflared ];

  # Dedicated filesystem for backup staging; not independent of the host VHDX.
  fileSystems."/mnt/backups" = {
    device = "/dev/disk/by-label/bullit-backups";
    fsType = "ext4";
  };

  networking = {
    networkmanager = {
      enable = true;
      plugins = [ pkgs.networkmanager-openvpn ];
    };
    hostName = "bullit";
    defaultGateway = "10.229.0.1";
    interfaces.eth0.ipv4.addresses = [
      {
        address = "10.229.10.10";
        prefixLength = 16;
      }
    ];
  };
}
