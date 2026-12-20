{
  guestDir,
  hostSystem,
  peer ? null,
}:
let
  source = builtins.toPath guestDir;
  host = import <target> { system = hostSystem; };
  guest = import <nixpkgs/nixos> {
    system = "aarch64-linux";
    configuration =
      {
        config,
        lib,
        pkgs,
        modulesPath,
        ...
      }:
      let
        blocky =
          (import (source + "/modules/blocky.nix") { inherit config lib; }).config.services.blocky.settings;
      in
      {
        imports = [
          (source + "/configuration.nix")
          (modulesPath + "/virtualisation/qemu-vm.nix")
        ];
        disabledModules = [ (source + "/hardware-configuration.nix") ];
        nixpkgs.hostPlatform = "aarch64-linux";
        boot.loader.generic-extlinux-compatible.enable = lib.mkForce false;
        networking = {
          useDHCP = lib.mkForce false;
          usePredictableInterfaceNames = false;
          # Keep the scripted static addresses when NetworkManager restarts on a live switch.
          networkmanager.unmanaged = [ "interface-name:eth0" ];
        };
        virtualisation = {
          host.pkgs = host;
          memorySize = 4096;
          cores = 2;
          diskSize = 8192;
          graphics = false;
          useNixStoreImage = true;
          writableStore = true;
          mountHostNixStore = false;
          sharedDirectories = lib.mkForce { };
          # One private Ethernet segment with no backend to the outside world.
          qemu.networkingOptions = lib.mkForce [
            "-netdev hubport,id=isolated,hubid=0"
            "-device virtio-net-pci,netdev=isolated"
          ];
          additionalPaths = lib.optional (peer != null) (builtins.storePath peer);
        };
        system.autoUpgrade.enable = lib.mkForce false;
        nix.gc.automatic = lib.mkForce false;
        nix.settings.substituters = lib.mkForce [ ];
        age.secrets = lib.mkForce { };
        # Never import the host Syncthing PEM through the shared module.
        security.pki.certificateFiles = lib.mkForce [ ];
        # Fresh guests have no signature DB and cannot reach FreshClam.
        systemd.services.clamav-init-database.enable = false;
        systemd.timers.clamav-freshclam.enable = false;
        systemd.timers.clamdscan.enable = false;
        users.users.scetrov = {
          hashedPasswordFile = lib.mkForce null;
          hashedPassword = lib.mkForce "!";
          openssh.authorizedKeys.keys = lib.mkForce [ ];
        };
        services.syncthing.guiPasswordFile = lib.mkForce null;
        systemd.tmpfiles.rules = [
          "f /run/agenix/loki_token 0400 alloy alloy - rehearsal-only"
          "f /var/lib/grafana-edge-monitor/discord-webhook 0400 root root - https://example.invalid/disabled"
        ];
        # Blocky binds the static address, which can appear after its retry budget under TCG.
        systemd.services.blocky = {
          requires = [ "network-addresses-eth0.service" ];
          after = [ "network-addresses-eth0.service" ];
        };
        # Local hosts and inline policies still run; no downloading feeds.
        services.blocky.settings = {
          blocking.denylists = lib.mkForce (
            lib.mapAttrs (
              _: entries:
              map (entry: if lib.hasPrefix "https://" entry then "offline.invalid\n" else entry) entries
            ) blocky.blocking.denylists
          );
          upstreams.groups.default = lib.mkForce [ "127.0.0.1:53535" ];
        };
        environment.etc."rehearse.sh".source = ./guest.sh;
        environment.systemPackages = [
          pkgs.openssh
          pkgs.curl
          pkgs.dig
          pkgs.iproute2
        ];
        systemd.services.rehearse = {
          wantedBy = [ "multi-user.target" ];
          after = [
            "network.target"
            "register-nix-paths.service"
          ];
          restartIfChanged = false;
          serviceConfig = {
            ExecStart = "/run/current-system/sw/bin/bash /etc/rehearse.sh";
            StandardOutput = "journal+console";
            StandardError = "journal+console";
          };
        };
      };
  };
  c = guest.config;
in
{
  system = c.system.build.toplevel;
  vm = c.system.build.vm;
  inspect = {
    inherit (c.system.nixos) version;
    inherit (c.system) stateVersion;
    inherit (c.virtualisation) sharedDirectories mountHostNixStore useNixStoreImage;
    inherit (c.virtualisation.qemu) networkingOptions;
    arch = guest.pkgs.stdenv.hostPlatform.system;
    runner = c.system.build.vm.drvPath;
    system = c.system.build.toplevel.drvPath;
    secrets = builtins.attrNames c.age.secrets;
    certificates = c.security.pki.certificateFiles;
    authorizedKeys = builtins.length c.users.users.scetrov.openssh.authorizedKeys.keys;
  };
}
