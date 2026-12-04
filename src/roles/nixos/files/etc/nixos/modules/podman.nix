{
  config,
  lib,
  pkgs,
  ...
}:

{
  virtualisation = {
    containers.enable = true;

    podman = {
      enable = true;
      dockerSocket.enable = false;
      autoPrune = {
        enable = true;
        dates = "daily";
        flags = [ "--all" ];
      };
      dockerCompat = true;
      extraPackages = [
        pkgs.podman-compose
      ];
      defaultNetwork.settings = {
        dns_enabled = true;
        dns = [
          "1.1.1.1"
          "8.8.8.8"
        ];
      };
    };

    containers.containersConf.settings.engine = {
      runtime = "crun";
      runtimes.crun = [
        "${pkgs.crun}/bin/crun"
        "/run/current-system/sw/bin/crun"
      ];
    };
    oci-containers.backend = "podman";
  };

  # virtualisation.podman.autoPrune only prunes rootful storage. Prune
  # scetrov's rootless Podman images/containers older than 7 days while leaving
  # volumes and other service users (e.g. forgejo-runner) untouched.
  systemd.user.timers.podman-user-prune = {
    wantedBy = [ "timers.target" ];
    unitConfig = {
      ConditionUser = "scetrov";
      ConditionPathExists = "%h/.local/share/containers";
    };
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "30m";
    };
  };

  systemd.user.services.podman-user-prune = {
    description = "Prune unused rootless Podman images and stopped containers";
    unitConfig = {
      ConditionUser = "scetrov";
      ConditionPathExists = "%h/.local/share/containers";
    };
    environment = {
      PATH = lib.mkForce "/run/wrappers/bin:${
        lib.makeBinPath [
          pkgs.podman
          pkgs.coreutils
          pkgs.crun
          pkgs.fuse-overlayfs
        ]
      }";
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.podman}/bin/podman system prune -af --filter until=168h";
    };
  };

  environment.systemPackages = [ pkgs.crun ];

  # allow for DNS across the podman[0-9] interface
  networking.firewall.interfaces."podman+".allowedUDPPorts = [ 53 ];
  networking.firewall.interfaces."podman+".allowedTCPPorts = [ 3005 ];

  services.dockerRegistry.enableGarbageCollect = true;
}
